// opview app shell
// dark theme; the onroad view, plus drives & settings (TOP) behind a button:
// always shown while not connected, a tap away while driving

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/top_controls.dart';
import 'package:opview/top/services/next_watch.dart';
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/services/share_receiver.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/theme.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/orientation.dart';
import 'package:opview/top/ui/pairing.dart' show ensurePaired, isNoPairingNews, noPairingTold;
import 'package:opview/top/ui/share_destination.dart';
import 'package:opview/top/ui/update_page.dart';
import 'package:opview/top/ui/update_prompt.dart';
import 'package:opview/top/version.dart';

const _menuButtonTime = Duration(seconds: 4);

// between two questions to a parked device whether there's an update, and after one that didn't get an answer
const _offerInterval = Duration(minutes: 30);
const _offerRetry = Duration(minutes: 1);

// with the car on and in P: a moment after it got there, and now and then while it stays
const _parkMoment = Duration(seconds: 2);
const _parkAgain = Duration(seconds: 10);

/// with no device connected: a newer topview is asked about after two of these, the car that's on would be there by then
const _aloneInterval = Duration(seconds: 5);

class OpviewApp extends StatefulWidget {
  /// the live view's connection (tests)
  final ConnectionManager Function(UIState state)? connection;

  /// its version
  final String app;

  const OpviewApp({super.key, this.connection, this.app = appVersionNumber});

  @override
  State<OpviewApp> createState() => _OpviewAppState();
}

class _OpviewAppState extends State<OpviewApp> with WidgetsBindingObserver {
  late final UIState _uiState;
  late final ConnectionManager _connectionManager;
  bool _menuVisible = false;
  bool _inDevicePage = false;
  Timer? _menuTimer;
  // TOP: places shared from Google Maps, for the navigation destination
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final ShareReceiver _shareReceiver;
  bool _sharing = false;
  Future<void>? _pairing; // the live view's pairing dialog, while it's open
  bool _left = false; // for another app, or with the screen off
  // TOP: staying connected behind another app, for the reminders to be heard (Android's ReminderService)
  bool _inBackground = false;
  bool _backgroundRefused = false; // by Android, or stopped in its notification: until the app is opened again
  bool _toldToStay = false;
  // TOP: a newer TOP, or a newer topview for this phone, asked about with the car off or in P, or without a device
  bool _offering = false;
  bool _offeringTopview = false;
  String _offered = ''; // the device and its TOP
  final _sinceOffer = Stopwatch();
  Duration _offerAgain = Duration.zero;
  Timer? _aloneTimer;
  int _alone = 0; // looks in a row without a device
  late final _nextWatch = NextWatch(_lookAtNext, _tellReady); // while connected to a TOP
  bool _nextWatched = false;
  Timer? _parkTimer; // while it's in P with the car on
  bool _drove = false; // the last thing seen of the car: a connection lost on the road isn't a parked car

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(PairingStore.moveOut());
    _uiState = UIState();
    _connectionManager = (widget.connection?.call(_uiState) ?? ConnectionManager(_uiState))..onPairingNeeded = _onPairingNeeded;
    _connectionManager
      ..onBackgroundIdle = _endBackground
      ..onNoPairing = _onNoPairing
      ..onParked = _onParked;
    _uiState.onReminder = (reminder) {
      if (Reminders.instance.sounds) Reminders.instance.play(reminder);
    };
    _uiState.onFreewayNotice = _onFreewayNotice;
    _uiState
      ..addListener(_tellToStay)
      ..addListener(_closeOffer)
      ..addListener(_watchPark)
      ..addListener(_watchNext)
      ..addListener(_closePairing);
    Reminders.instance
      ..addListener(_tellToStay)
      ..load();
    reminderChannel.setMethodCallHandler((call) async {
      if (call.method != 'stopped') return;
      _backgroundRefused = true;
      _endBackground();
      _tellToStay();
    });
    _connectionManager.start();
    if (versionNumbers(widget.app).isNotEmpty) _aloneTimer = Timer.periodic(_aloneInterval, (_) => _onAlone());
    _shareReceiver = ShareReceiver(_onShare)..start();
  }

  String get _language {
    final locale = PlatformDispatcher.instance.locale;
    return acceptLanguage(locale.languageCode, scriptCode: locale.scriptCode, countryCode: locale.countryCode);
  }

  /// a place shared with topview: once the app is up and knows the device (opened by the share: a moment after start)
  Future<void> _onShare(String text) async {
    for (var i = 0; i < 40 && (_navigatorKey.currentContext == null || _connectionManager.knownHost == null); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    await _pairing; // one dialog for the code at a time
    final context = _navigatorKey.currentContext;
    if (!mounted || context == null || !context.mounted) return;
    _sharing = true;
    try {
      await shareDestination(context, host: _connectionManager.knownHost, language: _language, text: text);
    } finally {
      _sharing = false;
    }
    // the live view waited for the code too, asked for by the share
    if (mounted && _connectionManager.pairingNeeded) _connectionManager.paired();
  }

  /// something may be asked over the live view
  bool get _askable => mounted && !_inDevicePage && !_sharing && _pairing == null && !_left && (!_drove || _inPark);

  /// a TOP device answers and its car is off, or in P
  Future<void> _onParked(String host, String version) async {
    _drove = _driving;
    if (_offering) return; // the device is still looking, or the driver
    await _offerUpdate(host, version);
    await _offerTopview();
  }

  void _watchPark() {
    if (_inPark == (_parkTimer != null)) return;
    _parkTimer?.cancel();
    _parkTimer = _inPark ? Timer(_parkMoment, _askInPark) : null;
  }

  void _askInPark() {
    _parkTimer = Timer(_parkAgain, _askInPark);
    final host = _connectionManager.knownHost;
    if (_inPark && _uiState.top.isTop && host != null) unawaited(_onParked(host, _connectionManager.topVersion));
  }

  void _onAlone() {
    if (_uiState.isConnected || _offering || !_askable) {
      _alone = 0;
    } else if (++_alone >= 2) {
      _offerTopview();
    }
  }

  /// a newer topview for this phone, which needs no device for it. Never over the road
  Future<void> _offerTopview() async {
    final context = _navigatorKey.currentContext;
    if (_offeringTopview || !_askable || context == null || !context.mounted) return;
    _offeringTopview = true;
    try {
      await offerTopview(context, app: widget.app, stillWanted: () => _askable);
    } finally {
      _offeringTopview = false;
    }
  }

  /// Asked after a while again, and at once when it comes back with another TOP. Not without its pairing code, which isn't asked
  /// for because of this
  Future<void> _offerUpdate(String host, String version) async {
    bool wanted() => _askable;
    if (_offering || !wanted()) return;
    if (_offered == '$host $version' && _sinceOffer.elapsed < _offerAgain) return;
    _offering = true;
    _offered = '$host $version';
    _sinceOffer
      ..reset()
      ..start();
    _offerAgain = _offerRetry;
    final api = DeviceApi(host, language: _language);
    TopUpdate? update;
    try {
      await api.connect();
      await api.loadPairing();
      final context = _navigatorKey.currentContext;
      if (api.token == null || context == null || !context.mounted || !wanted()) return;
      if (await offerUpdate(context, api, onUpdate: (u) => update = u, stillWanted: wanted, app: widget.app)) {
        _offerAgain = _offerInterval;
      }
      final chosen = update;
      if (chosen == null || !mounted) return;
      if (chosen.nextBoot && _driving) {
        await _getReady(api, chosen);
      } else {
        await _openPage(() => UpdatePage(api: api, start: chosen, app: widget.app));
      }
    } on ApiException {
      // asked again later
    } finally {
      api.close();
      _offering = false;
    }
  }

  /// with the car on it needs nothing more from the driver: the live view stays
  Future<void> _getReady(DeviceApi api, TopUpdate update) async {
    _offerAgain = _offerRetry; // refused, or it comes to need something: a yes to the hotspot, space
    String said;
    try {
      await api.updateWithNextBoot(update.branch, update.commit);
      said = T.updateOnItsWay(update.name);
      if (_nextWatched) _nextWatch.start();
    } on ApiException catch (e) {
      said = e.status == 0 ? T.networkError : e.message;
    }
    final context = _navigatorKey.currentContext;
    if (!mounted || context == null || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(said)));
  }

  void _watchNext() {
    final there = _uiState.isConnected && _uiState.top.isTop;
    if (there == _nextWatched) return;
    _nextWatched = there;
    there ? _nextWatch.start() : _nextWatch.stop();
  }

  Future<(String, UpdateStatus)?> _lookAtNext() async {
    final host = _connectionManager.knownHost;
    if (host == null) return null;
    final api = DeviceApi(host, language: _language);
    try {
      await api.connect();
      await api.loadPairing();
      return api.token == null || !api.hasUpdateApi ? null : (api.deviceKey, await api.updateStatus());
    } finally {
      api.close();
    }
  }

  /// in P, or with the car off, as a question; on the road below the live view
  Future<void> _tellReady(String device, NextTop next) async {
    final context = _navigatorKey.currentContext;
    if (!mounted || context == null || !context.mounted || updatePromptOpen || _inDevicePage) return; // later
    if (_askable) {
      await tellReady(context, device, next, stillWanted: () => _askable);
    } else if (_driving) {
      _sayOnce(T.nextReadyNews(next.name), () => UpdatePrompts.instance.readyTold(device, next));
    }
  }

  /// the live view shows a car that's on (just connected it counts as live too, before anything came)
  bool get _driving => _uiState.isConnected && _uiState.stateReceived && _uiState.feed == Feed.live;

  /// that car stands in P: something may be asked over it
  bool get _inPark => _driving && _uiState.gearShifter == 'park' && _uiState.standstill;

  /// moved with the question open: not over the road. Also when nothing comes any more from the one that stood in P: it may be
  /// on the road by then
  void _closeOffer() {
    if (_driving) _drove = true;
    if (!updatePromptOpen || _inDevicePage || !_drove || _inPark) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null || !navigator.canPop()) return;
    _offered = ''; // asked again when it's parked
    navigator.popUntil((route) => route.isFirst);
  }

  /// connected without it meanwhile: the code isn't needed any more, or another device was found that's paired already
  void _closePairing() {
    if (_pairing == null || _inDevicePage || _sharing || !_uiState.isConnected) return;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  /// the live view needs the device's pairing code (connection_manager.dart). Not with drives & settings or a share open:
  /// they ask for it themselves
  void _onPairingNeeded(String host) {
    if (_inDevicePage || _sharing || _pairing != null) return;
    _pairing = _pairLiveView(host).whenComplete(() {
      _pairing = null;
      if (mounted) setState(() {}); // the button for it, when it was given up
    });
  }

  final _saying = <String>{}; // below the live view, now or after another one

  /// said once: over when it was on the screen, not while it waits for another one to go
  void _sayOnce(String text, Future<void> Function() told) {
    final context = _navigatorKey.currentContext;
    if (!mounted || _left || context == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !_saying.add(text)) return;
    Future<void>? saved;
    messenger
        .showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 10), onVisible: () => saved = told()))
        .closed
        .whenComplete(() async {
      await saved; // until then it would still be news
      _saying.remove(text);
    });
  }

  /// a live view that anyone's device could show
  Future<void> _onNoPairing(String host) async {
    if (await isNoPairingNews(host)) _sayOnce(T.noPairing(host), () => noPairingTold(host));
  }

  /// one that wasn't spoken: why
  Future<void> _onFreewayNotice(FreewayNotice notice) async {
    final why = await Reminders.instance.tell(notice);
    if (why != null && await why.isNews()) _sayOnce(why.text, why.told);
  }

  Future<void> _pairLiveView(String host) async {
    final api = DeviceApi(host, language: _language);
    try {
      await api.connect();
      final context = _navigatorKey.currentContext;
      if (!mounted || context == null || !context.mounted) return;
      // drives & settings opened while the device was asked: they ask for it now, one dialog
      if (await ensurePaired(context, api, stillWanted: () => !_inDevicePage)) _connectionManager.paired();
    } on ApiException catch (e) {
      final context = _navigatorKey.currentContext;
      if (!mounted || _inDevicePage || context == null || !context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.status == 0 ? T.networkError : e.message)));
    } finally {
      api.close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _menuTimer?.cancel();
    _aloneTimer?.cancel();
    _parkTimer?.cancel();
    _nextWatch.stop();
    _shareReceiver.stop();
    reminderChannel.setMethodCallHandler(null);
    Reminders.instance.removeListener(_tellToStay);
    _uiState
      ..removeListener(_tellToStay)
      ..removeListener(_closeOffer)
      ..removeListener(_watchPark)
      ..removeListener(_watchNext)
      ..removeListener(_closePairing);
    // async cleanup — best-effort, State.dispose() is sync
    _connectionManager.dispose();
    _uiState.dispose();
    super.dispose();
  }

  /// connected to a car that's on: with nothing connected it isn't looked for behind another app. Once there it stays until
  /// that ends, also while the connection comes back
  bool get _staysConnected =>
      !_backgroundRefused &&
      (_inBackground ||
          (Reminders.instance.inBackground(freeway: _uiState.top.freewayComes()) && _uiState.isConnected && _uiState.feed != Feed.parked));

  /// with each of the view's updates: Android has to know before the app is left
  void _tellToStay() {
    final stay = _staysConnected;
    if (stay == _toldToStay) return;
    _toldToStay = stay;
    Reminders.instance.stayInBackground(stay);
  }

  void _endBackground() {
    if (!_inBackground) return;
    debugPrint('[opview] background over, stopping');
    _inBackground = false;
    _connectionManager.pause();
    _tellToStay();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // it wasn't left: the notifications were pulled down over it, or a dialog of Android's (inactive in between)
      if (!_left) return;
      _left = false;
      _drove = false;
      _alone = 0;
      _backgroundRefused = false;
      Reminders.instance.checkNotifications(); // back from Android's settings, maybe
      final stayed = _inBackground;
      _inBackground = false;
      // the live view stays off while drives & settings are open
      if (_inDevicePage) return;
      if (stayed && _uiState.isConnected) {
        debugPrint('[opview] app resumed, still connected');
        _connectionManager.setBackground(false);
        return;
      }
      debugPrint('[opview] app resumed, reconnecting');
      _connectionManager.reconnect();
    } else if (state == AppLifecycleState.paused) {
      _left = true;
      if (_staysConnected) {
        debugPrint('[opview] app paused, connected for the reminders');
        _inBackground = true;
        _connectionManager.setBackground(true);
        return;
      }
      debugPrint('[opview] app paused, stopping');
      _connectionManager.pause();
    }
  }

  void _showMenuButton() {
    _menuTimer?.cancel();
    setState(() => _menuVisible = true);
    _menuTimer = Timer(_menuButtonTime, () {
      if (mounted) setState(() => _menuVisible = false);
    });
  }

  /// drives & settings: the live view is paused meanwhile (bandwidth for videos and downloads). They also turn upright
  /// with the phone (portrait layouts), the live view is landscape again after them
  Future<void> _openDevicePage() => _openPage(() => DevicePage(
        host: _connectionManager.knownHost,
        language: _language,
        onHostChanged: _connectionManager.setManualHost,
        app: widget.app,
      ));

  Future<void> _openPage(Widget Function() page) async {
    final navigator = _navigatorKey.currentState;
    if (_inDevicePage || navigator == null) return; // tapped twice: the button is there until the page is
    _menuTimer?.cancel();
    setState(() => _menuVisible = false);
    _inDevicePage = true;
    _connectionManager.pause();
    await allowPortrait();
    await navigator.push(MaterialPageRoute<void>(builder: (_) => page()));
    await landscapeOnly();
    _inDevicePage = false;
    if (mounted) _connectionManager.reconnect();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'topview',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: topTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              ListenableBuilder(
                listenable: _uiState,
                builder: (context, _) => AugmentedRoadView(
                  uiState: _uiState,
                  videoRenderer: _connectionManager.videoRenderer,
                ),
              ),
              // a tap anywhere brings up the drives & settings button for a few seconds
              Positioned.fill(
                child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _showMenuButton),
              ),
              // TOP: but on the HUD's own buttons
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: _uiState,
                  builder: (context, _) =>
                      TopControls(uiState: _uiState, host: () => _connectionManager.knownHost, language: _language),
                ),
              ),
              ListenableBuilder(
                listenable: _uiState,
                builder: (context, _) {
                  final visible = _menuVisible || !_uiState.isConnected || _uiState.feed != Feed.live;
                  return Positioned(
                    top: 16,
                    right: 16,
                    child: SafeArea(
                      child: IgnorePointer(
                        ignoring: !visible,
                        child: AnimatedOpacity(
                          opacity: visible ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 12,
                            children: [
                              // given up, or too many wrong ones: asked for again with this only
                              if (_connectionManager.pairingNeeded && _pairing == null)
                                FilledButton.icon(
                                  onPressed: () {
                                    final host = _connectionManager.knownHost;
                                    if (host != null) _onPairingNeeded(host);
                                  },
                                  icon: const Icon(Icons.key),
                                  label: Text(T.pairingTitle),
                                ),
                              if (_uiState.watchedElsewhere)
                                FilledButton.icon(
                                  onPressed: _connectionManager.reconnect,
                                  icon: const Icon(Icons.play_arrow),
                                  label: Text(T.watchHere),
                                ),
                              FilledButton.tonalIcon(
                                onPressed: _openDevicePage,
                                icon: const Icon(Icons.video_library_outlined),
                                label: Text(T.menu),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
