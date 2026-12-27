// TOP: taps on the live view (lib/top/onroad/top_controls.dart): experimental mode, the driving personality, and the
// road over or under the other one, through the device's opview API

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/onroad/alert_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_controls.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _reply(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: _jsonHeaders);

const _init = {
  'isOffroad': false,
  'top': {'api': 1, 'pairing': true, 'dongle_id': 'abc123'},
};

/// a TOP device: its pairing code, what it was told, and what it refuses
class _Device {
  String code = '123456';
  final told = <(String, Object?)>[];
  http.Response? refusal;
  bool reachable = true;

  Future<http.Response> call(http.Request req) async {
    if (!reachable) throw http.ClientException('refused');
    if (req.url.path == '/api/init') return _reply(_init);
    if (req.headers[tokenHeader] != code) return _reply({'error': 'pairing code required', 'code': 'unpaired'}, 401);
    if (req.url.path == '/api/files') return _reply({'path': '', 'files': <Object>[]});
    if (refusal != null) return refusal!;
    final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
    told.add((req.url.path, body['value'] ?? body['level']));
    return _reply({'status': 'success', ...body});
  }
}

UIState _driving({String level = roadLevelNone, bool chosen = false}) {
  final s = UIState();
  s.isConnected = true;
  s.top.isTop = true;
  s.applySelfdriveState({'experimentalMode': false, 'enabled': true});
  s.top.applySelfdriveState({'personality': 'standard', 'enabled': true});
  s.top.applyLiveMapDataTOP({'roadLevel': level, 'roadLevelChosen': chosen});
  return s;
}

void main() {
  setUp(PairingStore.close);
  late _Device device;

  setUp(() {
    T.zh = true;
    device = _Device();
    SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
  });

  Future<void> pump(WidgetTester tester, UIState s, {String? host = '10.0.0.2'}) async {
    await tester.binding.setSurfaceSize(const Size(2160, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: s,
          builder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              Padding(padding: const EdgeInsets.all(30), child: TopHudLayer(uiState: s, scale: 1.0)),
              TopControls(
                uiState: s,
                host: () => host,
                language: 'zh-TW',
                makeApi: (h) => DeviceApi(h, language: 'zh-TW', client: MockClient(device.call)),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  Future<void> over(WidgetTester tester, UIState s) async {
    await tester.pump(const Duration(seconds: 5)); // a snack bar's
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    s.dispose();
  }

  const hud = Rect.fromLTWH(30, 30, 2100, 1020);
  final experimental = topExpButtonRect(hud.size).center + hud.topLeft;
  final personality = topPersonalityRect(hud.size).center + hud.topLeft;
  final accel = topAccelRect(hud.size).center + hud.topLeft;

  Finder asset(String name) =>
      find.byWidgetPredicate((w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == 'assets/top/$name');

  Color? lit(WidgetTester tester, String text) {
    final box = tester.widget<Container>(find.ancestor(of: find.text(text), matching: find.byType(Container)).first);
    return (box.decoration! as BoxDecoration).color;
  }

  bool framed(WidgetTester tester, String text) {
    final box = tester.widget<Container>(find.ancestor(of: find.text(text), matching: find.byType(Container)).first);
    return (box.decoration! as BoxDecoration).border != null;
  }

  test('what was tapped is shown until the device has it, or for a moment', () {
    final t = Tapped<int>();
    expect(t.show(1, 0), 1);
    t.set(2, 10);
    expect(t.pending, isTrue);
    expect(t.show(1, 11.9), 2);
    expect(t.show(2, 11.95), 2); // the device has it
    expect(t.pending, isFalse);
    expect(t.show(1, 11.96), 1); // changed on the device since
    t.set(2, 20);
    expect(t.show(1, 22), 1); // it didn't take it
    t.set(2, 30);
    t.clear();
    expect(t.show(1, 30), 1);
    final first = t.set(2, 40);
    final second = t.set(0, 40.1); // before the device took the first
    expect([t.isLast(first), t.isLast(second)], [false, true]);
  });

  test('the road level from the device, none from one without it or once it stops', () {
    final s = UIState();
    final adapter = CerealAdapter();
    adapter.apply(s, jsonEncode({'type': 'liveMapDataTOP', 'data': {'roadLevel': 'elevated', 'roadLevelChosen': true}}));
    expect(s.top.shownRoadLevel(), roadLevelElevated);
    expect(s.top.shownRoadLevelChosen(), isTrue);
    adapter.apply(s, jsonEncode({'type': 'liveMapDataTOP', 'data': {'roadName': 'x'}}));
    expect(s.top.shownRoadLevel(), roadLevelNone);
    expect(s.top.shownRoadLevelChosen(), isFalse);
    s.top.applyLiveMapDataTOP({'roadLevel': 'surface'}, now: 100);
    expect(s.top.shownRoadLevel(102.9), roadLevelSurface);
    expect(s.top.shownRoadLevel(103), roadLevelNone);
    s.dispose();
  });

  testWidgets('experimental mode', (tester) async {
    final s = _driving();
    await pump(tester, s);
    expect(asset('button_home.png'), findsOneWidget);
    await tester.tapAt(experimental);
    await tester.pump();
    expect(asset('experimental.png'), findsOneWidget); // at once
    await tester.pumpAndSettle();
    expect(device.told, [('/api/settings/params/ExperimentalMode', true)]);
    s.applySelfdriveState({'experimentalMode': true, 'enabled': true});
    s.notifyNow();
    await tester.pump();
    await tester.tapAt(experimental);
    await tester.pumpAndSettle();
    expect(device.told.last, ('/api/settings/params/ExperimentalMode', false));
    expect(asset('button_home.png'), findsOneWidget);
    // switched on the device meanwhile: that's shown
    s.applySelfdriveState({'experimentalMode': false, 'enabled': true});
    s.notifyNow();
    await tester.pump();
    s.applySelfdriveState({'experimentalMode': true, 'enabled': true});
    s.notifyNow();
    await tester.pump();
    expect(asset('experimental.png'), findsOneWidget);
    await over(tester, s);
  });

  testWidgets('personality: the next one each time, in order', (tester) async {
    final s = _driving();
    await pump(tester, s);
    await tester.tapAt(personality);
    await tester.pump();
    expect(find.text('積極'), findsOneWidget);
    await tester.tapAt(personality); // before the device answered
    await tester.pump();
    expect(find.text('從容'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(device.told, [('/api/settings/params/LongitudinalPersonality', 0), ('/api/settings/params/LongitudinalPersonality', 2)]);
    await over(tester, s);
  });

  testWidgets('acceleration personality: the next of the three each time, in the settings\' order', (tester) async {
    final s = _driving();
    void plan(String name) {
      s.top.applyLongitudinalPlanTOP({'accelPersonality': name});
      s.notifyNow();
    }

    await pump(tester, s);
    await tester.tapAt(accel); // no plan yet: no gauge, nothing to tap
    await tester.pumpAndSettle();
    expect(device.told, isEmpty);
    plan('normal');
    await tester.pump();
    expect(asset('accel_normal.png'), findsOneWidget);
    await tester.tapAt(accel);
    await tester.pump();
    expect(asset('accel_eco.png'), findsOneWidget); // at once
    await tester.tapAt(accel); // before the device answered
    await tester.pump();
    expect(asset('accel_sport.png'), findsOneWidget); // and around: not stock, which is them off
    await tester.pumpAndSettle();
    expect(device.told, [('/api/settings/params/AccelPersonality', 2), ('/api/settings/params/AccelPersonality', 0)]);
    plan('sport');
    await tester.pump();
    plan('eco'); // changed on the device, in the settings or with the car's drive mode button
    await tester.pump();
    expect(asset('accel_eco.png'), findsOneWidget);
    plan('stock'); // off in the settings: no gauge, nothing to tap
    await tester.pump();
    expect(asset('accel_eco.png'), findsNothing);
    await tester.tapAt(accel);
    await tester.pumpAndSettle();
    expect(device.told, hasLength(2));
    await over(tester, s);
  });

  testWidgets('elevated and surface, where there are two', (tester) async {
    final s = _driving();
    await pump(tester, s);
    expect(find.text('高架'), findsNothing);
    s.top.applyLiveMapDataTOP({'roadLevel': 'elevated'});
    s.notifyNow();
    await tester.pump();
    expect(lit(tester, '高架'), RoadLevelSwitch.taken);
    expect(lit(tester, '平面'), isNull);
    expect([framed(tester, '高架'), framed(tester, '平面')], [false, false]);
    // the higher one over the lower one, over the personality icon and right of the middle
    expect(tester.getCenter(find.text('高架')).dy, lessThan(tester.getCenter(find.text('平面')).dy));
    expect(tester.getBottomLeft(find.byType(RoadLevelSwitch)).dy, lessThan(personality.dy - 61));
    expect(tester.getTopLeft(find.byType(RoadLevelSwitch)).dy, greaterThan(30 + 456)); // under the navigation card
    await tester.tap(find.text('平面'));
    await tester.pump();
    expect(lit(tester, '平面'), RoadLevelSwitch.chosenColor); // at once
    expect(lit(tester, '高架'), isNull);
    await tester.pumpAndSettle();
    expect(device.told, [('/api/road_level', 'surface')]);
    s.top.applyLiveMapDataTOP({'roadLevel': 'surface', 'roadLevelChosen': true});
    s.notifyNow();
    await tester.pump();
    expect(lit(tester, '平面'), RoadLevelSwitch.chosenColor);
    s.top.applyLiveMapDataTOP({'roadLevel': 'either'}); // not known which
    s.notifyNow();
    await tester.pump();
    expect([lit(tester, '高架'), lit(tester, '平面')], [null, null]);
    expect([framed(tester, '高架'), framed(tester, '平面')], [true, true]); // to be tapped, both
    await tester.tap(find.text('高架'));
    await tester.pumpAndSettle();
    expect(device.told.last, ('/api/road_level', 'elevated'));
    s.top.applyLiveMapDataTOP({'roadLevel': 'none'});
    s.notifyNow();
    await tester.pump();
    expect(find.text('高架'), findsNothing);
    await over(tester, s);
  });

  test('elevated and surface cover nothing, on any screen', () {
    for (final (width, height) in [(844.0, 390.0), (1280.0, 480.0), (1920.0, 1080.0), (1024.0, 768.0)]) {
      final size = Size(width * 1080 / height - 60, 1020);
      final card = topNavCardRect(size, 330); // three digits of OpFont's
      expect(topRoadLevelRect(size).overlaps(topPersonalityRect(size)), isFalse);
      expect(topRoadLevelRect(size).overlaps(topAccelRect(size)), isFalse);
      expect(topAccelRect(size).left, greaterThan(size.width / 2));
      for (final alertSize in [0, 1]) {
        final box = topRoadLevelRect(size, alertSize: alertSize);
        expect(box.overlaps(card), isFalse, reason: '$width x $height, alert $alertSize');
        expect(box.right, lessThanOrEqualTo(size.width));
      }
      expect(topRoadLevelRect(size, alertSize: 1).bottom, lessThan(alertBoxTop(1, size.height)));
    }
  });

  testWidgets('the pairing code at the first tap', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final s = _driving();
    await pump(tester, s);
    await tester.tapAt(experimental);
    await tester.pumpAndSettle();
    expect(find.text('輸入配對碼'), findsOneWidget);
    await tester.tap(find.text('取消')); // given up: as it was
    await tester.pumpAndSettle();
    expect(device.told, isEmpty);
    expect(asset('button_home.png'), findsOneWidget);
    await tester.tapAt(experimental);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(device.told, [('/api/settings/params/ExperimentalMode', true)]);
    expect(asset('experimental.png'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('opview_pairing_abc123'), '123456');
    // the device's code changed: asked again, and sent then
    device.code = '654321';
    await tester.tapAt(personality);
    await tester.pumpAndSettle();
    expect(find.text('輸入配對碼'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '654321');
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(device.told.last, ('/api/settings/params/LongitudinalPersonality', 0));
    await over(tester, s);
  });

  testWidgets('refused, or no answer: said, and as it was', (tester) async {
    final s = _driving();
    await pump(tester, s);
    device.refusal = _reply({'error': '需要 openpilot 縱向控制'}, 409);
    await tester.tapAt(experimental);
    await tester.pumpAndSettle();
    expect(find.text('需要 openpilot 縱向控制'), findsOneWidget);
    expect(asset('button_home.png'), findsOneWidget);
    device.reachable = false;
    await tester.tapAt(personality);
    await tester.pumpAndSettle();
    expect(find.text('連不到裝置'), findsOneWidget);
    // and again once it's back
    device
      ..reachable = true
      ..refusal = null;
    await tester.tapAt(personality);
    await tester.pumpAndSettle();
    expect(device.told, [('/api/settings/params/LongitudinalPersonality', 0)]);
    await over(tester, s);
  });

  testWidgets('nothing to tap while not connected, on another device, or under an alert', (tester) async {
    final s = _driving(level: 'elevated');
    await pump(tester, s);
    expect(find.byType(RoadLevelSwitch), findsOneWidget);
    for (final change in <void Function()>[
      () => s.isConnected = false,
      () => s.top.isTop = false,
      () => s.alertSize = 3,
    ]) {
      s
        ..isConnected = true
        ..alertSize = 0;
      s.top.isTop = true;
      change();
      s.notifyNow();
      await tester.pump();
      expect(find.byType(RoadLevelSwitch), findsNothing);
      await tester.tapAt(experimental);
    }
    s
      ..isConnected = true
      ..alertSize = 2;
    s.top.isTop = true;
    s.notifyNow();
    await tester.pump();
    expect(find.byType(RoadLevelSwitch), findsNothing); // it would cover a mid one
    s
      ..alertSize = 1 // the personality icon isn't drawn under it
      ..notifyNow();
    await tester.pump();
    expect(find.byType(RoadLevelSwitch), findsOneWidget);
    await tester.tapAt(personality);
    await tester.pumpAndSettle();
    expect(device.told, isEmpty);
    await over(tester, s);
  });

  testWidgets('without a device: as it was', (tester) async {
    final s = _driving();
    await pump(tester, s, host: null);
    await tester.tapAt(experimental);
    await tester.pumpAndSettle();
    expect(asset('button_home.png'), findsOneWidget);
    await over(tester, s);
  });
}
