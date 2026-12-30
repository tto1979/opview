// which updates were put off: for a while, until the app is opened again, or skipped for good (the next version is asked about again)

import 'package:shared_preferences/shared_preferences.dart';

class UpdatePrompts {
  static final instance = UpdatePrompts();

  static const _key = 'update_skipped';
  static const _kept = 20;

  static const _while = Duration(minutes: 30);

  final _later = <String>{};
  final _closed = <String, DateTime>{};

  Future<bool> wants(String id) async {
    if (_later.contains(id)) return false;
    final closed = _closed[id];
    if (closed != null && DateTime.now().difference(closed).abs() < _while) return false;
    return !await skipped(id);
  }

  Future<bool> skipped(String id) async => ((await SharedPreferences.getInstance()).getStringList(_key) ?? const []).contains(id);

  void later(String id) => _later.add(id);

  /// without an answer
  void closed(String id) => _closed[id] = DateTime.now();

  Future<void> skip(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final skipped = [...?prefs.getStringList(_key)?.where((s) => s != id), id];
    await prefs.setStringList(_key, skipped.length > _kept ? skipped.sublist(skipped.length - _kept) : skipped);
  }

  /// opened again (tests)
  void forgetLater() {
    _later.clear();
    _closed.clear();
  }
}
