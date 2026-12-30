// the device's settings kept on this phone, and put back (lib/top/services/settings_backup.dart, lib/top/ui/backup_page.dart)

import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/settings_backup.dart';
import 'package:opview/top/ui/backup_page.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'home_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HomeDevice device;

  setUp(() {
    T.zh = false;
    SharedPreferences.setMockInitialValues({});
    device = HomeDevice();
  });

  Future<DeviceState> open() async {
    final state = DeviceState(device.api(), onUnpaired: () {});
    addTearDown(state.dispose);
    await pumpEventQueue();
    return state;
  }

  SettingsBackup backup(DeviceState state) => SettingsBackup.of(state.sections!, time: DateTime(2026, 12, 30, 9, 5), device: 'C3', version: '1.0.0.1');

  test('what\'s chosen is in it: no action, nor what\'s only turned off on the device', () async {
    final b = backup(await open());
    expect([for (final s in b.settings) s.key], [
      'OpenpilotEnabledToggle', 'IsMetric', 'LongitudinalPersonality', 'ExperimentalMode', 'SmoothStops', 'CarModel', 'NNFF', 'SpeedLimitValueOffset', //
    ]);
    // a file, and back
    final read = SettingsBackup.fromFile(b.toFile())!;
    expect((read.time, read.device, read.version), (b.time, 'C3', '1.0.0.1'));
    expect([for (final s in read.settings) (s.key, s.title, s.value, s.shown)], [for (final s in b.settings) (s.key, s.title, s.value, s.shown)]);
    expect(read.changes((await open()).sections!), isEmpty);
  });

  test('no backup: nothing of it', () {
    for (final text in ['', '{', '[]', '{}', '{"topview_backup": 1}', '{"topview_backup": 2, "time": "2026-12-30", "settings": [{"key": "A", "value": true}]}',
      '{"topview_backup": 1, "time": "2026-12-30", "settings": []}', '{"topview_backup": 1, "time": "2026-12-30", "settings": [{"key": 5}, {"key": "A", "value": []}]}']) {
      expect(SettingsBackup.fromFile(text.codeUnits), isNull, reason: text);
    }
    expect(SettingsBackup.fromFile([0xff, 0xfe]), isNull);
    SettingsBackup? of(List<Object?> settings) => SettingsBackup.fromJson({'topview_backup': 1, 'time': '2026-12-30', 'settings': settings});
    expect(of([for (var i = 0; i < 501; i++) {'key': 'A$i', 'value': true}]), isNull);
    // what's odd is left out, twice the same is once, and what's shown is a line
    final odd = of([
      {'key': 'A', 'title': 'one\ntwo\u202e three', 'value': 1, 'shown': 'x' * 500}, {'key': 'A', 'value': 2}, {'key': 'a/../b', 'value': true}, //
      {'key': 'x' * 65, 'value': true}, {'key': 'B', 'value': 'y' * 201}, {'key': 'C', 'value': 'ok'},
    ])!;
    expect([for (final s in odd.settings) (s.key, s.value)], [('A', 1), ('C', 'ok')]);
    expect(odd.settings.first.title, 'one two three');
    expect(odd.settings.first.shown.length, 81);
    expect(SettingsBackup.fromFile(List.filled(largestBackup + 1, 0x20)), isNull);
  });

  test('what\'s typed in isn\'t kept, nor put back', () {
    final now = SettingSection.listFromJson({
      'settings': [
        {
          'title': 'x',
          'settings': [
            {'key': 'Account', 'type': 'text_input_item', 'title': 'Account', 'current_value': 'me@example.com', 'enabled': true},
            {'key': 'A', 'type': 'toggle_item', 'title': 'A', 'current_value': true, 'enabled': true},
          ]
        }
      ]
    });
    final b = SettingsBackup.of(now, time: DateTime(2026));
    expect([for (final s in b.settings) s.key], ['A']);
    expect(String.fromCharCodes(b.toFile()), isNot(contains('example.com')));
    final other = SettingsBackup(time: DateTime(2026), settings: const [SavedSetting(key: 'Account', title: 'x', value: 'other', shown: 'other')]);
    expect(other.changes(now), isEmpty);
  });

  test('put back: each that\'s another now, and an option once the setting it\'s of is on', () async {
    device.values.addAll({'NNFF': true, 'LagLearningOff': true, 'LongitudinalPersonality': 2, 'CarModel': 'TOYOTA_PRIUS_V', 'SpeedLimitValueOffset': 5});
    final b = backup(await open());
    device.values.addAll({'NNFF': false, 'LagLearningOff': false, 'LongitudinalPersonality': 0, 'CarModel': '[-Not selected-]', 'SpeedLimitValueOffset': 0});
    final state = await open();
    final changes = b.changes(state.sections!);
    expect([for (final c in changes) (c.item.key, c.from, c.to, c.cannot)], [
      ('LongitudinalPersonality', 'Aggressive', 'Relaxed', null),
      ('CarModel', '[-Not selected-]', 'TOYOTA PRIUS V', null),
      ('NNFF', T.off, T.on, null),
      ('SpeedLimitValueOffset', '0 km/h', '5 km/h', null),
    ]);
    final result = await restoreSettings(b, except: {'CarModel'}, now: () => state.sections!, put: state.set);
    expect(result.changed, 4);
    expect(result.left, isEmpty);
    expect([for (final k in ['NNFF', 'LagLearningOff', 'LongitudinalPersonality', 'CarModel', 'SpeedLimitValueOffset']) device.values[k]],
        [true, true, 2, '[-Not selected-]', 5]);
  });

  test('what the device doesn\'t take is said, and tried no more than it has to be', () async {
    final b = backup(await open());
    device
      ..values.addAll({'SmoothStops': false, 'IsMetric': false})
      ..refused.add('SmoothStops');
    final state = await open();
    final result = await restoreSettings(b, now: () => state.sections!, put: state.set);
    expect(result.changed, 1);
    expect([for (final c in result.left) (c.item.key, c.cannot)], [('SmoothStops', 'no')]);
    expect(device.posts.where((p) => p.$1.endsWith('SmoothStops')).length, 2);
  });

  test('a choice by its name: another TOP can have them in another order, or not at all', () {
    SettingsBackup of(Object value, String shown) =>
        SettingsBackup(time: DateTime(2026), settings: [SavedSetting(key: 'A', title: 'A', value: value, shown: shown)]);
    List<SettingSection> now(Map<String, Object?> item) => SettingSection.listFromJson({
          'settings': [
            {
              'title': 'x',
              'settings': [
                {'key': 'A', 'title': 'A', 'enabled': true, ...item}
              ]
            }
          ]
        });
    final choice = now({'type': 'text_spin_button_item', 'options': ['Off', 'New', 'Info.'], 'current_value': 0});
    expect(of(1, 'Info.').changes(choice).single.value, 2);
    expect(of(1, '資訊').changes(choice).single.value, 1); // in another language: by its place
    expect(of(5, 'Gone').changes(choice).single.cannot, T.backupNoSuchValue);
    final number = now({'type': 'spin_button_item', 'min_val': 0, 'max_val': 10, 'current_value': 3});
    expect([of(4, '4').changes(number).single.value, of(40, '40').changes(number).single.cannot], [4, T.backupNoSuchValue]);
    expect(of('4', '4').changes(number).single.cannot, T.backupNoSuchValue);
    final locked = now({'type': 'toggle_item', 'current_value': false, 'enabled': false, 'disabled_reason': 'why'});
    expect(of(true, 'On').changes(locked).single.cannot, 'why');
    expect(of(false, 'Off').changes(locked), isEmpty);
    expect(of(true, 'On').changes(now({'type': 'button_item', 'current_value': ''})), isEmpty); // not one to be set
  });

  test('the last ten are kept, the newest first', () async {
    for (var day = 1; day <= 12; day++) {
      await BackupStore.add(SettingsBackup(time: DateTime(2026, 12, day), settings: const [SavedSetting(key: 'A', title: 'A', value: true, shown: 'On')]));
    }
    final kept = await BackupStore.load();
    expect([for (final b in kept) b.time.day], [12, 11, 10, 9, 8, 7, 6, 5, 4, 3]);
    expect([for (final b in await BackupStore.remove(kept.first)) b.time.day].first, 11);
  });

  group('the page', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = DeviceState(device.api(), onUnpaired: () {});
      addTearDown(state.dispose);
      await tester.pumpWidget(MaterialApp(home: BackupPage(state: state)));
      await settle(tester);
    }

    testWidgets('backed up, changed, and put back but for what\'s unticked', (tester) async {
      await show(tester);
      expect(find.text(T.backupNone), findsOneWidget);
      await tester.tap(find.text(T.backupNow));
      await settle(tester);
      expect(find.text(T.backupNone), findsNothing);
      final saved = find.textContaining('TOP 1.0.0.1 DEV.');
      expect(tester.widget<Text>(saved).data, endsWith(T.backupCount(8)));
      device.values.addAll({'SmoothStops': false, 'IsMetric': false});
      await tester.pumpWidget(const SizedBox());
      await show(tester);
      await tester.tap(saved);
      await settle(tester);
      expect(find.byType(RestorePage), findsOneWidget);
      expect(find.text('${T.off}  →  ${T.on}'), findsNWidgets(2));
      await tester.tap(find.text('Use Metric System'));
      await tester.pump();
      device.posts.clear();
      await tester.tap(find.text(T.restoreCount(1)));
      await settle(tester);
      expect(device.posts, [('/api/settings/params/SmoothStops', '{"value":true}')]);
      expect(find.text(T.restored(1)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('not while driving', (tester) async {
      await BackupStore.add(SettingsBackup(time: DateTime(2026), settings: const [SavedSetting(key: 'NNFF', title: 'NNFF', value: true, shown: 'On')]));
      device.offroad = false;
      await show(tester);
      await tester.tap(find.textContaining(T.backupCount(1)));
      await settle(tester);
      await tester.tap(find.text(T.restoreCount(1)));
      await settle(tester);
      expect(find.text(T.notWhileDriving), findsOneWidget);
      expect(device.posts, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      // the car started only now: it's asked, not taken from what was known some seconds ago
      device.offroad = true;
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      device.offroad = false;
      await tester.tap(find.text(T.restoreCount(1)));
      await settle(tester);
      expect(find.text(T.notWhileDriving), findsOneWidget);
      expect(device.posts, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      device.away = true; // not known: not done
      await tester.tap(find.text(T.restoreCount(1)));
      await settle(tester);
      expect(find.text(T.networkError), findsOneWidget);
      expect(device.posts, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    });

    testWidgets('from a file: what changes how the car drives isn\'t ticked, and what isn\'t shown now is said', (tester) async {
      final file = File('${Directory.systemTemp.createTempSync('topview_backup').path}/picked');
      addTearDown(() => file.parent.deleteSync(recursive: true));
      device.values.addAll({'CarModel': 'TOYOTA_RAV4_TSS2', 'SmoothStops': true, 'NNFF': true, 'LagLearningOff': true});
      final sections = SettingSection.listFromJson(jsonDecode((await device.client.get(Uri.parse('http://10.0.0.2/api/settings'))).body));
      file.writeAsBytesSync(SettingsBackup.of(sections, time: DateTime(2026)).toFile());
      device.values.addAll({'CarModel': 'TOYOTA_PRIUS_V', 'SmoothStops': false, 'NNFF': false, 'LagLearningOff': false});
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async {
        expect(call.arguments, {'type': '*/*', 'saved': 'json', 'folder': 'backup', 'largest': largestBackup});
        return {'path': file.path, 'name': 'x.json'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(phoneFilesChannel, null));
      await show(tester);
      await tester.tap(find.text(T.backupFromFile));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); // the file is read
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester);
      expect(file.existsSync(), isFalse);
      bool ticked(String title) => tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, title)).value!;
      expect([for (final t in ['Car Model', 'Smooth Stops', 'NNFF', 'Disable Lag Learning']) ticked(t)], [false, true, true, true]);
      expect(find.text(T.restoreFromFile), findsOneWidget);
      expect(find.text(T.restoreNotShown), findsOneWidget);
      expect(find.textContaining(T.restoreDriving), findsOneWidget);
      await tester.tap(find.text(T.restoreCount(2)));
      await settle(tester);
      expect(find.text(T.restored(3)), findsOneWidget);
      expect((device.values['CarModel'], device.values['SmoothStops'], device.values['LagLearningOff']), ('TOYOTA_PRIUS_V', true, true));
    });

    testWidgets('saved as a file: where it\'s looked for to be put back', (tester) async {
      const saved = MethodChannel('com.ct921.topview/download');
      final messenger = tester.binding.defaultBinaryMessenger;
      final folder = Directory.systemTemp.createTempSync('topview_backup');
      addTearDown(() => folder.deleteSync(recursive: true));
      Map<Object?, Object?>? asked;
      SettingsBackup? written;
      messenger.setMockMethodCallHandler(saved, (call) async {
        if (call.method == 'cacheDir') return folder.path;
        if (call.method != 'saveToDownloads') return null;
        asked = call.arguments as Map<Object?, Object?>;
        written = SettingsBackup.fromFile(File(asked!['path'] as String).readAsBytesSync());
        return 'Download/topview/backup/${asked!['name']}';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(saved, null));
      await BackupStore.add(
          SettingsBackup(time: DateTime(2026, 12, 30, 13, 5), settings: const [SavedSetting(key: 'NNFF', title: 'NNFF', value: true, shown: 'On')]));
      await show(tester);
      await tester.tap(find.byType(PopupMenuButton<VoidCallback>));
      await settle(tester);
      await tester.tap(find.text(T.backupToFile));
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); // the file is written
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect((asked?['folder'], asked?['name']), ('backup', 'topview_settings_2026-12-30_1305.json'));
      expect(written?.settings.single.key, 'NNFF');
      expect(find.textContaining('Download/topview/backup/topview_settings_'), findsOneWidget);
      expect(folder.listSync(), isEmpty); // the copy in the cache
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    });

    testWidgets('a file that isn\'t one', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async => null); // nothing picked
      addTearDown(() => messenger.setMockMethodCallHandler(phoneFilesChannel, null));
      await show(tester);
      await tester.tap(find.text(T.backupFromFile));
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
      messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async => throw PlatformException(code: 'read'));
      await tester.tap(find.text(T.backupFromFile));
      await settle(tester);
      expect(find.text(T.backupNotRead), findsOneWidget);
    });
  });
}
