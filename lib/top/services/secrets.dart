// what isn't to leave this phone: the pairing codes, and the keys the devices prove themselves with (device_api.dart's PairingStore).
// Android: in the app's own storage, that no other app reads, and that goes into no backup nor along to another phone (allowBackup and
// data_extraction_rules.xml). An iPhone backs that up, to iCloud or a computer: in its keychain, for this phone alone (AppDelegate.swift)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const secretsChannel = MethodChannel('com.ct921.topview/secrets');

class Secrets {
  /// what the keychain wouldn't take: known until the app is closed, and asked for again then
  static final _untilClosed = <String, String>{};

  static bool get _keychain => defaultTargetPlatform == TargetPlatform.iOS;

  static Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_keychain) return prefs.getString(key);
    final kept = _untilClosed[key] ?? await _ask<String>('read', key);
    if (kept != null) return kept;
    // from a topview before this: moved there
    final before = prefs.getString(key);
    if (before != null) await write(key, before);
    return before;
  }

  /// null: not kept any more
  static Future<void> write(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_keychain) {
      if (value == null) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, value);
      }
      return;
    }
    final done = await _ask<bool>('write', key, value) ?? false;
    if (done || value == null) {
      _untilClosed.remove(key);
    } else {
      _untilClosed[key] = value;
    }
    await prefs.remove(key);
  }

  static Future<R?> _ask<R>(String method, String key, [String? value]) async {
    try {
      return await secretsChannel.invokeMethod<R>(method, {'key': key, 'value': value});
    } on MissingPluginException {
      // tests
    } on PlatformException catch (e) {
      debugPrint('[opview] keychain: $method: ${e.code}');
    }
    return null;
  }

  @visibleForTesting
  static void close() => _untilClosed.clear();
}
