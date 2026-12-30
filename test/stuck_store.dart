// the phone's storage, when it doesn't take what's written

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class StuckStore extends InMemorySharedPreferencesStore {
  final String _what;
  final bool _quiet;

  StuckStore._(super.data, this._what, this._quiet) : super.withData();

  /// in place of the mock one, with [values] in it. Of [what] (the start of a key) it takes nothing: [quiet], it says no, else it throws
  static void use(Map<String, Object> values, {required String what, required bool quiet}) {
    SharedPreferences.setMockInitialValues({}); // none read before
    SharedPreferencesStorePlatform.instance =
        StuckStore._({for (final MapEntry(:key, :value) in values.entries) 'flutter.$key': value}, 'flutter.$what', quiet);
  }

  Future<bool> _no() async => _quiet ? false : throw PlatformException(code: 'IOException');

  @override
  Future<bool> remove(String key) => key.startsWith(_what) ? _no() : super.remove(key);

  @override
  Future<bool> setValue(String valueType, String key, Object value) => key.startsWith(_what) ? _no() : super.setValue(valueType, key, value);
}
