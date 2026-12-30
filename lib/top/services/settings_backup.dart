// the device's settings, kept on this phone to be put back later: after TOP was installed anew, or on another device. Only what's set by
// choice: no actions (map downloads), nor what can only be turned off on the device, nor what's typed in: that can be an account or a password

import 'dart:convert';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _types = {'toggle_item', 'text_spin_button_item', 'spin_button_item', 'double_spin_button_item', 'select_item'};
const _store = 'opview_backups';
const _kept = 10;
const _format = 1;

/// a file that's read back: some hundred settings are 20 kB
const largestBackup = 512 * 1024;

/// settings in one, TOP has less than a hundred
const _mostSettings = 500;

/// those by which the car is driven in another way, or by whom: said when they're put back, and only put back from a file when they're ticked
const drivingSettings = {
  'CarModel', 'OpenpilotEnabledToggle', 'ExperimentalMode', 'DisengageOnAccelerator', 'AlwaysOnDM', 'dp_atl', 'ToyotaTune', 'toyota_stock_long', //
  'SpeedLimitMode',
};

class SavedSetting {
  final String key;
  final String title;
  final Object? value;
  final String shown; // the value as it's written on the screen; for a choice, what tells it when another TOP has other ones

  const SavedSetting({required this.key, required this.title, required this.value, required this.shown});

  Map<String, Object?> toJson() => {'key': key, 'title': title, 'value': value, 'shown': shown};

  static SavedSetting? fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final key = j['key'], value = j['value'];
    if (key is! String || !RegExp(r'^\w{1,64}$').hasMatch(key)) return null;
    if (!(value is bool || value is num && value.isFinite || value is String && value.length <= 200)) return null;
    // it can be anybody's file: shown as one line each, and not to be taken for more than it is
    return SavedSetting(key: key, title: plainLine('${j['title'] ?? key}', longest: 80), value: value, shown: plainLine('${j['shown'] ?? value}', longest: 80));
  }
}

/// a setting that isn't on the device what it is in the backup
class SettingChange {
  final SettingItem item;
  final Object? value; // to be set
  final String from;
  final String to;
  final String? cannot; // why it can't be

  const SettingChange({required this.item, this.value, required this.from, required this.to, this.cannot});
}

bool _saves(SettingItem item) =>
    _types.contains(item.type) && !onlyOnDevice.contains(item.key) && (item.value is bool || item.value is num || item.value is String);

/// [item]'s value as the settings show it
String shownValue(SettingItem item, [Object? other]) {
  final value = other ?? item.value;
  if (value is bool) return value ? T.on : T.off;
  if (item.type == 'text_spin_button_item' && value is int && value >= 0 && value < item.options.length) return item.options[value];
  return '${'$value'.replaceAll('_', ' ')}${value is num ? item.suffix : ''}';
}

class SettingsBackup {
  final DateTime time;
  final String device; // C3, C3X, C4
  final String version; // of its TOP
  final List<SavedSetting> settings;

  const SettingsBackup({required this.time, this.device = '', this.version = '', required this.settings});

  factory SettingsBackup.of(List<SettingSection> sections, {required DateTime time, String device = '', String version = ''}) => SettingsBackup(
        time: time,
        device: device,
        version: version,
        settings: [
          for (final section in sections)
            for (final item in section.items)
              if (_saves(item)) SavedSetting(key: item.key, title: item.title, value: item.value, shown: shownValue(item)),
        ],
      );

  Map<String, Object?> toJson() => {
        'topview_backup': _format,
        'time': time.toUtc().toIso8601String(),
        'device': device,
        'version': version,
        'settings': [for (final s in settings) s.toJson()],
      };

  /// null for something that isn't one
  static SettingsBackup? fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final time = DateTime.tryParse('${j['time']}');
    if (j['topview_backup'] != _format || time == null) return null;
    final listed = listOf(j['settings']), keys = <String>{};
    if (listed.length > _mostSettings) return null;
    // twice the same: the first one is what's shown and what's put back
    final settings = [
      for (final s in listed.map(SavedSetting.fromJson).whereType<SavedSetting>())
        if (keys.add(s.key)) s,
    ];
    if (settings.isEmpty) return null;
    return SettingsBackup(time: time.toLocal(), device: plainLine('${j['device'] ?? ''}'), version: plainLine('${j['version'] ?? ''}'), settings: settings);
  }

  static SettingsBackup? fromFile(List<int> bytes) {
    try {
      return bytes.length > largestBackup ? null : fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      return null;
    }
  }

  List<int> toFile() => utf8.encode(const JsonEncoder.withIndent(' ').convert(toJson()));

  /// what's to be changed on the device for it to be as it was. Settings that this TOP doesn't have (or doesn't show, as an option of one
  /// that's off) aren't among them
  List<SettingChange> changes(List<SettingSection> now) {
    final items = {
      for (final section in now)
        for (final item in section.items)
          if (_saves(item)) item.key: item,
    };
    return [
      for (final saved in settings)
        if (items[saved.key] case final item?)
          if (_change(saved, item) case final change?) change,
    ];
  }

  /// what the device doesn't show now: an option of a setting that's off, put back once that's on again, or a setting this TOP doesn't have
  List<SavedSetting> notShown(List<SettingSection> now) {
    final keys = {for (final section in now) for (final item in section.items) item.key};
    return [for (final s in settings) if (!keys.contains(s.key) && !onlyOnDevice.contains(s.key)) s];
  }

  static SettingChange? _change(SavedSetting saved, SettingItem item) {
    SettingChange change({Object? value, String? cannot}) => SettingChange(
        item: item, value: value, from: shownValue(item), to: cannot == null ? shownValue(item, value) : saved.shown, cannot: cannot);
    final Object? value;
    switch (item.type) {
      case 'text_spin_button_item':
        // by its name: another TOP can have other choices, in another order. By its place where the names are in another language
        final named = item.options.indexWhere((o) => plainLine(o, longest: 80) == plainLine(saved.shown, longest: 80));
        final place = saved.value;
        value = named >= 0 ? named : (place is int && place >= 0 && place < item.options.length ? place : null);
      case 'select_item':
        value = item.options.contains(saved.value) ? saved.value : null;
      case 'spin_button_item' || 'double_spin_button_item':
        final number = saved.value;
        value = number is num && item.hasRange && number >= item.minVal && number <= item.maxVal ? number : null;
      case 'toggle_item':
        value = saved.value is bool ? saved.value : null;
      default:
        value = null;
    }
    if (value == null) return change(cannot: T.backupNoSuchValue);
    if (value == item.value) return null;
    return change(value: value, cannot: item.enabled ? null : item.disabledReason ?? T.backupLocked);
  }
}

/// the backups on this phone, the newest first
class BackupStore {
  static Future<List<SettingsBackup>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final text in prefs.getStringList(_store) ?? const <String>[])
        if (SettingsBackup.fromFile(utf8.encode(text)) case final backup?) backup,
    ];
  }

  static Future<List<SettingsBackup>> _save(List<SettingsBackup> backups) async {
    final kept = ([...backups]..sort((a, b) => b.time.compareTo(a.time))).take(_kept).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_store, [for (final b in kept) jsonEncode(b.toJson())]);
    return kept;
  }

  static Future<List<SettingsBackup>> add(SettingsBackup backup) async => _save([backup, ...await load()]);

  static Future<List<SettingsBackup>> remove(SettingsBackup backup) async =>
      _save([for (final b in await load()) if (b.time != backup.time) b]);
}

/// how putting a backup back went
typedef Restored = ({int changed, List<SettingChange> left});

/// puts [backup] back, but for the settings in [except], by [put] (null when the device took it) after which [now] has its settings anew. Some
/// are only there, or can only be set, once another one is: what's still different is tried again. [progress]: how many are done
Future<Restored> restoreSettings(SettingsBackup backup,
    {Set<String> except = const {},
    required List<SettingSection> Function() now,
    required Future<String?> Function(SettingItem item, Object? value) put,
    void Function(int done)? progress}) async {
  final done = <String>{};
  final refused = <String, String>{};
  List<SettingChange> changes() => [for (final c in backup.changes(now())) if (!except.contains(c.item.key)) c];

  for (var round = 0; round < 3; round++) {
    var any = false;
    for (final key in [for (final c in changes()) c.item.key]) {
      // as the settings are by now: the one before may have changed this one too
      final change = changes().where((c) => c.item.key == key && c.cannot == null).firstOrNull;
      if (change == null) continue;
      final why = await put(change.item, change.value);
      if (why != null) {
        refused[key] = why;
        continue;
      }
      any = true;
      refused.remove(key);
      done.add(key);
      progress?.call(done.length);
    }
    if (!any) break;
  }
  final left = [
    for (final c in changes())
      SettingChange(item: c.item, value: c.value, from: c.from, to: c.to, cannot: c.cannot ?? refused[c.item.key] ?? T.backupTurnedBack),
  ];
  return (changed: done.where((key) => !left.any((c) => c.item.key == key)).length, left: left);
}
