// TOP: drives & settings turn upright with the phone (lib/top/ui/orientation.dart): a navigation bar at the bottom
// instead of the rail, the tabs kept as they were when the phone turns; the live view is landscape again after them

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/ui/orientation.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200, headers: _jsonHeaders);

const _topInit = {
  'isOffroad': true,
  'top': {'api': 1, 'pairing': true, 'device_type': 'tici', 'version': '0.11.3', 'dongle_id': 'abc123'},
};

// a phone's screen (2400 x 1080 at 2.75): upright and turned
const _portrait = Size(393, 873);
const _landscape = Size(873, 393);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // a plain test, as top_share_test's receiver: in a testWidgets body the channels' replies never came (fake time)
  test('drives & settings turn upright, the live view is landscape again', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final chrome = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      chrome.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    List<MethodCall> orientations() => chrome.where((c) => c.method == 'SystemChrome.setPreferredOrientations').toList();

    // Android: by the sensor (MainActivity), also with auto-rotate off
    final sensor = <String>[];
    messenger.setMockMethodCallHandler(orientationChannel, (call) async {
      sensor.add(call.method);
      return null;
    });
    await allowPortrait();
    expect(sensor, ['sensor']);
    expect(orientations(), isEmpty);

    // iOS: no such channel, SystemChrome
    messenger.setMockMethodCallHandler(orientationChannel, null);
    await allowPortrait();
    expect(orientations().last.arguments,
        ['DeviceOrientation.portraitUp', 'DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);

    await landscapeOnly();
    expect(orientations().last.arguments, ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight']);
  });

  testWidgets('the tabs at the bottom upright, the rail in landscape, nothing loaded again when the phone turns',
      (tester) async {
    final requests = <String>[];
    final api = DeviceApi('10.0.0.2', client: MockClient((req) async {
      requests.add(req.url.path);
      return switch (req.url.path) {
        '/api/routes' => _ok({'routes': []}),
        '/api/settings' => _ok({'settings': []}),
        _ => http.Response(jsonEncode({'error': 'not found'}), 404, headers: _jsonHeaders),
      };
    }))
      ..token = '123456'
      ..info = DeviceInfo.fromInit(_topInit);
    addTearDown(tester.view.reset);
    final app = MaterialApp(home: DevicePage(language: 'en', connectedApi: api));

    // the view's size, which MediaQuery (isPortrait) reads; setSurfaceSize alone left it at the default 800 x 600
    Future<void> show(Size size) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
    }

    await show(_portrait);
    expect(tester.takeException(), isNull);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect([for (final d in tester.widgetList<NavigationDestination>(find.byType(NavigationDestination))) d.label],
        [T.settings, T.nav, T.drives, T.updateTab]);
    expect(find.byType(HomeHeader), findsOneWidget); // the car's name on top
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);

    await tester.tap(find.byIcon(Icons.video_library_outlined));
    await tester.pumpAndSettle();
    expect(find.text(T.drives), findsNWidgets(2)); // the page's name on top, and its tab
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);

    await show(_landscape);
    expect(tester.takeException(), isNull);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 2); // still the drives
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);

    await show(_portrait);
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
    // each tab loaded once: turning the phone kept them (the pages' global key)
    expect(requests.where((p) => p == '/api/routes').length, 1);
    expect(requests.where((p) => p == '/api/settings').length, 1);
    expect(requests.where((p) => p == '/api/nav').length, 1);
  });
}
