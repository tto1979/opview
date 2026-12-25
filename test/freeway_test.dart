// the traffic ahead on Taiwan's freeways: freewayTrafficTOP on the live view (freeway.dart, top_state.dart, top_hud.dart), its switch and
// TDX key on the navigation page (device_api.dart, nav_view.dart)

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_box.dart';
import 'package:opview/top/onroad/top_controls.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/ui/nav_view.dart';

const _jam = {'kind': 'jam', 'distance': 3200.0, 'length': 6100.0, 'speed': 25.0, 'lanes': '', 'place': '桃園–中壢服務區'};
const _accident = {'kind': 'accident', 'distance': 1500.0, 'length': 0.0, 'speed': 0.0, 'lanes': '1,2', 'place': ''};

List<List<String>> _words(List<Map<String, dynamic>> items, {bool metric = true}) {
  final top = TopState()..isMetric = metric;
  top.applyFreewayTrafficTOP({'items': items}, now: 10);
  return [for (final line in top.shownFreeway(10)) line.words];
}

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  setUp(() => T.zh = false);

  group('what it says', () {
    test('as on the device', () {
      expect(_words([_jam]), [['3.2km', 'Jam', '25km/h', '6.1km long']]);
      expect(_words([_accident]), [['1.5km', 'Accident', 'inside 2 lanes', '']]);
      expect(_words([{..._jam, 'distance': 0}]), [['', 'Jam', '6.1km more', '']]); // in it
      expect(_words([{..._jam, 'length': 900}]), [['3.2km', 'Jam', '25km/h', '']]);
      expect(_words([{'kind': 'roadwork', 'distance': 0, 'length': 800, 'lanes': '3,RS'}]), [['', 'Roadworks', '800m more', 'lane 3']]);
      expect(_words([_jam], metric: false), [['2.0mi', 'Jam', '16mph', '3.8mi long']]);
      T.zh = true;
      expect(_words([_jam, _accident]), [['1.5公里', '事故', '內側2車道', ''], ['3.2公里', '壅塞', '25km/h', '長6.1公里']]);
      expect(_words([{'kind': 'exitJam', 'distance': 2600, 'place': '林口'}]), [['2.6公里', '林口出口壅塞', '', '']]);
    });

    test('lanes', () {
      for (final (lanes, text) in [('1', 'inside lane'), ('2', 'lane 2'), ('2,3,RS', 'lanes 2,3'), ('LS,1', 'inside lane'), ('RS', 'shoulder'), ('', ''), ('all', '')]) {
        expect(freewayLanes(lanes), text, reason: lanes);
      }
    });

    test('two, the most important, the nearest on top', () {
      final lines = _words([_jam, _accident, {'kind': 'roadwork', 'distance': 100}]);
      expect([for (final l in lines) l[1]], ['Accident', 'Jam']);
      expect(_words([{'kind': 'something new', 'distance': 5}, _jam]).single[1], 'Jam'); // from a newer device
    });

    test('only while valid ones keep coming', () {
      final top = TopState();
      expect(top.shownFreeway(10), isEmpty);
      top.applyFreewayTrafficTOP({'items': [_jam]}, now: 10);
      expect(top.shownFreeway(14.9), hasLength(1));
      expect(top.shownFreeway(15.1), isEmpty); // the setting turned off
      top.applyFreewayTrafficTOP({'items': [_jam]}, valid: false, now: 20);
      expect(top.shownFreeway(20), isEmpty);
      for (final junk in [<String, dynamic>{}, {'items': null}, {'items': 'x'}, {'items': [3, null]}]) {
        top.applyFreewayTrafficTOP(junk, now: 30);
        expect(top.shownFreeway(30), isEmpty, reason: '$junk');
      }
    });

    test('asked from TOP devices, through the adapter', () {
      expect(topBridgeServices, contains('freewayTrafficTOP'));
      final s = UIState()..top.isTop = true;
      final adapter = CerealAdapter();
      adapter.apply(s, jsonEncode({'type': 'freewayTrafficTOP', 'logMonoTime': 1, 'valid': true, 'data': {'items': [_jam]}}));
      expect(s.top.shownFreeway(), hasLength(1));
      adapter.apply(s, jsonEncode({'type': 'freewayTrafficTOP', 'logMonoTime': 2, 'valid': false, 'data': {'items': [_jam]}}));
      expect(s.top.shownFreeway(), isEmpty);
    });
  });

  group('drawing', () {
    // phones, a 4:3 tablet, a wide head unit
    const screens = [Size(844, 390), Size(1024, 768), Size(1280, 480), Size(1920, 1080)];

    Future<Rect> pump(WidgetTester tester, Size size, UIState s) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TopHudLayer(uiState: s, scale: size.height / 1080))));
      return find.byType(FreewayBox).evaluate().isEmpty ? Rect.zero : tester.getRect(find.byType(FreewayBox));
    }

    testWidgets('clear of the rest, on any screen', (tester) async {
      T.zh = true;
      for (final size in screens) {
        final s = UIState()..top.isTop = true;
        s.top.applyFreewayTrafficTOP({'items': [_jam, {..._accident, 'lanes': '2,3,4'}]});
        final box = await pump(tester, size, s);
        final scale = size.height / 1080;
        final hud = Size(size.width / scale, 1080);
        Rect scaled(Rect r) => Rect.fromLTRB(r.left * scale, r.top * scale, r.right * scale, r.bottom * scale);
        expect(box.width, greaterThan(300 * scale), reason: '$size');
        expect(box.left, closeTo(60 * scale, 0.1));
        expect(box.right, lessThanOrEqualTo(scaled(topAccelRect(hud)).left), reason: '$size');
        expect(box.bottom, lessThanOrEqualTo(size.height));
        for (final other in [topPersonalityRect(hud), topRoadLevelRect(hud), topNavCardRect(hud, 330), const Rect.fromLTWH(280, 45, 200, 384)]) {
          expect(box.overlaps(scaled(other)), isFalse, reason: '$size $other');
        }
        expect(box.top, greaterThan((1080 + 142) / 2 * scale)); // the blind spot animation's bottom, and the stop-and-go reminder's
        expect(tester.takeException(), isNull);
        expect(find.text('壅塞'), findsOneWidget);
        expect(find.text('3.2公里'), findsOneWidget);
      }
    });

    testWidgets('what there\'s no room for is left out, not how far and what', (tester) async {
      T.zh = true;
      for (final (width, shown) in [(1400.0, 4), (900.0, 3), (500.0, 2), (120.0, 2)]) {
        await tester.pumpWidget(MaterialApp(
            home: Align(
                alignment: Alignment.topLeft,
                child: FreewayBox(lines: const [FreewayLine('12.4公里', '壅塞', '25km/h', '長12.3公里')], scale: 1, maxWidth: width))));
        expect(find.byType(Text), findsNWidgets(shown), reason: '$width');
        expect(tester.getSize(find.byType(FreewayBox)).width, lessThanOrEqualTo(width));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('not under an alert, nor without any', (tester) async {
      final s = UIState()..top.isTop = true;
      expect(await pump(tester, screens.last, s), Rect.zero);
      s.top.applyFreewayTrafficTOP({'items': [_jam]});
      expect(await pump(tester, screens.last, s), isNot(Rect.zero));
      s.alertSize = 1;
      expect(await pump(tester, screens.last, s), Rect.zero);
    });
  });

  group('navigation page', () {
    Map<String, dynamic> status({bool available = true, bool enabled = false, bool key = false}) => {
          'enabled': true,
          'token': '',
          'offline_map': {'present': false, 'size': 0},
          'recent': <Object>[],
          'favorites': <Object>[],
          'freeway': {'available': available, 'enabled': enabled, 'tdx_key': key},
        };

    test('status', () {
      final s = NavStatus.fromJson(status(enabled: true, key: true));
      expect((s.freewayAvailable, s.freewayEnabled, s.hasTdxKey), (true, true, true));
      final old = NavStatus.fromJson({'enabled': true}); // a TOP version before it
      expect((old.freewayAvailable, old.freewayEnabled, old.hasTdxKey), (false, false, false));
    });

    Future<List<(String, Object?)>> pump(WidgetTester tester, Map<String, dynamic> state, {http.Response Function(Map<String, dynamic>)? onKey}) async {
      tester.view.physicalSize = const Size(500, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final asked = <(String, Object?)>[];
      final api = DeviceApi('10.0.0.2',
          language: 'zh-TW',
          client: MockClient((req) async {
            if (req.method == 'GET') return _ok(state);
            final body = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            asked.add((req.url.path, body));
            if (req.url.path == '/api/nav/freeway') (state['freeway'] as Map)['enabled'] = body['enabled'];
            if (req.url.path == '/api/nav/tdx_key') {
              final refused = onKey?.call(body);
              if (refused != null && refused.statusCode != 200) return refused;
              (state['freeway'] as Map)['tdx_key'] = body['client_id'] != '';
              return refused ?? _ok({'tdx_key': true, 'verified': true});
            }
            return _ok({'enabled': body['enabled'] ?? true});
          }))
        ..token = '123456';
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: NavView(api: api, onUnpaired: () {}))));
      await tester.pumpAndSettle();
      return asked;
    }

    testWidgets('only with Taiwan\'s maps', (tester) async {
      await pump(tester, status(available: false, enabled: true));
      expect(find.text(T.freewayEnabled), findsNothing);
      expect(find.text(T.tdxNone), findsNothing);
    });

    testWidgets('the key only with it on', (tester) async {
      final asked = await pump(tester, status());
      expect(find.text(T.tdxNone), findsNothing);
      expect(find.text(T.dropReminder), findsNothing);
      await tester.tap(find.text(T.freewayEnabled));
      await tester.pumpAndSettle();
      expect(asked.single.$1, '/api/nav/freeway');
      expect(asked.single.$2, {'enabled': true});
      expect(find.text(T.tdxNone), findsOneWidget);
      expect(find.text(T.dropReminder), findsOneWidget); // and what this phone tells of it
      expect(find.text(T.freewayVoice), findsOneWidget);
    });

    testWidgets('set, refused, removed', (tester) async {
      var verified = true;
      final asked = await pump(tester, status(enabled: true),
          onKey: (body) => body['client_secret'] == 'wrong'
              ? http.Response(jsonEncode({'error': 'TDX didn\'t take the key', 'code': 'tdx_invalid'}), 400,
                  headers: {'content-type': 'application/json; charset=utf-8'})
              : _ok({'tdx_key': true, 'verified': verified ? true : null}));
      Finder field(String label) => find.widgetWithText(TextField, label);
      final open = find.descendant(of: find.widgetWithText(ListTile, T.tdxHint), matching: find.text(T.navSetToken));
      Future<void> enter(String id, String secret) async {
        await tester.tap(open);
        await tester.pumpAndSettle();
        await tester.enterText(field('Client Id'), id);
        await tester.enterText(field('Client Secret'), secret);
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, T.navSave));
        await tester.pumpAndSettle();
      }

      await enter('user-1234', ''); // not whole: nothing sent
      expect(asked, isEmpty);
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
      await enter('user-1234', 'wrong');
      await tester.pump(const Duration(seconds: 8)); // time to read what to do about it
      expect(find.text(T.navError('tdx_invalid')!), findsOneWidget);
      expect(find.text(T.tdxNone), findsOneWidget);
      await enter(' user-1234 ', 'right ');
      expect(asked.last.$2, {'client_id': 'user-1234', 'client_secret': 'right'});
      expect(find.text(T.navTokenSaved), findsOneWidget); // at once, instead of the refusal
      expect(find.text(T.navError('tdx_invalid')!), findsNothing);
      expect(find.text(T.tdxSet), findsOneWidget);
      expect(find.textContaining('right'), findsNothing); // the key isn't shown again
      verified = false;
      ScaffoldMessenger.of(tester.element(find.byType(NavView))).clearSnackBars();
      await enter('user-1234', 'offline');
      expect(find.text(T.tdxUnverified), findsOneWidget);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.tap(find.text(T.navRemoveToken));
      await tester.pumpAndSettle();
      expect(asked.last.$2, {'client_id': '', 'client_secret': ''});
      expect(find.text(T.tdxNone), findsOneWidget);
    });
  });
}
