// the app's version: what flutter build is given (scripts/version_defines.sh), and where it's shown

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/home_view.dart';
import 'package:opview/top/version.dart';
import 'all_settings.dart';

const _deviceVersion = '1.0.0.0 DEV. - 2026.12.17 (Scarab Model)';

void main() {
  setUp(() => T.zh = false);

  test('the version, with the commit it was built from', () {
    expect(describeVersion('0.2.1', '1a2b3c4', '2026-12-24'), '0.2.1 (1a2b3c4, 2026-12-24)');
    expect(describeVersion('0.2.1', '', ''), '0.2.1');
    expect(describeVersion('', '', ''), T.localBuild);
  });

  test('the repository it was built from, and nothing that isn\'t one', () {
    expect([repoOf('tto1979/opview'), repoOf('CT921/opview')], ['tto1979/opview', 'CT921/opview']);
    for (final odd in ['', 'opview', 'a/b/c', '../a/b', 'a b/c', 'a/b?c', 'a/b#c', 'https://github.com/a/b', '@a/b']) {
      expect(repoOf(odd), officialRepo, reason: odd);
    }
  });

  test('flutter build is given pubspec.yaml\'s version, the commit and the repository', () async {
    final version = RegExp(r'^version: *(\S+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
    final [major, minor, patch] = [for (final n in version.split('.')) int.parse(n)];
    final result = await Process.run('bash', ['scripts/version_defines.sh']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      '${result.stdout}'.trim(),
      matches('^--dart-define=TOPVIEW_VERSION=${RegExp.escape(version)} --dart-define=TOPVIEW_COMMIT=[0-9a-f]{7,} '
          r'--dart-define=TOPVIEW_DATE=\d{4}-\d\d-\d\d --dart-define=TOPVIEW_REPO=[\w-]+/[\w.-]+ '
          '--build-number=${major * 10000 + minor * 100 + patch}\$'),
    );
    Future<String> repo(String repository) async => RegExp(r'TOPVIEW_REPO=(\S+)')
        .firstMatch('${(await Process.run('bash', ['scripts/version_defines.sh'], environment: {'GITHUB_REPOSITORY': repository})).stdout}')![1]!;
    expect([await repo('tto1979/opview'), await repo('CT921/opview'), await repo('a b/c')], ['tto1979/opview', 'CT921/opview', 'CT921/opview']);
  });

  test('two answers on the way: the one asked for last counts', () async {
    final waiting = <Completer<http.Response>>[];
    http.Response settings(String title) => http.Response(
        jsonEncode({
          'settings': [
            {
              'title': title,
              'settings': [
                {'key': 'A', 'type': 'text_item', 'title': 'A', 'current_value': 'a'},
              ],
            },
          ],
        }),
        200);
    final api = DeviceApi('10.0.0.2',
        client: MockClient((req) async =>
            req.url.path == '/api/settings' ? await (waiting..add(Completer())).last.future : http.Response('{"error": "not found"}', 404)))
      ..info = DeviceInfo.fromInit({'isOffroad': true});
    final state = DeviceState(api, onUnpaired: () {});
    addTearDown(state.dispose);
    await pumpEventQueue();
    waiting[0].complete(settings('at first'));
    await pumpEventQueue();
    expect(state.sections!.single.title, 'at first');
    final before = state.load(), after = state.load();
    await pumpEventQueue();
    waiting[2].complete(settings('after'));
    await pumpEventQueue();
    waiting[1].complete(settings('before'));
    await Future.wait([before, after]);
    expect(state.sections!.single.title, 'after');
  });

  /// the settings of a device that answered /api/init with [init]
  Future<void> show(WidgetTester tester, Map<String, dynamic> init) async {
    final api = DeviceApi('10.0.0.2', client: MockClient((_) async => http.Response(jsonEncode({'settings': []}), 200)))
      ..info = DeviceInfo.fromInit(init);
    await tester.pumpWidget(MaterialApp(home: DevicePage(language: 'en', connectedApi: api)));
    await tester.pumpAndSettle();
    // under topview's own settings
    final list = find.descendant(of: find.byType(HomeView), matching: find.byType(Scrollable)).last;
    await tester.scrollUntilVisible(find.text(appVersion), 200, scrollable: list);
    await tester.pumpAndSettle();
    expect(find.text(appVersion), findsOneWidget);
  }

  testWidgets('a volume is a slider, sent once when it\'s let go', (tester) async {
    var value = 50;
    final sent = <dynamic>[];
    final api = DeviceApi('10.0.0.2', client: MockClient((req) async {
      if (req.method == 'POST') {
        value = (jsonDecode(req.body) as Map)['value'] as int;
        sent.add(value);
      }
      final item = {
        'key': 'AlertVolume', 'type': 'spin_button_item', 'title': 'Alert Volume', 'current_value': value, 'min_val': 0, 'max_val': 100, //
        'step': 5, 'suffix': '%', 'slider': true, 'enabled': true,
      };
      return http.Response(jsonEncode({
        'settings': [
          {'title': 'TOP', 'settings': [item]},
        ],
      }), 200);
    }))
      ..info = DeviceInfo.fromInit({'isOffroad': true});
    await tester.pumpWidget(MaterialApp(home: AllSettings(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(1000, 0));
    await tester.pumpAndSettle();
    expect(sent, [100]);
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('at the end of the settings: the app\'s and the device\'s, both copied with a tap', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await show(tester, {
      'isOffroad': true,
      'top': {'api': 1, 'version': _deviceVersion},
    });
    expect(find.text(_deviceVersion), findsOneWidget);
    await tester.tap(find.text('topview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(copied, 'topview: $appVersion\n${T.deviceTop}: $_deviceVersion');
    expect(find.text(T.versionsCopied), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a device without TOP: the app\'s only', (tester) async {
    await show(tester, {'isOffroad': true});
    expect(find.text(T.deviceTop), findsNothing);
  });

  testWidgets('no device yet: on the page that asks for its IP', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DevicePage(language: 'en')));
    await tester.pumpAndSettle();
    expect(find.text('topview $appVersion'), findsOneWidget);
  });
}
