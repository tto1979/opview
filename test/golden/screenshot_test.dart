// Screenshots: the live view on a TOP device, as the app shows it on a phone in Traditional Chinese
// (messages from the device, TOP's HUD, a comma three's road camera behind)
// Run: flutter test test/golden/screenshot_test.dart --update-goldens (scripts/screenshots.sh)
// CI uploads them as artifacts for visual review; they aren't in the repo.

@Tags(['golden'])
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_controls.dart';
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

/// Real fonts, golden tests draw squares otherwise: Roboto (Android's) and the Chinese texts' characters
Future<void> _loadFonts() async {
  Future<void> load(String family, String path) async {
    final data = File(path).readAsBytesSync();
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(data)))).load();
  }

  await load('Roboto', 'assets/fonts/Roboto.ttf');
  await load(_cjkFont, 'test/golden/assets/NotoSansTC-subset.otf');
}

const _cjkFont = 'NotoSansTC';
const _screenKey = ValueKey('screen');
final _road = MemoryImage(File('test/golden/assets/road.jpg').readAsBytesSync());

void main() {
  setUpAll(() async {
    await _loadFonts();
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

        final device = createDevice();

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'Roboto',
              fontFamilyFallback: const [_cjkFont],
            ),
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
          device.frame();
          await tester.pump(const Duration(milliseconds: 50));
        }

        // each text in the fonts loaded above: in any other it would be squares
        for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
          final reason = '"${text.text.toPlainText()}" would be squares';
          expect(text.text.style?.fontFamily, 'Roboto', reason: reason);
          expect(text.text.style?.fontFamilyFallback, contains(_cjkFont), reason: reason);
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
