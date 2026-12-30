// where the pairing codes and the devices' keys are on an iPhone, whose backups have the app's settings (lib/top/services/secrets.dart)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/services/secrets.dart' show secretsChannel;
import 'package:shared_preferences/shared_preferences.dart';
import 'stuck_store.dart';

final _key = 'ab' * 32;
const _mine = '192.168.43.1';
const _installed = 'opview_installed';
final _paired = {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key};

void main() {
  late Map<String, String> keychain;
  var broken = false;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    keychain = {};
    broken = false;
    PairingStore.close();
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(secretsChannel, (call) async {
      if (broken) throw PlatformException(code: '-34018');
      if (call.method == 'clear') {
        keychain.clear();
        return true;
      }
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
    expect(keychain, _paired);
    expect(prefs.getKeys(), {'last_known_host', _installed});
    await PairingStore.save('def456', '654321', address: _mine, keyless: true);
    expect(await PairingStore.load('def456'), '654321');
    await PairingStore.clear('def456');
    expect(await PairingStore.load('def456'), isNull);
    expect(prefs.getKeys(), {'last_known_host', _installed});
  });

  test('all that an older topview kept: out of the backup when the app is started, asked for or not', () async {
    const others = {'last_known_host': _mine, 'opview_dashy_10.0.0.7': true, 'reminders': false};
    final kept = {..._paired, 'opview_pairing_def456': '654321', 'opview_keyless_def456': _mine};
    SharedPreferences.setMockInitialValues({...others, ...kept});
    keychain['opview_pairing_def456'] = '111111'; // there already: newer
    await PairingStore.moveOut();
    expect(keychain, {...kept, 'opview_pairing_def456': '111111'});
    expect((await SharedPreferences.getInstance()).getKeys(), {...others.keys, _installed});
    // Android's are where they were
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues(kept);
    await PairingStore.moveOut();
    expect((await SharedPreferences.getInstance()).getKeys(), kept.keys.toSet());
  });

  test('a keychain that takes nothing: known until topview is closed, never in the backup', () async {
    SharedPreferences.setMockInitialValues(_paired);
    final prefs = await SharedPreferences.getInstance();
    broken = true;
    expect(await PairingStore.load('abc123'), '123456');
    expect(await PairingStore.load('abc123'), '123456');
    PairingStore.close();
    expect(await PairingStore.load('abc123'), isNull);
    expect(prefs.getKeys().where((key) => prefs.get(key) is String), {'opview_device_key_abc123'}); // not looked at yet
  });

  test('an Android whose storage takes nothing: as it was said until topview is closed, and nothing fails by it', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final quiet in [false, true]) {
      PairingStore.close();
      StuckStore.use(_paired, what: 'opview_pairing', quiet: quiet);
      expect(await PairingStore.load('abc123'), '123456');
      await PairingStore.clear('abc123');
      expect(await PairingStore.load('abc123'), isNull);
      await PairingStore.save('abc123', '654321', address: _mine, key: _key);
      expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('654321', _key));
    }
  });

  test('a keychain that does not let go: the old code does not come back', () async {
    SharedPreferences.setMockInitialValues({});
    await PairingStore.save('abc123', '123456', address: _mine, key: _key);
    broken = true;
    await PairingStore.clear('abc123');
    for (final works in [false, true]) {
      broken = !works;
      expect(await PairingStore.load('abc123'), isNull);
      PairingStore.close(); // and opened anew
      expect(await PairingStore.load('abc123'), isNull);
    }
    expect(keychain['opview_pairing_abc123'], '123456'); // it has it still
    // another one, that it doesn't take either: not the old one after that
    broken = true;
    await PairingStore.save('abc123', '654321', address: _mine, key: _key);
    expect(await PairingStore.load('abc123'), '654321');
    PairingStore.close();
    broken = false;
    expect(await PairingStore.load('abc123'), isNull);
    await PairingStore.save('abc123', '654321', address: _mine, key: _key);
    PairingStore.close();
    expect(await PairingStore.load('abc123'), '654321');
    expect((await SharedPreferences.getInstance()).getKeys(), {_installed});
  });

  test('deleted and installed again: the keychain still has the old codes, they are not taken', () async {
    keychain = {..._paired};
    SharedPreferences.setMockInitialValues({});
    await PairingStore.moveOut(); // when it's started
    expect(keychain, isEmpty);
    expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), (null, null));
    // paired anew: kept from then on
    await PairingStore.save('abc123', '654321', address: _mine, key: _key);
    PairingStore.close();
    expect((await PairingStore.load('abc123'), await PairingStore.loadKey('abc123')), ('654321', _key));
    // the keychain doesn't let go of them at first: not taken either, now or once it's opened again with settings of its own
    keychain = {..._paired};
    SharedPreferences.setMockInitialValues({});
    PairingStore.close();
    broken = true;
    await PairingStore.moveOut();
    expect(await PairingStore.load('abc123'), isNull);
    await (await SharedPreferences.getInstance()).setString('last_known_host', _mine);
    PairingStore.close();
    expect(await PairingStore.load('abc123'), isNull);
    broken = false;
    expect(await PairingStore.load('abc123'), isNull);
    expect(keychain, isEmpty);
    await PairingStore.save('abc123', '654321', address: _mine, key: _key);
    // not deleted, only a newer topview than the one that kept them: it has settings
    PairingStore.close();
    SharedPreferences.setMockInitialValues({'last_known_host': _mine});
    expect(await PairingStore.load('abc123'), '654321');
  });
}
