// what isn't to leave this phone: the pairing codes, and the keys the devices prove themselves with (device_api.dart's PairingStore).
// Android: in the app's own storage, that no other app reads, and that goes into no backup nor along to another phone (allowBackup and
// data_extraction_rules.xml). An iPhone backs that up, to iCloud or a computer: in its keychain, for this phone alone (AppDelegate.swift)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const secretsChannel = MethodChannel('com.ct921.topview/secrets');

class Secrets {
  /// what the phone's storage or its keychain wouldn't take, or wouldn't let go of (null): so until the app is closed
  static final _untilClosed = <String, String?>{};

  static bool get _keychain => defaultTargetPlatform == TargetPlatform.iOS;

  /// set among the app's settings for one of those: what the keychain has of it isn't so any more, after the app was closed neither
  static String _over(String key) => '${key}_over';

  static const _installed = 'opview_installed';
  static Future<bool>? _looking;

  /// whether what's in the keychain is this topview's. An iPhone's still has it after the app was deleted: none of that for one that's installed
  /// anew, which has no settings at all. While the keychain doesn't let go of it (tried each time), it's as if there were no keychain
  static Future<bool> _ours(SharedPreferences prefs) async {
    if (prefs.getBool(_installed) ?? false) return true;
    return _looking ??= _look(prefs).whenComplete(() => _looking = null);
  }

  static Future<bool> _look(SharedPreferences prefs) async {
    if (prefs.getBool(_installed) == false || prefs.getKeys().isEmpty) {
      await prefs.setBool(_installed, false); // it has settings by the next time
      if (!(await _ask<bool>('clear', '') ?? false)) return false;
    }
    await prefs.setBool(_installed, true);
    return true;
  }

  static Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_keychain) return _untilClosed.containsKey(key) ? _untilClosed[key] : prefs.getString(key);
    final ours = await _ours(prefs);
    if (_untilClosed.containsKey(key)) return _untilClosed[key];
    if (!ours || (prefs.getBool(_over(key)) ?? false)) return null;
    final kept = await _ask<String>('read', key);
    if (kept != null) return kept;
    // from a topview before this: moved there
    final before = prefs.getString(key);
    if (before != null) await write(key, before);
    return before;
  }

  /// null: not kept any more. False if the phone didn't take it: it's so until the app is closed then, and nothing else goes wrong by it
  static Future<bool> write(String key, String? value) async {
    var taken = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_keychain) {
        taken = await (value == null ? prefs.remove(key) : prefs.setString(key, value));
      } else {
        taken = await _ours(prefs) && (await _ask<bool>('write', key, value) ?? false);
        await (taken ? prefs.remove(_over(key)) : prefs.setBool(_over(key), true));
        await prefs.remove(key);
      }
    } catch (e) {
      debugPrint('[opview] storage: ${e.runtimeType}');
      taken = false;
    }
    if (taken) {
      _untilClosed.remove(key);
    } else {
      _untilClosed[key] = value;
    }
    return taken;
  }

  /// what an older topview kept among the app's settings, which an iPhone backs up: all of it out of there when the app is started, not
  /// only once a device is asked for. [secret]: whether a key is of it
  static Future<void> moveOut(bool Function(String key) secret) async {
    if (!_keychain) return;
    final prefs = await SharedPreferences.getInstance();
    await _ours(prefs);
    for (final key in prefs.getKeys().where((key) => secret(key) && prefs.get(key) is String).toList()) {
      await read(key);
      await prefs.remove(key); // one the keychain had already
    }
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

  /// as if the app were closed (tests)
  static void close() {
    _untilClosed.clear();
    _looking = null;
  }
}
