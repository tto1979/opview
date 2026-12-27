// where the pairing codes and the devices' keys are on an iPhone, whose backups have the app's settings (lib/top/services/secrets.dart)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/services/secrets.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _key = 'ab' * 32;
const _mine = '192.168.43.1';
final _paired = {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': _key};

void main() {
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
    expect(keychain, _paired);
    expect(prefs.getKeys(), {'last_known_host'});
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
}
