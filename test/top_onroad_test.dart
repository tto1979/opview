import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/onroad/top_model.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_fonts.dart';

Map<String, dynamic> _plan({
  double limit = 50 / 3.6,
  double offset = 0,
  bool valid = true,
  String source = 'map',
  String assist = 'inactive',
  bool assistActive = false,
  bool vision = false,
  bool visionActive = false,
  bool map = false,
  bool? nav, // null: a TOP version without it
  bool navActive = false,
}) =>
    {
      'speedLimit': {
        'resolver': {
          'speedLimit': limit,
          'speedLimitLast': limit,
          'speedLimitOffset': offset,
          'speedLimitFinalLast': limit + offset,
          'speedLimitValid': valid,
          'speedLimitLastValid': valid,
          'source': source,
        },
        'assist': {'state': assist, 'active': assistActive},
      },
      'smartCruiseControl': {
        'vision': {'enabled': vision, 'active': visionActive},
        'map': {'enabled': map, 'active': false},
        if (nav != null) 'nav': {'enabled': nav, 'active': navActive},
      },
    };

Finder _asset(String name) =>
    find.byWidgetPredicate((w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == 'assets/top/$name');

void main() {
  setUp(() => T.zh = false);

  group('TopState', () {
    test('roundHalfEven', () {
      expect(roundHalfEven(2.5), 2);
      expect(roundHalfEven(3.5), 4);
      expect(roundHalfEven(2.49), 2);
      expect(roundHalfEven(49.99999), 50);
      expect(roundHalfEven(-0.5), 0);
    });

    test('speed limit and offset', () {
      final s = TopState()..isMetric = true;
      s.applyLongitudinalPlanTOP(_plan(offset: 5 / 3.6));
      expect(s.speedLimitText, '50');
      expect(s.speedLimitOffsetText, '5');
      s.applyLongitudinalPlanTOP(_plan(offset: -5 / 3.6));
      expect(s.speedLimitOffsetText, '-5');
      expect(s.overspeed(46), isTrue); // limit + offset = 45
      expect(s.overspeed(44), isFalse);
      s.applyLongitudinalPlanTOP(_plan(valid: false));
      expect(s.speedLimitText, '---');
      expect(s.speedLimitOffsetText, '');
      expect(s.overspeed(200), isFalse);
    });

    test('mph', () {
      final s = TopState()..isMetric = false;
      s.applyLongitudinalPlanTOP(_plan(limit: 50 / 2.23694));
      expect(s.speedLimitText, '50');
    });

    test('upcoming limit only while getting closer, from the map', () {
      final s = TopState()..isMetric = true;
      s.applyLongitudinalPlanTOP(_plan());
      final ahead = {'speedLimitAheadValid': true, 'speedLimitAhead': 70 / 3.6, 'roadName': 'Main St'};
      s.applyLiveMapDataTOP({...ahead, 'speedLimitAheadDistance': 500.0});
      expect(s.showSpeedLimitAhead, isFalse);
      s.applyLiveMapDataTOP({...ahead, 'speedLimitAheadDistance': 400.0});
      expect(s.showSpeedLimitAhead, isTrue);
      expect(s.speedLimitAheadDisplay, 70);
      expect(s.aheadDistanceText, '400m');
      expect(s.roadName, 'Main St');
      s.applyLongitudinalPlanTOP(_plan(source: 'car'));
      expect(s.showSpeedLimitAhead, isFalse);
    });

    test('distance texts', () {
      final s = TopState()..isMetric = true;
      String at(double d) {
        s.applyLiveMapDataTOP({'speedLimitAheadDistance': d});
        return s.aheadDistanceText;
      }

      expect(at(30), 'Near');
      expect(at(123), '120m');
      expect(at(1500), '1.5km');
      s.isMetric = false;
      expect(at(10), 'Near');
      expect(at(100), '350ft');
      expect(at(2000), '1.2mi');
      T.zh = true;
      expect(at(2000), '1.2英里');
    });

    test('personality, car state, controls', () {
      final s = TopState();
      s.applySelfdriveState({'personality': 'relaxed'});
      expect(s.personality, 2);
      expect(s.personalityChangedAt, greaterThanOrEqualTo(0));
      s.applySelfdriveState({'personality': 'unknown'});
      expect(s.personality, 1);
      s.applyCarState({'brakeLights': true, 'leftBlinker': true, 'rightBlindspot': true});
      expect([s.brakeLights, s.leftBlinker, s.rightBlinker, s.leftBlindspot, s.rightBlindspot], [true, true, false, false, true]);
      s.applyCarControl({'cruiseControl': {'override': true}});
      expect(s.longOverride, isTrue);
      s.applyTopControlsState({'alkaActive': true});
      expect(s.alkaActive, isTrue);
    });

    test('acceleration personality: the plan\'s, none with them off, without it or without openpilot\'s gas and brake', () {
      final s = TopState();
      expect(s.shownAccelPersonality(), isNull);
      for (final (i, name) in accelPersonalities.indexed) {
        s.applyLongitudinalPlanTOP({..._plan(), 'accelPersonality': name});
        expect(s.shownAccelPersonality(), i, reason: name);
      }
      s.longControl = false;
      expect(s.shownAccelPersonality(), isNull);
      s.longControl = true;
      expect(accelPersonalities, ['sport', 'normal', 'eco']); // the setting's values 0, 1, 2
      for (final unknown in ['stock', 3, null, 'turbo', 9]) {
        s.applyLongitudinalPlanTOP({..._plan(), 'accelPersonality': unknown});
        expect(s.shownAccelPersonality(), isNull, reason: '$unknown');
      }
    });

    test('pulse timing starts with the state', () {
      final s = TopState();
      s.applyLongitudinalPlanTOP(_plan(vision: true, visionActive: true, assist: 'preActive'));
      expect(s.sccVisionSince, isNotNull);
      expect(s.preActiveSince, isNotNull);
      expect(topPulse(s.sccVisionSince), isFalse); // off for the first 40% of each second
      s.applyLongitudinalPlanTOP(_plan());
      expect(s.sccVisionSince, isNull);
      expect(s.preActiveSince, isNull);
      s.applyLongitudinalPlanTOP(_plan(nav: true, navActive: true));
      expect(s.sccNavEnabled, isTrue);
      expect(topPulse(s.sccNavSince), isFalse);
      s.applyLongitudinalPlanTOP(_plan()); // without 'nav': off
      expect([s.sccNavEnabled, s.sccNavActive, s.sccNavSince], [false, false, null]);
    });

    test('side indicator', () {
      final i = SideIndicator();
      i.update(false, true, 0);
      expect(i.show, isTrue);
      expect(i.blindSpotColor, isTrue);
      i.update(false, false, 1.0);
      expect(i.show, isFalse);
      i.update(true, false, 1.1);
      expect(i.show, isFalse);
      i.update(true, false, 1.5);
      expect(i.show, isTrue);
      expect(i.blindSpotColor, isFalse);
      i.update(true, true, 1.65); // towards a car in the blind spot: fast, yellow
      expect(i.blindSpotColor, isTrue);
      expect(i.show, isTrue);
    });
  });

  group('device settings', () {
    test('applyTopHud', () {
      final s = UIState();
      applyTopHud(s, null);
      expect(s.top.isTop, isFalse);
      applyTopHud(s, {'is_metric': false, 'speed_limit_mode': 2, 'tim_signals': false, 'personality_wheel': false});
      expect(s.top.isTop, isTrue);
      expect(s.isMetric, isFalse);
      expect(s.top.isMetric, isFalse);
      expect(s.top.speedLimitMode, 2);
      expect(s.top.timSignals, isFalse);
      expect(s.top.personalityWheel, isFalse);
      expect(s.top.longControl, isTrue); // not said
      applyTopHud(s, {'long_control': false});
      expect(s.top.longControl, isFalse);
      applyTopHud(s, {}); // TOP before the hud settings: keeps what it had
      expect(s.top.isTop, isTrue);
      expect(s.top.speedLimitMode, 2);
      s.dispose();
    });

    test('TopLive asks TOP devices for the TOP messages only', () async {
      SharedPreferences.setMockInitialValues({}); // not paired
      final s = UIState();
      http.Response json(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

      var live = TopLive(s, client: MockClient((req) async {
        expect(req.url.toString(), matches(r'^http://10\.0\.0\.2:5001/api/init\?nonce=[0-9a-f]{32}$'));
        return json({'isOffroad': false, 'top': {'api': 1, 'hud': {'speed_limit_mode': 3}}});
      }));
      await live.check('10.0.0.2');
      expect(s.top.isTop, isTrue);
      expect(s.top.speedLimitMode, 3);
      expect(extraBridgeServices, topBridgeServices);

      live = TopLive(s, client: MockClient((req) async => http.Response('Not Found', 404)));
      await live.check('10.0.0.2');
      expect(s.top.isTop, isFalse);
      expect(extraBridgeServices, isEmpty);

      live = TopLive(s, client: MockClient((req) async => json({'dp_dev_dashy': 1, 'isOffroad': true})));
      expect(await live.fetchHud('10.0.0.2', '10.0.0.2'), isNull);
      live = TopLive(s, client: MockClient((req) async => json({'isOffroad': true, 'top': {'api': 1}})));
      expect(await live.fetchHud('10.0.0.2', '10.0.0.2'), <String, dynamic>{});
      live = TopLive(s, client: MockClient((req) async => throw http.ClientException('refused')));
      expect(await live.fetchHud('10.0.0.2', '10.0.0.2'), isNull);
      s.dispose();
    });
  });

  test('TopLive: asked again meanwhile, the newer answer counts', () async {
    SharedPreferences.setMockInitialValues({});
    final s = UIState();
    final waiting = <String, Completer<http.Response>>{};
    final live = TopLive(s, client: MockClient((req) => (waiting[req.url.host] = Completer()).future));
    final first = live.check('10.0.0.2');
    final failed = expectLater(first, throwsA(isA<Exception>()));
    await pumpEventQueue();
    final second = live.check('10.0.0.3');
    await pumpEventQueue();
    waiting['10.0.0.3']!.complete(http.Response(jsonEncode({'isOffroad': false, 'top': {'api': 1, 'dongle_id': 'abc123'}}), 200));
    await second;
    waiting['10.0.0.2']!.complete(http.Response('Not Found', 404));
    await failed;
    expect((live.address, live.dongleId, s.top.isTop), ('10.0.0.3', 'abc123', true));
    expect(extraBridgeServices, topBridgeServices);
    live.dispose();
    s.dispose();
  });

  group('drawing', () {
    UIState driving({required bool metric}) {
      final s = UIState();
      applyTopHud(s, {'is_metric': metric, 'speed_limit_mode': 2, 'tim_signals': true, 'personality_wheel': true});
      s.applyCarState({'vEgo': 20.0, 'vCruiseCluster': 60.0});
      s.top.applyCarState({'leftBlinker': true, 'leftBlindspot': true, 'rightBlinker': true, 'brakeLights': true});
      s.top.applyLongitudinalPlanTOP(_plan(limit: metric ? 50 / 3.6 : 50 / 2.23694, offset: metric ? 5 / 3.6 : 5 / 2.23694, vision: true));
      final ahead = {'roadName': '中山北路', 'speedLimitAheadValid': true, 'speedLimitAhead': 70 / 3.6};
      s.top.applyLiveMapDataTOP({...ahead, 'speedLimitAheadDistance': 400.0});
      s.top.applyLiveMapDataTOP({...ahead, 'speedLimitAheadDistance': 300.0});
      s.top.applySelfdriveState({'personality': 'aggressive'});
      s.top.applyTopControlsState({'alkaActive': true});
      return s;
    }

    Future<void> pump(WidgetTester tester, UIState s) async {
      await tester.binding.setSurfaceSize(const Size(2160, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: Center(child: SizedBox(width: 2100, height: 1020, child: TopHudLayer(uiState: s, scale: 1.0))),
      ));
      await tester.pump();
    }

    testWidgets('metric: round sign, upcoming limit, badges, road name, personality', (tester) async {
      final s = driving(metric: true);
      await pump(tester, s);
      expect(tester.takeException(), isNull);
      expect(find.text('50'), findsOneWidget);
      // centered in the sign's white circle (the layer is at 30, 30): sized to the text, not the circle
      final center = tester.getCenter(find.text('50'));
      expect(center.dx, closeTo(30 + 280 + 100, 2));
      expect(center.dy, closeTo(30 + 45 + 102, 2));
      // the test font's glyphs are squares (width = size per glyph): check the height, which used to be the box's
      expect(tester.getSize(find.text('50')).height, lessThan(152));
      expect(tester.getSize(find.text('V-TSC')).height, lessThan(52));
      expect(find.text('5'), findsOneWidget);
      expect(find.text('AHEAD'), findsOneWidget);
      expect(find.text('V-TSC'), findsOneWidget);
      expect(find.text('中山北路'), findsOneWidget);
      expect(find.text('Aggressive'), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(3)); // both blinkers, the logo
      expect(_asset('button_home.png'), findsOneWidget);
      s.applySelfdriveState({'experimentalMode': true, 'enabled': true});
      await tester.pumpWidget(MaterialApp(
        home: Center(child: SizedBox(width: 2100, height: 1020, child: TopHudLayer(uiState: s, scale: 1.0))),
      ));
      expect(_asset('experimental.png'), findsOneWidget);
      s.dispose();
    });

    // the device's top_hud.py: right of the speed, in turn at height / 4 - 150, - 70, + 10
    testWidgets('V-TSC, M-TSC, N-TSC right of the current speed', (tester) async {
      final s = driving(metric: true);
      const right = 30 + 2100 / 2 + 3 * 176 / 2 + 24 + 160 / 2; // the test font's glyphs are squares: three of 176
      const quarter = 30 + 1020 / 4;
      s.top.applyLongitudinalPlanTOP(_plan(vision: true, map: true, nav: true));
      await pump(tester, s);
      for (final (name, y) in [('V-TSC', -150), ('M-TSC', -70), ('N-TSC', 10)]) {
        final center = tester.getCenter(find.text(name));
        expect(center.dx, closeTo(right, 1), reason: name);
        expect(center.dy, closeTo(quarter + y, 1), reason: name);
      }
      s.top.applyLongitudinalPlanTOP(_plan(map: true, nav: true)); // the same order whichever are shown
      await pump(tester, s);
      expect(find.text('V-TSC'), findsNothing);
      expect(tester.getCenter(find.text('M-TSC')).dy, closeTo(quarter - 150, 1));
      expect(tester.getCenter(find.text('N-TSC')).dy, closeTo(quarter - 70, 1));
      s.dispose();
    });

    // the device's top_hud.py: 48 left of the driving personality's icon, on the same bottom line, the picture's own size
    testWidgets('the acceleration personality\'s gauge, with the driving personality\'s icon', (tester) async {
      final s = driving(metric: true);
      s.top.applyLongitudinalPlanTOP({..._plan(), 'accelPersonality': 'eco'});
      await pump(tester, s);
      expect(tester.getRect(_asset('accel_eco.png')), const Rect.fromLTRB(30 + 1869 - 48 - 194, 30 + 971 - 128, 30 + 1869 - 48, 30 + 971));
      for (final hide in <void Function()>[() => s.alertSize = 1, () => s.top.personalityWheel = false, () => s.top.longControl = false]) {
        s.alertSize = 0;
        s.top
          ..personalityWheel = true
          ..longControl = true;
        await pump(tester, s);
        expect(_asset('accel_eco.png'), findsOneWidget);
        hide();
        await pump(tester, s);
        expect(_asset('accel_eco.png'), findsNothing);
      }
      s.dispose();
    });

    setUpAll(loadAppFonts); // for the tests in topTheme(), the others count on the test font's squares

    testWidgets('the badges cover nothing, on any screen', (tester) async {
      final s = driving(metric: true);
      s.applyCarState({'vEgo': 120 / 3.6, 'vCruiseCluster': 60.0}); // three digits
      s.top.applyLongitudinalPlanTOP(_plan(limit: 100 / 3.6, offset: 5 / 3.6, vision: true, map: true, nav: true));
      s.top.applyNavInstruction({'maneuverPrimaryText': 'x', 'maneuverModifier': 'right', 'maneuverDistance': 500.0});
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final size in const [Size(844, 390), Size(1280, 480), Size(1920, 1080), Size(1024, 768)]) {
        await tester.binding.setSurfaceSize(size);
        final scale = size.height / 1080;
        await tester.pumpWidget(MaterialApp(
          theme: topTheme(),
          home: Material(
            child: Padding(
              padding: EdgeInsets.all(30 * scale),
              child: Stack(fit: StackFit.expand, children: [
                HudRenderer(uiState: s, scale: scale),
                TopHudLayer(uiState: s, scale: scale),
              ]),
            ),
          ),
        ));
        Rect badge(String name) => Rect.fromCenter(center: tester.getCenter(find.text(name)), width: 160 * scale, height: 52 * scale);
        final sign = Rect.fromLTWH((30 + 280) * scale, (30 + 45) * scale, 200 * scale, 204 * scale);
        final speed = Rect.fromCenter(center: tester.getCenter(find.text('120')), width: 3 * 0.625 * 176 * scale, height: 176 * scale);
        final logo = tester.getRect(_asset('button_home.png'));
        final arrow = tester.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NavArrowPainter));
        final card = (arrow.topLeft - const Offset(16, 16) * scale) & const Size(470, 214) * scale;
        expect(card.overlaps(logo), isFalse, reason: 'navigation, logo, $size');
        final badges = [for (final name in ['V-TSC', 'M-TSC', 'N-TSC']) badge(name)];
        for (final (i, b) in badges.indexed) {
          expect(b.left, greaterThan(speed.right), reason: '$size');
          expect(b.overlaps(sign), isFalse, reason: 'sign, $size');
          expect(b.overlaps(logo), isFalse, reason: 'logo, $size');
          expect(b.overlaps(card), isFalse, reason: 'navigation, $size');
          for (final other in badges.skip(i + 1)) {
            expect(b.overlaps(other), isFalse, reason: 'badges, $size');
          }
        }
      }
      s.dispose();
    });

    testWidgets('numbers wider than their room are smaller, not cut', (tester) async {
      T.zh = true;
      final s = driving(metric: false);
      s.applyCarState({'vEgo': 20.0, 'vCruiseCluster': 105 * 1.609344});
      s.top.applyNavInstruction({'maneuverPrimaryText': '石碇', 'maneuverModifier': 'right', 'maneuverDistance': 124500.0});
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(1860, 1020));
      Future<void> pump() => tester.pumpWidget(MaterialApp(
            theme: topTheme(),
            home: Material(child: Stack(children: [HudRenderer(uiState: s, scale: 1), TopHudLayer(uiState: s, scale: 1)])),
          ));
      await pump();
      final speed = tester.getRect(find.text('105'));
      expect(speed.width, lessThanOrEqualTo(172 - 12 + 0.5)); // the mph box inside its border
      expect(speed.height, lessThan(1.1 * 90)); // on one line, smaller
      applyTopHud(s, {'is_metric': true});
      await pump();
      final distance = tester.getRect(find.text('124.5公里'));
      expect(distance.width, closeTo(300, 0.5));
      expect(distance.right, lessThanOrEqualTo(1860 - 30 - 20 + 0.5)); // the card's right edge, its margin
      s.dispose();
    });

    testWidgets('current speed where the device draws it, under the road name', (tester) async {
      final s = driving(metric: true);
      await tester.binding.setSurfaceSize(const Size(2160, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: Center(child: SizedBox(width: 2100, height: 1020, child: Stack(children: [HudRenderer(uiState: s, scale: 1.0)]))),
      ));
      expect(tester.getCenter(find.text('72')).dy, closeTo(30 + 150, 2)); // 20 m/s
      expect(tester.getCenter(find.text('km/h')).dy, closeTo(30 + 260, 2));
      expect(tester.getTopLeft(find.text('72')).dy, greaterThan(30 + 56)); // the road name box ends at 56
      s.dispose();
    });

    testWidgets('imperial: US sign', (tester) async {
      final s = driving(metric: false);
      await pump(tester, s);
      expect(tester.takeException(), isNull);
      expect(find.text('SPEED'), findsOneWidget);
      expect(find.text('LIMIT'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
      s.dispose();
    });

    test('colors and border', () {
      final s = driving(metric: true);
      expect(topHeaderGradientStart(s), TopColors.brakeGradientStart);
      expect(topSetSpeedColors(s)!.max, TopColors.white); // cruise set, disengaged
      s.top.applyLongitudinalPlanTOP(_plan(assistActive: true));
      expect(topSetSpeedColors(s)!.speed, TopColors.green);
      expect(topBorder(s)!.color, TopColors.alkaBorder);
      applyTopHud(s, null);
      expect(topHeaderGradientStart(s), isNull);
      expect(topSetSpeedColors(s), isNull);
      expect(topBorder(s), isNull);
      s.dispose();
    });
  });

  group('leads', () {
    const rect = Rect.fromLTWH(30, 30, 2100, 1020);
    // stand-in for the camera projection: farther is higher up, left is left
    Offset? project(double dRel, double yRel) => Offset(1080 - yRel * 20, 1000 - dRel * 8);

    Map<String, dynamic> modelLead(double prob, double x, {double y = 0, double a = 0}) => {
          'prob': prob, 'x': [x, x + 1], 'y': [y, y], 'a': [a, a],
        };

    UIState leads({List<Map<String, dynamic>> model = const [], Map<String, dynamic>? one, Map<String, dynamic>? two}) {
      final s = UIState();
      s.top.isTop = true;
      s.applyCarState({'vEgo': 20.0});
      s.applyRadarState({'leadOne': one, 'leadTwo': two});
      s.top.applyModelV2({'leadsV3': model});
      return s;
    }

    void paint(UIState s) {
      final recorder = ui.PictureRecorder();
      TopLeadPainter(state: s, rect: rect, scale: 1.0, project: project).paint(Canvas(recorder));
      recorder.endRecording().dispose();
    }

    test('radarState lead: present since 0.11.2, status before', () {
      expect(leadPresent({'present': true}), isTrue);
      expect(leadPresent({'status': true}), isTrue);
      expect(leadPresent({'present': false, 'status': false}), isFalse);
      expect(leadPresent(null), isFalse);
    });

    test('radarState leads without a number: not drawn, the rest is', () {
      for (final lead in [
        {'status': true}, {'status': true, 'dRel': null, 'vRel': 0.0, 'yRel': 0.0}, {'status': true, 'dRel': 'x', 'vRel': 0.0, 'yRel': 0.0},
        {'status': true, 'dRel': double.infinity, 'vRel': 0.0, 'yRel': 0.0},
      ]) {
        final s = leads(one: lead)
          ..applyModelV2({'position': {'x': [for (var i = 0; i < 33; i++) i * 5.0], 'y': List.filled(33, 0.0), 'z': List.filled(33, 0.0)}});
        for (final top in [true, false]) {
          s.top.isTop = top;
          final recorder = ui.PictureRecorder();
          ModelRendererPainter(
            state: s,
            carSpaceTransform: const [[1080, 900, 0], [540, 0, 900], [1, 0, 0]],
            contentRect: rect,
          ).paint(Canvas(recorder), const Size(2160, 1080));
          recorder.endRecording().dispose();
        }
        s.dispose();
      }
    });

    test('model leads from modelV2', () {
      final s = leads(model: [modelLead(0.9, 30, y: 1, a: -0.5), {'prob': 0.1, 'x': [], 'y': []}]);
      expect(s.top.modelLeads.length, 2);
      expect(s.top.modelLeads[0].x, 30);
      expect(s.top.modelLeads[0].y, 1);
      expect(s.top.modelLeads[0].a, -0.5);
      expect(s.top.modelLeads[1].hasPosition, isFalse);
      s.top.applyModelV2({});
      expect(s.top.modelLeads, isEmpty);
    });

    test('lock-on box on the radar lead, else on the model lead', () {
      final radar = leads(model: [modelLead(0.9, 30)], one: {'present': true, 'dRel': 20.0, 'yRel': 0.0, 'vRel': -1.0});
      paint(radar);
      final box = radar.top.leadDraw.lockon[0];
      expect(box.lastDrawn, greaterThanOrEqualTo(0));
      expect(box.y, closeTo(project(20, 0)!.dy, 1e-9)); // snaps to its first target
      expect(box.d, 30); // distance from the model lead

      // no radar lead: the model's lead, moved to the radar's origin
      final vision = leads(model: [modelLead(0.9, 30, y: 1)]);
      paint(vision);
      expect(vision.top.leadDraw.lockon[0].y, closeTo(project(30 - radarToCamera, -1)!.dy, 1e-9));
      expect(vision.top.leadDraw.lockon[0].x, closeTo(project(30 - radarToCamera, -1)!.dx, 1e-9));
    });

    test('no box below 0.2, boxes glide after the first frame', () {
      final s = leads(model: [modelLead(0.1, 30)]);
      paint(s);
      expect(s.top.leadDraw.lockon[0].lastDrawn, -1);

      final glide = leads(model: [modelLead(0.9, 30)]);
      paint(glide);
      glide.top.applyModelV2({'leadsV3': [modelLead(0.9, 60)]});
      paint(glide);
      final box = glide.top.leadDraw.lockon[0];
      expect(box.d, closeTo(30 + 30 / 6, 1e-9));
    });

    test('lead speed: green pulling away, red closing in, with hysteresis', () {
      final s = leads(model: [modelLead(0.9, 30, a: 0.5)], one: {'present': true, 'dRel': 30.0, 'yRel': 0.0, 'vRel': 0.0});
      paint(s);
      expect(s.top.leadDraw.aRel, 0.5);
      expect(s.top.leadDraw.aRelColor, -0.1); // green
      s.top.applyModelV2({'leadsV3': [modelLead(0.9, 30, a: -0.05)]});
      paint(s);
      expect(s.top.leadDraw.aRelColor, -0.1); // still green within the hysteresis
      s.top.applyModelV2({'leadsV3': [modelLead(0.9, 30, a: -0.5)]});
      paint(s);
      expect(s.top.leadDraw.aRelColor, 0.0); // red
    });

    test('draws with two leads and boxes without throwing', () {
      final s = leads(
        model: [modelLead(0.9, 20, a: 1.0), modelLead(0.6, 50, y: 3, a: -1.0)],
        one: {'present': true, 'dRel': 20.0, 'yRel': 0.0, 'vRel': -3.0},
        two: {'present': true, 'dRel': 21.0, 'yRel': 0.5, 'vRel': 0.0}, // same car: no second chevron, box still follows
      );
      for (var i = 0; i < 5; i++) {
        paint(s);
      }
      expect(s.top.leadDraw.lockon[1].lastDrawn, greaterThanOrEqualTo(0));
      expect(s.top.leadDraw.lockon[1].y, closeTo(project(21, 0.5)!.dy, 1e-6));
    });
  });
}
