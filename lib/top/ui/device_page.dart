// a device's pages (TOP's opview API, or dragonpilot's dashy): its settings with the car on top (home_view.dart), navigation, drives and
// updates, the last two of TOP. Upright (orientation.dart) the tabs are at the bottom, in landscape on the left

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart' show isLocalHost;
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/next_watch.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:opview/top/ui/camera_voice_page.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/ui/nav_view.dart';
import 'package:opview/top/ui/orientation.dart';
import 'package:opview/top/ui/pairing.dart';
import 'package:opview/top/ui/routes_view.dart';
import 'package:opview/top/ui/update_bar.dart';
import 'package:opview/top/ui/update_page.dart';
import 'package:opview/top/ui/update_prompt.dart';
import 'package:opview/top/version.dart';

enum _Phase { needHost, connecting, failed, ready }

enum _Tab { settings, nav, drives, update }

class DevicePage extends StatefulWidget {
  final String? host;
  final String language;
  final ValueChanged<String>? onHostChanged;

  /// an API already connected (and paired): straight to the tabs (tests)
  final DeviceApi? connectedApi;

  /// topview's version
  final String app;

  /// opened at the update's tab
  final bool update;

  const DevicePage(
      {super.key, this.host, required this.language, this.onHostChanged, this.connectedApi, this.app = appVersionNumber, this.update = false});

  @override
  State<DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<DevicePage> with WidgetsBindingObserver {
  final _ipController = TextEditingController();
  DeviceApi? _api;
  _Phase _phase = _Phase.needHost;
  String _error = '';
  DeviceState? _state; // while it's ready
  late _Tab _tab = widget.update ? _Tab.update : _Tab.settings;
  int _run = 0; // another one once the device has another TOP: the other tabs are loaded anew
  bool _updateOpened = false; // its tab is there from then on
  (int, TopUpdate?) _update = (0, null); // the driver said yes to one: started on the update's tab
  final _pagesKey = GlobalKey();
  bool _asked = true; // the device about a newer TOP, and the driver if there is one
  DeviceApi? _asking; // it's being asked
  bool _installing = false; // the driver said yes to one

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final connected = widget.connectedApi;
    if (connected != null) {
      _api = connected;
      _phase = _Phase.ready;
      _state = DeviceState(connected, onUnpaired: _repair, onUnproven: _askWho);
      _ipController.text = connected.host;
      _watch.start();
      return;
    }
    final host = widget.host;
    _ipController.text = host ?? '';
    if (host != null && host.isNotEmpty) _connect(host);
  }

  /// opened, and back from another page over it too: what couldn't be asked over that
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_onTop) unawaited(_offer());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _state?.watched = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (state == AppLifecycleState.paused) _watch.stop();
    if (state != AppLifecycleState.resumed) return;
    if (_phase == _Phase.ready) _watch.start();
    unawaited(_offer());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch.dispose();
    _state?.dispose();
    _api?.close();
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _connect(String host) async {
    _leave();
    _api?.close();
    final api = DeviceApi(host, language: widget.language);
    setState(() {
      _api = api;
      _phase = _Phase.connecting;
      _error = '';
    });
    try {
      await api.connect();
      if (!mounted || _api != api) return;
      final bool ok;
      if (api.needsPairing) {
        ok = await ensurePaired(context, api, stillWanted: () => mounted && _api == api);
      } else {
        ok = await acceptDashy(context, api);
      }
      if (!ok) {
        _fail(api, api.needsPairing ? T.pairingTitle : T.dashyTitle);
        return;
      }
      if (!mounted || _api != api) return;
      setState(() {
        _phase = _Phase.ready;
        _state = DeviceState(api, onUnpaired: _repair, onUnproven: _askWho);
        _updateOpened = _tab == _Tab.update; // where the driver was
        _update = (_update.$1 + 1, null);
        _installing = false;
        _asked = false;
      });
      _watch.start();
      unawaited(_offer());
    } on ApiException catch (e) {
      _fail(api, e.noApi ? _noApiMessage(e) : (e.status == 0 ? T.networkError : e.message));
    }
  }

  /// nothing else is open over it
  bool get _onTop => mounted && (ModalRoute.of(context)?.isCurrent == true || updatePromptOpen);

  /// a TOP that's got ready while driving: how it goes, on the other tabs too
  late final _watch = NextWatch(_lookAtNext);

  /// by itself: the pairing code is only sent to the one that proved to be it (DeviceState.refresh)
  Future<(String, UpdateStatus)?> _lookAtNext() async {
    final api = _api;
    if (api == null || !api.hasUpdateApi) return null;
    await api.check();
    return api.proven || api.codeHeader.isEmpty ? (api.deviceKey, await api.updateStatus()) : null;
  }

  /// a newer TOP first, then a newer topview. Whichever tab it is by then, but not over a drive that's being watched, or anything
  /// else opened meanwhile: once that's closed
  Future<void> _offer() async {
    final api = _api;
    if (api != null && _asking == api) return;
    if (api != null && _phase == _Phase.ready && !_asked) {
      _asking = api;
      final asked = await offerUpdate(context, api,
          onUpdate: _startUpdate,
          stillWanted: () => _onTop && _api == api && _phase == _Phase.ready && _tab != _Tab.drives,
          app: widget.app);
      if (_asking == api) _asking = null;
      if (!mounted || _api != api) return;
      _asked = asked;
    }
    await _offerTopview();
  }

  /// with or without a device, and with the car on too: here it isn't over the road
  Future<void> _offerTopview() => offerTopview(context,
      stillWanted: () => _onTop && _phase != _Phase.connecting && !(_phase == _Phase.ready && (_tab == _Tab.drives || _installing)),
      app: widget.app);

  /// why the API wasn't found, with what each port answered (for reporting)
  static String _noApiMessage(ApiException e) {
    final hint = switch (e.probe) {
      Probe.unreachable => T.probeUnreachable,
      Probe.refused => T.probeRefused,
      Probe.notFound => T.probeNotFound,
      _ => T.noApi,
    };
    return e.detail.isEmpty ? hint : '$hint\n\n${e.detail}';
  }

  void _fail(DeviceApi api, String error) {
    if (!mounted || _api != api) return;
    setState(() {
      _leave();
      _phase = _Phase.failed;
      _error = error;
    });
    unawaited(_offer());
  }

  /// the device isn't there any more, or not as the one it was
  void _leave() {
    _watch.stop();
    _state?.dispose();
    _state = null;
  }

  /// the device's code changed (or was reset): forget ours and pair again
  Future<void> _repair() async {
    final api = _api;
    if (api == null || _phase != _Phase.ready) return; // another tab already said so: one dialog
    _closePages();
    setState(() {
      _leave();
      _phase = _Phase.connecting;
    });
    await api.forgetCode();
    if (mounted) _connect(api.host);
  }

  /// it can't prove any more that it's the device: found anew, which asks the driver. Its code is kept, for the real one
  void _askWho() {
    final api = _api;
    if (api == null || _phase != _Phase.ready) return;
    _closePages();
    _connect(api.host);
  }

  /// this device's, opened from here
  void _closePages() {
    final here = ModalRoute.of(context);
    if (here != null && !here.isCurrent) Navigator.popUntil(context, (route) => route == here);
  }

  void _startUpdate(TopUpdate update) => setState(() {
        _tab = _Tab.update;
        _updateOpened = true;
        _update = (_update.$1 + 1, update);
        _installing = true;
      });

  /// the device has another TOP: what the other tabs show is asked for again. The update's own goes on
  Future<void> _updated(DeviceApi api) async {
    _installing = false;
    try {
      await api.check(); // its version and what it has, as of now
    } on ApiException catch (e) {
      if (mounted && _api == api && e.code == unprovenCode) _askWho();
      return; // it was there a moment ago: the tabs find out for themselves
    }
    if (!mounted || _api != api) return;
    unawaited(_state?.load());
    unawaited(_state?.refresh(asked: true));
    setState(() => _run++);
  }

  void _submitHost() {
    final host = _ipController.text.trim();
    if (host.isEmpty) return;
    if (isLocalHost(host)) widget.onHostChanged?.call(host); // else _connect() says why not
    _connect(host);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: switch (_phase) {
          _Phase.ready => _ready(),
          _Phase.connecting => _connecting(),
          _Phase.needHost || _Phase.failed => _hostForm(),
        },
      ),
    );
  }

  Widget _connecting() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(T.connecting),
            const SizedBox(height: 16),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(T.back)),
          ],
        ),
      );

  Widget _hostForm() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _phase == _Phase.failed ? _error : T.noDevice,
                style: TextStyle(color: _phase == _Phase.failed ? Theme.of(context).colorScheme.error : null),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _ipController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9a-zA-Z.:\-]'))],
                decoration: InputDecoration(labelText: T.deviceIp, hintText: '192.168.43.1', border: const OutlineInputBorder()),
                onSubmitted: (_) => _submitHost(),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(T.back)),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _submitHost, child: Text(_phase == _Phase.failed ? T.retry : T.connect)),
                ],
              ),
              const SizedBox(height: 16),
              // the settings have it too, but not without a device
              Text('topview $appVersion', style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }

  void _show(_Tab tab) {
    setState(() {
      _tab = tab;
      if (tab == _Tab.update) _updateOpened = true;
    });
    unawaited(_offer()); // out since, or it couldn't be asked over the drives
  }

  Widget _ready() {
    final api = _api!, state = _state!;
    final tabs = [
      (_Tab.settings, Icons.tune_outlined, Icons.tune, T.settings),
      if (api.hasNavApi) (_Tab.nav, Icons.navigation_outlined, Icons.navigation, T.nav),
      (_Tab.drives, Icons.video_library_outlined, Icons.video_library, T.drives),
      if (api.hasUpdateApi) (_Tab.update, Icons.system_update_outlined, Icons.system_update, T.updateTab),
    ];
    final at = tabs.indexWhere((t) => t.$1 == _tab), index = at < 0 ? 0 : at; // a device without navigation after one with it
    final tab = tabs[index].$1;
    // the same element in both layouts (a global key): turning the phone keeps the loaded drives, settings and searches
    final pages = IndexedStack(
      key: _pagesKey,
      index: index,
      children: [
        for (final (tab, _, _, _) in tabs)
          switch (tab) {
            _Tab.settings => HomeView(
                state: state,
                onCameraVoice: api.hasCameraVoice
                    ? () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => CameraVoicePage(api: api)))
                    : null,
              ),
            _Tab.nav => NavView(key: ValueKey(('nav', _run)), api: api, onUnpaired: _repair),
            _Tab.drives => RoutesView(key: ValueKey(('drives', _run)), api: api, onUnpaired: _repair),
            // not before it's looked at: it has the device look for a newer TOP
            _Tab.update => !_updateOpened
                ? const SizedBox.shrink()
                : UpdateView(
                    key: ValueKey(('update', _update.$1)),
                    api: api,
                    start: _update.$2,
                    active: _tab == _Tab.update,
                    onUpdated: () => _updated(api),
                    onNext: _watch.start,
                    app: widget.app,
                  ),
          },
      ],
    );
    final back = IconButton(icon: const Icon(Icons.arrow_back), tooltip: T.back, onPressed: () => Navigator.pop(context));
    // the settings have the car's name on top, to be changed there; the other tabs their own
    final top = SizedBox(
      height: 60,
      child: Row(children: [
        if (isPortrait(context)) back else const SizedBox(width: 12),
        Expanded(
          child: tab == _Tab.settings
              ? Align(alignment: Alignment.centerLeft, child: HomeHeader(state: state))
              : Text(tabs[index].$4, style: Theme.of(context).textTheme.titleLarge, overflow: TextOverflow.ellipsis),
        ),
        if (tab != _Tab.settings) _carState(state),
        _menu(api),
      ]),
    );

    if (isPortrait(context)) {
      return Column(
        children: [
          top,
          Expanded(child: pages),
          _news(tab),
          NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (i) => _show(tabs[i].$1),
            destinations: [
              for (final (_, icon, selected, label) in tabs)
                NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: label),
            ],
          ),
        ],
      );
    }

    return Row(
      children: [
        NavigationRail(
          selectedIndex: index,
          onDestinationSelected: (i) => _show(tabs[i].$1),
          labelType: NavigationRailLabelType.all,
          leading: back,
          destinations: [
            for (final (_, icon, selected, label) in tabs)
              NavigationRailDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: Text(label)),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: Column(children: [top, Expanded(child: pages), _news(tab)])),
      ],
    );
  }

  /// the update's tab says it itself
  Widget _news(_Tab tab) => ListenableBuilder(
        listenable: _watch,
        builder: (context, _) {
          final news = _watch.news;
          if (news == null || tab == _Tab.update) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: UpdateBar(
                news: news,
                onTap: () {
                  _watch.dismiss();
                  _show(_Tab.update);
                }),
          );
        },
      );

  /// as on the first tab
  Widget _carState(DeviceState state) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => Row(children: [
          Icon(!state.online ? Icons.link_off : (state.home.offroad ? Icons.local_parking : Icons.directions_car), size: 18),
          const SizedBox(width: 4),
          Text(state.status.$2, style: Theme.of(context).textTheme.labelSmall),
        ]),
      );

  /// its key taken back on the device and deleted here, in that order: a device that isn't there keeps taking it
  Future<void> _forgetSsh(DeviceApi api) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(T.sshForget),
        content: Text(T.sshForgetWhat),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(T.ok)),
        ],
      ),
    );
    if (sure != true) return;
    var said = T.sshForgotten;
    try {
      await api.forgetSsh((await PhoneKey.load(api.deviceKey)).publicKey);
      if (!await PhoneKey.forget(api.deviceKey)) said = T.sshForgetKept;
    } on ApiException catch (e) {
      said = e.unpaired ? T.pairingWrong : (e.status == 0 ? T.networkError : e.message);
    } catch (_) {
      said = T.sshKeyUnread; // by the phone: the device wasn't asked
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(said)));
  }

  /// pair again, SSH taken back, another IP
  Widget _menu(DeviceApi api) => PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert),
        onSelected: (action) {
          if (action == 'pair') {
            _repair();
          } else if (action == 'ssh') {
            _forgetSsh(api);
          } else {
            setState(() {
              _leave();
              _phase = _Phase.needHost;
            });
          }
        },
        itemBuilder: (context) => [
          if (api.needsPairing) PopupMenuItem(value: 'pair', child: Text(T.pairAgain)),
          if (api.hasHomeApi) PopupMenuItem(value: 'ssh', child: Text(T.sshForget)),
          PopupMenuItem(value: 'host', child: Text('${T.changeIp} (${api.host})')),
        ],
      );
}
