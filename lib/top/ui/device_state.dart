// what the pages of one device share: its settings, and what it and its car are doing, asked for now and then while they're open

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';

const _pollInterval = Duration(seconds: 5);

/// how the device's freeway traffic goes: there while it's on, the last of its settings
const freewayStatus = 'FreewayTrafficStatus';

class DeviceState extends ChangeNotifier {
  final DeviceApi api;

  /// the device doesn't take the pairing code any more
  final VoidCallback onUnpaired;

  List<SettingSection>? sections;
  String? error; // of the last time the settings were asked for, null when they came
  final busy = <String>{}; // settings that are being changed

  /// the last answer, also while the device isn't there
  HomeStatus home;
  bool online = true; // it answers

  Timer? _timer;
  bool _asking = false;
  bool _disposed = false;

  DeviceState(this.api, {required this.onUnpaired}) : home = HomeStatus(offroad: api.info?.isOffroad ?? true) {
    unawaited(load());
    unawaited(refresh());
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

  Future<void> load() async {
    final look = ++_look; // the newest answer counts: one asked for before a setting was changed can come after it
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
      if (look != _look) return;
      error = e.status == 0 ? T.networkError : e.message;
      _changed();
    }
  }

  Future<void> retry() {
    error = null;
    _changed();
    return load();
  }

  /// null when the device has [value] now, else why not
  Future<String?> set(SettingItem item, Object? value) async {
    busy.add(item.key);
    _changed();
    try {
      await api.setParam(item.key, value);
      await load(); // other settings can change with this one (e.g. NNFF and lag learning)
      return null;
    } on ApiException catch (e) {
      if (_disposed) return null;
      if (e.unpaired) {
        onUnpaired();
        return null;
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

  SettingSection? section(String title) => sections?.where((s) => s.title == title).firstOrNull;

  bool get freewayOn => item(freewayStatus) != null;

  // -- the device and its car --

  /// the picked car, or the one that was found. '' before that
  String get car {
    if (home.carModel.isNotEmpty) return home.carModel;
    final picked = api.hasHomeApi ? null : item('CarModel')?.value; // a TOP without /api/home, or dashy
    return picked is String && picked.isNotEmpty && picked != carNotPicked ? picked : home.car;
  }

  Future<void> refresh() async {
    if (_asking || _disposed) return;
    _asking = true;
    try {
      _have(api.hasHomeApi ? await api.homeStatus() : HomeStatus(offroad: await api.isOffroad()));
    } on ApiException catch (e) {
      if (_disposed) return;
      if (e.unpaired) {
        onUnpaired();
      } else if (e.status == 0 && online) {
        online = false;
        _changed();
      }
    } finally {
      _asking = false;
    }
  }

  void _have(HomeStatus status) {
    if (_disposed) return;
    // what can be changed is another then
    final others = !online || status.offroad != home.offroad;
    online = true;
    home = status;
    _changed();
    if (others) unawaited(load());
  }

  /// null when it's so now, else why not
  Future<String?> setOffroadMode(bool enabled) async {
    try {
      _have(await api.setOffroadMode(enabled));
      return null;
    } on ApiException catch (e) {
      if (_disposed) return null;
      if (e.unpaired) {
        onUnpaired();
        return null;
      }
      return e.code == 'engaged' ? T.offroadEngaged : (e.status == 0 ? T.networkError : e.message);
    }
  }
}
