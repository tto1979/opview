// the software update: which TOP the device has, a newer one installed from here (the device downloads it and restarts), and a newer
// topview for this phone, which the phone looks for itself

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/ui/pairing.dart';
import 'package:opview/top/ui/update_prompt.dart';
import 'package:opview/top/version.dart';

const _busy = Duration(seconds: 2); // between two looks at the device: something happens there
const _quiet = Duration(seconds: 15);
const _wait = Duration(seconds: 1); // between two, before an update can start
const _offroadWithin = 20; // times: openpilot stopped
const _foundWithin = 90; // the device's look: its git gives up after a minute

/// on a page of its own, from the live view
class UpdatePage extends StatelessWidget {
  final DeviceApi api;
  final TopUpdate? start;
  final String app;

  const UpdatePage({super.key, required this.api, this.start, this.app = appVersionNumber});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(T.update), toolbarHeight: 48),
        body: SafeArea(child: UpdateView(api: api, start: start, app: app)),
      );
}

class UpdateView extends StatefulWidget {
  final DeviceApi api;

  /// the driver said yes to this one already
  final TopUpdate? start;

  /// the device has another TOP now
  final VoidCallback? onUpdated;

  /// it gets one ready
  final VoidCallback? onNext;

  final String app;

  /// it's what's shown. Else the device is only asked while it updates
  final bool active;

  const UpdateView({super.key, required this.api, this.start, this.onUpdated, this.onNext, this.app = appVersionNumber, this.active = true});

  @override
  State<UpdateView> createState() => _UpdateViewState();
}

class _UpdateViewState extends State<UpdateView> {
  UpdateStatus? _told; // by the device
  String? _error; // of the last look at the device, null when it answered
  bool _missing = false; // 404: a TOP version before it
  bool _unpaired = false; // the code isn't the device's any more
  bool _sending = false;
  Timer? _timer;
  int _look = 0; // the last one asked for: an answer that comes after another's isn't the state any more

  // an update that is under way, from here or found so
  String? _before; // the commit the device had, null for none
  bool _away = false; // it doesn't answer: it restarts
  bool _same = false; // it came back with what it had
  String? _done; // the version it came back with
  bool _topviewAsked = false;
  bool _preparing = false; // before the device starts with it
  bool _keptOffline = false; // for the update, with the car on
  bool _stillOffline = false; // and it couldn't be undone
  bool _topFirst = false; // the newer topview goes with the newer TOP

  /// with what the phone found itself
  UpdateStatus? get _status => _told == null ? null : TopReleases.instance.on(_told!);

  @override
  void initState() {
    super.initState();
    _stayAwake();
    if (widget.active) unawaited(_lookNow());
    final start = widget.start;
    if (start == null) {
      _refresh();
    } else {
      _start(start);
    }
  }

  @override
  void didUpdateWidget(UpdateView old) {
    super.didUpdateWidget(old);
    if (old.active == widget.active) return;
    _stayAwake();
    if (widget.active) {
      _refresh();
      unawaited(_lookNow());
    } else if (_before == null) {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    wake_lock.setKeepScreenOn(this, false);
    super.dispose();
  }

  /// the device isn't asked by itself any more: it has no such thing, or doesn't take the code
  bool get _stopped => _missing || _unpaired;

  void _stayAwake() => wake_lock.setKeepScreenOn(this, !_stopped && (widget.active || _before != null));

  void _next() {
    _timer?.cancel();
    if (!mounted) return;
    _stayAwake();
    if (_stopped || !widget.active && _before == null) return;
    final status = _status;
    final next = status?.next;
    final busy = _before != null ||
        status != null && (status.checking || status.working || next != null && (next.busy || next.ready && status.offroad)); // it restarts then
    _timer = Timer(busy ? _busy : _quiet, _refresh);
  }

  Future<void> _refresh() => _ask(widget.api.updateStatus);

  Widget? get _pairAgain => _unpaired ? FilledButton(onPressed: _pair, child: Text(T.pairAgain)) : null;

  /// the device doesn't take the code any more: not asked again and again with it
  Future<void> _pair() async {
    if (!await ensurePaired(context, widget.api, stillWanted: () => mounted) || !mounted) return;
    setState(() => _unpaired = false);
    await _refresh();
  }

  /// [action]'s answer is the state after it. Whether it worked
  Future<bool> _ask(Future<UpdateStatus> Function() action) async {
    final look = ++_look;
    _timer?.cancel();
    try {
      final status = await action();
      if (!mounted || look != _look) return true;
      setState(() => _answered(status));
      unawaited(_looked());
      unawaited(_offerTopview(status));
      return true;
    } on ApiException catch (e) {
      if (e.unpaired) await widget.api.forgetCode(); // it isn't the device's any more
      if (!mounted || look != _look) return false;
      setState(() {
        if (e.status == 404) {
          _missing = true;
        } else if (e.status == 0 && _before != null) {
          _away = true;
        } else {
          _unpaired = e.unpaired;
          _error = e.status == 0 ? T.networkError : (e.unpaired ? T.pairingWrong : (T.updateError(e.code) ?? e.message));
        }
      });
      return false;
    } finally {
      if (look == _look) _next();
    }
  }

  void _answered(UpdateStatus status) {
    final had = _told?.commit ?? '';
    final next = status.next;
    if (next != null && _told?.next == null) widget.onNext?.call();
    if (next != null && next.ready && widget.active) unawaited(UpdatePrompts.instance.readyTold(widget.api.deviceKey, next)); // it says so itself
    _told = status;
    unawaited(TopReleases.instance.remember(status));
    _missing = false;
    _error = null;
    final before = _before;
    if (before == null && had.isNotEmpty && status.commit.isNotEmpty && had != status.commit) {
      _done = status.version; // it was off and on again, with the one that was ready
      widget.onUpdated?.call();
    } else if (before == null) {
      if (status.working) _before = status.commit;
    } else if (status.commit.isNotEmpty && status.commit != before) {
      _before = null;
      _keptOffline = false; // it isn't any more after a restart
      _done = status.version;
      widget.onUpdated?.call();
    } else if (!status.working) {
      // failed, or it did restart and has what it had. What the device downloads by itself only gets ready
      _same = _away && status.failed.isEmpty;
      _before = null;
      if (_same) _keptOffline = false;
      if (_keptOffline) unawaited(_goOnline());
    }
    _away = false;
  }

  /// once the device has the new one, and has looked whether that topview is out. Not over another tab: once this one is back
  Future<void> _offerTopview(UpdateStatus status) async {
    if (_done == null || _topviewAsked || status.checking || !widget.active) return;
    _topviewAsked = true;
    await offerTopview(context, status: status, stillWanted: () => mounted && widget.active, app: widget.app);
    await _looked(); // it did, maybe
  }

  /// the phone itself, whatever the device says or doesn't
  Future<void> _lookForTopview({Duration within = const Duration(minutes: 1)}) async {
    await TopviewReleases.instance.look(widget.app, within: within);
    await _looked();
  }

  Future<void> _lookForTop({Duration within = const Duration(minutes: 1)}) async {
    await TopReleases.instance.look(within: within);
    await _looked();
  }

  Future<void> _lookNow() => Future.wait([_lookForTop(), _lookForTopview()]);

  Future<void> _looked() async {
    final status = _status;
    final first = status != null && await topFirst(status, widget.app);
    if (mounted) setState(() => _topFirst = first);
  }

  /// what the driver asked for, one at a time
  Future<void> _send(Future<UpdateStatus> Function() action) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _same = false;
      _done = null;
      _topviewAsked = false;
    });
    await _ask(action);
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _start(TopUpdate update) async {
    _stillOffline = false;
    await _send(() => update.nextBoot ? widget.api.updateWithNextBoot(update.branch, update.commit) : _startThere(update));
    if (mounted) setState(() => _preparing = false);
  }

  /// the device only takes one that it found itself, and only does with openpilot offroad: made so, if the driver said yes to that
  Future<UpdateStatus> _startThere(TopUpdate update) async {
    final api = widget.api;
    var looked = false;
    try {
      while (true) {
        try {
          return await api.startUpdate(update);
        } on ApiException catch (e) {
          if (e.code == 'onroad' && update.carOn && !_keptOffline) {
            await _goOffline();
          } else if (e.code == 'update_gone' && !update.onDevice && !looked) {
            looked = true;
            await _haveItLook(update);
          } else {
            rethrow;
          }
        }
      }
    } on ApiException {
      if (_keptOffline) await _goOnline();
      rethrow;
    }
  }

  void _prepare() {
    if (mounted) setState(() => _preparing = true);
  }

  /// refused while openpilot steers
  Future<void> _goOffline() async {
    _prepare();
    await widget.api.setOffroadMode(true);
    _keptOffline = true;
    for (var i = 0; i < _offroadWithin; i++) {
      if ((await widget.api.updateStatus()).offroad) return;
      await Future<void>.delayed(_wait);
    }
    throw ApiException(409, T.updateOnroad, code: 'onroad');
  }

  /// it came to nothing: as it was. Only in P, else the driver has to know
  Future<void> _goOnline() async {
    _keptOffline = false;
    var off = false;
    try {
      await widget.api.setOffroadMode(false);
    } on ApiException {
      off = true;
    }
    if (mounted) setState(() => _stillOffline = off);
  }

  Future<void> _haveItLook(TopUpdate update) async {
    _prepare();
    final api = widget.api;
    if (!(await api.updateStatus()).offroad) {
      if (!update.carOn) throw ApiException(409, T.updateOnroad, code: 'onroad');
      if (!_keptOffline) await _goOffline();
    }
    var status = await api.checkUpdate();
    for (var i = 0; i < _foundWithin && status.checking; i++) {
      await Future<void>.delayed(_wait);
      status = await api.updateStatus();
    }
    if (status.checking || status.checkFailed) throw ApiException(409, T.updateDeviceCheckFailed);
    if (!status.updates.any((u) => u.branch == update.branch)) throw ApiException(409, T.updateNotThere);
  }

  Future<void> _confirmAndStart(UpdateStatus status, TopUpdate update) async {
    if (!await confirmUpdate(context, widget.api, status, update) || !mounted) return;
    await _start(update.accepted(carOn: !status.offroad, nextBoot: status.nextBootFor(update)));
  }

  /// right now, and not with the next boot
  Future<void> _restartWith(UpdateStatus status, NextTop next) async {
    if (!await confirmNext(context, status, next) || !mounted) return;
    await _start(TopUpdate(branch: next.branch, commit: next.commit, version: next.version, carOn: !status.offroad));
  }

  /// the one that's got ready while driving
  Widget _nextBoot(UpdateStatus status, NextTop next, bool can) {
    final colors = Theme.of(context).colorScheme;
    final cancel = OutlinedButton(onPressed: _sending ? null : () => _send(widget.api.cancelNextBoot), child: Text(T.cancel));
    final bytes = next.bytes ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _note(next.ready ? Icons.download_done : Icons.downloading, next.ready ? next.name : T.nextTitle(next.name),
            hint: next.ready && next.state != 'installing'
                ? T.nextReady
                : (next.ask
                    ? T.nextAsk(bytes)
                    : (next.error == 'space' ? T.nextNoSpace : '${T.nextState(next.state, next.percent)}\n${T.nextGoesOn}')),
            color: colors.primary),
        if (next.busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
            child: LinearProgressIndicator(value: next.percent == null ? null : next.percent! / 100),
          ),
        if (next.state != 'installing')
          Padding(
            padding: const EdgeInsets.fromLTRB(56, 0, 16, 8),
            child: Wrap(spacing: 12, runSpacing: 8, children: [
              if (next.ask)
                FilledButton(
                    onPressed: _sending ? null : () => _send(() => widget.api.updateWithNextBoot(next.branch, next.commit, metered: true)),
                    child: Text(T.nextUseThis)),
              if (next.ready) FilledButton(onPressed: can ? () => _restartWith(status, next) : null, child: Text(T.updateRestart)),
              cancel,
            ]),
          ),
      ],
    );
  }

  Future<void> _confirmReady(UpdateStatus status) async {
    if (!await confirmReady(context, status) || !mounted) return;
    await _send(() => widget.api.installUpdate(status.readyBranch, status.readyCommit));
  }

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _title(T.deviceTop),
              if (_missing) _note(Icons.info_outline, T.updateNeedsDevice) else ..._device(),
              _title(T.topviewPhone),
              ..._phone(),
            ],
          ),
        ),
      );

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  /// [button]: what to do about it, under the text (a phone's width has no room beside it)
  Widget _note(IconData icon, String text, {String? hint, Color? color, Widget? button}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(leading: Icon(icon, color: color), title: Text(text), subtitle: hint == null ? null : Text(hint)),
          if (button != null) Padding(padding: const EdgeInsets.fromLTRB(56, 0, 16, 8), child: button),
        ],
      );

  List<Widget> _device() {
    final status = _status, error = _error;
    final colors = Theme.of(context).colorScheme;
    if (_away) return [_progress(T.updateAway, T.updateAwayHint)];
    if (_preparing) return [_progress(T.updatePreparing, _keptOffline ? T.updateStayParked : T.updateStay)];
    if (status == null) {
      return [
        if (error == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else
          _note(Icons.cloud_off, error,
              color: colors.error, button: _pairAgain ?? OutlinedButton(onPressed: _refresh, child: Text(T.retry))),
      ];
    }
    final done = _done;
    final restart = status.offroad && !status.disabled && !_sending; // with what's downloaded
    final can = restart || widget.api.hasHomeApi && !status.disabled && !_sending; // in offroad mode with the car on
    final ready = status.readyVersion, next = status.next;
    final updates = [for (final u in status.updates) if (next == null || !next.isFor(u)) u];
    return [
      ListTile(
        title: Text(status.version.isEmpty ? status.branch : status.version),
        subtitle: Text([status.branch, status.commit].where((s) => s.isNotEmpty).join(' · ')),
      ),
      if (error != null) _note(Icons.error_outline, error, color: colors.error, button: _pairAgain),
      if (done != null) _note(Icons.check_circle, T.updateDone('TOP ${shortVersion(done)}'), color: colors.primary),
      if (_stillOffline && status.offroad) _note(Icons.warning_amber, T.updateStillOffline, color: colors.error),
      if (status.working)
        _progress(T.updateState(status.state), _keptOffline || status.state == 'parking' ? T.updateKeepParked : T.updateKeepOff)
      else ...[
        if (_same) _note(Icons.error_outline, T.updateSame, color: colors.error),
        if (status.failed.isNotEmpty)
          _note(Icons.error_outline, T.updateFailed(status.failed, status.error, withNextBoot: status.withNextBoot), color: colors.error),
        if (status.disabled)
          _note(Icons.block, T.updateDisabled)
        else if (!status.offroad && (updates.any((u) => !status.nextBootFor(u)) || ready != null))
          _note(Icons.directions_car, widget.api.hasHomeApi ? T.updateParked : T.updateOnroad),
        if (next != null) _nextBoot(status, next, can),
        for (final update in updates)
          _note(Icons.system_update, update.name,
              hint: update.detail,
              color: colors.primary,
              button: FilledButton(
                onPressed: can || status.nextBootFor(update) && !status.disabled && !_sending ? () => _confirmAndStart(status, update) : null,
                child: Text(status.isReady(update) && !status.nextBootFor(update) ? T.updateRestart : T.updateNow),
              )),
        // downloaded by itself, or asked for on the device, and not one of those
        if (ready != null && !status.updates.any(status.isReady))
          _note(Icons.download_done, T.updateDownloaded(shortVersion(ready).isEmpty ? status.readyBranch : 'TOP ${shortVersion(ready)}'),
              hint: ['${status.readyBranch} · ${status.readyCommit}', if (status.readyIsOlder) T.updateOlder].join('\n'),
              color: colors.primary,
              button: status.readyIsOlder
                  ? null
                  : FilledButton(
                      onPressed: restart ? () => _confirmReady(status) : null,
                      child: Text(T.updateRestart),
                    )),
        _check(status),
      ],
    ];
  }

  Widget _check(UpdateStatus status) {
    final tops = TopReleases.instance;
    // the phone's look, or the device's: the last one that worked
    final ago = [tops.ago, status.checkedAgo].nonNulls.fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    final phone = tops.ago != null && !tops.failed, device = status.checkedAgo != null && !status.checkFailed;
    final again = OutlinedButton(onPressed: _sending ? null : () => _checkAgain(status), child: Text(T.updateCheck));
    final checked = ago == null ? null : T.updateChecked(ago);
    if (status.checking && !phone || tops.looking) {
      return ListTile(
        leading: const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
        title: Text(T.updateChecking),
      );
    }
    if (!phone && !device && (tops.failed || status.checkFailed)) return _note(Icons.cloud_off, T.updateCheckFailed, hint: checked, button: again);
    if (status.updates.isEmpty && ago != null) return _note(Icons.check, T.updateNone, hint: checked, button: again);
    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 8, 16, 8),
      child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [again, if (checked != null) Text(checked)]),
    );
  }

  /// both: the device only while it can
  Future<void> _checkAgain(UpdateStatus status) async {
    final look = _lookForTop(within: Duration.zero);
    if (status.offroad) {
      await _send(widget.api.checkUpdate);
    } else {
      setState(() {}); // it's looking
    }
    await look;
  }

  Widget _progress(String text, String hint) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(hint),
          ],
        ),
      );

  List<Widget> _phone() {
    final status = _status;
    // not while the device gets a new one, or restarts with it: that one says which topview it goes with
    final settled = status != null && !status.working && !_away;
    final needed = settled && status.topviewIsOurs ? status.topviewFor(widget.app) : null;
    final fits = settled && status.topviewFor(widget.app) == null && status.topview.isNotEmpty && widget.app.isNotEmpty;
    final about = [if (appRepo != officialRepo) appRepo, if (fits) T.topviewFits].join(' · '); // a test build's newer ones are its own
    final releases = TopviewReleases.instance;
    final version = newTopview(settled ? status : null, widget.app);
    final ago = releases.ago;
    final looked = ago != null || status?.checkedAgo != null; // by the phone, or the device
    final color = Theme.of(context).colorScheme.primary;
    return [
      ListTile(title: Text(appVersion), subtitle: about.isEmpty ? null : Text(about)),
      if (version != null && _topFirst)
        _note(Icons.phone_android, T.topviewAfterTop(version),
            button: OutlinedButton(onPressed: () => getTopview(context, version), child: Text(topviewButton(version))))
      else if (version != null)
        _note(Icons.phone_android, T.topviewOld,
            hint: topviewReason(settled ? status : null, version, widget.app),
            color: color,
            button: FilledButton(onPressed: () => getTopview(context, version), child: Text(topviewButton(version))))
      else if (needed != null)
        _note(Icons.phone_android, looked ? T.topviewNotOut(needed) : T.topviewNeeds(needed),
            color: color, button: OutlinedButton(onPressed: () => getTopview(context, null), child: Text(T.topviewPage)))
      else if (ago != null && !releases.failed)
        _note(Icons.check, T.topviewNewest),
      if (versionNumbers(widget.app).isNotEmpty) ...[
        if (releases.failed && !releases.looking) _note(Icons.cloud_off, T.topviewCheckFailed),
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 8, 16, 8),
          child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton(
                onPressed: releases.looking ? null : () => setState(() => unawaited(_lookForTopview(within: Duration.zero))),
                child: Text(releases.looking ? T.updateChecking : T.topviewCheck)),
            if (ago != null && !releases.looking) Text(T.updateChecked(ago)),
          ]),
        ),
      ],
    ];
  }
}
