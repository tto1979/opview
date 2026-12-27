// Screenshots: the live view on a TOP device, as the app shows it on a phone in Traditional Chinese
// (messages from the device, TOP's HUD, a comma three's road camera behind)
// Run: flutter test test/golden/screenshot_test.dart --update-goldens (scripts/screenshots.sh)
// CI uploads them as artifacts for visual review; they aren't in the repo.

@Tags(['golden'])
library;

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
import 'package:opview/top/theme.dart';
import '../app_fonts.dart';
import 'mock_ui_state.dart';

// screen configs: name -> (width, height, pixel ratio) — landscape only (app locks to landscape)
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
}
