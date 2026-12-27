// the pairing code goes only to the device it was entered for: any other one on the network can say it's that one

import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/secrets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_device.dart';

final _key = 'ab' * 32, _otherKey = 'cd' * 32;
const _mine = '192.168.43.1', _other = '192.168.43.66';
final _paired = {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key};

void main() {
  group('proof', () {
    test('the same as the device makes', () {
      // top/system/tests/test_opview_pairing.py has the same one
      expect(deviceProof(_key, '0123456789abcdef' * 2, _mine), 'af59a8edb91d6917d21df83660f0c21fffe8e820cd6714c856074182ed855557');
    });

    test('a new question each time, as the device takes it', () {
      final nonces = {for (var i = 0; i < 50; i++) newNonce()};
      expect(nonces.length, 50);
      expect(nonces.every(RegExp(r'^[0-9a-f]{32}$').hasMatch), isTrue);
    });

    test('for this question, key and address only', () async {
      final nonce = newNonce();
      Future<String?> proven(String? proof, {String host = _mine, String? key, List<String> at = const []}) =>
          Answerer(host: host, nonce: nonce, proof: proof).provenWith(key ?? _key, lookup: (_) async => at);
      final right = deviceProof(_key, nonce, _mine);
      expect(await proven(right), _mine);
      expect(await proven(null), isNull);
      expect(await proven(''), isNull);
      expect(await proven(deviceProof(_key, newNonce(), _mine)), isNull); // heard before
      expect(await proven(deviceProof(_otherKey, nonce, _mine)), isNull);
      expect(await proven(right, host: _other), isNull); // the real one's, passed on
      expect(await proven(right, key: ''), isNull);
      expect(await proven(deviceProof('', nonce, _mine), key: ''), isNull); // anyone can make that
      // a name: the address it proved it at, and that's where the code goes
      expect(await proven(right, host: 'comma-x.local', at: [_other, _mine]), _mine);
      expect(await proven(right, host: 'comma-x.local', at: [_other]), isNull);
      expect(await proven(right, host: 'comma-x.local'), isNull);
    });
  });

  test('the network the phone is on, not the internet', () {
    for (final host in [
      '192.168.43.1', '10.1.2.3', '172.16.0.1', '172.31.255.1', '169.254.3.4', '127.0.0.1', '100.64.0.1', '100.127.1.1', //
      'fe80::1', 'fd12::1', '::1', 'comma-abc.local', 'comma-abc.local.', 'COMMA', 'c3x.lan', 'c3x.home.arpa', 'my_c3.home',
    ]) {
      expect(isLocalHost(host), isTrue, reason: host);
    }
    for (final host in [
      '8.8.8.8', '172.15.0.1', '172.32.0.1', '192.169.0.1', '100.63.0.1', '100.128.0.1', '11.0.0.1', '2001:db8::1', 'example.com', //
      'comma.local.example.com', 'local', '134744072', '8.8', '', '.', 'a b', 'x.local/evil', 'user@c3.local',
    ].where((h) => h != 'local')) {
      expect(isLocalHost(host), isFalse, reason: host);
    }
  });

  group('on an iPhone', () {
    late Map<String, String> keychain;
    var broken = false;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      keychain = {};
      broken = false;
      Secrets.close();
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(secretsChannel, (call) async {
        if (broken) throw PlatformException(code: '-34018');
        final key = call.arguments['key'] as String, value = call.arguments['value'] as String?;
        if (call.method == 'read') return keychain[key];
        value == null ? keychain.remove(key) : keychain[key] = value;
        return true;
      });
    });
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('in the keychain, not in what is backed up. Also what an older topview kept there', () async {
      SharedPreferences.setMockInitialValues({..._paired, 'last_known_host': _mine});
      final prefs = await SharedPreferences.getInstance();
      expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('123456', _key));
      expect((keychain, prefs.getKeys()), (_paired, {'last_known_host'}));
      await PairingStore.save('def456', '654321', keyless: Keyless.none);
      expect(await PairingStore.load('def456'), '654321');
      await PairingStore.clear('def456');
      expect(await PairingStore.load('def456'), isNull);
      expect(prefs.getKeys(), {'last_known_host'});
    });

    test('a keychain that takes nothing: known until topview is closed, never in the backup', () async {
      SharedPreferences.setMockInitialValues(_paired);
      final prefs = await SharedPreferences.getInstance();
      broken = true;
      expect(await PairingStore.load('abc123'), '123456');
      expect(await PairingStore.load('abc123'), '123456');
      expect(prefs.getKeys(), {'opview_device_key_abc123'}); // not looked at yet
      await PairingStore.clear('abc123');
      expect(await PairingStore.load('abc123'), isNull);
      await PairingStore.save('abc123', '654321');
      Secrets.close();
      expect(await PairingStore.load('abc123'), isNull);
      expect(prefs.getKeys(), isEmpty);
    });
  });

  group('the code kept', () {
    late DeviceApi api;
    late SharedPreferences prefs;

    /// asks the first of [devices], as the one found there
    Future<void> connect(List<FakeDevice> devices, {Map<String, Object>? kept, String? host}) async {
      SharedPreferences.setMockInitialValues(kept ?? _paired);
      prefs = await SharedPreferences.getInstance();
      api = DeviceApi(host ?? devices.first.address, client: MockClient(network(devices)), lookup: (_) async => [_other, _mine]);
      await api.connect();
      await api.loadPairing();
    }

    test('goes to the device it is for', () async {
      final mine = FakeDevice(_mine, key: _key);
      await connect([mine]);
      expect((api.token, api.unproven), ('123456', false));
      expect(mine.codes, isEmpty); // nothing before that
      expect(await api.pairingWorks(), isTrue);
      expect(mine.timesAsked('/api/device_key'), 0); // it has it
    });

    test('not to one that says it is that one', () async {
      for (final fake in [
        FakeDevice(_other), // an older TOP, it says
        FakeDevice(_other, key: _otherKey),
        FakeDevice(_other, key: _key, provesAt: _mine), // it asked the real one
      ]) {
        await connect([fake, FakeDevice(_mine, key: _key)]);
        expect((api.token, api.unproven), (null, true));
        expect(prefs.getString('opview_pairing_abc123'), '123456'); // the real one may be back
        await expectLater(api.checkPairing(), throwsA(isA<ApiException>())); // whatever is asked of it
        expect(fake.codes, isEmpty);
      }
    });

    test('found by name: to the address that proved it, not to the name', () async {
      final mine = FakeDevice(_mine, key: _key), other = FakeDevice(_other, key: _otherKey);
      final byName = network([mine]);
      SharedPreferences.setMockInitialValues(_paired);
      final hosts = <String>[];
      api = DeviceApi('comma-abc.local', lookup: (_) async => [_other, _mine], client: MockClient((req) {
        hosts.add(req.url.host);
        return byName(req.url.host == 'comma-abc.local' ? http.Request(req.method, req.url.replace(host: _mine)) : req);
      }));
      await api.connect();
      await api.loadPairing();
      expect(await api.pairingWorks(), isTrue);
      expect(hosts, ['comma-abc.local', _mine]);
      expect(api.downloadUrl('x').host, _mine);
      expect(other.asked, isEmpty);
    });

    test('from before its key was kept here: only once the driver says it is this device', () async {
      for (final (mine, kept) in [
        (FakeDevice(_mine, key: _key), {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key}),
        (FakeDevice(_mine), {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': 'none'}), // an older TOP
        // behind a router that changes its address: it would never prove it
        (FakeDevice(_mine, key: _key, provesAt: '10.0.0.5'), {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': 'unproven'}),
      ]) {
        await connect([mine], kept: {'opview_pairing_abc123': '123456'});
        expect((api.token, api.unproven, api.toConfirm), (null, false, '123456'));
        expect(mine.codes, isEmpty);
        api.token = api.toConfirm; // confirmed
        expect(await api.pairingWorks(), isTrue);
        await api.keepPairing();
        expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, kept);
        await connect([mine], kept: kept);
        expect((api.token, api.unproven, api.toConfirm), ('123456', false, null)); // not asked again
      }
    });

    test('its key not to be had just now: asked again another time', () async {
      final mine = FakeDevice(_mine, key: _key);
      final answers = network([mine]);
      var failing = 1;
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      for (final (failures, kept) in [(1, true), (2, false)]) {
        failing = failures;
        api = DeviceApi(_mine, lookup: (_) async => const [], client: MockClient((req) async {
          if (req.url.path == '/api/device_key' && failing-- > 0) throw http.ClientException('reset');
          return answers(req);
        }));
        await api.connect();
        api.token = '123456';
        await api.keepPairing();
        expect(prefs.getString('opview_device_key_abc123'), kept ? _key : null);
        expect(prefs.getString('opview_keyless_abc123'), isNull);
        await api.loadPairing();
        expect((api.token, api.toConfirm), kept ? ('123456', null) : (null, '123456'));
      }
    });

    test('paired again after the code was reset, or with an older TOP', () async {
      for (final (now, key) in [(FakeDevice(_mine, code: '654321', key: _otherKey), _otherKey), (FakeDevice(_mine, code: '654321'), null)]) {
        await connect([now]);
        expect((api.token, api.unproven), (null, true));
        api.token = '654321'; // the driver entered it
        expect(await api.pairingWorks(), isTrue);
        await api.keepPairing();
        expect(api.unproven, isFalse);
        expect(prefs.getString('opview_pairing_abc123'), '654321');
        expect(prefs.getString('opview_device_key_abc123'), key);
        // and the next time it's as with any other
        await connect([now], kept: {for (final k in prefs.getKeys()) k: prefs.get(k)!});
        expect((api.token, api.unproven), ('654321', false));
      }
    });

    test('cleared: the device still has to prove it', () async {
      await connect([FakeDevice(_other)]);
      await PairingStore.clear('abc123');
      await api.loadPairing();
      expect((api.token, api.unproven), (null, true));
    });

    test('not asked of an address on the internet', () async {
      var asked = false;
      final away = DeviceApi('8.8.8.8', client: MockClient((_) async {
        asked = true;
        return http.Response('{}', 200);
      }));
      await expectLater(away.connect(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_local')));
      expect(asked, isFalse);
    });
  });

  group('an answer of any size and shape', () {
    DeviceApi device(Object? body, {int status = 200}) => DeviceApi('10.0.0.2',
        client: MockClient((_) async => http.Response(body is String ? body : jsonEncode(body), status, headers: {'content-type': 'application/json'})));

    /// everything that's read: each says what's wrong, or makes something of it. No other error, and not nothing at all
    Future<int> askAll(Object? body) async {
      final api = device(body);
      final calls = <Future<Object?> Function()>[
        api.settings, api.routes, api.navStatus, () => api.navFind('x'), api.updateStatus, api.checkUpdate, api.cameraVoice, //
        () => api.segmentFiles(const Segment(name: 'x', index: 0)), () => api.setNavDestination(const NavPlace(latitude: 1, longitude: 2)),
        api.connect,
      ];
      var refused = 0;
      for (final call in calls) {
        try {
          await call();
        } on ApiException {
          refused++;
        }
      }
      return refused;
    }

    test('malformed: said so, or left out, never a page that waits for ever', () async {
      const odd = <Object?>[null, 5, -1.5, 'x', true, [1, 'x', null, <Object>[]], {'x': 1}];
      for (final v in odd) {
        await askAll(v);
        await askAll({'settings': v, 'routes': v, 'files': v, 'results': v, 'updates': v, 'installed': v, 'ready': v, 'offline_map': v, 'freeway': v,
          'recent': v, 'destination': v, 'sentences': v, 'voice': v, 'checked_ago': v, 'top': v, 'isOffroad': v});
        await askAll({
          'settings': [{'title': v, 'settings': v}, {'settings': [{'key': v, 'type': v, 'title': v, 'options': v, 'min_val': v, 'max_val': v, 'step': v, 'current_value': v, 'enabled': v}]}],
          'routes': [{'route': v, 'start': v, 'start_time': v, 'duration': v, 'size': v, 'segments': v}, {'segments': [{'name': v, 'index': v, 'size': v, 'files': v}, {'files': {'qcamera.ts': v}}]}],
          'files': [{'name': v, 'is_dir': v, 'size': v, 'mtime': v}, {'name': 'a--99999999999999999999', 'is_dir': true}],
          'updates': [{'date': v, 'version': v, 'branch': v}],
          'offline_map': {'size': v, 'present': v},
          'top': {'dongle_id': v, 'proof': v, 'hud': v},
        });
      }
      for (final text in ['', 'x', '{', '[1', '<html>', '{"checked_ago": 1e999, "updates": [{"date": 1e999}], "routes": [{"start_time": 1e999, "size": 1e999}]}']) {
        await askAll(text);
      }
      await expectLater(device('<html>').settings(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'bad_answer')));
    });

    test('longer than any answer of the device: not read to its end', () async {
      var sent = 0;
      Stream<List<int>> endless() async* {
        while (true) {
          sent += 1 << 20;
          yield List.filled(1 << 20, 0x20);
        }
      }

      final api = DeviceApi('10.0.0.2', client: MockClient.streaming((request, body) async => http.StreamedResponse(endless(), 200)));
      await expectLater(api.settings(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'bad_answer')));
      expect(sent, lessThan(32 << 20));
      sent = 0;
      await expectLater(api.connect(), throwsA(isA<ApiException>()));
      expect(sent, lessThan(8 << 20));
    });

    test('a setting with a range that makes no sense', () {
      SettingItem item(Object? min, Object? max, [Object? step]) =>
          SettingItem.fromJson({'key': 'x', 'type': 'spin_button_item', 'min_val': min, 'max_val': max, 'step': step, 'current_value': 5});
      expect(item(0, 100).hasRange, isTrue);
      for (final (min, max) in [(5, 5), (10, 0), (null, null), ('a', 'b'), (double.infinity, 1), (double.nan, 1)]) {
        expect(item(min, max).hasRange, isFalse, reason: '$min to $max');
      }
      expect(item(-1e300, 1e300).maxVal, 1e9);
      for (final step in [0, -1, null, 'x', double.nan]) {
        expect(item(0, 10, step).step, 1, reason: '$step');
      }
    });

    test('whether a setting can be changed: only a yes is one, and the pairing toggles are not turned off here', () {
      SettingItem item(String key, Object? value, Object? enabled) =>
          SettingItem.fromJson({'key': key, 'type': 'toggle_item', 'current_value': value, if (enabled != null) 'enabled': enabled});
      expect(item('NNFF', true, true).enabled, isTrue);
      expect(item('NNFF', true, null).enabled, isTrue); // dashy
      for (final no in [false, 0, 1, 'true', 'false', <Object>[]]) {
        expect(item('NNFF', true, no).enabled, isFalse, reason: '$no');
      }
      for (final key in ['OpviewStreamPairing', 'FleetManagerPairing']) {
        final on = item(key, true, true); // from a TOP version that would take it
        expect(on.enabled, isFalse);
        expect(on.disabledReason, isNotEmpty);
        expect(item(key, false, true).enabled, isTrue); // on again: yes
      }
    });

    test('sent on to another place: not followed, the code would go along', () async {
      final elsewhere = await HttpServer.bind('127.0.0.1', 0), device = await HttpServer.bind('127.0.0.1', 0);
      var asked = 0;
      elsewhere.listen((r) {
        asked++;
        r.response
          ..write('{}')
          ..close();
      });
      device.listen((r) => r.response.redirect(Uri.parse('http://127.0.0.1:${elsewhere.port}/')));
      final url = Uri.parse('http://127.0.0.1:${device.port}/');
      final client = http.Client();
      expect((await client.getUpTo(1000, url, headers: {tokenHeader: '123456'})).statusCode, 302);
      expect((await client.postUpTo(1000, url, headers: {tokenHeader: '123456'}, body: '{}')).statusCode, 302);
      final dir = await Directory.systemTemp.createTemp('topview_test');
      await expectLater(FileDownloader(tempDir: () async => dir.path, save: (path, name) async => name).fetch(url, 'x', headers: {tokenHeader: '123456'}),
          throwsA(isA<DownloadException>().having((e) => e.status, 'status', 302)));
      expect(asked, 0);
      client.close();
      await dir.delete(recursive: true);
      await elsewhere.close(force: true);
      await device.close(force: true);
    });

    test('numbers to count with', () {
      for (final no in [double.infinity, double.nan, 'x', '5', true, null, <Object>[]]) {
        expect((numberOf(no), intOf(no)), (null, null), reason: '$no');
      }
      expect((intOf(5.9), intOf(-3), numberOf(0.5)), (5, -3, 0.5));
    });

    test('what a device says of itself is one short line', () {
      expect(plainLine('a\n\nb\u202e\tc '), 'a b c');
      expect(plainLine('x' * 100), '${'x' * 40}…');
    });
  });
}
