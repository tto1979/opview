// the device's first page: the car and what it's doing, the shortcuts, and the settings by category (lib/top/ui/home_view.dart)

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/backup_page.dart';
import 'package:opview/top/ui/car_picture.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/files_page.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/ui/section_page.dart';
import 'package:opview/top/ui/terminal_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'home_device.dart';

void main() {
  late HomeDevice device;

  setUp(() {
    T.zh = false;
    SharedPreferences.setMockInitialValues({});
    device = HomeDevice();
  });

  Future<void> show(WidgetTester tester, {Size size = const Size(393, 873)}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: DevicePage(language: 'en', connectedApi: device.api())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> wait(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6)); // asked again meanwhile
    await tester.pumpAndSettle();
  }

  testWidgets('the car, what it does, its picture, the shortcuts, then the settings as TOP sorts them', (tester) async {
    await show(tester);
    double top(Finder what) => tester.getTopLeft(what).dy;
    final parts = [
      find.text('Toyota Prius v'), find.text(T.onlineParked), find.byType(CarDrawing), find.text(T.goOffline), //
      find.widgetWithText(ListTile, 'Device'), find.widgetWithText(ListTile, 'Speed and Following'), find.widgetWithText(ListTile, 'Car'),
    ];
    for (final part in parts) {
      expect(part, findsOneWidget);
    }
    expect([for (final p in parts) top(p)], orderedEquals([for (final p in parts) top(p)]..sort()));
    final shortcuts = [for (final text in [T.goOffline, 'SSH', T.files, T.backup]) find.text(text)];
    expect({for (final s in shortcuts) top(s)}, hasLength(1)); // in one row
    expect([for (final s in shortcuts) tester.getCenter(s).dx], orderedEquals([for (final s in shortcuts) tester.getCenter(s).dx]..sort()));
    expect(tester.widget<CarDrawing>(find.byType(CarDrawing)).body, CarBody.wagon);
    expect([for (final d in tester.widgetList<NavigationDestination>(find.byType(NavigationDestination))) d.label],
        [T.settings, T.nav, T.drives, T.updateTab]);
  });

  testWidgets('fits every screen, in both languages', (tester) async {
    for (final zh in [false, true]) {
      T.zh = zh;
      for (final size in const [Size(320, 568), Size(360, 640), Size(393, 873), Size(873, 393), Size(640, 360), Size(1024, 768), Size(768, 1024)]) {
        await show(tester, size: size);
        for (final tab in [T.nav, T.drives, T.updateTab, T.settings]) {
          await tester.tap(find.text(tab).last);
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull, reason: '$size $zh $tab');
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('a category has its own page, and says there why something can\'t be changed', (tester) async {
    await show(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Speed and Following'));
    await tester.pumpAndSettle();
    expect(find.byType(SectionPage), findsOneWidget);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(device.posts.last, ('/api/settings/params/ExperimentalMode', '{"value":true}'));
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(CarDrawing), findsOneWidget);
  });

  testWidgets('another car is picked by its name on top', (tester) async {
    await show(tester);
    await tester.tap(find.text('Toyota Prius v'));
    await tester.pumpAndSettle();
    expect(find.text(T.carAuto), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'rav4 tss2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Toyota RAV4 TSS2'));
    await tester.pumpAndSettle();
    expect(device.posts.last, ('/api/settings/params/CarModel', '{"value":"TOYOTA_RAV4_TSS2"}'));
    expect(find.text('Toyota RAV4 TSS2'), findsOneWidget);
    expect(tester.widget<CarDrawing>(find.byType(CarDrawing)).body, CarBody.suv);
  });

  testWidgets('openpilot kept off, asked first, and not while it steers', (tester) async {
    await show(tester);
    device.offroad = false;
    await wait(tester);
    expect(find.text(T.onlineDriving), findsOneWidget);
    await tester.tap(find.text(T.goOffline));
    await tester.pumpAndSettle();
    await tester.tap(find.text(T.cancel));
    await tester.pumpAndSettle();
    expect(device.posts, isEmpty);

    Future<void> go(String shortcut) async {
      await tester.tap(find.text(shortcut));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await tester.pumpAndSettle();
    }

    device.engaged = true;
    await go(T.goOffline);
    expect(find.text(T.offroadEngaged), findsOneWidget);
    expect(find.text(T.onlineDriving), findsOneWidget);
    device.engaged = false;
    await go(T.goOffline);
    expect(device.posts.last, ('/api/home/offroad_mode', '{"enabled":true}'));
    expect(find.text(T.offroadModeOn), findsOneWidget);
    await go(T.goOnline);
    expect(device.posts.last, ('/api/home/offroad_mode', '{"enabled":false}'));
    expect(find.text(T.onlineDriving), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('the device gone, and back: with its settings asked for again', (tester) async {
    await show(tester);
    device.away = true;
    await wait(tester);
    expect(find.text(T.deviceAway), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Car'), findsOneWidget); // what was there stays
    final asked = device.times('/api/settings');
    device.away = false;
    await wait(tester);
    expect(find.text(T.onlineParked), findsOneWidget);
    expect(device.times('/api/settings'), greaterThan(asked));
  });

  testWidgets('not asked while the app is left', (tester) async {
    await show(tester);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    final asked = device.times('/api/home');
    await tester.pump(const Duration(seconds: 30));
    expect(device.times('/api/home'), asked);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(device.times('/api/home'), greaterThan(asked));
  });

  testWidgets('the shortcuts open their pages', (tester) async {
    for (final (text, page) in [('SSH', TerminalPage), (T.files, FilesPage), (T.backup, BackupPage)]) {
      await show(tester);
      await tester.tap(find.text(text));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(page), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a TOP before it: the car from the settings, and why three of the shortcuts aren\'t there yet', (tester) async {
    device
      ..hasHome = false
      ..values['CarModel'] = 'TOYOTA_PRIUS_V';
    await show(tester);
    expect(find.text('Toyota Prius v'), findsOneWidget);
    expect(find.text(T.onlineParked), findsOneWidget);
    for (final text in [T.goOffline, 'SSH', T.files]) {
      await tester.tap(find.text(text));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(T.homeNeedsTop), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(HomeView))).clearSnackBars();
      await tester.pumpAndSettle();
    }
    expect(device.times('/api/home'), 0);
    expect(device.posts, isEmpty);
    await tester.tap(find.text(T.backup)); // needs nothing new
    await tester.pumpAndSettle();
    expect(find.byType(BackupPage), findsOneWidget);
  });

  testWidgets('dashy: its settings and drives', (tester) async {
    final api = DeviceApi('10.0.0.2', client: MockClient((req) async => http.Response(jsonEncode({'isOffroad': true, 'settings': [], 'files': []}), 200)))
      ..flavor = ApiFlavor.dashy
      ..info = DeviceInfo.fromInit({'isOffroad': true});
    tester.view
      ..physicalSize = const Size(393, 873)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: DevicePage(language: 'en', connectedApi: api)));
    await tester.pumpAndSettle();
    expect(find.text(T.carUnknown), findsOneWidget);
    expect(find.text('SSH'), findsNothing);
    expect(find.text(T.backup), findsOneWidget);
    expect([for (final d in tester.widgetList<NavigationDestination>(find.byType(NavigationDestination))) d.label], [T.settings, T.drives]);
  });

  test('a car\'s name and kind', () {
    expect([
      for (final m in ['TOYOTA_PRIUS_V', 'TOYOTA_RAV4_TSS2_2022', 'HYUNDAI_SANTA_FE_HEV_2022', 'LEXUS_ES_TSS2', 'TOYOTA_SIENNA_4TH_GEN', 'GMC_ACADIA', ''])
        carTitle(m)
    ], [
      'Toyota Prius v', 'Toyota RAV4 TSS2 2022', 'Hyundai Santa Fe HEV 2022', 'Lexus ES TSS2', 'Toyota Sienna 4th Gen', 'GMC Acadia', '', //
    ]);
    for (final (model, body) in [
      ('TOYOTA_PRIUS_V', CarBody.wagon), ('TOYOTA_PRIUS', CarBody.hatchback), ('TOYOTA_COROLLA_TSS2', CarBody.sedan), //
      ('TOYOTA_RAV4H', CarBody.suv), ('LEXUS_NX', CarBody.suv), ('LEXUS_CTH', CarBody.hatchback), ('TOYOTA_COROLLA_CROSS', CarBody.suv),
      ('HYUNDAI_IONIQ_5', CarBody.suv), ('HYUNDAI_IONIQ_6', CarBody.sedan), ('HYUNDAI_SANTA_CRUZ_1ST_GEN', CarBody.pickup),
      ('RAM_1500_5TH_GEN', CarBody.pickup), ('HONDA_ODYSSEY', CarBody.van), ('Toyota Alphard', CarBody.van), ('', CarBody.sedan),
    ]) {
      expect(bodyOf(model), body, reason: model);
    }
  });

  testWidgets('each kind of car is drawn', (tester) async {
    for (final body in CarBody.values) {
      await tester.pumpWidget(Center(child: SizedBox(width: 400, child: CarDrawing(body: body))));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(CarDrawing)), const Size(400, 150));
    }
    expect(drawnPath('M10 20 L30 20 C30 40 20 40 10 40 Z').getBounds(), const Rect.fromLTRB(10, 20, 30, 40));
  });
}
