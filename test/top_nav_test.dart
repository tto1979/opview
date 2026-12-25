// TOP navigation: the device's /api/nav (lib/top/api/device_api.dart, lib/top/ui/nav_view.dart) and the live view's
// navigation card from navInstruction (top_state.dart, top_hud.dart, cereal_adapter.dart)

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/ui/nav_view.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200, headers: _jsonHeaders);
http.Response _err(int status, Map<String, Object> body) => http.Response(jsonEncode(body), status, headers: _jsonHeaders);

const _taipei101 = {'name': 'Taipei 101', 'address': '', 'latitude': 25.033976, 'longitude': 121.5645389};
const _home = {'name': 'Home', 'address': 'Xinyi Rd', 'latitude': 25.0, 'longitude': 121.5};

const _status = {
  'enabled': true,
  'destination': {'latitude': 25.033976, 'longitude': 121.5645389, 'name': 'Taipei 101'},
  'token': 'pk.eyJ1…stuv',
  'offline_map': {'present': true, 'size': 52428800},
  'position': {'latitude': 25.04, 'longitude': 121.51},
  'recent': [
    _taipei101,
    {'name': 'no coordinates'},
  ],
  'favorites': [_home],
};

DeviceApi _api(Future<http.Response> Function(http.Request req) handler, {String language = 'zh-TW'}) =>
    DeviceApi('10.0.0.2', language: language, client: MockClient(handler))..token = '123456';

Map<String, dynamic> _body(http.Request req) => (jsonDecode(req.body) as Map).cast<String, dynamic>();

Map<String, dynamic> _instruction({double distance = 230, String modifier = 'left'}) => {
      'maneuverPrimaryText': '忠孝東路',
      'maneuverSecondaryText': '',
      'maneuverDistance': distance,
      'maneuverModifier': modifier,
      'distanceRemaining': 4200.0,
      'timeRemaining': 600.0,
    };

void main() {
  setUp(() => T.zh = false);

  group('api', () {
    test('status', () async {
      final api = _api((req) async {
        expect(req.method, 'GET');
        expect(req.url.toString(), 'http://10.0.0.2:5001/api/nav');
        expect(req.headers[tokenHeader], '123456');
        return _ok(_status);
      });
      final s = await api.navStatus();
      expect(s.enabled, isTrue);
      expect(s.destination!.title, 'Taipei 101');
      expect(s.destination!.coordinates, '25.03398, 121.56454');
      expect(s.hasToken, isTrue);
      expect(s.token, 'pk.eyJ1…stuv');
      expect(s.offlineMap, isTrue);
      expect(s.offlineMapSize, 52428800);
      expect(s.mapdMap, isFalse);
      expect(NavStatus.fromJson({'offline_map': {'present': false, 'size': 0, 'mapd': true}}).mapdMap, isTrue);
      expect(s.recent.length, 1); // the one without coordinates is dropped
      expect(s.isFavorite(NavPlace.fromJson(_home)!), isTrue);
      expect(s.isFavorite(s.recent.first), isFalse);
      expect(api.hasNavApi, isTrue);

      final empty = NavStatus.fromJson(null);
      expect(empty.enabled || empty.hasToken || empty.offlineMap, isFalse);
      expect(empty.destination, isNull);
      expect(NavStatus.fromJson({'destination': {'latitude': 'x', 'longitude': 1}, 'recent': 'x'}).destination, isNull);
    });

    test('places', () {
      const place = NavPlace(latitude: 25.0478, longitude: 121.517);
      expect(place.title, '25.04780, 121.51700'); // no name: its coordinates
      expect(place.samePlace(const NavPlace(name: 'x', latitude: 25.0478000001, longitude: 121.517)), isTrue);
      expect(place.samePlace(const NavPlace(latitude: 25.0479, longitude: 121.517)), isFalse);
      expect(NavPlace.fromJson(place.toJson())!.samePlace(place), isTrue);
      expect(NavPlace.listFromJson([_home, 3, null, _taipei101]).map((p) => p.name), ['Home', 'Taipei 101']);
    });

    test('search, in the phone language Mapbox knows', () async {
      expect(navSearchLanguage('zh-TW'), 'zh-Hant');
      expect(navSearchLanguage('zh-CN'), 'zh-Hans');
      expect(navSearchLanguage('ja'), 'ja');
      final api = _api((req) async {
        expect(req.method, 'POST');
        expect(req.url.path, '/api/nav/search');
        expect(req.headers[tokenHeader], '123456');
        expect(_body(req), {'query': '台北101', 'language': 'zh-Hant'});
        return _ok({
          'source': 'mapbox',
          'results': [_taipei101, {'name': 'bad'}],
        });
      });
      final results = await api.navSearch('台北101');
      expect(results.map((p) => p.name), ['Taipei 101']);
    });

    test('destination, favorites, token', () async {
      final requests = <String, Map<String, dynamic>>{};
      final api = _api((req) async {
        requests[req.url.path] = _body(req);
        return switch (req.url.path) {
          '/api/nav/destination' => _ok(_taipei101),
          '/api/nav/token' => _ok({'token': 'pk.eyJ1…stuv', 'verified': null}),
          _ => _ok({}),
        };
      });
      final place = NavPlace.fromJson(_taipei101)!;
      expect((await api.setNavDestination(place)).name, 'Taipei 101');
      expect(requests['/api/nav/destination'], _taipei101);
      await api.clearNavDestination();
      expect(requests['/api/nav/destination/clear'], <String, dynamic>{});
      await api.setNavFavorite(place, true);
      expect(requests['/api/nav/favorite'], {'action': 'add', ..._taipei101});
      await api.setNavFavorite(place, false);
      expect(requests['/api/nav/favorite']!['action'], 'remove');
      final saved = await api.setNavToken(' pk.eyJ1abc.defghijklmnop ');
      expect(requests['/api/nav/token'], {'token': 'pk.eyJ1abc.defghijklmnop'});
      expect(saved.token, 'pk.eyJ1…stuv');
      expect(saved.verified, isNull); // no internet on the device: kept anyway
    });

    test('refusals in the phone language', () async {
      final api = _api((req) async => _err(409, {'error': 'a Mapbox token is needed to search by name', 'code': 'needs_token'}));
      try {
        await api.navSearch('Taipei 101');
        fail('no error');
      } on ApiException catch (e) {
        expect(e.code, 'needs_token');
        expect(navErrorText(e), T.navError('needs_token'));
        T.zh = true;
        expect(navErrorText(e), contains('Mapbox 金鑰'));
      }
      // a code the app doesn't know: the device's message; no answer: can't reach the device
      expect(navErrorText(ApiException(400, 'something new', code: 'new_code')), 'something new');
      T.zh = false;
      expect(navErrorText(ApiException(0, 'timeout', code: 'timeout')), T.networkError);
      // every code the device sends has its text (top/system/opview_api/nav.py)
      for (final code in ['bad_coordinates', 'query_required', 'link_away', 'link_failed', 'link_no_map', 'link_no_place',
          'needs_token', 'token_refused', 'search_failed', 'token_format', 'token_invalid', 'favorites_full',
          'tdx_format', 'tdx_invalid', 'tdx_secret', 'tdx_refused']) {
        expect(T.navError(code), isNotNull, reason: code);
      }
    });
  });

  group('live view', () {
    test('asked from TOP devices', () {
      expect(topBridgeServices, contains('navInstruction'));
    });

    test('a route while valid navInstruction keeps coming', () {
      final top = TopState();
      expect(top.navRouting(), isFalse);
      top.applyNavInstruction(_instruction(), now: 100);
      expect(top.navRouting(100.5), isTrue);
      expect(top.navRouting(102.9), isTrue);
      expect(top.navRouting(103.1), isFalse); // navigation turned off: navd stopped
      top.applyNavInstruction({}, valid: false, now: 104); // navd without a route
      expect(top.navRouting(104), isFalse);
      expect(top.navRoad, '');
      top.applyNavInstruction({..._instruction(), 'maneuverPrimaryText': '', 'maneuverSecondaryText': '市民大道'}, now: 105);
      expect(top.navRoad, '市民大道');
    });

    test('distances and time left', () {
      final top = TopState()..applyNavInstruction(_instruction(), now: 0);
      expect(top.navDistanceText(234), '230m');
      expect(top.navDistanceText(-5), '0m');
      expect(top.navDistanceText(1520), '1.5km');
      expect(top.navRemainingText, '10 min · 4.2km');
      top.applyNavInstruction({..._instruction(), 'timeRemaining': 10.0}, now: 0);
      expect(top.navRemainingText, startsWith('1 min')); // at least a minute
      top.isMetric = false;
      expect(top.navDistanceText(100), '350ft'); // 328 ft
      expect(top.navDistanceText(1609.34), '1.0mi');
      T.zh = true;
      top.isMetric = true;
      expect(top.navDistanceText(234), '230公尺');
    });

    test('the adapter keeps navInstruction\'s valid flag', () {
      final s = UIState();
      final adapter = CerealAdapter();
      adapter.apply(s, jsonEncode({'type': 'navInstruction', 'logMonoTime': 1, 'valid': true, 'data': _instruction()}));
      expect(s.top.navRouting(), isTrue);
      expect(s.top.navManeuverDistance, 230);
      adapter.apply(s, jsonEncode({'type': 'navInstruction', 'logMonoTime': 2, 'valid': false, 'data': {}}));
      expect(s.top.navRouting(), isFalse);
      s.dispose();
    });

    test('arrows', () {
      final left = navArrowPoints('left');
      final right = navArrowPoints('right');
      expect(left, [for (final p in right) Offset(-p.dx, p.dy)]); // mirrored
      expect(navArrowPoints('sharp left'), left);
      expect(navArrowPoints('slight right'), right);
      expect(navArrowPoints(''), navArrowPoints('straight'));
      for (final m in ['left', 'right', 'straight', 'uturn']) {
        expect(navArrowPoints(m).every((p) => p.dx.abs() <= 15 && p.dy.abs() <= 15), isTrue, reason: m);
      }
    });

    Future<void> pump(WidgetTester tester, UIState s) async {
      await tester.binding.setSurfaceSize(const Size(2160, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        home: Center(child: SizedBox(width: 2100, height: 1020, child: TopHudLayer(uiState: s, scale: 1.0))),
      ));
    }

    testWidgets('the card with a route, under the experimental mode button', (tester) async {
      final s = UIState();
      applyTopHud(s, {'is_metric': true});
      s.top.applyNavInstruction(_instruction());
      await pump(tester, s);
      expect(tester.takeException(), isNull);
      expect(find.text('230m'), findsOneWidget);
      expect(find.text('忠孝東路'), findsOneWidget);
      expect(find.text('10 min · 4.2km'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NavArrowPainter), findsOneWidget);
      // right edge 30 from the layer's (at 30, 30), below the button (30 + 192)
      final card = tester.getTopLeft(find.text('230m'));
      expect(card.dx, closeTo(30 + 2100 - 30 - 470 + 150, 2));
      expect(card.dy, greaterThan(30 + 30 + 192));

      s.top.applyNavInstruction({}, valid: false);
      await pump(tester, s);
      expect(find.text('230m'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NavArrowPainter), findsNothing);
      s.dispose();
    });
  });

  group('page', () {
    Future<List<http.Request>> pumpPage(WidgetTester tester, Future<http.Response> Function(http.Request req) handler) async {
      final requests = <http.Request>[];
      final api = _api((req) async {
        requests.add(req);
        return handler(req);
      }, language: 'en');
      // tall enough for the whole list: ListView builds only what's on screen
      await tester.binding.setSurfaceSize(const Size(1000, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: NavView(api: api, onUnpaired: () {}))));
      await tester.pumpAndSettle();
      return requests;
    }

    testWidgets('state, then a search and the destination', (tester) async {
      final requests = await pumpPage(tester, (req) async => switch (req.url.path) {
            '/api/nav/search' => _ok({'source': 'link', 'results': [_home]}),
            '/api/nav/destination' => _ok(_home),
            _ => _ok(_status),
          });
      expect(find.text(T.navEnabled), findsOneWidget);
      expect(find.text('Taipei 101'), findsWidgets); // the destination, and in the recent places
      expect(find.text('pk.eyJ1…stuv'), findsOneWidget);
      expect(find.text(T.navOfflinePresent('50.0 MB')), findsOneWidget);
      expect(find.text(T.navError('needs_token')!), findsNothing); // a token is set

      await tester.enterText(find.byType(TextField), 'https://maps.app.goo.gl/abc');
      await tester.tap(find.text(T.search));
      await tester.pumpAndSettle();
      final search = requests.firstWhere((r) => r.url.path == '/api/nav/search');
      expect(_body(search)['query'], 'https://maps.app.goo.gl/abc');
      expect(find.text('Xinyi Rd'), findsWidgets); // the result (and the favorite)

      await tester.tap(find.text('Xinyi Rd').first);
      await tester.pumpAndSettle();
      final set = requests.lastWhere((r) => r.url.path == '/api/nav/destination');
      expect(_body(set)['name'], 'Home');
      expect(find.text(T.navDestinationSet('Home')), findsOneWidget);
    });

    testWidgets('a TOP version without navigation', (tester) async {
      await pumpPage(tester, (req) async => _err(404, {'error': 'not found'}));
      expect(find.text(T.navNeedsUpdate), findsOneWidget);
    });

    testWidgets('no token: what works without one', (tester) async {
      await pumpPage(tester, (req) async => _ok({..._status, 'token': ''}));
      expect(find.text(T.navError('needs_token')!), findsOneWidget);
      expect(find.text(T.navNoToken), findsOneWidget);
    });

    testWidgets('the map from mapd\'s offline maps', (tester) async {
      await pumpPage(tester, (req) async => _ok({
            ..._status,
            'offline_map': {'present': false, 'size': 0, 'mapd': true},
          }));
      expect(find.text(T.navOfflineMapd), findsOneWidget);
      expect(find.text(T.navOfflineMissing), findsNothing);
    });
  });
}
