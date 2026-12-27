// the pairing code goes only to the device it was entered for: any other one on the network can say it's that one

import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_device.dart';

final _key = 'ab' * 32, _otherKey = 'cd' * 32;
const _mine = '192.168.43.1', _other = '192.168.43.66';
final _paired = {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key};

void main() {
  setUp(PairingStore.close);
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
      bool proven(String? proof, {String at = _mine, String? key}) => Answerer(address: at, nonce: nonce, proof: proof).provenWith(key ?? _key);
      final right = deviceProof(_key, nonce, _mine);
      expect(proven(right), isTrue);
      expect(proven(null), isFalse);
      expect(proven(''), isFalse);
      expect(proven(deviceProof(_key, newNonce(), _mine)), isFalse); // heard before
      expect(proven(deviceProof(_otherKey, nonce, _mine)), isFalse);
      expect(proven(right, at: _other), isFalse); // the real one's, passed on
      expect(proven(right, key: ''), isFalse);
      expect(proven(deviceProof('', nonce, _mine), key: ''), isFalse); // anyone can make that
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

    test('found by name: looked up once, and asked at that address, whatever the name is of after that', () async {
      final mine = FakeDevice(_mine, key: _key), other = FakeDevice(_other, key: _otherKey);
      SharedPreferences.setMockInitialValues(_paired);
      final answers = network([mine, other]);
      final hosts = <String>[];
      var looked = 0;
      api = DeviceApi('comma-abc.local', lookup: (_) async => looked++ == 0 ? ['192.168.43.99', _mine] : [_other], client: MockClient((req) {
        hosts.add(req.url.host);
        return answers(req);
      }));
      await api.connect();
      await api.loadPairing();
      expect(await api.pairingWorks(), isTrue);
      expect(hosts, ['192.168.43.99', _mine, _mine]); // nobody at the first
      expect(looked, 1);
      expect(api.downloadUrl('x').host, _mine);
      expect(other.asked, isEmpty);
    });

    test('a name nobody knows: not asked by it', () async {
      api = DeviceApi('comma-abc.local', lookup: (_) async => const [], client: MockClient((_) async => fail('asked')));
      await expectLater(api.connect(), throwsA(isA<ApiException>()
          .having((e) => e.noApi, 'noApi', isTrue)
          .having((e) => e.detail, 'detail', 'comma-abc.local  name not found')));
    });

    test('from before its key was kept here: only once the driver says it is this device', () async {
      for (final (mine, kept, asked) in [
        (FakeDevice(_mine, key: _key), {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key}, false),
        (FakeDevice(_mine), {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': _mine}, false), // an older TOP
        // behind a router that changes its address: it never proves it, and is confirmed whenever topview is opened
        (FakeDevice(_mine, key: _key, provesAt: '10.0.0.5'), {'opview_pairing_abc123': '123456'}, true),
      ]) {
        PairingStore.close();
        await connect([mine], kept: {'opview_pairing_abc123': '123456'});
        expect((api.token, api.unproven, api.toConfirm), (null, false, '123456'));
        expect(mine.codes, isEmpty);
        api.token = api.toConfirm; // confirmed
        expect(await api.pairingWorks(), isTrue);
        await api.keepPairing();
        expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, kept);
        await connect([mine], kept: kept);
        expect((api.token, api.toConfirm), ('123456', null)); // not asked again
        // another one that says it's it, without a key as an older TOP: not there
        final fake = FakeDevice(_other);
        await connect([fake], kept: kept);
        expect(api.token, isNull);
        expect(fake.codes, isEmpty);
        PairingStore.close();
        await connect([mine], kept: kept);
        expect((api.token, api.toConfirm), asked ? (null, '123456') : ('123456', null));
      }
    });

    test('an older TOP in more than one place: each is confirmed once, the last few are kept', () async {
      SharedPreferences.setMockInitialValues({});
      for (final host in ['a', 'b', 'c', 'b', 'd', 'e']) {
        await PairingStore.save('abc123', '123456', address: host, keyless: true);
      }
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('opview_keyless_abc123'), 'c b d e');
      await PairingStore.save('abc123', '654321', address: 'f', keyless: true); // another code: none of them had it
      expect(prefs.getString('opview_keyless_abc123'), 'f');
    });

    test('its key not to be had just now, or not a key: asked again when topview is opened anew', () async {
      final mine = FakeDevice(_mine, key: _key);
      final answers = network([mine]);
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      for (final (failures, answer, kept) in [(1, null, true), (2, null, false), (1, '{"key": "x"}', true), (2, '{"key": "x"}', false), (2, '[]', false)]) {
        var failing = failures;
        api = DeviceApi(_mine, lookup: (_) async => const [], client: MockClient((req) async {
          if (req.url.path == '/api/device_key' && failing-- > 0) {
            if (answer == null) throw http.ClientException('reset');
            return http.Response(answer, 200);
          }
          return answers(req);
        }));
        await api.connect();
        api.token = '123456';
        await api.keepPairing();
        expect(prefs.getString('opview_device_key_abc123'), kept ? _key : null, reason: '$answer');
        expect(prefs.getString('opview_keyless_abc123'), isNull);
        await api.loadPairing();
        expect((api.token, api.toConfirm), ('123456', null));
        PairingStore.close();
        await api.loadPairing();
        expect((api.token, api.toConfirm), kept ? ('123456', null) : (null, '123456'));
      }
    });

    test('a name of an address on the internet: asked for nothing', () async {
      final asked = <Uri>[];
      for (final found in [['8.8.8.8'], [_mine, '8.8.8.8'], ['2001:db8::1'], ['x.local']]) {
        final far = DeviceApi('comma-abc.local', lookup: (_) async => found, client: MockClient((req) async {
          asked.add(req.url);
          return http.Response('{}', 200);
        }));
        await expectLater(far.connect(), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_local')));
      }
      expect(asked, isEmpty);
    });

    test('the code is not in what is said of a video that does not play', () async {
      await connect([FakeDevice(_mine, key: _key)]);
      final address = api.routeManifest('a', codeInAddress: true);
      expect('$address', contains('123456'));
      expect(api.withoutCode('cannot open $address'), allOf(isNot(contains('123456')), startsWith('cannot open http')));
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

    test('refused: neither kept nor sent again. One that was not sent stays', () async {
      final mine = FakeDevice(_mine, key: _key, code: '654321');
      await connect([mine]);
      expect(await api.pairingWorks(), isFalse);
      await api.forgetCode();
      expect(await api.pairingWorks(), isFalse);
      expect(mine.codes, {'123456'});
      expect(mine.timesAsked('/api/files'), 2);
      expect([for (final r in mine.asked) if (r.headers.containsKey(tokenHeader)) r].length, 1);
      expect(prefs.getString('opview_pairing_abc123'), isNull);
      await connect([FakeDevice(_other, key: _otherKey)]);
      await api.forgetCode();
      expect(prefs.getString('opview_pairing_abc123'), '123456');
    });

    test("a dongle id that isn't one", () {
      expect(['0123456789abcdef', 'UnregisteredDevice', null, '', 'a b', 'a/b', 'x\n', 'a' * 33, 5].map(dongleIdOf),
          ['0123456789abcdef', 'UnregisteredDevice', '', '', '', '', '', '', '5']);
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
