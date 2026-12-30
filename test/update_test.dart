// the software update: what's asked by itself (lib/top/ui/update_prompt.dart), and its page (update_page.dart), against a device that
// answers as top/system/opview_api/update.py does

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/links.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/update_page.dart';
import 'package:opview/top/ui/update_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_github.dart';
import 'update_status_test.dart' show answer;

const _headers = {'content-type': 'application/json; charset=utf-8'};
const _init = {
  'isOffroad': true,
  'top': {'api': 1, 'pairing': true, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.'},
};

/// what the new one says once the device has restarted with it
const _new = {'version': '1.0.0.2 DEV. - 2026.12.30 (Beetle Model)', 'branch': 'TOP1002', 'commit': '1a2b3c4', 'topview': '0.2.2'};
const _nothing = {'updates': <Object>[]};

class _Device {
  Map<String, dynamic> says = answer();
  int status = 200;
  bool home = false; // it has offline mode
  Map<String, dynamic>? refuses; // a POST, with 409
  Map<String, dynamic>? Function(String path, Map body)? answers; // or by what's asked, null to take it
  bool away = false;
  final posts = <(String, Object?)>[];
  int gets = 0;
  int refused = 0; // however it was
  final others = <String>[]; // what else was asked for

  /// after so many looks at it
  final after = <int, void Function()>{};

  late final client = MockClient((req) async {
    if (away) throw http.ClientException('Connection refused');
    if (req.url.path == '/api/init') return http.Response(jsonEncode(init), 200, headers: _headers);
    if (req.url.path == '/api/home/offroad_mode') {
      final body = jsonDecode(req.body) as Map;
      posts.add((req.url.path, body));
      final refused = answers?.call(req.url.path, body);
      return http.Response(jsonEncode(refused ?? {'offroad': says['offroad']}), refused == null ? 200 : 409, headers: _headers);
    }
    if (!req.url.path.startsWith('/api/update')) {
      others.add(req.url.path);
      return http.Response(jsonEncode({'settings': [], 'routes': []}), 200, headers: _headers);
    }
    if (status != 200) refused++;
    if (status != 200) return http.Response(jsonEncode({'error': 'x', if (status == 401) 'code': 'unpaired'}), status, headers: _headers);
    if (req.method == 'POST') {
      posts.add((req.url.path, jsonDecode(req.body)));
      final refused = refuses ?? answers?.call(req.url.path, jsonDecode(req.body) as Map);
      if (refused != null) return http.Response(jsonEncode(refused), 409, headers: _headers);
    } else {
      after[++gets]?.call();
      if (away) throw http.ClientException('Connection refused');
    }
    return http.Response(jsonEncode(says), 200, headers: _headers);
  });

  Map<String, dynamic> get init => {
        ..._init,
        'top': {..._init['top'] as Map<String, dynamic>, 'home': home},
      };

  DeviceApi api() => DeviceApi('10.0.0.2', client: client)
    ..token = '123456'
    ..info = DeviceInfo.fromInit(init);
}

void main() {
  setUp(PairingStore.close);
  late _Device device;
  late FakeGitHub github; // not reached, unless a test gives it tags
  late List<String> opened; // links
  Object? awake; // the screen kept on
  var opens = true;

  setUp(() {
    T.zh = false;
    SharedPreferences.setMockInitialValues({});
    UpdatePrompts.instance.forgetLater();
    device = _Device();
    github = FakeGitHub();
    TopviewReleases.instance = github.releases();
    TopReleases.instance = github.topReleases();
    opened = [];
    opens = true;
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(linkChannel, (call) async {
      opened.add('${call.method} ${call.arguments}');
      return opens;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('com.ct921.topview/wake_lock'), (call) async => awake = call.arguments);
  });

  Future<void> settle(WidgetTester tester, [int seconds = 1]) async {
    // not pumpAndSettle: a progress indicator never does
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  group('asked by itself', () {
    late List<String> wanted;
    late bool still;
    bool? result;

    /// the device looked at, as when the app finds it
    Future<void> offer(WidgetTester tester, {String app = '0.2.1'}) async {
      result = null;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await offerUpdate(context, device.api(),
                  onUpdate: (u) => wanted.add(u.branch), stillWanted: () => still, app: app),
              child: const Text('look'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('look'));
      await settle(tester);
    }

    setUp(() {
      wanted = [];
      still = true;
    });
    final dialog = find.byType(AlertDialog);

    testWidgets('a newer TOP: now, later, or skipped', (tester) async {
      await offer(tester);
      for (final text in [T.updateFound, 'TOP 1.0.0.2', '2026-12-30 · Beetle Model · TOP1002', T.updateFrom('TOP 1.0.0.1'), T.updateHow]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text(T.updateMetered), findsNothing);
      await tester.tapAt(const Offset(5, 5)); // beside it: no answer
      await settle(tester);
      expect((dialog.evaluate().length, wanted.length, result), (0, 0, true));

      await offer(tester);
      await tester.tap(find.text(T.updateLater));
      await settle(tester);
      await offer(tester);
      expect(dialog, findsNothing);
      UpdatePrompts.instance.forgetLater(); // the app opened again
      await offer(tester);
      await tester.tap(find.text(T.updateSkip));
      await settle(tester);
      UpdatePrompts.instance.forgetLater();
      await offer(tester);
      expect(dialog, findsNothing);

      (device.says['updates'] as List).first['commit'] = 'fffffff'; // the next one
      await offer(tester);
      await tester.tap(find.text(T.updateNow));
      await settle(tester);
      expect(wanted, ['TOP1002']);
      expect((dialog.evaluate().length, opened.length), (0, 0));
    });

    testWidgets('the same version built again: said so', (tester) async {
      (device.says['updates'] as List).first.addAll({'kind': 'branch', 'branch': 'TOP1001', 'version': '1.0.0.1 DEV. - 2026.12.26'});
      await offer(tester);
      expect(find.text(T.updateAgain), findsOneWidget);
      expect(find.text(T.updateAgainHow), findsOneWidget);
      expect(find.text(T.updateFound), findsNothing);
      expect(find.text(T.updateFrom('TOP 1.0.0.1')), findsNothing);
    });

    testWidgets('iOS: the page with the topviews, there is nothing to open there', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      device.says = answer(installed: _new, more: _nothing);
      await offer(tester);
      expect(find.text(T.topviewHow), findsNothing);
      await tester.tap(find.text(T.topviewPage));
      await settle(tester);
      debugDefaultTargetPlatformOverride = null; // before the test's end, or it fails
      expect(opened, ['open https://github.com/CT921/opview/releases']);
    });

    testWidgets('waited for while the device looks', (tester) async {
      device.says = answer(more: {'checking': true, ..._nothing});
      device.after[3] = () => device.says = answer();
      await offer(tester);
      expect(dialog, findsNothing);
      await settle(tester, 5);
      expect(find.text(T.updateFound), findsOneWidget);
    });

    testWidgets('another page opened meanwhile: not over it', (tester) async {
      device.says = answer(more: {'checking': true, ..._nothing});
      device.after[2] = () => device.says = answer();
      await offer(tester);
      still = false;
      await settle(tester, 5);
      expect((dialog.evaluate().length, result), (0, false));
    });

    testWidgets('downloaded already, and a metered connection: said so', (tester) async {
      device.says = answer(more: {'metered': true});
      await offer(tester);
      expect(find.text(T.updateMetered), findsOneWidget);
      device.says = answer(more: {'metered': true, 'ready': {'version': '1.0.0.2', 'branch': 'TOP1002', 'commit': '1a2b3c4'}});
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
      await offer(tester);
      expect(find.text(T.updateReadyHow), findsOneWidget);
      expect(find.text(T.updateMetered), findsNothing);
      expect(find.text(T.updateRestart), findsOneWidget);
    });

    testWidgets('nothing to ask about', (tester) async {
      for (final (status, says, ended) in [
        (200, answer(more: {'offroad': false, ..._nothing}), true),
        (200, answer(more: _nothing), true),
        (404, answer(), true), // a TOP version before it
        (401, answer(), false),
        (500, answer(), false),
      ]) {
        device
          ..status = status
          ..says = says;
        SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456'});
        await offer(tester);
        expect((dialog.evaluate().length, result), (0, ended), reason: '$status');
        // a code the device doesn't take isn't sent every minute it's parked
        expect(await PairingStore.load('abc123'), status == 401 ? isNull : '123456', reason: '$status');
      }
    });

    testWidgets('the topview only once the device has its TOP', (tester) async {
      // a newer TOP is out: asked about that, and nothing about the phone
      device.says = answer(installed: {'topview': '0.2.2'});
      await offer(tester);
      expect(find.text(T.updateFound), findsOneWidget);
      expect(find.textContaining('topview'), findsNothing);
      await tester.tap(find.text(T.updateNow));
      await settle(tester);

      device.says = answer(installed: _new, more: _nothing);
      await offer(tester, app: '0.2.2'); // it has it already
      expect(dialog, findsNothing);
      await offer(tester, app: ''); // a local build
      expect(dialog, findsNothing);
      await offer(tester);
      expect(find.text(T.topviewOld), findsOneWidget);
      expect(find.text(T.topviewWhy('1.0.0.2', '0.2.2', '0.2.1')), findsOneWidget);
      await tester.tap(find.text(T.topviewGet('0.2.2')));
      await settle(tester);
      expect(opened, ['open https://github.com/CT921/opview/releases/download/v0.2.2/topview-0.2.2.apk']);
      await offer(tester); // being installed
      expect(dialog, findsNothing);

      UpdatePrompts.instance.forgetLater();
      device.says = answer(installed: {..._new, 'topview_out': false}, more: _nothing);
      await offer(tester); // not to be had yet
      expect(dialog, findsNothing);
      device.says = answer(installed: {..._new, 'topview_url': 'https://github.com/a/opview'}, more: _nothing);
      await offer(tester); // from somewhere else
      expect(dialog, findsNothing);
      device.says = answer(installed: _new, more: _nothing);
      await offer(tester);
      await tester.tap(find.text(T.updateSkip));
      await settle(tester);
      UpdatePrompts.instance.forgetLater();
      await offer(tester);
      expect(dialog, findsNothing);
    });

    testWidgets('a newer topview the phone found: whatever the device\'s TOP goes with', (tester) async {
      github.tags = ['v0.2.1', 'v0.3.0'];
      device.says = answer(more: {..._nothing, 'offroad': false}); // goes with 0.2.1, and with the car on
      await offer(tester);
      expect(find.text(T.topviewOld), findsOneWidget);
      expect(find.text(T.topviewNewer('0.3.0', '0.2.1')), findsOneWidget);
      await tester.tapAt(const Offset(5, 5)); // beside it: not again at once
      await settle(tester);
      await offer(tester);
      expect(dialog, findsNothing);
      UpdatePrompts.instance.forgetLater();
      still = false; // something else is open
      await offer(tester);
      expect(dialog, findsNothing);
      still = true;
      await offer(tester);
      await tester.tap(find.text(T.topviewGet('0.3.0')));
      await settle(tester);
      expect(opened, ['open https://github.com/CT921/opview/releases/download/v0.3.0/topview-0.3.0.apk']);
    });

    testWidgets('a tag the device found, whose APK isn\'t there: not asked about', (tester) async {
      github
        ..tags = ['v0.2.1', 'v0.2.2']
        ..building.add('v0.2.2');
      device.says = answer(installed: _new, more: _nothing);
      await offer(tester);
      expect((dialog.evaluate().length, result), (0, true));
      github.building.clear(); // it is now. The one for the device's TOP isn't waited for an hour
      TopviewReleases.instance = github.releases();
      await offer(tester);
      expect(find.text(T.topviewWhy('1.0.0.2', '0.2.2', '0.2.1')), findsOneWidget);
    });

    testWidgets('no browser: the link copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      opens = false;
      device.says = answer(installed: _new, more: _nothing);
      await offer(tester);
      await tester.tap(find.text(T.topviewGet('0.2.2')));
      await settle(tester);
      expect(copied, 'https://github.com/CT921/opview/releases/download/v0.2.2/topview-0.2.2.apk');
    });
  });

  group('the page', () {
    late int updated;

    Future<void> show(WidgetTester tester, {bool start = false, String app = '0.2.1', Size? size}) async {
      updated = 0;
      tester.view
        ..physicalSize = size ?? const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox()); // a dialog left open too
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: UpdateView(
              api: device.api(), start: start ? UpdateStatus.fromJson(answer()).offer : null, onUpdated: () => updated++, app: app),
        ),
      ));
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    final now = find.widgetWithText(FilledButton, T.updateNow);
    bool enabled(WidgetTester tester, Finder button) => tester.widget<ButtonStyleButton>(button).onPressed != null;

    testWidgets('downloaded, restarted, and then the topview', (tester) async {
      device.says = answer(more: {'state': 'starting'}, installed: {'topview': '0.2.2'});
      await show(tester, start: true);
      expect(device.posts.single.$1, '/api/update/start');
      expect(device.posts.single.$2, {'branch': 'TOP1002', 'commit': '1a2b3c4'});
      for (final state in ['starting', 'downloading', 'finalizing', 'restarting']) {
        device.says = answer(more: {'state': state}, installed: {'topview': '0.2.2'});
        await settle(tester, 3);
        expect(find.text(T.updateState(state)), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(now, findsNothing);
        expect(find.text(T.topviewOld), findsNothing); // not before it's done
      }
      device.away = true;
      await settle(tester, 30);
      expect(find.text(T.updateAway), findsOneWidget);
      expect(find.text(T.topviewOld), findsNothing);
      expect(updated, 0);
      // back, and still looking whether that topview is out
      device
        ..away = false
        ..says = answer(installed: {..._new, 'topview_out': false}, more: {'checking': true, ..._nothing});
      await settle(tester, 3);
      expect(find.text(T.updateDone('TOP 1.0.0.2')), findsOneWidget);
      expect(updated, 1);
      expect(find.byType(AlertDialog), findsNothing);
      device.says = answer(installed: _new, more: _nothing);
      await settle(tester, 3);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.topviewOld)), findsOneWidget);
      await tester.tap(find.text(T.updateLater));
      await settle(tester, 40);
      expect(find.byType(AlertDialog), findsNothing); // once
      expect(updated, 1);
      await tester.tap(find.widgetWithText(FilledButton, T.topviewGet('0.2.2'))); // it stays on the page
      await settle(tester);
      expect(opened.single, endsWith('/releases/download/v0.2.2/topview-0.2.2.apk'));
    });

    testWidgets('back with what it had, or failed: said so, and nothing about the topview', (tester) async {
      device.says = answer(more: {'state': 'restarting'});
      await show(tester, start: true);
      device.away = true;
      await settle(tester, 5);
      device
        ..away = false
        ..says = answer();
      await settle(tester, 3);
      expect(find.text(T.updateSame), findsOneWidget);
      expect((updated, now.evaluate().length), (0, 1));

      device.says = answer(more: {'state': 'downloading'});
      await show(tester, start: true);
      device.says = answer(more: {'failed': 'update_failed', 'error': 'fatal: no space left'});
      await settle(tester, 3);
      expect(find.text(T.updateFailed('update_failed', 'fatal: no space left')), findsOneWidget);
      expect(find.text(T.updateSame), findsNothing);
      expect(enabled(tester, now), isTrue); // again
      expect(find.byType(AlertDialog), findsNothing);

      // another one came than was confirmed: asked again, without the device's own words
      device.says = answer(more: {'state': 'downloading'});
      await show(tester, start: true);
      device.says = answer(more: {'failed': 'update_changed', 'error': 'TOP1002 ddddddd, not bbbbbbb'});
      await settle(tester, 3);
      expect(find.text(T.updateFailed('update_changed', '')), findsOneWidget);
      expect(find.textContaining('ddddddd, not'), findsNothing);
      expect(enabled(tester, now), isTrue);

      // the car was started: before it was downloaded nothing changes, after that it comes with the next boot
      final onroad = {'offroad': false, 'failed': 'update_onroad', 'target': 'TOP1002'};
      const own = {'version': '1.0.0.1 DEV.', 'branch': 'TOP1001', 'commit': 'eeeeeee'};
      const asked = {'version': '1.0.0.2 DEV.', 'branch': 'TOP1002', 'commit': 'b1513ce'};
      for (final (ready, comes) in [(null, false), (own, false), (asked, true)]) {
        device.says = answer(more: {...onroad, 'ready': ready});
        await show(tester);
        expect(find.text(T.updateFailed('update_onroad', '', withNextBoot: comes)), findsOneWidget, reason: '$ready');
        expect(find.text(T.updateFailed('update_onroad', '', withNextBoot: !comes)), findsNothing, reason: '$ready');
      }
    });

    testWidgets('chosen on the page: asked once, refused by the device', (tester) async {
      await show(tester);
      expect(find.text('2026-12-30 · Beetle Model · TOP1002'), findsOneWidget);
      await tester.tap(now);
      await settle(tester);
      expect(find.text(T.updateSkip), findsNothing); // only to be sure
      await tester.tap(find.text(T.cancel));
      await settle(tester);
      expect(device.posts, isEmpty);
      device.refuses = {'error': 'x', 'code': 'update_gone'};
      await tester.tap(now);
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.updateNow)));
      await settle(tester);
      expect(device.posts.length, 1);
      expect(find.text(T.updateError('update_gone')!), findsOneWidget);
      for (final code in ['onroad', 'update_disabled', 'update_busy', 'update_gone']) {
        expect(T.updateError(code), isNotNull, reason: code); // all of update.py's
      }
    });

    testWidgets('not while driving, turned off, a TOP before it, no answer', (tester) async {
      device.says = answer(more: {'offroad': false});
      await show(tester);
      expect(find.text(T.updateOnroad), findsOneWidget);
      expect(enabled(tester, now), isFalse);
      device.says = answer(more: {'disabled': true});
      await show(tester);
      expect(find.text(T.updateDisabled), findsOneWidget);
      expect(enabled(tester, now), isFalse);
      device.status = 404;
      await show(tester);
      expect(find.text(T.updateNeedsDevice), findsOneWidget);
      // the code was reset on the device: said once, not asked every few seconds with the old one, and there's a way on
      device
        ..status = 401
        ..gets = 0;
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456'});
      await show(tester);
      expect(await PairingStore.load('abc123'), isNull); // nor kept, if the page is left now
      expect(find.text(T.pairingWrong), findsOneWidget);
      final looks = device.refused;
      await settle(tester, 30);
      expect(device.refused, looks);
      await tester.tap(find.text(T.pairAgain));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '654321');
      device.status = 200;
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await settle(tester);
      expect(find.text(T.pairingWrong), findsNothing);
      expect(find.text(T.updateDisabled), findsOneWidget);
      device
        ..status = 200
        ..away = true;
      await show(tester);
      expect(find.text(T.networkError), findsOneWidget);
      device
        ..away = false
        ..says = answer();
      await tester.tap(find.text(T.retry));
      await settle(tester);
      expect(now, findsOneWidget);
    });

    testWidgets('the screen isn\'t kept on once the device isn\'t asked any more', (tester) async {
      device.says = answer(more: _nothing);
      await show(tester);
      expect(awake, isTrue);
      device.status = 404; // a TOP before it
      await show(tester);
      expect((find.text(T.updateNeedsDevice).evaluate().length, awake), (1, false));
      device.status = 401; // the code was reset
      await show(tester);
      expect((find.text(T.pairingWrong).evaluate().length, awake), (1, false));
      // paired again: as before
      await tester.tap(find.text(T.pairAgain));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '654321');
      device.status = 200;
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await settle(tester);
      expect(awake, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(awake, isFalse);
    });

    testWidgets('nor behind another tab, for an update that\'s under way', (tester) async {
      for (final status in [404, 401]) {
        device = _Device()..says = answer(more: {'state': 'downloading'});
        final api = device.api();
        Future<void> show(bool active) async {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: UpdateView(api: api, active: active))));
          await settle(tester);
        }

        await tester.pumpWidget(const SizedBox());
        await show(true);
        await show(false);
        expect(awake, isTrue, reason: '$status'); // it goes on
        device.status = status;
        await settle(tester, 5);
        expect(awake, isFalse, reason: '$status');
        final looks = device.refused;
        await settle(tester, 20);
        expect(device.refused, looks);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('looked for again, up to date, and what the device downloaded by itself', (tester) async {
      device.says = answer(more: _nothing);
      await show(tester);
      expect(find.text(T.updateNone), findsOneWidget);
      expect(find.text(T.updateChecked(42)), findsOneWidget);
      expect(find.text(T.topviewFits), findsOneWidget);
      device.says = answer(more: {'checking': true, ..._nothing});
      await tester.tap(find.text(T.updateCheck));
      await settle(tester);
      expect(device.posts.single.$1, '/api/update/check');
      expect(find.text(T.updateChecking), findsOneWidget);
      device.says = answer(more: {'check_failed': true, 'checked_ago': null, ..._nothing});
      await settle(tester, 3);
      expect(find.text(T.updateCheckFailed), findsOneWidget);

      // another commit than the one found: installed as it is
      device.says = answer(more: {..._nothing, 'ready': {'version': '1.0.0.2 DEV.', 'branch': 'TOP1002', 'commit': 'eeeeeee'}});
      await show(tester);
      expect(find.text(T.updateDownloaded('TOP 1.0.0.2')), findsOneWidget);
      final posts = device.posts.length;
      await tester.tap(find.widgetWithText(FilledButton, T.updateRestart));
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget); // it would restart at once: to be sure
      expect(find.text(T.updateReadyUnknown), findsNothing);
      await tester.tap(find.text(T.cancel));
      await settle(tester);
      expect(device.posts.length, posts);
      await tester.tap(find.widgetWithText(FilledButton, T.updateRestart));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, T.updateRestart).last);
      await settle(tester);
      expect(device.posts.last.$1, '/api/update/install');
      expect(device.posts.last.$2, {'branch': 'TOP1002', 'commit': 'eeeeeee'}); // the one that was shown

      // of the same version, or a development branch without one: nothing says that it's newer
      for (final version in ['1.0.0.1 DEV.', '']) {
        device.says = answer(more: {..._nothing, 'ready': {'version': version, 'branch': 'main', 'commit': 'eeeeeee'}});
        await show(tester);
        await tester.tap(find.widgetWithText(FilledButton, T.updateRestart));
        await settle(tester);
        expect(find.text(T.updateReadyUnknown), findsOneWidget, reason: version);
        await tester.tap(find.text(T.cancel));
        await settle(tester);
      }

      // an older one, that was picked on the device: not from here
      device.says = answer(more: {..._nothing, 'ready': {'version': '1.0.0.0', 'branch': 'TOP1000', 'commit': 'eeeeeee'}});
      await show(tester);
      expect(find.textContaining(T.updateOlder), findsOneWidget);
      expect(find.widgetWithText(FilledButton, T.updateRestart), findsNothing);
    });

    testWidgets('a topview that isn\'t out yet: the page with the others', (tester) async {
      device.says = answer(installed: {..._new, 'topview_out': false}, more: _nothing);
      await show(tester);
      expect(find.text(T.topviewNotOut('0.2.2')), findsOneWidget);
      await tester.tap(find.text(T.topviewPage));
      await settle(tester);
      expect(opened, ['open https://github.com/CT921/opview/releases']);
    });

    testWidgets('a topview nobody has looked for, the car on since the device was started: not said to be not out', (tester) async {
      device.says = answer(installed: {..._new, 'topview_out': false}, more: {..._nothing, 'offroad': false, 'checked_ago': null});
      await show(tester);
      expect(find.text(T.topviewNeeds('0.2.2')), findsOneWidget);
      expect(find.text(T.topviewCheckFailed), findsOneWidget);
      expect(find.text(T.topviewNotOut('0.2.2')), findsNothing);
    });

    testWidgets('a newer topview the phone found: with the car on, without the device, and looked for again', (tester) async {
      github.tags = ['v0.2.1'];
      device.says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
      await show(tester);
      expect(find.text(T.topviewNewest), findsOneWidget);
      expect(find.text(T.topviewOld), findsNothing);

      github.tags = ['v0.2.1', 'v0.3.0'];
      await tester.scrollUntilVisible(find.text(T.topviewCheck), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text(T.topviewCheck));
      await settle(tester);
      expect(find.text(T.topviewNewer('0.3.0', '0.2.1')), findsOneWidget);
      expect(find.text(T.topviewNewest), findsNothing);
      expect(find.text(T.updateChecked(0)), findsOneWidget);
      expect(device.posts, isEmpty); // the device has nothing to do with it
      await tester.tap(find.text(T.topviewGet('0.3.0')));
      await settle(tester);
      expect(opened, ['open https://github.com/CT921/opview/releases/download/v0.3.0/topview-0.3.0.apk']);

      // no internet now: what was found still is
      github.tags = null;
      await tester.tap(find.text(T.topviewCheck));
      await settle(tester);
      expect(find.text(T.topviewCheckFailed), findsOneWidget);
      expect(find.text(T.topviewGet('0.3.0')), findsOneWidget);

      device.away = true;
      await show(tester);
      expect(find.text(T.networkError), findsOneWidget);
      expect(find.text(T.topviewGet('0.3.0')), findsOneWidget);
      device
        ..away = false
        ..status = 404;
      await show(tester);
      expect(find.text(T.updateNeedsDevice), findsOneWidget);
      expect(find.text(T.topviewGet('0.3.0')), findsOneWidget);
      await show(tester, app: ''); // a local build
      expect(find.text(T.topviewCheck), findsNothing);
      expect(find.text(T.topviewGet('0.3.0')), findsNothing);
    });

    testWidgets('it fits: upright, turned, in both languages', (tester) async {
      for (final zh in [true, false]) {
        T.zh = zh;
        for (final size in const [Size(320, 640), Size(393, 873), Size(873, 393), Size(1280, 800)]) {
          for (final more in [
            {'metered': true},
            {'state': 'downloading'},
            {'failed': 'update_failed', 'error': 'fatal: unable to access \'https://github.com/CT921/openpilot.git/\': Could not resolve host'},
            {'failed': 'update_no_answer', ..._nothing},
            {'failed': 'update_changed', 'error': 'TOP1002 ddddddd, not bbbbbbb'},
            {'failed': 'update_disabled'},
            {'later': {'branch': 'TOP1002', 'commit': '1a2b3c4', 'state': 'preparing', 'percent': 50}},
            {'later': {'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2', 'state': 'waiting', 'agnos': true, 'bytes': 1040000000, 'ask': true}},
            {'later': {'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2', 'state': 'waiting', 'ready': true}},
          ]) {
            device.says = answer(more: more, installed: {'topview': '0.2.2'});
            await show(tester, size: size);
          }
          device.says = answer(more: {'metered': true});
          await show(tester, size: size);
          await tester.tap(find.widgetWithText(FilledButton, T.updateNow));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: '$size, $zh');
        }
      }
    });
  });

  group('drives & settings', () {
    /// opened with a topview that has a newer one
    Future<void> open(WidgetTester tester, {String? host = '10.0.0.2', List<String> tags = const ['v0.2.1', 'v0.3.0']}) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      tester.view
        ..physicalSize = const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      github.tags = tags;
      await tester.pumpWidget(MaterialApp(home: DevicePage(host: host, language: 'en', app: '0.2.1')));
      await settle(tester);
    }

    testWidgets('a newer topview: asked about with the car on, and with a TOP before updates', (tester) async {
      await http.runWithClient(() async {
        for (final status in [200, 404]) {
          UpdatePrompts.instance.forgetLater();
          device
            ..status = status
            ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
          await open(tester);
          expect(find.text(T.topviewNewer('0.3.0', '0.2.1')), findsOneWidget, reason: '$status');
          await tester.tap(find.text(T.updateLater));
          await settle(tester);
          expect(find.byType(AlertDialog), findsNothing);
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('once the device has looked for a newer TOP, whichever tab it is by then', (tester) async {
      await http.runWithClient(() async {
        device.says = answer(more: {'checking': true, ..._nothing});
        await open(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester, 5);
        expect(find.byType(AlertDialog), findsNothing);
        device.says = answer(more: _nothing);
        await settle(tester, 3);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.topviewNewer('0.3.0', '0.2.1'))), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('and a newer TOP there: that one first, once', (tester) async {
      await http.runWithClient(() async {
        device.says = answer(more: {'checking': true, ..._nothing});
        await open(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester, 3);
        device.says = answer();
        await settle(tester, 3);
        final dialog = find.byType(AlertDialog);
        expect(find.descendant(of: dialog, matching: find.text(T.updateFound)), findsOneWidget);
        expect(dialog, findsOneWidget);
        await tester.tap(find.text(T.updateLater));
        await settle(tester);
        expect(dialog, findsNothing); // the topview goes with it
        expect(find.text(T.topviewAfterTop('0.3.0')), findsOneWidget);
        await tester.tap(find.text(T.settings));
        await settle(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester, 3);
        expect(dialog, findsNothing);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('another page over it: once that is closed', (tester) async {
      await http.runWithClient(() async {
        device.says = answer(more: {'checking': true, ..._nothing});
        await open(tester);
        final navigator = Navigator.of(tester.element(find.byType(DevicePage)));
        unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('over it')))));
        await settle(tester, 3);
        device.says = answer();
        await settle(tester, 5);
        expect(find.byType(AlertDialog), findsNothing);
        navigator.pop();
        await settle(tester, 3);
        expect(find.text(T.updateFound), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('one that came out since: asked about with the next tab, but not over the drives', (tester) async {
      await http.runWithClient(() async {
        device.says = answer(more: _nothing);
        await open(tester, tags: ['v0.2.1']);
        expect(find.byType(AlertDialog), findsNothing);
        github.tags = ['v0.2.1', 'v0.3.0'];
        TopviewReleases.instance = github.releases(); // an hour later
        await tester.tap(find.text(T.drives));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.topviewGet('0.3.0'))), findsOneWidget);
        await tester.tap(find.text(T.updateLater));
        await settle(tester);
        await tester.tap(find.text(T.settings));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('after the question about a newer TOP, not with it', (tester) async {
      await http.runWithClient(() async {
        await open(tester);
        expect(find.text(T.updateFound), findsOneWidget);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text(T.updateSkip)); // later: with that TOP
        await settle(tester);
        expect(find.text(T.updateFound), findsNothing);
        expect(find.text(T.topviewNewer('0.3.0', '0.2.1')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        // the TOP installed: nothing over that
        UpdatePrompts.instance.forgetLater();
        await open(tester);
        device.says = answer(more: {'state': 'downloading'});
        await tester.tap(find.text(T.updateNow));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    /// as update.py and home.py answer: only what it found itself, which takes a look, and only offroad
    void asTheDevice({String? offline, bool parked = true}) => device.answers = (path, body) {
          final offroad = device.says['offroad'] == true;
          switch (path) {
            case '/api/home/offroad_mode' when body['enabled'] == true:
              if (offline != null) return {'error': 'x', 'code': offline};
              device.says = {...device.says, 'offroad': true};
            case '/api/home/offroad_mode':
              if (!parked) return {'error': 'x', 'code': 'not_parked'};
              device.says = {...device.says, 'offroad': false};
            case '/api/update/check':
              if (!offroad) return {'error': 'x', 'code': 'onroad'};
              device.says = {...device.says, 'updates': answer()['updates'], 'checked_ago': 0};
            case '/api/update/start':
              if ((device.says['updates'] as List).isEmpty) return {'error': 'x', 'code': 'update_gone'};
              if (!offroad) return {'error': 'x', 'code': 'onroad'};
              device.says = {...device.says, 'state': 'downloading', 'target': 'TOP1002', 'target_commit': '1a2b3c4'};
          }
          return null;
        };
    List<(String, Object?)> posted() => [
          for (final (path, body) in device.posts) (path.split('/').last, path.endsWith('mode') ? (body as Map)['enabled'] : null),
        ];
    const top1002 = {'TOP1002': ('1a2b3c4', '1.0.0.2 DEV. - 2026.12.30 (Beetle Model)')};

    testWidgets('a newer TOP the phone found, with the car on: offline for it, looked for there, installed', (tester) async {
      github.tops = top1002;
      device
        ..home = true
        ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
      asTheDevice();
      await http.runWithClient(() async {
        await open(tester);
        expect(find.text(T.updateFound), findsOneWidget);
        expect(find.text(T.updateOnroadHow), findsOneWidget);
        expect(device.posts, isEmpty); // nothing before the driver says yes
        await tester.tap(find.text(T.updateNow));
        await settle(tester, 3);
        expect(posted(), [('start', null), ('offroad_mode', true), ('check', null), ('start', null)]);
        expect(device.posts.last.$2, {'branch': 'TOP1002', 'commit': '1a2b3c4'});
        expect(find.text(T.updateState('downloading')), findsOneWidget);
        expect(find.text(T.updateKeepParked), findsOneWidget);
        // it fails: online again
        device.says = {...device.says, 'state': '', 'failed': 'update_failed'};
        await settle(tester, 4);
        expect(posted().last, ('offroad_mode', false));
        expect(find.text(T.updateFailed('update_failed', '')), findsOneWidget);
        expect(find.text(T.updateStillOffline), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('installed: the topview that goes with it is asked about then', (tester) async {
      github.tops = top1002;
      device
        ..home = true
        ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
      asTheDevice();
      await http.runWithClient(() async {
        await open(tester);
        await tester.tap(find.text(T.updateNow));
        await settle(tester, 3);
        final posts = device.posts.length;
        device.away = true;
        await settle(tester, 6);
        expect(find.text(T.updateAway), findsOneWidget);
        device
          ..away = false
          ..says = answer(installed: {..._new, 'topview': '0.3.0', 'topview_out': false}, more: {..._nothing, 'offroad': false});
        await settle(tester, 6);
        expect(find.text(T.updateDone('TOP 1.0.0.2')), findsOneWidget);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.topviewGet('0.3.0'))), findsOneWidget);
        expect(device.posts.length, posts); // it's online by itself
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    /// a device that gets one ready while driving
    Map<String, dynamic> next({String state = 'waiting', bool ready = false, int? percent, bool ask = false, bool offroad = false}) => answer(more: {
          'offroad': offroad,
          'later': {
            'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2 DEV. - 2026.12.30', 'state': state, 'ready': ready, 'percent': percent, //
            'agnos': ask, 'bytes': ask ? 1040000000 : null, 'ask': ask,
          },
        });

    testWidgets('got ready while driving: asked for, and how far it is', (tester) async {
      github.tops = top1002;
      device
        ..home = true
        ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null, 'later': null})
        ..answers = (path, body) {
          if (path == '/api/update/later') device.says = next(state: 'downloading', percent: 5);
          return null;
        };
      await http.runWithClient(() async {
        await open(tester);
        expect(find.text(T.updateNextBootHow), findsOneWidget);
        expect(find.text(T.updateOnroadHow), findsNothing); // no P, nothing offline
        await tester.tap(find.widgetWithText(FilledButton, T.updateNow));
        await settle(tester);
        expect(device.posts.single.$1, '/api/update/later');
        expect(device.posts.single.$2, {'branch': 'TOP1002', 'commit': '1a2b3c4'});
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text(T.nextTitle('TOP 1.0.0.2')), findsOneWidget);
        expect(find.textContaining(T.nextState('downloading', 5)), findsOneWidget);
        expect(find.widgetWithText(FilledButton, T.updateNow), findsNothing); // not offered again
        device.says = next(state: 'preparing', percent: 60);
        await settle(tester, 3);
        expect(find.textContaining(T.nextState('preparing', 60)), findsOneWidget);
        device.says = next(ready: true);
        await settle(tester, 3);
        expect(find.text(T.nextReady), findsOneWidget);
        // the topview that goes with it isn't asked about before the device has it
        await tester.tap(find.text(T.settings));
        await settle(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        // off and on again
        device.says = answer(installed: {..._new, 'topview': '0.3.0'}, more: {..._nothing, 'offroad': false, 'later': null});
        await settle(tester, 16);
        expect(find.text(T.updateDone('TOP 1.0.0.2')), findsOneWidget);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.topviewGet('0.3.0'))), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('got ready with the car off too, but one that is downloaded already only takes a restart', (tester) async {
      github.tops = top1002;
      await http.runWithClient(() async {
        for (final downloaded in [false, true]) {
          UpdatePrompts.instance.forgetLater();
          device
            ..posts.clear()
            ..says = answer(more: {
              'later': null,
              if (downloaded) 'ready': {'version': '1.0.0.2', 'branch': 'TOP1002', 'commit': '1a2b3c4'},
            });
          await open(tester);
          expect(find.text(downloaded ? T.updateReadyHow : T.updateNextBootHow), findsOneWidget);
          await tester.tap(find.text(downloaded ? T.updateRestart : T.updateNow));
          await settle(tester);
          expect(device.posts.first.$1, downloaded ? '/api/update/start' : '/api/update/later');
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('a development branch\'s commit: not while driving, which the device refuses', (tester) async {
      const development = {'kind': 'branch', 'branch': 'main-1.0.0.2', 'commit': 'ccccccc', 'version': '', 'summary': 'More', 'date': 1, 'release': false};
      await http.runWithClient(() async {
        for (final offroad in [true, false]) {
          device
            ..home = true
            ..posts.clear()
            ..says = answer(installed: {'branch': 'main-1.0.0.2'}, more: {'later': null, 'offroad': offroad, 'updates': [development]})
            ..answers = (path, body) {
              if (path == '/api/update/later') return {'error': 'not a release', 'code': 'update_gone'};
              if (path.endsWith('offroad_mode')) device.says = {...device.says, 'offroad': body['enabled']};
              if (path == '/api/update/start' && device.says['offroad'] != true) return {'error': 'x', 'code': 'onroad'};
              if (path == '/api/update/start') device.says = {...device.says, 'state': 'downloading'};
              return null;
            };
          await open(tester, tags: ['v0.2.1']);
          expect(find.byType(AlertDialog), findsNothing); // only listed
          await tester.tap(find.text(T.updateTab));
          await settle(tester);
          expect(find.text(T.updateParked), offroad ? findsNothing : findsOneWidget);
          await tester.tap(find.widgetWithText(FilledButton, T.updateNow));
          await settle(tester);
          expect(find.text(offroad ? T.updateHow : T.updateOnroadHow), findsOneWidget);
          await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.updateNow)));
          await settle(tester, 3);
          expect(posted(), offroad ? [('start', null)] : [('start', null), ('offroad_mode', true), ('start', null)]);
          expect(find.text(T.updateState('downloading')), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('ready with the car off: it restarts by itself, and is waited for', (tester) async {
      github.tops = top1002;
      device.says = next(ready: true, offroad: true);
      await http.runWithClient(() async {
        await open(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        device.says = {...next(ready: true, state: 'installing', offroad: true), 'state': 'restarting'};
        await settle(tester, 3); // seen in the seconds before it's gone
        expect(find.text(T.updateState('restarting')), findsOneWidget);
        device.away = true;
        await settle(tester, 6);
        expect(find.text(T.updateAway), findsOneWidget);
        device
          ..away = false
          ..says = answer(installed: _new, more: {..._nothing, 'later': null});
        await settle(tester, 6);
        expect(find.text(T.updateDone('TOP 1.0.0.2')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('no space on the device: said so', (tester) async {
      github.tops = top1002;
      final says = next();
      device.says = {...says, 'later': {...says['later'] as Map, 'error': 'space'}};
      await http.runWithClient(() async {
        await open(tester);
        final dialog = find.byType(AlertDialog);
        expect(find.descendant(of: dialog, matching: find.text(T.nextNoSpace)), findsOneWidget); // by itself, once
        expect(find.descendant(of: dialog, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)), findsOneWidget);
        await tester.tap(find.text(T.ok));
        await settle(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(dialog, findsNothing);
        expect(find.text(T.nextNoSpace), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('ready: right now too, and called off', (tester) async {
      github.tops = top1002;
      device
        ..home = true
        ..says = next(ready: true)
        ..answers = (path, body) {
          final offroad = device.says['offroad'] == true;
          if (path == '/api/update/start' && !offroad) return {'error': 'x', 'code': 'onroad'};
          if (path == '/api/update/start') device.says = {...next(ready: true, state: 'installing', offroad: true), 'state': 'restarting'};
          if (path.endsWith('offroad_mode')) device.says = next(ready: true, offroad: true);
          if (path == '/api/update/cancel') device.says = answer(more: {..._nothing, 'offroad': false, 'later': null});
          return null;
        };
      await http.runWithClient(() async {
        await open(tester);
        expect(find.byType(AlertDialog), findsNothing); // it's on its way
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        await tester.tap(find.widgetWithText(FilledButton, T.updateRestart));
        await settle(tester);
        expect(find.text(T.nextRestartOnroadHow), findsOneWidget);
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(T.updateRestart)));
        await settle(tester, 3);
        expect(posted(), [('start', null), ('offroad_mode', true), ('start', null)]);
        expect(find.text(T.updateState('restarting')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());

        device.says = next();
        await open(tester);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        await tester.tap(find.widgetWithText(OutlinedButton, T.cancel));
        await settle(tester);
        expect(device.posts.last.$1, '/api/update/cancel');
        expect(find.text(T.nextTitle('TOP 1.0.0.2')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('another AGNOS over a hotspot: asked about, by itself and on its page', (tester) async {
      github.tops = top1002;
      device
        ..says = next(ask: true)
        ..answers = (path, body) {
          if (path == '/api/update/later' && body['metered'] == true) device.says = next(state: 'downloading', percent: 1);
          return null;
        };
      await http.runWithClient(() async {
        await open(tester);
        final dialog = find.byType(AlertDialog);
        expect(find.descendant(of: dialog, matching: find.text(T.nextAsk(1040000000))), findsOneWidget);
        expect(T.nextAsk(1040000000), contains('1.0 GB'));
        await tester.tap(find.text(T.nextWait));
        await settle(tester);
        expect((dialog.evaluate().length, device.posts.length), (0, 0));
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(dialog, findsNothing); // not again while the app is open
        await tester.tap(find.widgetWithText(FilledButton, T.nextUseThis));
        await settle(tester);
        expect(device.posts.single.$1, '/api/update/later');
        expect(device.posts.single.$2, {'branch': 'TOP1002', 'commit': '1a2b3c4', 'metered': true});
        expect(find.textContaining(T.nextState('downloading', 1)), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('refused, or left offline: said so', (tester) async {
      github.tops = top1002;
      await http.runWithClient(() async {
        for (final (offline, parked) in [('engaged', true), (null, false)]) {
          UpdatePrompts.instance.forgetLater();
          device
            ..home = true
            ..posts.clear()
            ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
          asTheDevice(offline: offline, parked: parked);
          await open(tester);
          await tester.tap(find.text(T.updateNow));
          await settle(tester, 3);
          if (offline != null) {
            expect(find.text(T.offroadEngaged), findsOneWidget);
            expect(posted(), [('start', null), ('offroad_mode', true)]);
          } else {
            device.says = {...device.says, 'state': '', 'failed': 'update_failed'};
            await settle(tester, 4);
            expect(find.text(T.updateStillOffline), findsOneWidget);
          }
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('a TOP without offline mode, or before updates from the phone: only told', (tester) async {
      github.tops = top1002;
      await http.runWithClient(() async {
        for (final (status, why) in [(200, T.updateWhenOff), (404, T.updateNeedsDevice)]) {
          UpdatePrompts.instance.forgetLater();
          device
            ..status = status
            ..says = answer(more: {..._nothing, 'offroad': false, 'checked_ago': null});
          await open(tester);
          expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(why)), findsOneWidget, reason: '$status');
          expect(find.text(T.updateNow), findsNothing);
          await tester.tap(find.text(T.ok));
          await settle(tester);
          expect(find.byType(AlertDialog), findsNothing);
          await tester.pumpWidget(const SizedBox());
          if (status != 200) continue;
          // and asked about once the car is off
          device.says = answer(more: {..._nothing, 'checked_ago': null});
          await open(tester);
          expect(find.text(T.updateHow), findsOneWidget);
          expect(find.text(T.updateNow), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('a newer topview without a device', (tester) async {
      await http.runWithClient(() async {
        device.away = true;
        for (final host in [null, '10.0.0.2']) {
          UpdatePrompts.instance.forgetLater();
          await open(tester, host: host);
          await settle(tester, 15);
          expect(find.text(T.topviewNewer('0.3.0', '0.2.1')), findsOneWidget, reason: '$host');
          await tester.pumpWidget(const SizedBox());
        }
      }, () => device.client);
    });

    testWidgets('asked about once connected, and a tab of its own', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      tester.view
        ..physicalSize = const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: DevicePage(host: '10.0.0.2', language: 'en')));
        await settle(tester);
        expect(find.text(T.updateFound), findsOneWidget);
        await tester.tap(find.text(T.updateLater));
        await settle(tester);
        // not looked at, not asked for
        final gets = device.gets;
        await settle(tester, 40);
        expect(device.gets, gets);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(device.gets, greaterThan(gets));
        expect(find.widgetWithText(FilledButton, T.updateNow), findsOneWidget);
        // and not any more once it's left
        await tester.tap(find.text(T.settings));
        await settle(tester);
        final left = device.gets;
        await settle(tester, 40);
        expect(device.gets, left);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });

    testWidgets('said yes to: on its tab, watched from the others too, and those loaded anew once the device has it', (tester) async {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '10.0.0.2'});
      tester.view
        ..physicalSize = const Size(393, 873)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: DevicePage(host: '10.0.0.2', language: 'en')));
        await settle(tester);
        device.says = answer(more: {'state': 'downloading'});
        await tester.tap(find.text(T.updateNow));
        await settle(tester);
        expect(device.posts.single.$1, '/api/update/start');
        expect(find.text(T.updateState('downloading')), findsOneWidget);
        await tester.tap(find.text(T.settings));
        await settle(tester);
        expect(find.text(T.updateState('downloading')), findsNothing);
        device.away = true; // it restarts
        await settle(tester, 20);
        expect(find.text(T.deviceAway), findsOneWidget);
        final routes = device.others.where((p) => p == '/api/routes').length;
        device
          ..away = false
          ..says = answer(installed: {..._new, 'topview': null}, more: _nothing);
        await settle(tester, 10);
        expect(find.text(T.onlineParked), findsOneWidget);
        expect(device.others.where((p) => p == '/api/routes').length, routes + 1);
        await tester.tap(find.text(T.updateTab));
        await settle(tester);
        expect(find.text(T.updateDone('TOP 1.0.0.2')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }, () => device.client);
    });
  });

  test('a link only over https', () async {
    expect(await openLink(Uri.parse('http://example.com')), isFalse);
    expect(await openLink(Uri.parse('intent://x')), isFalse);
    expect(opened, isEmpty);
    expect(defaultTargetPlatform, TargetPlatform.android); // the APK's link is Android's
  });
}
