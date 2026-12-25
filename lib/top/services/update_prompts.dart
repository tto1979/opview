// which updates were put off: until the app is opened again, or skipped for good (the next version is asked about again)

import 'package:shared_preferences/shared_preferences.dart';

class UpdatePrompts {
  static final instance = UpdatePrompts();

  static const _key = 'update_skipped';
  static const _kept = 20;

  final _later = <String>{};

  Future<bool> wants(String id) async {
    if (_later.contains(id)) return false;
    return !((await SharedPreferences.getInstance()).getStringList(_key) ?? const []).contains(id);
  }

  void later(String id) => _later.add(id);

  Future<void> skip(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final skipped = [...?prefs.getStringList(_key)?.where((s) => s != id), id];
    await prefs.setStringList(_key, skipped.length > _kept ? skipped.sublist(skipped.length - _kept) : skipped);
  }

  /// opened again (tests)
  void forgetLater() => _later.clear();
}
