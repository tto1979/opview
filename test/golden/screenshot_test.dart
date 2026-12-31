// Screenshots: the live view on a TOP device, as the app shows it on a phone in Traditional Chinese
// (messages from the device, TOP's HUD, a comma three's road camera behind)
// Run: flutter test test/golden/screenshot_test.dart --update-goldens (scripts/screenshots.sh)
// Then the device's pages (page_*.png), upright and in landscape.
// CI uploads them as artifacts for visual review; they aren't in the repo.

@Tags(['golden'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/top_controls.dart';
import 'package:opview/top/onroad/top_state.dart' show topClock;
import 'package:opview/top/services/device_files.dart';
import 'package:opview/top/services/next_watch.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:opview/top/services/settings_backup.dart';
import 'package:opview/top/theme.dart';
import 'package:opview/top/ui/backup_page.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/files_page.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/ui/update_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_fonts.dart';
import '../home_device.dart';
import 'mock_ui_state.dart';

// screen configs: name -> (width, height, pixel ratio) — landscape only (app locks to landscape)
const _news = {
  'update_getting': UpdateNews(device: '', id: '', name: 'TOP 1.0.0.3', kind: News.getting, percent: 45),
  'update_ready': UpdateNews(device: '', id: '', name: 'TOP 1.0.0.3', kind: News.ready),
  'update_ready_freeway': UpdateNews(device: '', id: '', name: 'TOP 1.0.0.3', kind: News.ready),
};

const _screens = {
  'phone':    (844.0, 390.0, 3.0),
  'tablet':   (1024.0, 768.0, 2.0),
  'headunit': (1280.0, 480.0, 1.0),
  'full_hd':  (1920.0, 1080.0, 1.0),
};

// test scenarios — alert text/size/status match stock openpilot events.py
final _scenarios = {
  'engaged': () => MockDevice(),
  'disengaged': () => MockDevice(engaged: false),
  'freeway': () => MockDevice(freeway: true),
  'speed_drop': () => MockDevice(
      freeway: true, notice: const FreewayNotice(FreewayNoticeKind.drop, FreewayItem('jam', distance: 1200, length: 6100, speed: 25))),
  'parked': () => MockDevice(engaged: false, parked: true),
  'update_getting': () => MockDevice(),
  'update_ready': () => MockDevice(),
  'update_ready_freeway': () => MockDevice(freeway: true),
  // standing at a light: how long, then when to go
  'stopped': () => MockDevice(speed: 0, engaged: false, turning: true),
  'lead_moved': () => MockDevice(speed: 0, engaged: false, told: Reminder.leadMoved),
  'green_light': () => MockDevice(speed: 0, engaged: false, turning: true, told: Reminder.greenLight),
  // calibrationIncomplete: mid + normal, uncalibrated (no model overlay)
  'alert_calibrating': () => MockDevice(
    engaged: false,
    calibrating: true,
    alertText1: 'Calibrating: 42%',
    alertText2: 'Drive Above 25 km/h',
    alertSize: 'mid',
  ),
  // preDriverDistracted: small + normal
  'alert_small': () => MockDevice(
    alertText1: 'Pay Attention',
    alertSize: 'small',
  ),
  // promptDriverUnresponsive: mid + userPrompt
  'alert_prompt': () => MockDevice(
    alertText1: 'Touch Steering Wheel',
    alertText2: 'Driver Unresponsive',
    alertSize: 'mid',
    alertStatus: 'userPrompt',
  ),
  // SoftDisableAlert: full + userPrompt
  'alert_soft_disable': () => MockDevice(
    alertText1: 'TAKE CONTROL IMMEDIATELY',
    alertText2: 'Steering Temporarily Unavailable',
    alertSize: 'full',
    alertStatus: 'userPrompt',
  ),
  // driverUnresponsive: full + critical
  'alert_critical': () => MockDevice(
    engaged: false,
    alertText1: 'DISENGAGE IMMEDIATELY',
    alertText2: 'Driver Unresponsive',
    alertSize: 'full',
    alertStatus: 'critical',
  ),
};

const _screenKey = ValueKey('screen');
final _road = MemoryImage(File('test/golden/assets/road.jpg').readAsBytesSync());

void main() {
  setUpAll(() async {
    await loadAppFonts();
    T.zh = true;
  });

  for (final screenEntry in _screens.entries) {
    final screenName = screenEntry.key;
    final (w, h, pixelRatio) = screenEntry.value;

    for (final scenarioEntry in _scenarios.entries) {
      final scenarioName = scenarioEntry.key;
      final createDevice = scenarioEntry.value;

      testWidgets('$screenName - $scenarioName', (tester) async {
        // Suppress overflow errors — alert text may overflow at small
        // resolutions, which is a known layout limitation.
        final errors = <FlutterErrorDetails>[];
        final old = FlutterError.onError;
        FlutterError.onError = (d) {
          if (!d.toString().contains('overflowed')) {
            errors.add(d);
          }
        };

        tester.view.physicalSize = Size(w, h) * pixelRatio;
        tester.view.devicePixelRatio = pixelRatio;
        addTearDown(() {
          tester.view.reset();
          FlutterError.onError = old;
        });

        // the turn signal's arrows move by it: which of them was lit was another each time
        var now = 1000.0;
        topClock = () => now;
        final device = createDevice();
        T.device = 'C3';
        final watch = NextWatch(() async => null), news = _news[scenarioName];
        addTearDown(watch.dispose);
        if (news != null) {
          SharedPreferences.setMockInitialValues({});
          await watch.refused(news);
        }

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: topTheme(),
            // in a Scaffold as in app.dart: the text style (and its fonts) of what's over the live view
            home: Scaffold(
              backgroundColor: Colors.black,
              body: ListenableBuilder(
                listenable: device.state,
                builder: (context, _) => RepaintBoundary(
                  key: _screenKey,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AugmentedRoadView(
                        uiState: device.state,
                        videoRenderer: null,
                        noVideo: Image(image: _road, fit: BoxFit.cover),
                      ),
                      TopControls(uiState: device.state, host: () => null, language: 'zh-TW'),
                      HudUpdateBar(uiState: device.state, watch: watch, onTap: () {}),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        // images are read outside the test's fake time
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate().toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        // the lock-on boxes glide to their place, some frames after the lead shows
        for (var i = 0; i < 150; i++) {
          now += 0.05;
          device.frame();
          await tester.pump(const Duration(milliseconds: 50));
        }

        // each text in the app's font: in any other it would be squares here, and the phone's own font there
        for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
          final reason = '"${text.text.toPlainText()}" is not in the app\'s font';
          if (text.text.style?.fontFamily == 'MaterialIcons') continue; // the update's line
          expect(text.text.style?.fontFamily, topFont, reason: reason);
          expect(text.text.style?.fontFamilyFallback, topFontFallback, reason: reason);
        }

        // in the screen's own pixels, a finder would be taken at 1:1
        final screen = tester.renderObject<RenderRepaintBoundary>(find.byKey(_screenKey));
        final image = await tester.runAsync(() => screen.toImage(pixelRatio: pixelRatio));
        addTearDown(image!.dispose);
        await expectLater(
          image,
          matchesGoldenFile('goldens/${screenName}_$scenarioName.png'),
        );

        // Re-throw non-overflow errors
        for (final e in errors) {
          old?.call(e);
        }
      });
    }
  }

  _pageScreenshots();
}

// the device's pages, upright and in landscape: name -> what's done to get there
final _pages = <String, Future<void> Function(WidgetTester tester, HomeDevice device)>{
  'home': (tester, device) async {},
  'home_offline': (tester, device) async {
    device.offroadMode = true;
    await tester.pump(const Duration(seconds: 6));
  },
  'section': (tester, device) async => tester.tap(find.text('加減速與跟車')),
  'ssh_first': (tester, device) async => tester.tap(find.text('SSH')),
  'ssh_code': (tester, device) async {
    device.ssh = 'waiting';
    await tester.tap(find.text(T.files));
  },
  'files': (tester, device) async => _open(tester, FilesView(files: _Files(), offroad: () async => true)),
  'backup': (tester, device) async {
    device.values['SmoothStops'] = false;
    device.values['LongitudinalPersonality'] = 2;
    final backup = SettingsBackup(time: DateTime(2026, 12, 30, 9, 5), device: 'C3', version: '1.0.0.1', settings: const [
      SavedSetting(key: 'LongitudinalPersonality', title: '駕駛風格', value: 1, shown: '標準'),
      SavedSetting(key: 'SmoothStops', title: '平順煞停', value: true, shown: '開'),
    ]);
    final state = tester.widget<HomeView>(find.byType(HomeView)).state;
    await state.load();
    _open(tester, RestorePage(state: state, backup: backup));
  },
  'home_update_ready': (tester, device) async {
    device.next = {'branch': 'TOP1003', 'commit': '1a2b3c4', 'version': '1.0.0.3 DEV.', 'state': 'waiting', 'ready': true};
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
  },
  'update': (tester, device) async => tester.tap(find.text(T.updateTab)),
};

void _open(WidgetTester tester, Widget page) =>
    unawaited(Navigator.push(tester.element(find.byType(HomeView)), MaterialPageRoute<void>(builder: (_) => page)));

class _Files extends Fake implements DeviceFiles {
  @override
  Future<String> real(String path) async => path;

  @override
  Future<List<DeviceFile>> list(String folder) async => [
        for (final name in ['etc', 'media', 'openpilot', 'params', 'persist']) DeviceFile(path: '/data/$name', isFolder: true, changed: DateTime(2026, 12, 30, 9, 5)),
        DeviceFile(path: '/data/continue.sh', size: 212, changed: DateTime(2026, 12, 1, 18, 30)),
        DeviceFile(path: '/data/gps.log', size: 5300000, changed: DateTime(2026, 12, 29, 21, 37)),
      ];
}

void _pageScreenshots() {
  for (final (name, size) in const [('upright', Size(393, 873)), ('landscape', Size(873, 393))]) {
    for (final MapEntry(key: page, value: go) in _pages.entries) {
      testWidgets('$name - $page', (tester) async {
        tester.view
          ..physicalSize = size * 2.75
          ..devicePixelRatio = 2.75;
        addTearDown(tester.view.reset);
        // the same key each time, for the same code to compare
        SharedPreferences.setMockInitialValues({'opview_ssh_seed_abc123': base64Encode(List.filled(32, 7)), 'opview_device_key_abc123': 'ab' * 32});
        PhoneKey.close();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(phoneFilesChannel, (_) async => null); // no photo of the car
        final device = HomeDevice()..zh = true;
        await tester.pumpWidget(RepaintBoundary(
          key: _screenKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: topTheme(),
            home: DevicePage(language: 'zh-TW', connectedApi: device.api()),
          ),
        ));
        Future<void> settle() async {
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await settle();
        await go(tester, device);
        await settle();
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate().toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await settle();
        expect(tester.takeException(), isNull);
        for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
          final family = text.text.style?.fontFamily;
          expect(family, anyOf(topFont, 'MaterialIcons'), reason: '"${text.text.toPlainText()}" is not in the app\'s font');
        }
        final screen = tester.renderObject<RenderRepaintBoundary>(find.byKey(_screenKey));
        final image = await tester.runAsync(() => screen.toImage(pixelRatio: 2.75));
        addTearDown(image!.dispose);
        await expectLater(image, matchesGoldenFile('goldens/page_${name}_$page.png'));
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
