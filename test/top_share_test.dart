// TOP: a place shared from Google Maps as the navigation destination (lib/top/services/share_receiver.dart,
// lib/top/ui/share_destination.dart; Android's side: ShareActivity.kt, MainActivity.kt)

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/share_receiver.dart';
import 'package:opview/top/ui/share_destination.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200, headers: _jsonHeaders);
http.Response _err(int status, Map<String, Object> body) => http.Response(jsonEncode(body), status, headers: _jsonHeaders);

const _topInit = {
  'isOffroad': false,
  'top': {'api': 1, 'pairing': true, 'device_type': 'tici', 'version': '1.0.0.0', 'dongle_id': 'abc123'},
};
const _clinic = {'name': '德儀皮膚專科診所', 'address': '', 'latitude': 25.0616845, 'longitude': 121.492598};
const _station = {'name': 'Taipei Main Station', 'address': 'Zhongzheng', 'latitude': 25.0478, 'longitude': 121.517};
const _shared = '德儀皮膚專科診所\nhttps://maps.app.goo.gl/AbC123';

Map<String, dynamic> _body(http.Request req) => (jsonDecode(req.body) as Map).cast<String, dynamic>();

void main() {
  setUp(PairingStore.close);
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => T.zh = false);

  group('receiver', () {
    const channel = MethodChannel('test/share');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('the share topview was opened with, then the ones while it runs', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'initialShare' ? '  $_shared\n' : null);
      final shared = <String>[];
      final receiver = ShareReceiver(shared.add, channel: channel);
      await receiver.start();
      expect(shared, [_shared]); // trimmed
      Future<void> fromAndroid(Object? text) async {
        await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall('shared', text)), (_) {});
      }

      await fromAndroid('https://maps.app.goo.gl/Second');
      await fromAndroid('   '); // nothing
      await fromAndroid(42); // not text
      expect(shared, [_shared, 'https://maps.app.goo.gl/Second']);
      receiver.stop();
      await fromAndroid('after stop');
      expect(shared.length, 2);
    });

    test('nothing shared, and no channel (iOS)', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      final shared = <String>[];
      await ShareReceiver(shared.add, channel: channel).start();
      messenger.setMockMethodCallHandler(channel, null); // MissingPluginException
      await ShareReceiver(shared.add, channel: channel).start();
      messenger.setMockMethodCallHandler(channel, (call) async => throw PlatformException(code: 'x'));
      await ShareReceiver(shared.add, channel: channel).start();
      expect(shared, isEmpty);
      expect(shareChannel.name, 'com.ct921.topview/share'); // MainActivity.kt's SHARE_CHANNEL
    });
  });

  group('destination', () {
    late GlobalKey<NavigatorState> navigator;
    late List<http.Request> requests;

    Future<void> pumpApp(WidgetTester tester) async {
      navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const Scaffold(body: SizedBox())));
    }

    http.Client device(http.Response Function(http.Request req) answer) {
      requests = [];
      return MockClient((req) async {
        requests.add(req);
        if (req.url.path == '/api/init') return _ok(_topInit);
        if (req.url.path == '/api/files') return _ok({'files': []});
        return answer(req);
      });
    }

    Future<void> share(WidgetTester tester, http.Client client, {String? host = '10.0.0.2', bool go = true}) async {
      final done = shareDestination(navigator.currentContext!, host: host, language: 'zh-TW', text: _shared, client: client);
      await tester.pumpAndSettle();
      if (host != null) {
        // asked first, and nothing is done until then
        expect(find.text(T.navShareAsk), findsOneWidget);
        expect(find.text(_shared), findsOneWidget);
        await tester.tap(find.text(go ? T.navShareGo : T.cancel));
        await tester.pumpAndSettle();
      }
      // the test ends with the flow: dialogs answered by then
      addTearDown(() async => done);
    }

    testWidgets('said no to: the device hears nothing of it', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      await share(tester, device((req) => _ok({})), go: false);
      expect(requests, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('the very place that was said yes to: not asked twice', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      await share(
          tester,
          device((req) => req.url.path == '/api/nav/search' ? _ok({'source': 'link', 'same_name': true, 'results': [_clinic]}) : _ok(_clinic)));
      expect(find.byType(AlertDialog), findsNothing);
      expect(_body(requests.singleWhere((r) => r.url.path == '/api/nav/destination'))['latitude'], 25.0616845);
      expect(find.text(T.navDestinationSet('德儀皮膚專科診所')), findsOneWidget);
    });

    testWidgets('found by its name, or several: shown first, whatever else is said', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      for (final found in [
        {'source': 'mapbox', 'same_name': true, 'results': [_clinic]},
        {'source': 'link', 'same_name': false, 'results': [_clinic]},
        {'source': 'link', 'same_name': 1, 'results': [_clinic]},
        {'source': 'link', 'same_name': true, 'results': [_clinic, _station]},
      ]) {
        await share(tester, device((req) => _ok(found)));
        expect(requests.where((r) => r.url.path == '/api/nav/destination'), isEmpty);
        final several = (found['results']! as List).length > 1;
        expect(find.text(several ? T.navShareChoose : T.navShareTitle), findsOneWidget, reason: '$found');
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a long text: all of it can be read, first where it leads to', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      const link = 'https://maps.app.goo.gl/Elsewhere';
      final text = 'Taipei Main Station\n${'\n \u200b\n' * 40}${[for (var i = 0; i < 60; i++) 'line $i'].join('\n')}\n$link\tby\u0007e';
      final shown = 'Taipei Main Station\n${[for (var i = 0; i < 60; i++) 'line $i'].join('\n')}\n$link bye';
      final done = shareDestination(navigator.currentContext!,
          host: '10.0.0.2',
          language: 'zh-TW',
          text: text,
          client: device((req) => _ok({'source': 'link', 'same_name': false, 'results': [_clinic]})));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final screen = tester.getRect(find.byType(Scaffold));
      expect(screen.contains(tester.getRect(find.text(link)).center), isTrue); // without scrolling
      expect(find.text(shown), findsOneWidget);
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text(shown)).bottom, lessThan(screen.bottom)); // to its end
      await tester.tap(find.text(T.navShareGo));
      await tester.pumpAndSettle();
      expect(_body(requests.singleWhere((r) => r.url.path == '/api/nav/search'))['query'], shown); // the device gets what was seen
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
      await done;
    });

    testWidgets('more than a place: not asked about', (tester) async {
      await pumpApp(tester);
      await shareDestination(navigator.currentContext!,
          host: '10.0.0.2', language: 'zh-TW', text: '${' ' * 200000}$_shared', client: device((req) => _ok({})));
      await tester.pump();
      expect(find.text(T.navShareTooLong), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(requests, isEmpty);
    });

    testWidgets('one place: confirmed, then the destination', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      final client = device((req) => switch (req.url.path) {
            '/api/nav/search' => _ok({'source': 'link', 'results': [_clinic]}),
            '/api/nav/destination' => _ok(_clinic),
            _ => _err(404, {'error': 'not found'}),
          });
      await share(tester, client);
      final search = requests.firstWhere((r) => r.url.path == '/api/nav/search');
      expect(_body(search)['query'], _shared); // the whole text: the device finds the link in it
      expect(search.headers[tokenHeader], '123456');
      expect(find.text(T.navShareTitle), findsOneWidget);
      expect(find.text('德儀皮膚專科診所'), findsOneWidget);
      expect(find.text('25.06168, 121.49260'), findsOneWidget); // no address: the coordinates
      await tester.tap(find.text(T.navShareGo));
      await tester.pumpAndSettle();
      final set = requests.singleWhere((r) => r.url.path == '/api/nav/destination');
      expect(_body(set)['latitude'], 25.0616845);
      expect(find.text(T.navDestinationSet('德儀皮膚專科診所')), findsOneWidget);
    });

    testWidgets('cancelled: no destination', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      await share(tester, device((req) => _ok({'source': 'link', 'results': [_clinic]})));
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.url.path == '/api/nav/destination'), isEmpty);
    });

    testWidgets('several places: picked', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      await share(
          tester,
          device((req) => req.url.path == '/api/nav/search'
              ? _ok({'source': 'mapbox', 'results': [_clinic, _station]})
              : _ok(_station)));
      expect(find.text(T.navShareChoose), findsOneWidget);
      await tester.tap(find.text('Taipei Main Station'));
      await tester.pumpAndSettle();
      expect(_body(requests.singleWhere((r) => r.url.path == '/api/nav/destination'))['name'], 'Taipei Main Station');
      expect(find.text(T.navDestinationSet('Taipei Main Station')), findsOneWidget);
    });

    testWidgets('refused: the reason in the phone language', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      await pumpApp(tester);
      await share(tester, device((req) => _err(409, {'error': 'a Mapbox token is needed', 'code': 'needs_token'})));
      expect(find.text(T.navError('needs_token')!), findsOneWidget);
      await share(tester, device((req) => _ok({'source': 'mapbox', 'results': []})));
      expect(find.text(T.navNoResults), findsOneWidget);
    });

    testWidgets('no device known, or not reachable', (tester) async {
      await pumpApp(tester);
      await share(tester, device((req) => _ok({})), host: null);
      expect(find.text(T.navShareNoDevice), findsOneWidget);
      expect(requests, isEmpty);
      await share(tester, MockClient((req) async => throw http.ClientException('Connection refused')));
      expect(find.text(T.navShareNoDevice), findsOneWidget);
    });

    testWidgets('no pairing code kept: asked, then kept', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpApp(tester);
      requests = [];
      final paired = MockClient((req) async {
        requests.add(req);
        if (req.url.path == '/api/init') return _ok(_topInit);
        if (req.url.path == '/api/files') {
          return req.headers[tokenHeader] == '654321' ? _ok({'files': []}) : _err(401, {'error': 'unpaired'});
        }
        return _ok({'source': 'link', 'results': [_clinic]});
      });
      await share(tester, paired);
      expect(find.byType(TextField), findsOneWidget); // the pairing dialog
      expect(find.textContaining('10.0.0.2'), findsOneWidget); // which device asks
      expect(find.textContaining('Dongle ID: abc123'), findsOneWidget);
      expect(find.text(T.unprovenDevice), findsNothing);
      await tester.enterText(find.byType(TextField), '654321');
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(find.text(T.navShareTitle), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getString('opview_pairing_abc123'), '654321');
      await tester.tap(find.text(T.cancel));
      await tester.pumpAndSettle();
    });
  });
}
