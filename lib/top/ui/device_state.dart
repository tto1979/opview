// what the pages of one device share: its settings, and what it and its car are doing, asked for now and then while they're open

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';

const _pollInterval = Duration(seconds: 5);

/// how the device's freeway traffic goes: there while it's on, the last of its settings
const freewayStatus = 'FreewayTrafficStatus';

enum DeviceDoes { away, keptOff, on }

class DeviceState extends ChangeNotifier {
  final DeviceApi api;

  /// the device doesn't take the pairing code any more
  final VoidCallback onUnpaired;

  /// it says it's this one and can't prove it any more
  final VoidCallback? onUnproven;

  List<SettingSection>? sections;
  String? error; // of the last time the settings were asked for, null when they came
  final busy = <String>{}; // settings that are being changed

  /// the last answer, also while the device isn't there
  HomeStatus home;
  bool online = true; // it answers
  bool _homeSaid = false; // home is the device's own answer

  Timer? _timer;
  bool _asking = false;
  bool _askAgain = false; // the driver asked for something meanwhile
  bool _disposed = false;

  /// for one that was just connected and paired
  DeviceState(this.api, {required this.onUnpaired, this.onUnproven}) : home = HomeStatus(offroad: api.info?.isOffroad ?? false) {
    unawaited(load());
    unawaited(refresh(asked: true));
    _timer = Timer.periodic(_pollInterval, (_) => refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// the phone shows something else: nothing is asked meanwhile
  set watched(bool watched) {
    if (_disposed || watched == (_timer != null)) return;
    _timer?.cancel();
    _timer = watched ? Timer.periodic(_pollInterval, (_) => refresh()) : null;
    if (watched) unawaited(refresh());
  }

  // -- settings --

  int _look = 0;

  /// [quiet]: nobody asked for it, so nothing is said when it doesn't come, and it doesn't stand in for one that was asked for
  Future<void> load({bool quiet = false}) async {
    final look = quiet ? _look : ++_look; // the newest answer counts: one asked for before a setting was changed can come after it
    try {
      final sections = await api.settings();
      if (_disposed || look != _look) return;
      this.sections = sections;
      error = null;
      _changed();
    } on ApiException catch (e) {
      if (_disposed) return;
      if (e.unpaired) {
        onUnpaired();
        return;
      }
      if (quiet || look != _look) return;
      error = e.status == 0 ? T.networkError : e.message;
      _changed();
    }
  }

  bool _following = false;

  /// what goes on by itself on the device (maps or speed limits it gets), for a page that shows it. As in [refresh]: the device is asked
  /// who it is first, and the pairing code is only sent to the one that proved to be it
  Future<void> follow() async {
    if (_disposed || _timer == null || !online || _following || busy.isNotEmpty || sections == null) return;
    _following = true;
    try {
      await api.check();
      if (!_disposed && (api.proven || api.codeHeader.isEmpty)) await load(quiet: true);
    } on ApiException {
      // [refresh] says when it's away, or isn't the one
    } finally {
      _following = false;
    }
  }

  Future<void> retry() {
    error = null;
    _changed();
    return load();
  }

  /// null when the device has [value] now, else why not. As it is by now: [item] may have been looked at for a while
  Future<String?> set(SettingItem item, Object? value) async {
    if (busy.contains(item.key)) return T.settingBusy;
    final now = this.item(item.key);
    if (now == null || !now.enabled) return now?.disabledReason ?? T.backupLocked; // gone, or locked meanwhile
    busy.add(item.key);
    _changed();
    try {
      await api.setParam(item.key, value);
      await load(); // other settings can change with this one (e.g. NNFF and lag learning)
      return null;
    } on ApiException catch (e) {
      if (_disposed) return T.networkError;
      if (e.unpaired) {
        onUnpaired();
        return T.pairingWrong;
      }
      return e.status == 0 ? T.networkError : e.message;
    } finally {
      busy.remove(item.key);
      _changed();
    }
  }

  SettingItem? item(String key) {
    for (final section in sections ?? const <SettingSection>[]) {
      for (final item in section.items) {
        if (item.key == key) return item;
      }
    }
    return null;
  }

  /// the [nth] of those with this title: found again after the settings were asked for anew, when there can be others before it
  SettingSection? section(String title, [int nth = 0]) => sections?.where((s) => s.title == title).elementAtOrNull(nth);

  bool get freewayOn => item(freewayStatus) != null;

  // -- the device and its car --

  /// the same on every tab
  (DeviceDoes, String) get status => switch (home) {
        _ when !online => (DeviceDoes.away, T.deviceAway),
        HomeStatus(offroadMode: true) => (DeviceDoes.keptOff, T.offroadModeOn),
        HomeStatus(:final offroad) => (DeviceDoes.on, offroad ? T.onlineParked : T.onlineDriving),
      };

  /// the picked car, or the one that was found: '' when there's none yet. Null until the device has said
  String? get car {
    if (home.carModel.isNotEmpty) return home.carModel;
    if (home.car.isNotEmpty) return home.car;
    if (api.info == null) return null;
    if (api.hasHomeApi) return _homeSaid ? '' : null;
    final picked = item('CarModel')?.value; // a TOP without /api/home, or dashy
    if (picked is String && picked.isNotEmpty && picked != carNotPicked) return picked;
    return sections == null && error == null ? null : '';
  }

  /// By itself ([asked] false: every few seconds, or when the phone is back at topview) the device is asked who it is first, without the
  /// pairing code: another one can have its address by then. The code is only sent to the one that proved to be it; without a key to tell by,
  /// only when the driver asks for something
  Future<void> refresh({bool asked = false}) async {
    if (_disposed) return;
    if (_asking) {
      _askAgain = _askAgain || asked;
      return;
    }
    _asking = true;
    try {
      final parked = (await api.check()).isOffroad;
      final sure = asked || api.proven || api.codeHeader.isEmpty, says = api.hasHomeApi && sure;
      final status = says
          ? await api.homeStatus()
          : HomeStatus(offroad: parked, offroadMode: home.offroadMode && parked, carModel: home.carModel, car: home.car);
      _homeSaid = _homeSaid || says;
      _have(status, sure: sure);
    } on ApiException catch (e) {
      if (_disposed) return;
      if (e.unpaired) {
        onUnpaired();
      } else if (e.status != 0) {
        _homeSaid = true; // it can't: no use in waiting for it
        _changed();
      } else if (online) {
        online = false;
        _changed();
      }
      if (e.code == unprovenCode) onUnproven?.call();
    } finally {
      _asking = false;
    }
    if (!_askAgain) return;
    _askAgain = false;
    await refresh(asked: true);
  }

  void _have(HomeStatus status, {required bool sure}) {
    if (_disposed) return;
    // what can be changed is another then
    final others = !online || status.offroad != home.offroad;
    online = true;
    home = status;
    _changed();
    if (others && sure) unawaited(load());
  }

  /// null when it's so now, else why not
  Future<String?> setOffroadMode(bool enabled) async {
    try {
      _have(await api.setOffroadMode(enabled), sure: true);
      return null;
    } on ApiException catch (e) {
      if (_disposed) return null;
      if (e.unpaired) {
        onUnpaired();
        return T.pairingWrong;
      }
      return switch (e.code) {
        'engaged' => T.offroadEngaged,
        'steering_unknown' => T.offroadUnknown,
        'not_parked' => T.offroadNotParked,
        _ => e.status == 0 ? T.networkError : e.message,
      };
    }
  }
}
