// the speed camera ahead (Taiwan) on a TOP device's live view: the sign comes with it and goes when it's passed, the average speed in
// 區間測速, and the limit the assist drives at in the set speed's box while there's no sign

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/theme.dart';
import 'app_fonts.dart';

const _kph = 1 / 3.6;
const _known = {'known': true};
const _ahead = {'known': true, 'ahead': true, 'id': 3, 'average': false, 'limit': 60 * _kph, 'distance': 480.0};
const _ticket = {'ahead': true, 'id': 7, 'distance': 312.0, 'kinds': ['redLight', 'pedestrian']};
const _stretch = {'known': true, 'inStretch': true, 'stretchLimit': 70 * _kph, 'stretchLeft': 1800.0, 'stretchAverage': 66 * _kph};

Map<String, dynamic> _plan({double limit = 70, double offset = 0, bool active = true, String state = 'active', bool scc = false}) => {
      'speedLimit': {
        'resolver': {
          'speedLimit': limit * _kph,
          'speedLimitLast': limit * _kph,
          'speedLimitOffset': offset * _kph,
          'speedLimitFinalLast': (limit + offset) * _kph,
          'speedLimitValid': true,
          'speedLimitLastValid': true,
          'source': 'map',
        },
        'assist': {'state': state, 'active': active},
      },
      'smartCruiseControl': {for (final name in ['vision', 'map', 'nav']) name: {'enabled': scc, 'active': false}},
    };

void main() {
  setUpAll(loadAppFonts);
  setUp(() => T.zh = false);

  group('state', () {
    // (the road's sign, the camera's, the average, the assist's limit in the set speed's box)
    (bool, bool, bool, int?) shown(Map<String, Object> camera, {bool always = false, int mode = 3, bool active = true}) {
      final s = TopState()
        ..speedLimitMode = mode
        ..speedLimitSignAlways = always;
      s.applyLongitudinalPlanTOP(_plan(active: active));
      s.applyLiveMapDataTOP({'speedCamera': camera}, now: 100);
      return (s.roadSignShown(100), s.cameraSignShown(100), s.stretchShown(100), s.assistLimit(100));
    }

    test('when', () {
      expect(shown(_known), (false, false, false, 70));
      expect(shown(_ahead), (false, true, false, 70));
      expect(shown(_stretch), (false, false, true, 70));
      // in a stretch the next camera's only if it comes before its end: the stretch's own stays till then
      expect(shown({..._stretch, ..._ahead}), (false, true, false, 70));
      for (final (distance, before) in [(1699.0, true), (1701.0, false), (1990.0, false)]) {
        expect(shown({..._stretch, ..._ahead, 'distance': distance}), (false, before, !before, 70));
      }
      expect(shown(_known, active: false), (false, false, false, null));
      // the setting: always
      expect(shown(_known, always: true), (true, false, false, null));
      expect(shown(_ahead, always: true), (true, true, false, 70));
      expect(shown(_stretch, always: true), (true, false, true, null));
      // cameras not known here, or a TOP version before them: as before
      expect(shown({}), (true, false, false, null));
      expect(shown({'known': false}), (true, false, false, null));
      // the speed limits off
      for (final camera in [_known, _ahead, _stretch]) {
        expect(shown(camera, mode: 0, active: false), (false, false, false, null));
      }
    });

    test('not one from a device that stopped sending', () {
      final s = TopState()..speedLimitSignAlways = false;
      for (final (camera, there) in [(_ahead, s.cameraSignShown), (_stretch, s.stretchShown)]) {
        s.applyLiveMapDataTOP({'speedCamera': camera}, now: 100);
        expect(there(102.9), isTrue);
        expect(there(103.1), isFalse);
        // the road's again: nobody tells of the next one
        expect((s.roadSignShown(102.9), s.roadSignShown(103.1)), (false, true));
      }
      s.applyLiveMapDataTOP({'speedCamera': _known}, now: 104);
      expect(s.cameraSignShown(104) || s.stretchShown(104), isFalse);
    });

    test('in a tunnel', () {
      // the message isn't valid without a position, and the device goes on with the camera by the distance driven: as on its own screen
      final s = UIState();
      CerealAdapter().apply(s, '{"type": "liveMapDataTOP", "valid": false, "data": {"speedCamera": {"known": true, "ahead": true}}}');
      expect(s.top.cameraSignShown(), isTrue);
      s.dispose();
    });

    test('too fast', () {
      final s = TopState();
      s.applyLiveMapDataTOP({'speedCamera': _ahead});
      expect(s.cameraLimitText, '60');
      expect([59.0, 60.4, 61.0].map(s.cameraOverspeed).toList(), [false, false, true]);
      s.applyLongitudinalPlanTOP(_plan(offset: 5));
      expect([64.0, 66.0].map(s.cameraOverspeed).toList(), [false, true]);
      s.applyLongitudinalPlanTOP(_plan(offset: -5)); // drives slower, isn't too fast at the limit
      expect([59.0, 61.0].map(s.cameraOverspeed).toList(), [false, true]);
      for (final (average, over, text) in [(0.0, false, '--'), (70.0, false, '70'), (71.0, true, '71')]) {
        s.applyLiveMapDataTOP({'speedCamera': {..._stretch, 'stretchAverage': average * _kph}});
        expect((s.stretchOverspeed, s.stretchAverageText()), (over, text));
      }
      // with the offset set for limits, as the speed now is
      s.applyLongitudinalPlanTOP(_plan(offset: 5));
      for (final (average, over) in [(75.0, false), (76.0, true)]) {
        s.applyLiveMapDataTOP({'speedCamera': {..._stretch, 'stretchAverage': average * _kph}});
        expect(s.stretchOverspeed, over);
      }
      // one whose limit isn't known: the road's, or none is too fast
      final unknown = TopState()..applyLiveMapDataTOP({'speedCamera': {..._stretch, 'stretchLimit': 0.0, 'stretchAverage': 71 * _kph}});
      expect(unknown.stretchOverspeed, isFalse);
      unknown.applyLongitudinalPlanTOP(_plan());
      expect((unknown.stretchOverspeed, unknown.stretchAverageText(ownSign: false)), (true, '71'));
      // the stretch's limit on the sign, by the speed now
      s.applyLongitudinalPlanTOP(_plan());
      s.applyLiveMapDataTOP({'speedCamera': _stretch});
      expect(s.cameraLimitText, '70');
      expect([70.0, 71.0].map(s.cameraOverspeed).toList(), [false, true]);
      s.isMetric = false;
      s.applyLiveMapDataTOP({'speedCamera': _ahead});
      expect(s.cameraLimitText, '37');
    });

    test('a place of mobile ones', () {
      final s = TopState();
      s.applyLiveMapDataTOP({'speedCamera': {..._ahead, 'mobile': true}});
      expect((s.cameraText, s.cameraLimitText, s.cameraOverspeed(61)), ('MOBILE CAM', '60', true));
      // the limit there isn't always known: nobody is too fast for it
      s.applyLiveMapDataTOP({'speedCamera': {..._ahead, 'mobile': true, 'limit': 0.0}});
      expect((s.cameraLimitText, s.cameraOverspeed(120)), ('---', false));
      // the road's, where that is
      s.applyLongitudinalPlanTOP(_plan(limit: 50));
      expect((s.cameraLimitText, s.cameraOverspeed(50), s.cameraOverspeed(51)), ('50', false, true));
      expect(s.cameraLimitStale, isFalse);
      // only the last one known: grey, as the road's sign is then. Not the camera's own
      final plan = _plan(limit: 50);
      ((plan['speedLimit'] as Map)['resolver'] as Map)['speedLimitValid'] = false;
      s.applyLongitudinalPlanTOP(plan);
      expect((s.cameraLimitText, s.cameraLimitStale), ('50', true));
      final own = TopState()..applyLongitudinalPlanTOP(plan)..applyLiveMapDataTOP({'speedCamera': _ahead});
      expect((own.cameraLimitText, own.cameraLimitStale), ('60', false));
      T.zh = true;
      expect(s.cameraText, '移動測速');
      for (final (average, text) in [(false, '測速照相'), (true, '區間測速')]) {
        s.applyLiveMapDataTOP({'speedCamera': {..._ahead, 'average': average}}); // from a TOP version before them too
        expect(s.cameraText, text);
      }
    });

    test('what else is fined for', () {
      final s = TopState();
      s.applyLiveMapDataTOP({'enforcement': _ticket}, now: 100);
      expect(s.ticketShown(102.9), isTrue);
      expect(s.ticketShown(103.1), isFalse); // a device that stopped sending
      expect([0.0, 1.4, 1.5, 2.9, 3.0].map(s.ticketText), ['RED LIGHT', 'RED LIGHT', 'CROSSWALK', 'CROSSWALK', 'RED LIGHT']); // in turn
      // one this app doesn't know yet beside one it does, alone, or none said: something all the same
      for (final (kinds, text) in [(['sonic', 'distance'], 'TAILGATING'), (['sonic'], 'ENFORCEMENT'), (<String>[], 'ENFORCEMENT')]) {
        s.applyLiveMapDataTOP({'enforcement': {..._ticket, 'kinds': kinds}}, now: 100);
        expect([s.ticketText(0), s.ticketText(1.5)], [text, text]);
      }
      T.zh = true;
      const kinds = {
        'redLight': '闖紅燈', 'distance': '車距', 'laneChange': '變換車道', 'pedestrian': '禮讓行人', 'turn': '違規轉彎', 'signs': '標誌標線',
        'junction': '路口淨空', 'parking': '違規停車', 'banned': '禁行車種', 'seatbelt': '安全帶', 'tooSlow': '車速過慢', 'other': '科技執法',
      };
      for (final MapEntry(key: kind, value: name) in kinds.entries) {
        s.applyLiveMapDataTOP({'enforcement': {..._ticket, 'kinds': [kind]}}, now: 100);
        expect(s.ticketText(0), name);
      }
      s.applyLiveMapDataTOP({'speedCamera': _known}, now: 104); // passed, or a TOP version before it
      expect(s.ticketShown(104), isFalse);
    });

    test('counted down, every 10 m from 1 km on', () {
      final s = TopState();
      final metres = {1999.0: '1.9km', 1200.0: '1.2km', 1000.0: '1.0km', 999.0: '990m', 640.0: '640m', 45.0: '40m', 9.0: '0m'};
      expect({for (final d in metres.keys) d: s.countdownText(d)}, metres);
      expect({for (var d = 0; d < 1000; d++) s.countdownText(d.toDouble())}, hasLength(100));
      s.isMetric = false;
      final feet = {1609.4: '1.0mi', 322.0: '0.2mi', 321.0: '1050ft', 100.0: '300ft', 10.0: '0ft'};
      expect({for (final d in feet.keys) d: s.countdownText(d)}, feet);
    });

    test('the device\'s setting', () {
      final s = UIState();
      applyTopHud(s, {'speed_limit_sign': 'cameras'});
      expect(s.top.speedLimitSignAlways, isFalse);
      for (final hud in [{'speed_limit_sign': 'always'}, <String, dynamic>{}]) { // {}: a TOP version before it
        s.top.speedLimitSignAlways = false;
        applyTopHud(s, hud);
        expect(s.top.speedLimitSignAlways, isTrue);
      }
      s.dispose();
    });
  });

  group('drawing', () {
    Future<UIState> pump(WidgetTester tester, Map<String, Object> camera,
        {Map<String, Object> ticket = const {}, Map<String, dynamic> hud = const {'speed_limit_sign': 'cameras'},
        Map<String, dynamic>? plan, double setSpeed = 120, double speed = 65,
        Size size = const Size(1860, 1020)}) async {
      final s = UIState();
      applyTopHud(s, {'is_metric': true, 'speed_limit_mode': 3, 'personality_wheel': false, ...hud});
      s.applyCarState({'vEgo': speed * _kph, 'vEgoCluster': speed * _kph, 'vCruiseCluster': setSpeed});
      s.top.applyLongitudinalPlanTOP(plan ?? _plan());
      s.top.applyLiveMapDataTOP({'speedCamera': camera, 'enforcement': ticket});
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(s.dispose);
      await tester.binding.setSurfaceSize(size);
      final scale = size.height / 1020;
      await tester.pumpWidget(MaterialApp(
        theme: topTheme(),
        home: Material(
          child: Stack(fit: StackFit.expand, children: [HudRenderer(uiState: s, scale: scale), TopHudLayer(uiState: s, scale: scale)]),
        ),
      ));
      expect(tester.takeException(), isNull);
      return s;
    }

    Color? color(WidgetTester tester, String text) => tester.widget<Text>(find.text(text)).style?.color;

    testWidgets('nothing without a camera ahead: the limit held is in the set speed\'s box', (tester) async {
      await pump(tester, _known);
      for (final text in ['MAX 120', '70']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text('120'), findsNothing);
      expect(tester.getRect(find.text('MAX 120')).width, lessThanOrEqualTo(200 - 12 + 0.5));
      await pump(tester, _known, setSpeed: 50); // up to the set speed
      expect(find.text('MAX 50'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
      await pump(tester, _known, plan: _plan(active: false, state: 'inactive'));
      expect(find.text('MAX'), findsOneWidget);
      expect(find.text('120'), findsOneWidget);
      expect(find.text('70'), findsNothing);
    });

    testWidgets('a camera ahead: its limit, what it is and how far', (tester) async {
      await pump(tester, _ahead);
      expect(tester.getCenter(find.text('60')).dx, closeTo(280 + 100, 2));
      expect(color(tester, '60'), TopColors.red);
      expect(find.text('CAMERA'), findsOneWidget);
      expect(find.text('480m'), findsOneWidget);
      expect(find.text('70'), findsOneWidget); // in the box
      await pump(tester, {..._ahead, 'average': true}, speed: 55);
      expect(color(tester, '60'), TopColors.black);
      expect(find.text('AVG CAMERA'), findsOneWidget);
      // the assist to be confirmed: its own sign
      for (final (camera, title) in [
        (_ahead, 'CAMERA 60'), // the sign's is 70
        ({..._ahead, 'limit': 70 * _kph}, 'CAMERA'),
        ({..._ahead, 'limit': 0.0, 'mobile': true}, 'MOBILE CAM'),
      ]) {
        await pump(tester, camera, plan: _plan(active: false, state: 'preActive'));
        expect(find.text(title), findsOneWidget);
        expect(find.text('480m'), findsOneWidget);
        expect(find.text('60'), findsNothing);
      }
      // its box is red for its limit, that no sign shows
      for (final (speed, over) in [(59.0, false), (61.0, true)]) {
        await pump(tester, _ahead, plan: _plan(active: false, state: 'preActive'), speed: speed);
        expect(color(tester, 'CAMERA 60') == TopColors.stretchRed, over);
      }
      await pump(tester, _stretch, plan: _plan(active: false, state: 'preActive'));
      expect(find.text('AVG SPEED'), findsOneWidget);
      expect(find.text('66'), findsOneWidget); // the sign's is 70 too
    });

    testWidgets('區間測速 below the road\'s sign: its limit with the average, when that\'s another', (tester) async {
      for (final plan in [_plan(limit: 90, active: false, state: 'preActive'), _plan(limit: 90)]) {
        for (final (speed, over) in [(70.0, false), (71.0, true)]) {
          await pump(tester, _stretch, hud: {'speed_limit_sign': 'always'}, plan: plan, speed: speed);
          expect(find.text('66/70'), findsOneWidget);
          expect(color(tester, '66/70'), TopColors.white);
          expect(color(tester, 'AVG SPEED') == TopColors.stretchRed, over);
        }
      }
    });

    testWidgets('區間測速: the sign stays, with the average and what\'s left', (tester) async {
      await pump(tester, _stretch);
      expect(find.text('70'), findsNWidgets(2)); // the sign's, and in the box
      expect(tester.getCenter(find.text('70').last).dx, closeTo(280 + 100, 2));
      expect(tester.getTopLeft(find.text('AVG SPEED')).dy, greaterThan(45 + 204));
      expect(color(tester, '66'), TopColors.white);
      expect(find.text('1.8km left'), findsOneWidget);
      await pump(tester, {..._stretch, 'stretchAverage': 75 * _kph});
      expect(color(tester, '75'), TopColors.stretchRed);
      await pump(tester, _stretch, hud: {'speed_limit_sign': 'always'}); // below the road's sign
      expect(tester.getCenter(find.text('70')).dy, closeTo(45 + 102, 2));
      expect(tester.getTopLeft(find.text('AVG SPEED')).dy, greaterThan(45 + 204));
      expect(find.text('120'), findsOneWidget);
    });

    testWidgets('what else is fined for: below what is there, in its place when nothing is', (tester) async {
      final ticket = {..._ticket, 'kinds': ['redLight']};
      const signBottom = 45.0 + 204;
      for (final (camera, hud, setSpeed, above) in <(Map<String, Object>, Map<String, dynamic>, double, double)>[
        (_known, {'speed_limit_sign': 'cameras'}, 120, 45),
        (_known, {'speed_limit_sign': 'always'}, 120, signBottom),
        (_ahead, {'speed_limit_sign': 'cameras'}, 120, signBottom + 10 + 124),
        (_stretch, {'speed_limit_sign': 'cameras'}, 120, signBottom + 10 + 184),
        (_known, {'speed_limit_mode': 0}, 120, 45),
        (_known, {'speed_limit_sign': 'cameras'}, -1, 45), // cruise control off
        (_ahead, {'speed_limit_sign': 'cameras'}, -1, signBottom + 10 + 124),
      ]) {
        await pump(tester, camera, hud: hud, setSpeed: setSpeed, ticket: ticket);
        final title = tester.getTopLeft(find.text('RED LIGHT')).dy;
        expect(title, inInclusiveRange(above, above + 40), reason: '$camera, $hud, $setSpeed');
        expect(find.text('310m'), findsOneWidget);
        expect(color(tester, 'RED LIGHT'), TopColors.ticketAmber);
        expect(find.text('CAMERA'), camera == _ahead ? findsOneWidget : findsNothing);
      }
      await pump(tester, _ahead, ticket: ticket, plan: _plan(active: false, state: 'preActive')); // the sign blinks: it stays below
      expect(tester.getTopLeft(find.text('RED LIGHT')).dy, inInclusiveRange(signBottom + 134, signBottom + 174));
      await pump(tester, _known, ticket: ticket, plan: _plan(active: false, state: 'preActive'));
      expect(tester.getTopLeft(find.text('RED LIGHT')).dy, inInclusiveRange(signBottom, signBottom + 40));
      await pump(tester, _ahead);
      expect(find.text('RED LIGHT'), findsNothing);
    });

    testWidgets('a car whose cruise control is off: the camera all the same', (tester) async {
      await pump(tester, _ahead, setSpeed: -1);
      expect(find.text('60'), findsOneWidget);
      expect(find.text('CAMERA'), findsOneWidget);
      await pump(tester, _stretch, setSpeed: -1);
      expect(find.text('AVG SPEED'), findsOneWidget);
      expect(find.text('70'), findsOneWidget);
      await pump(tester, _known, setSpeed: -1, hud: {'speed_limit_sign': 'always'});
      expect(find.text('70'), findsNothing);
      // the stretch's limit, whatever the road's
      await pump(tester, _stretch, setSpeed: -1, hud: {'speed_limit_sign': 'always'}, plan: _plan(limit: 90, active: false));
      expect(find.text('AVG SPEED'), findsOneWidget);
      expect(find.text('70'), findsOneWidget);
      expect(find.text('90'), findsNothing);
    });

    testWidgets('in Chinese, clear of the rest on any screen', (tester) async {
      T.zh = true;
      for (final size in const [Size(844, 390), Size(1280, 480), Size(1860, 1020), Size(1024, 768)]) {
        for (final (camera, texts) in [
          ({..._ahead, 'average': true, 'distance': 1280.0}, ['區間測速', '1.2公里']),
          (_ahead, ['測速照相', '480公尺']),
          ({..._stretch, 'stretchLeft': 12400.0}, ['平均車速', '66', '剩 12.4公里']),
          (_known, ['科技執法', '310公尺']), // in the sign's place
          (_ahead, ['科技執法', '310公尺']),
        ]) {
          await pump(tester, camera, size: size, plan: _plan(scc: true), speed: 120, ticket: {..._ticket, 'kinds': ['other']});
          final max = tester.getRect(find.text('最大 120'));
          final scale = size.height / 1020; // three digits, as wide as OpFont's
          final speed = Rect.fromCenter(center: tester.getCenter(find.text('120')), width: 3 * 0.625 * 176 * scale, height: 176 * scale);
          for (final text in texts) {
            // centered in more room than it takes: the words themselves
            final words = find.descendant(of: find.text(text), matching: find.byType(RichText));
            final width = tester.renderObject<RenderParagraph>(words).getMaxIntrinsicWidth(double.infinity);
            final shown = Rect.fromCenter(center: tester.getCenter(words), width: width, height: tester.getSize(words).height);
            expect(shown.overlaps(max), isFalse, reason: '$text, $size');
            expect(shown.overlaps(speed), isFalse, reason: '$text, $size');
          }
        }
      }
    });
  });
}
