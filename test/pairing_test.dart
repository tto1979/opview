// the question for the pairing code: which device asks, and what it means when it isn't the one this phone was paired with. A device
// without pairing: asked about once. And settings that can't be drawn, or not changed from here

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/pairing.dart';
import 'package:opview/top/ui/settings_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_device.dart';

final _key = 'ab' * 32, _otherKey = 'cd' * 32;
const _mine = '192.168.43.1';

void main() {
  setUp(PairingStore.close);
  setUp(() => T.zh = false);

  group('the code asked for', () {
    late BuildContext page;
    bool? paired;

    Future<void> ask(WidgetTester tester, FakeDevice device) async {
      paired = null;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        page = context;
        return const Scaffold();
      })));
      final api = DeviceApi(device.address, client: MockClient(network([device])), lookup: (_) async => const []);
      await api.connect();
      if (!page.mounted) return;
      ensurePaired(page, api).then((done) => paired = done);
      await tester.pumpAndSettle();
    }

    Future<void> enter(WidgetTester tester, String code) async {
      await tester.enterText(find.byType(TextField), code);
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await tester.pumpAndSettle();
    }

    testWidgets('the first time: with the device it is for, until it is right', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final device = FakeDevice(_mine, key: _key);
      await ask(tester, device);
      expect(find.text(T.pairingTitle), findsOneWidget);
      expect(find.text('C3X · $_mine\nDongle ID: abc123'), findsOneWidget);
      expect(find.text(T.unprovenWhy), findsNothing);
      await enter(tester, '111111');
      expect(find.text(T.pairingWrong), findsOneWidget);
      await enter(tester, '123456');
      expect(paired, isTrue);
      expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('123456', _key));
      // and the next time nothing is asked
      await ask(tester, device);
      expect(find.byType(AlertDialog), findsNothing);
      expect(paired, isTrue);
    });

    testWidgets('one that is not the device it says: told so, and it gets nothing', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key});
      final fake = FakeDevice(_mine, key: _otherKey);
      await ask(tester, fake);
      expect(find.text(T.unprovenDevice), findsOneWidget);
      expect(find.text(T.unprovenWhy), findsOneWidget);
      expect(find.text(T.pairingTitle), findsNothing);
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
      expect(paired, isFalse);
      expect(fake.codes, isEmpty);
      expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('123456', _key)); // for the real one
    });

    testWidgets('paired before its key was kept: the driver confirms the device, with one tap', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456'});
      final device = FakeDevice(_mine, key: _key);
      await ask(tester, device);
      expect(find.text(T.confirmDevice), findsOneWidget);
      expect(find.text('C3X · $_mine\nDongle ID: abc123'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '123456');
      expect(device.codes, isEmpty);
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
      expect(paired, isFalse);
      expect(device.codes, isEmpty);
      await ask(tester, device);
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await tester.pumpAndSettle();
      expect(paired, isTrue);
      expect(await PairingStore.loadKey('abc123'), _key);
      await ask(tester, device);
      expect(find.byType(AlertDialog), findsNothing);
      // the code it had isn't right any more: asked for, without it
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '111111'});
      await ask(tester, device);
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await tester.pumpAndSettle();
      expect(find.text(T.pairingWrong), findsOneWidget);
      expect(find.text(T.confirmDevice), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
    });

    testWidgets('its code was reset: entered anew, and known from then on', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key});
      final device = FakeDevice(_mine, code: '654321', key: _otherKey);
      await ask(tester, device);
      expect(find.text(T.unprovenDevice), findsOneWidget);
      await enter(tester, '654321');
      expect(paired, isTrue);
      expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('654321', _otherKey));
      expect(device.codes, {'654321'});
    });

    testWidgets('whatever it is called, on any screen', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final zh in [true, false]) {
        T.zh = zh;
        for (final size in const [Size(320, 640), Size(844, 390)]) {
          tester.view.physicalSize = size;
          for (final (name, known) in [('x' * 32, true), ('x' * 500, false), ('a\n\n\n\n\n\n\n\nEnter it here:', false), ('', false)]) {
            SharedPreferences.setMockInitialValues({'opview_device_key_${known ? name : _mine}': _key});
            await ask(tester, FakeDevice(_mine, dongleId: name, key: _otherKey));
            expect(tester.takeException(), isNull);
            expect(find.byType(TextField), findsOneWidget);
            final who = tester.widget<Text>(find.textContaining(_mine)).data!;
            expect(who.split('\n').length, known ? 2 : 1); // what isn't a dongle id isn't shown as one
            expect(who.length, lessThan(90));
            await tester.tap(find.text(T.cancel));
            await tester.pumpAndSettle();
          }
        }
      }
    });
  });

  testWidgets('a device without pairing: asked about once', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      if (req.url.port == topPort) return http.Response('Not Found', 404);
      return FakeDevice.reply(req.url.path == '/api/init' ? {'isOffroad': true} : {'files': <Object>[], 'settings': <Object>[]});
    });
    // not pumpAndSettle: the page has a progress indicator behind the question
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: const DevicePage(host: _mine, language: 'en')));
      await settle();
    }

    await http.runWithClient(() async {
      await open();
      expect(find.text(T.dashyWhy(_mine)), findsOneWidget);
      expect(asked.where((u) => u.path != '/api/init'), isEmpty);
      await tester.tap(find.text(T.cancel));
      await settle();
      expect(asked.where((u) => u.path != '/api/init'), isEmpty);
      expect(find.text(T.dashyTitle), findsOneWidget); // why there's nothing
      await open();
      await tester.tap(find.text(T.dashyGo));
      await settle();
      expect(asked.where((u) => u.path != '/api/init'), isNotEmpty);
      await open();
      expect(find.text(T.dashyWhy(_mine)), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }, () => client);
  });

  test('a live view without pairing: said once for each, not of one that was accepted', () async {
    SharedPreferences.setMockInitialValues({'opview_dashy_$_mine': true});
    expect([await isNoPairingNews(_mine), await isNoPairingNews('10.0.0.7'), await isNoPairingNews('10.0.0.7')], [false, true, true]);
    await noPairingTold('10.0.0.7');
    expect([await isNoPairingNews('10.0.0.7'), await isNoPairingNews('10.0.0.8')], [false, true]);
  });

  testWidgets('settings with values that make no sense: shown, the page is there', (tester) async {
    await tester.binding.setSurfaceSize(const Size(844, 4000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    Map<String, Object?> item(String title, {String type = 'spin_button_item', Object? min, Object? max, Object? step, Object? value}) =>
        {'key': title, 'title': title, 'type': type, 'slider': true, 'min_val': min, 'max_val': max, 'step': step, 'current_value': value, 'enabled': true};
    final items = [
      item('good', min: 0, max: 100, step: 1, value: 40),
      item('beyond', min: 0, max: 100, step: 1, value: 1e6),
      item('narrow', min: 0, max: 0.2, value: 0.1),
      item('huge', min: -1e300, max: 1e300, value: 5),
      item('upside down', min: 10, max: -10, value: 5),
      item('none', value: 5),
      item('words', min: 'a', max: 'b', step: 'c', value: 'd'),
      item('no step', type: 'double_spin_button_item', min: 0, max: 1, step: 0, value: 'x')..remove('slider'),
      {'key': 'OpviewStreamPairing', 'title': 'pairing', 'type': 'toggle_item', 'current_value': true, 'enabled': true},
    ];
    final sent = <String>[];
    final api = DeviceApi(_mine, client: MockClient((req) async {
      if (req.method == 'POST') sent.add(req.url.path);
      return http.Response(jsonEncode({'settings': [{'title': 'TOP', 'settings': items}]}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }))
      ..info = DeviceInfo.fromInit({'isOffroad': false});
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SettingsView(api: api, onUnpaired: () {}))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final i in items) {
      expect(find.text('${i['title']}'), findsOneWidget);
    }
    expect(find.byType(Slider), findsNWidgets(4));
    // the pairing isn't turned off from here, whatever the device says
    expect(find.text(T.onlyOnDevice), findsOneWidget);
    final pairing = find.descendant(of: find.widgetWithText(ListTile, 'pairing'), matching: find.byType(Switch));
    expect(tester.widget<Switch>(pairing).onChanged, isNull);
    await tester.tap(pairing, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });
}
