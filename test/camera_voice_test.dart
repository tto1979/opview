// the speed camera's words in this phone's voice (lib/top/ui/camera_voice_page.dart), against a device that answers as
// top/system/opview_api/camera_voice.py does and a phone with two such voices

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/phone_voice.dart';
import 'package:opview/top/ui/camera_voice_page.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _headers = {'content-type': 'application/json; charset=utf-8'};
const _sentences = {'ahead_500': '前方五百公尺，', 'camera': '測速照相，', 'limit_70': '限速七十公里。', 'count_1': '一。'};

class _Device {
  Map<String, Object?> says = {
    'offroad': true,
    'spoken': true,
    'voice': null,
    'incomplete': false,
    'sample': '前方五百公尺，測速照相，限速七十公里。',
    'sentences': [for (final s in _sentences.entries) {'name': s.key, 'text': s.value}],
  };
  bool has = true; // /api/init says so
  bool on = true; // its setting
  bool away = false;
  String? code; // its pairing code, null: any is taken
  (String, int, Map<String, Object?>)? refuses; // an action, and with what
  final posts = <String>[];
  final sent = <String, String>{};

  late final client = MockClient((req) async {
    if (away) throw http.ClientException('Connection refused');
    http.Response answer(Object? body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: _headers);
    final path = req.url.path;
    if (path == '/api/init') return answer(init);
    if (code != null && req.headers[tokenHeader] != code) return answer({'error': 'pairing code required', 'code': 'unpaired'}, 401);
    if (path == '/api/settings') {
      return answer({
        'settings': [
          {
            'title': 'OSM',
            'settings': [
              {'key': 'SpeedCameraVoice', 'type': 'toggle_item', 'title': 'Camera voice', 'current_value': on, 'enabled': true},
            ],
          },
        ],
      });
    }
    if (!path.startsWith('/api/camera_voice')) return answer({'routes': <Object>[], 'files': <Object>[]});
    if (req.method == 'GET') return answer(says);
    final action = path.split('/').last, body = jsonDecode(req.body) as Map;
    posts.add(action);
    if (refuses?.$1 == action) return answer(refuses!.$3, refuses!.$2);
    switch (action) {
      case 'start':
        sent.clear();
      case 'clip':
        sent['${body['name']}'] = utf8.decode(base64Decode('${body['wav']}'));
        return answer({'name': body['name'], 'seconds': 1.1});
      case 'save':
        says = {...says, 'voice': body['voice'], 'incomplete': false};
      case 'reset':
        says = {...says, 'voice': null, 'incomplete': false};
    }
    return answer(action == 'start' ? {'status': 'success'} : says);
  });

  Map<String, Object> get init => {
        'isOffroad': true,
        'top': {'api': 1, 'pairing': true, 'dongle_id': 'abc123', if (has) 'camera_voice': true},
      };

  DeviceApi api() => DeviceApi('10.0.0.2', client: client)
    ..token = '123456'
    ..info = DeviceInfo.fromInit(init);
}

void main() {
  late _Device device;
  late List<String> phone; // what it was asked
  List<String>? voices;
  var fails = 0; // sentences it doesn't speak
  var gets = true; // it has a screen for more voices

  setUp(() {
    T.zh = false;
    SharedPreferences.setMockInitialValues({});
    device = _Device();
    phone = [];
    voices = ['zh-TW-language', 'cmn-tw-x-ctc-local', 'cmn-tw-x-ctd-local'];
    gets = true;
    fails = 0;
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.ct921.topview/wake_lock'), (_) async => null);
    messenger.setMockMethodCallHandler(voiceChannel, (call) async {
      final arguments = call.arguments is Map ? call.arguments as Map : const {};
      if (call.method != 'voices') phone.add('${call.method} ${arguments['voice'] ?? ''} ${arguments['text'] ?? ''}'.trim());
      if (call.method == 'voices') return voices;
      if (call.method == 'close') return null;
      if (call.method == 'getVoices') return gets;
      if (fails > 0) {
        fails--;
        return call.method == 'listen' ? false : null;
      }
      return call.method == 'listen' ? true : Uint8List.fromList(utf8.encode('${arguments['voice']}: ${arguments['text']}'));
    });
  });

  Future<void> settle(WidgetTester tester) async {
    // not pumpAndSettle: a progress indicator never does
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(500, 1000));
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: CameraVoicePage(api: device.api())));
    await settle(tester);
  }

  bool enabled(WidgetTester tester, String text) =>
      tester.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>())).enabled;

  testWidgets('chosen, listened to, and sent', (tester) async {
    await open(tester);
    expect(find.text('TOP\'s own'), findsOneWidget);
    expect(find.text('Use TOP\'s own'), findsNothing);
    expect(find.text('Phone voice 1'), findsOneWidget);
    // the default one first, and chosen until another is
    expect(tester.getTopLeft(find.text('The default Taiwanese voice')).dy, lessThan(tester.getTopLeft(find.text('Phone voice 1')).dy));
    await tester.tap(find.text('Listen').first);
    await settle(tester);
    expect(phone, ['listen zh-TW-language 前方五百公尺，測速照相，限速七十公里。']);
    phone.clear();
    await tester.tap(find.text('Listen').last);
    await settle(tester);
    expect(phone, ['listen cmn-tw-x-ctd-local 前方五百公尺，測速照相，限速七十公里。']);
    await tester.tap(find.text('Use this voice'));
    await settle(tester);
    expect(device.posts, ['start', 'clip', 'clip', 'clip', 'clip', 'save']);
    expect(device.sent, {for (final s in _sentences.entries) s.key: 'cmn-tw-x-ctd-local: ${s.value}'});
    expect(find.textContaining('Done.'), findsOneWidget);
    expect(find.text('Phone voice 2'), findsNWidgets(2)); // the device's, and in the list
    // back to TOP's own
    await tester.tap(find.text('Use TOP\'s own'));
    await settle(tester);
    expect(find.text('TOP\'s own'), findsOneWidget);
    expect(find.textContaining('Done.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(phone.last, 'close');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a sentence the phone doesn\'t speak', (tester) async {
    fails = 1; // once: asked again
    await open(tester);
    await tester.tap(find.text('Use this voice'));
    await settle(tester);
    expect(device.posts.last, 'save');
    expect(device.sent.keys, _sentences.keys);
    device.posts.clear();
    fails = 100;
    await tester.tap(find.text('Use this voice'));
    await settle(tester);
    expect(device.posts, ['start']); // nothing changed there
    expect(find.textContaining('couldn\'t speak it'), findsOneWidget);
    expect(enabled(tester, 'Use this voice'), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('refused by the device', (tester) async {
    for (final (refused, text) in [
      (('clip', 400, {'error': 'camera: silent', 'code': 'voice_silent'}), 'couldn\'t speak it'),
      (('save', 409, {'error': 'x', 'code': 'voice_missing'}), 'interrupted'),
      (('start', 409, {'error': 'x', 'code': 'onroad'}), 'Not while driving'),
      (('save', 500, {'error': 'OSError: no space'}), 'no space'),
    ]) {
      device = _Device()..refuses = refused;
      await open(tester);
      await tester.tap(find.text('Use this voice'));
      await settle(tester);
      expect(find.textContaining(text), findsOneWidget);
      expect(find.textContaining('Done.'), findsNothing);
    }
    device.away = true;
    await tester.tap(find.text('Use this voice'));
    await settle(tester);
    expect(find.text('Can\'t reach the device'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('its pairing code was reset: said so, the old one is not kept, and there is a way on', (tester) async {
    for (final before in [true, false]) {
      SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456'});
      device = _Device()..code = before ? '654321' : '123456';
      await open(tester);
      if (!before) {
        expect(find.text(T.pairingWrong), findsNothing);
        device.code = '654321'; // with the page open
        await tester.tap(find.text('Use this voice'));
        await settle(tester);
      }
      expect(find.text(T.pairingWrong), findsOneWidget, reason: '$before');
      expect(await PairingStore.load('abc123'), isNull); // also when the page is left now
      expect(device.posts, isEmpty);
      await tester.tap(find.text(T.pairAgain));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '654321');
      await tester.tap(find.widgetWithText(FilledButton, T.ok));
      await settle(tester);
      expect(find.text(T.pairingWrong), findsNothing);
      expect(find.text(T.pairAgain), findsNothing);
      expect(await PairingStore.load('abc123'), '654321');
      await tester.tap(find.text('Use this voice'));
      await settle(tester);
      expect(find.textContaining('Done.'), findsOneWidget);
      expect(device.sent, hasLength(_sentences.length));
      PairingStore.close();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('what it says of the device', (tester) async {
    device.says = {...device.says, 'offroad': false, 'spoken': false, 'voice': 'cmn-tw-x-ctd-local'};
    await open(tester);
    expect(find.textContaining('Not while driving'), findsOneWidget);
    expect(find.textContaining('doesn\'t say anything'), findsOneWidget);
    expect(enabled(tester, 'Use this voice') || enabled(tester, 'Use TOP\'s own'), isFalse);
    expect(tester.widgetList<Icon>(find.byType(Icon)).where((i) => i.icon == Icons.radio_button_checked), hasLength(1));
    expect(find.text('Phone voice 2'), findsNWidgets(2));
    device.says = {...device.says, 'offroad': true, 'incomplete': true, 'voice': 'another'};
    await open(tester);
    expect(find.text('TOP\'s own'), findsOneWidget);
    expect(find.textContaining('send your phone\'s voice again'), findsOneWidget);
    // one sent before there was a sentence: still used, and how to have it
    device.says = {...device.says, 'incomplete': false, 'voice': 'another', 'missing': ['常有移動測速，']};
    await open(tester);
    expect(find.text('TOP\'s own'), findsNothing);
    expect(find.textContaining('TOP says 「常有移動測速」 since'), findsOneWidget);
    // those that no other sentence of that voice stands for
    expect(T.cameraVoiceMissing(['闖紅燈，', '科技執法。']), contains('「闖紅燈」「科技執法」 since'));
    expect(T.cameraVoiceMissing(['闖紅燈，', '車距，', '安全帶，', '科技執法。']), allOf(contains('「闖紅燈」「車距」「安全帶」 and 1 more'), contains('Its own voice')));
    T.zh = true;
    expect(T.cameraVoiceMissing([for (var i = 0; i < 12; i++) '闖紅燈，']), contains('等 12 句，這個聲音還沒有，那些先用內建的聲音說'));
    T.zh = false;
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a phone without such a voice, or with one it doesn\'t name', (tester) async {
    voices = [];
    await open(tester);
    expect(find.textContaining('no Taiwanese Chinese voice'), findsOneWidget);
    expect(find.text('Use this voice'), findsNothing);
    await tester.tap(find.text('Get voices'));
    await settle(tester);
    expect(phone, ['getVoices']);
    expect(find.textContaining('Speech Services'), findsNothing);
    gets = false;
    await tester.tap(find.text('Get voices'));
    await settle(tester);
    expect(find.textContaining('Speech Services'), findsOneWidget);
    voices = [''];
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('The phone\'s Taiwanese voice'), findsOneWidget);
    await tester.tap(find.text('Use this voice'));
    await settle(tester);
    expect(device.says['voice'], '');
    expect(find.text('The phone\'s Taiwanese voice'), findsNWidgets(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('not on iOS', (tester) async {
    await open(tester);
    expect(find.textContaining('Only Android'), findsOneWidget);
    expect(phone, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('under the device\'s setting, while that is on', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(900, 420));
    for (final (has, on) in [(false, true), (true, false), (true, true)]) {
      device = _Device()
        ..has = has
        ..on = on;
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: DevicePage(language: 'en', connectedApi: device.api())));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, 'OSM'));
      await settle(tester);
      expect(find.text('Camera voice'), findsOneWidget);
      expect(find.text('Use this phone\'s Taiwanese voice'), has && on ? findsOneWidget : findsNothing);
    }
    await tester.tap(find.text('Use this phone\'s Taiwanese voice'));
    await settle(tester);
    expect(find.byType(CameraVoicePage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
