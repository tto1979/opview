// the app around the live view: the menu and pairing buttons, one page and one dialog of each at a time

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/app.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/services/share_receiver.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/orientation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_connection.dart';

const _host = 'comma.local';
const _init = {
  'isOffroad': true,
  'top': {'api': 1, 'pairing': true, 'dongle_id': 'abc123', 'hud': <String, Object>{}, 'stream_pairing': true},
};

void main() {
  setUp(() => T.zh = false);

  /// the app with a TOP device that needs a pairing code this phone doesn't have; [answered]: when the device answers
  /// drives & settings (and the dialog for the code), not the live view
  Future<void> run(WidgetTester tester, Future<void> Function() body,
      {bool known = true, Future<void>? answered, FakeTransport? transport, Map<String, Object> init = _init}) {
    SharedPreferences.setMockInitialValues({if (known) 'last_known_host': _host});
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = [
      SystemChannels.platform, // back to landscape
      orientationChannel,
      shareChannel,
      const MethodChannel('com.ct921.topview/wake_lock'),
    ];
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    tester.view
      ..physicalSize = const Size(844, 390)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = MockClient((req) async {
      await answered;
      if (req.url.path == '/api/init') return http.Response(jsonEncode(_init), 200);
      return http.Response(jsonEncode({'error': 'pairing code required', 'code': 'unpaired'}), 401);
    });
    return http.runWithClient(() async {
      await tester.pumpWidget(OpviewApp(
        connection: (state) => ConnectionManager(
          state,
          discovery: FakeDiscovery(),
          transport: transport ?? FakeTransport(),
          topLive: TopLive(state, client: MockClient((_) async => http.Response(jsonEncode(init), 200))),
          connectivity: const Stream.empty(),
        ),
      ));
      await _settle(tester);
      await body();
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    }, () => device);
  }

  final menu = find.widgetWithText(FilledButton, T.menu);
  final pair = find.widgetWithIcon(FilledButton, Icons.key);
  final dialog = find.byType(AlertDialog, skipOffstage: false);
  final page = find.byType(DevicePage, skipOffstage: false);

  testWidgets('the menu button tapped twice: one drives & settings page', (tester) async {
    await run(tester, known: false, () async {
      await tester.tap(menu);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
      // and again after it
      await tester.tap(find.text(T.back));
      await _settle(tester);
      expect(page, findsNothing);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
    });
  });

  testWidgets('the pairing code given up: a button asks for it again', (tester) async {
    await run(tester, () async {
      expect(dialog, findsOneWidget); // once by itself
      expect(pair, findsNothing);
      await tester.tap(find.text(T.cancel));
      await _settle(tester);
      expect(dialog, findsNothing);
      expect(pair, findsOneWidget);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(seconds: 1)); // tried again meanwhile
      }
      expect(dialog, findsNothing);
      await tester.tap(pair);
      await _settle(tester);
      expect(dialog, findsOneWidget);
    });
  });

  testWidgets('another phone has the live view: said so, and a button takes it back', (tester) async {
    final transport = FakeTransport();
    final watch = find.widgetWithText(FilledButton, T.watchHere);
    const open = {'isOffroad': true, 'top': {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}}};
    await run(tester, transport: transport, init: open, () async {
      expect(transport.connects.length, 1);
      expect(watch, findsNothing);
      transport.data.add('{"type": "disconnect", "data": "Another device has connected, closing this session."}');
      await _settle(tester);
      expect(find.text(T.watchedElsewhere), findsOneWidget);
      expect(find.text('Connecting…'), findsNothing);
      expect(menu, findsOneWidget);
      expect(tester.takeException(), isNull); // the buttons fit
      await tester.tap(watch);
      await _settle(tester);
      expect(transport.connects.length, 2);
      expect(watch, findsNothing);
      expect(find.text(T.watchedElsewhere), findsNothing);
    });
  });

  testWidgets('drives & settings opened before the live view got to ask for the code: one dialog', (tester) async {
    final answered = Completer<void>();
    await run(tester, answered: answered.future, () async {
      expect(dialog, findsNothing);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
      answered.complete();
      await _settle(tester);
      expect(dialog, findsOneWidget);
    });
  });
}

/// not pumpAndSettle: a progress indicator never does
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
