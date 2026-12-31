// the device's first page: the car and what it's doing, the shortcuts, and the settings by category (lib/top/ui/home_view.dart)

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:opview/top/ui/backup_page.dart';
import 'package:opview/top/ui/car_picture.dart';
import 'package:opview/top/ui/car_pictures.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/files_page.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/ui/section_page.dart';
import 'package:opview/top/ui/terminal_page.dart';
import 'package:opview/top/ui/update_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'home_device.dart';
import 'stuck_store.dart';
import 'until.dart';

// a JPEG with an orientation
const _turned =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVl'
    'ZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSk'
    'pKSkpKSkpKSkpKSkpKT/wAARCAAUADwDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQID'
    'AAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWG'
    'h4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAA'
    'AAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5'
    'OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk'
    '5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwCjRRRXOewFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAH//Z';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late HomeDevice device;

  setUp(() {
    T.zh = false;
    messenger.setMockMethodCallHandler(phoneFilesChannel, (_) async => null); // no photo of the car
    SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': 'ab' * 32});
    PairingStore.close();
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

  String pictureShown(WidgetTester tester) {
    final image = find.descendant(of: find.byType(CarIllustration), matching: find.byType(Image));
    return (tester.widget<Image>(image).image as AssetImage).assetName;
  }

  testWidgets('the car, what it does, its picture, the shortcuts, then the settings as TOP sorts them', (tester) async {
    await show(tester);
    double top(Finder what) => tester.getTopLeft(what).dy;
    final parts = [
      find.text('Toyota Prius v'), find.text(T.onlineParked), find.byType(CarIllustration), find.text(T.goOffline), //
      find.widgetWithText(ListTile, 'Device'), find.widgetWithText(ListTile, 'Speed and Following'), find.widgetWithText(ListTile, 'Car'),
    ];
    for (final part in parts) {
      expect(part, findsOneWidget);
    }
    expect([for (final p in parts) top(p)], orderedEquals([for (final p in parts) top(p)]..sort()));
    final shortcuts = [for (final text in [T.goOffline, 'SSH', T.files, T.backup]) find.text(text)];
    expect({for (final s in shortcuts) top(s)}, hasLength(1)); // in one row
    expect([for (final s in shortcuts) tester.getCenter(s).dx], orderedEquals([for (final s in shortcuts) tester.getCenter(s).dx]..sort()));
    expect(pictureShown(tester), 'assets/cars/toyota_prius_v.webp');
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
    expect(find.byType(CarIllustration), findsOneWidget);
  });

  group('an update of the maps', () {
    Future<void> openPage(WidgetTester tester) async {
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Speed Limit'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Speed Limit'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'UPDATE'), findsOneWidget);
    }

    Future<void> open(WidgetTester tester) async {
      await show(tester);
      await openPage(tester);
    }

    Future<void> after(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds * 2; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets('is followed on its page, until it\'s done', (tester) async {
      await open(tester);
      device
        ..maps = '0/55 (0%)'
        ..mapsUnderWay = true;
      await tester.tap(find.widgetWithText(OutlinedButton, 'UPDATE'));
      await tester.pumpAndSettle();
      expect(find.text('0/55 (0%)'), findsOneWidget);
      for (final done in [12, 35, 54]) {
        device.maps = '$done/55';
        await after(tester, 3); // by itself
        expect(find.text('$done/55'), findsOneWidget);
      }
      device
        ..maps = '2026-12-31 00:20:00'
        ..mapsUnderWay = false;
      await after(tester, 3);
      expect(find.text('2026-12-31 00:20:00'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'UPDATE')).enabled, isTrue);
      // then it's asked for less often, and not at all from another page
      var asked = device.times('/api/settings');
      await after(tester, 30);
      expect(device.times('/api/settings') - asked, inInclusiveRange(2, 4));
      Navigator.pop(tester.element(find.byType(SectionPage)));
      await tester.pumpAndSettle();
      asked = device.times('/api/settings');
      await after(tester, 30);
      expect(device.times('/api/settings'), asked);
    });

    testWidgets('that the device starts by itself shows too', (tester) async {
      await open(tester);
      await after(tester, 5);
      device
        ..maps = '3/55'
        ..mapsUnderWay = true;
      await after(tester, 12);
      expect(find.text('3/55'), findsOneWidget);
    });

    testWidgets('isn\'t asked for on a page where nothing changes by itself, nor while the app is left', (tester) async {
      await show(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Speed and Following'));
      await tester.pumpAndSettle();
      final asked = device.times('/api/settings');
      await after(tester, 30);
      expect(device.times('/api/settings'), asked);
      Navigator.pop(tester.element(find.byType(SectionPage)));
      await tester.pumpAndSettle();

      device.mapsUnderWay = true;
      await openPage(tester);
      await after(tester, 5);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      final before = device.times('/api/settings');
      expect(before, greaterThan(asked));
      await after(tester, 30);
      expect(device.times('/api/settings'), before);
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('no answer meanwhile: the last one stays, and then it goes on', (tester) async {
      await open(tester);
      device
        ..maps = '5/55'
        ..mapsUnderWay = true;
      await after(tester, 12);
      device.away = true;
      await after(tester, 12);
      expect(find.text('5/55'), findsOneWidget);
      device
        ..away = false
        ..maps = '40/55';
      await after(tester, 12);
      expect(find.text('40/55'), findsOneWidget);
    });

    testWidgets('the pairing code isn\'t sent for it to one that didn\'t prove itself', (tester) async {
      await open(tester);
      device.mapsUnderWay = true;
      device.coded.clear();
      await after(tester, 12);
      expect(device.coded, contains('/api/settings')); // to the one that did
      device
        ..dongleId = 'def456'
        ..key = 'cd' * 32
        ..coded.clear();
      await after(tester, 30);
      expect(device.coded, isEmpty);
    });
  });

  testWidgets('a TOP that\'s got ready: how it goes, on the other tabs. Tapped: gone, and its own', (tester) async {
    final bar = find.byType(UpdateBar);
    Future<void> after(int seconds) async {
      for (var i = 0; i < seconds * 2; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Map<String, Object?> next(bool ready) => {
          'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2 DEV.', //
          'state': ready ? 'waiting' : 'downloading', 'ready': ready, 'percent': ready ? null : 30,
        };
    for (final size in const [Size(393, 873), Size(873, 393)]) {
      device = HomeDevice()..next = next(false);
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': 'ab' * 32});
      await show(tester, size: size);
      await after(4);
      expect(find.text(T.newsGetting('TOP 1.0.0.2', 30)), findsOneWidget);
      device.next = next(true);
      await after(6);
      expect(find.text(T.newsReady('TOP 1.0.0.2')), findsOneWidget);
      await tester.tap(find.text(T.drives));
      await after(1);
      expect(bar, findsOneWidget);
      await tester.tap(bar);
      await after(2);
      expect(bar, findsNothing);
      expect(find.text(T.nextReady), findsOneWidget); // the update's tab
      await tester.tap(find.text(T.settings));
      await after(20);
      expect(bar, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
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
    expect(pictureShown(tester), 'assets/cars/toyota_rav4.webp');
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
    Future<void> refused(String shortcut, String code, String why) async {
      await tester.pumpAndSettle(const Duration(seconds: 5)); // the one said before is gone
      device.homeRefuses = code;
      await go(shortcut);
      expect(find.text(why), findsOneWidget);
      device.homeRefuses = null;
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }

    await refused(T.goOffline, 'steering_unknown', T.offroadUnknown);
    expect(find.text(T.onlineDriving), findsOneWidget);
    await go(T.goOffline);
    expect(device.posts.last, ('/api/home/offroad_mode', '{"enabled":true}'));
    expect(find.text(T.offroadModeOn), findsOneWidget);
    await refused(T.goOnline, 'not_parked', T.offroadNotParked);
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

  group('the pairing code', () {
    testWidgets('isn\'t sent to another device that has its address meanwhile, nor to one that says it\'s it', (tester) async {
      for (final (dongle, key) in [('def456', 'cd' * 32), ('abc123', 'cd' * 32)]) {
        device = HomeDevice();
        await show(tester);
        device
          ..dongleId = dongle
          ..key = key
          ..coded.clear();
        await tester.pump(const Duration(seconds: 6)); // without a failure in between
        await tester.pump(const Duration(seconds: 12));
        expect(device.coded, isEmpty, reason: dongle);
        if (dongle == 'def456') {
          expect(find.text(T.deviceAway), findsOneWidget);
          device // back
            ..dongleId = 'abc123'
            ..key = 'ab' * 32;
          await wait(tester);
          expect(find.text(T.onlineParked), findsOneWidget);
          expect(device.coded, containsAll(['/api/home', '/api/settings']));
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('after it was away: only once it has proved itself, also when the driver asks for something', (tester) async {
      await show(tester);
      device.away = true;
      await wait(tester);
      device
        ..away = false
        ..key = 'cd' * 32
        ..dongleId = 'def456'
        ..coded.clear();
      final list = find.descendant(of: find.byType(HomeView), matching: find.byType(RefreshIndicator));
      await tester.runAsync(() => tester.widget<RefreshIndicator>(list).onRefresh());
      await tester.pump();
      expect(device.coded, isEmpty);
    });

    testWidgets('of a device that can\'t prove itself: only when the driver asks for something', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456'});
      await show(tester);
      device.coded.clear();
      device.offroad = false;
      await wait(tester);
      await wait(tester);
      expect(find.text(T.onlineDriving), findsOneWidget); // that's said without it
      expect(device.coded, isEmpty);
    });
  });

  testWidgets('the car started while another one is looked for: not changed, and why', (tester) async {
    await show(tester);
    await tester.tap(find.text('Toyota Prius v'));
    await tester.pumpAndSettle();
    device
      ..offroad = false
      ..carLocked = true;
    await wait(tester);
    await tester.tap(find.text('Toyota RAV4 TSS2'));
    await tester.pumpAndSettle();
    expect(device.posts, isEmpty);
    expect(find.text('Change this after the car is off.'), findsOneWidget);
  });

  testWidgets('two categories of the same name: each has its page', (tester) async {
    device.twins = true;
    await show(tester, size: const Size(393, 1600));
    for (final (n, inside) in [(0, 'First'), (1, 'Second')]) {
      await tester.tap(find.widgetWithText(ListTile, 'Twins').at(n));
      await tester.pumpAndSettle();
      expect(find.text(inside), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('paired again on the update\'s tab: it\'s still there', (tester) async {
    await http.runWithClient(() async {
      tester.view
        ..physicalSize = const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      await tester.pumpWidget(const MaterialApp(home: DevicePage(host: '10.0.0.2', language: 'en')));
      await settle();
      await tester.tap(find.text(T.updateTab));
      await settle();
      expect(find.text('1.0.0.1 DEV.'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text(T.pairAgain));
      await settle();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await settle();
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 3);
      expect(find.text('1.0.0.1 DEV.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }, () => device.client);
  });

  Future<void> takeBack(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text(T.sshForget));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, T.ok));
    await tester.pumpAndSettle();
  }

  testWidgets('its SSH key taken back, but the phone doesn\'t delete it, or can\'t read it: said so', (tester) async {
    for (final quiet in [false, true]) {
      device = HomeDevice();
      PairingStore.close();
      PhoneKey.close();
      StuckStore.use({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': 'ab' * 32}, what: 'opview_ssh', quiet: quiet);
      await show(tester);
      final key = (await PhoneKey.load('abc123')).publicKey;
      await takeBack(tester);
      expect(find.text(T.sshForgetKept), findsOneWidget, reason: '$quiet');
      expect(device.posts.single, ('/api/ssh/forget', jsonEncode({'key': key})));
      expect((await PhoneKey.load('abc123')).publicKey, isNot(key)); // not used any more all the same
    }
    device = HomeDevice();
    PairingStore.close();
    PhoneKey.close();
    SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': 'ab' * 32, 'opview_ssh_seed_abc123': 5});
    await show(tester);
    await takeBack(tester);
    expect(find.text(T.sshKeyUnread), findsOneWidget);
    expect(device.posts, isEmpty);
    PhoneKey.close();
  });

  testWidgets('its SSH key taken back: on the device first, then here', (tester) async {
    PhoneKey.close();
    await show(tester);
    final key = (await PhoneKey.load('abc123')).publicKey;
    device.sshRefuses = 'x';
    await takeBack(tester);
    expect((await PhoneKey.load('abc123')).publicKey, key);
    device.sshRefuses = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await takeBack(tester);
    expect(find.text(T.sshForgotten), findsOneWidget);
    expect(device.posts.single, ('/api/ssh/forget', jsonEncode({'key': key})));
    expect((await PhoneKey.load('abc123')).publicKey, isNot(key));
  });

  testWidgets('a photo of the car that\'s damaged: the illustration', (tester) async {
    final folder = Directory.systemTemp.createTempSync('topview_photo');
    addTearDown(() => folder.deleteSync(recursive: true));
    messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async => call.method == 'filesDir' ? folder.path : null);
    await tester.runAsync(() async {
      await CarPhoto.save('abc123', Uint8List.fromList([1, 2, 3]));
      expect([for (final f in folder.listSync()) f.path.split('/').last], [matches(r'^car_[0-9a-f]{16}\.png$')]); // nothing beside it
      expect(await CarPhoto.load('abc123'), [1, 2, 3]);
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CarPicture(device: 'abc123', car: 'TOYOTA_PRIUS_V'))));
    expect(find.byType(Image), findsNothing); // not the illustration, before it's known whether there's a photo
    await until(tester, () => find.byType(Image).evaluate().length == 2); // it's read, and isn't a picture
    expect(find.byType(Image), findsNWidgets(2)); // it's what is tried first
    expect(pictureShown(tester), 'assets/cars/toyota_prius_v.webp');
  });

  testWidgets('a photo is made small, upright as it was taken, and one that\'s too big or none isn\'t taken', (tester) async {
    await tester.runAsync(() async {
      Future<(int, int)?> size(Uint8List photo, {int longest = 1280, int mostPixels = 1200}) async {
        final small = await smallPhoto(photo, longest: longest, mostPixels: mostPixels);
        if (small == null) return null;
        final image = (await (await ui.instantiateImageCodec(small)).getNextFrame()).image;
        return (image.width, image.height);
      }

      final turned = base64Decode(_turned); // 60 x 20 with "turn it by 90 degrees"
      expect(await size(turned), (20, 60));
      expect(await size(turned, longest: 30), (10, 30));
      expect(await size(Uint8List.fromList([1, 2, 3])), isNull);
      expect(await size(turned, mostPixels: 1199), isNull);
      expect(await size(Uint8List(largestPhoto + 1)), isNull);
    });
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

  test('a car\'s name', () {
    expect([
      for (final m in ['TOYOTA_PRIUS_V', 'TOYOTA_RAV4_TSS2_2022', 'HYUNDAI_SANTA_FE_HEV_2022', 'LEXUS_ES_TSS2', 'TOYOTA_SIENNA_4TH_GEN', 'GMC_ACADIA', ''])
        carTitle(m)
    ], [
      'Toyota Prius v', 'Toyota RAV4 TSS2 2022', 'Hyundai Santa Fe HEV 2022', 'Lexus ES TSS2', 'Toyota Sienna 4th Gen', 'GMC Acadia', '', //
    ]);
  });

  testWidgets('each car\'s illustration is there and can be shown, and none that no car has', (tester) async {
    final files = {for (final f in Directory('assets/cars').listSync()) f.path.split('/').last};
    expect(files, {for (final p in carPictures.values) '$p.webp'});
    expect(carPictures, hasLength(greaterThan(250)));
    await tester.runAsync(() async {
      for (final picture in carPictures.values.toSet()) {
        final data = await rootBundle.load('assets/cars/$picture.webp');
        final image = (await (await ui.instantiateImageCodec(data.buffer.asUint8List())).getNextFrame()).image;
        expect((image.width, image.height), (1080, 675), reason: picture);
        image.dispose();
      }
    });
  });

  testWidgets('a car without an illustration, or none found yet: neither has another\'s', (tester) async {
    expect([for (final m in ['TOYOTA_PRIUS_V', 'Toyota Prius v', 'LEXUS_RX_TSS2', 'MOCK', '', 'TOYOTA_HILUX']) carPictureOf(m)],
        ['assets/cars/toyota_prius_v.webp', 'assets/cars/toyota_prius_v.webp', 'assets/cars/lexus_rx.webp', null, null, null]);
    for (final (model, icons) in [('TOYOTA_HILUX', 1), ('', 1), (null, 0)]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: 320, child: CarIllustration(model: model)))));
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.directions_car_outlined), findsNWidgets(icons));
      expect(tester.getSize(find.byType(CarIllustration)).height, 200); // nothing below it moves once it's there
    }
  });

  testWidgets('before the device has said which car it is, none is shown', (tester) async {
    for (final hasHome in [true, false]) {
      device
        ..hasHome = hasHome
        ..values['CarModel'] = hasHome ? '[-Not selected-]' : 'TOYOTA_PRIUS_V';
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: DevicePage(language: 'en', connectedApi: device.api())));
      final shown = <String?>[]; // each one there was
      for (var i = 0; i < 40; i++) {
        final model = tester.widget<CarIllustration>(find.byType(CarIllustration)).model;
        if (shown.isEmpty || shown.last != model) shown.add(model);
        expect(find.text(T.carUnknown), findsNothing);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(shown, [null, 'TOYOTA_PRIUS_V'], reason: '$hasHome');
      await tester.pumpWidget(const SizedBox());
    }
    // it says there's none
    device
      ..hasHome = true
      ..values['CarModel'] = '[-Not selected-]'
      ..car = '';
    await show(tester);
    expect(find.text(T.carUnknown), findsOneWidget);
    expect(tester.widget<CarIllustration>(find.byType(CarIllustration)).model, '');
  });
}
