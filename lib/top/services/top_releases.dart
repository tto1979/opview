// which newer TOP there is for the device. The phone looks itself too: the device only does with openpilot offroad, and by then the
// phone is hardly ever there. TOP's releases are branches (TOP1002), each with its version in version.h. In the openpilot of the account
// this topview was built from. Installing one is the device's (update_page.dart), and only one that it finds as well

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/github.dart';
import 'package:opview/top/version.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tries = 8; // branches whose version is read

final _account = appRepo.split('/').first;
final topRepo = 'https://github.com/$_account/openpilot';

/// not the ones for one device (TOP01019-C3), nor 0.x: any of 1.x is newer. The name's digits don't say which version it is
/// (TOP010110 is 0.10.1.10)
final _release = RegExp(r'^TOP[1-9]\d{0,8}$');
final _version = RegExp(r'COMMA_VERSION\s+"([^"\n]{1,80})"');
final _date = RegExp(r'\b(20\d\d)\.(\d\d)\.(\d\d)\b');
final _model = RegExp(r'\(([^()]+)\)\s*$');

class TopReleases extends GitHubLooks {
  static var instance = TopReleases();

  TopReleases({super.client, super.now});

  Map<String, String> _heads = const {}; // the branches, and their last commits
  final _versions = <String, String>{}; // by commit, '' for one without

  /// unless it did [within] this time. Never throws
  Future<void> look({Duration within = const Duration(hours: 1)}) => lookWith(_look, within);

  Future<void> _look(http.Client client) async {
    final heads = {
      for (final MapEntry(:key, :value) in (await refsOf(client, topRepo)).entries)
        if (key.startsWith('refs/heads/')) key.substring('refs/heads/'.length): value,
    };
    int digits(String branch) => int.parse(branch.substring(3));
    final branches = heads.keys.where(_release.hasMatch).toList()..sort((a, b) => digits(b).compareTo(digits(a)));
    await Future.wait([
      for (final branch in branches.take(_tries))
        if (!_versions.containsKey(heads[branch])) _read(client, heads[branch]!),
    ]);
    _heads = heads;
  }

  Future<void> _read(http.Client client, String commit) async {
    final response = await client
        .get(Uri.parse('https://raw.githubusercontent.com/$_account/openpilot/$commit/openpilot/common/version.h'))
        .timeout(gitHubTimeout);
    if (response.statusCode != 200 && response.statusCode != 404) throw http.ClientException('${response.statusCode}');
    final match = response.statusCode == 200 ? _version.firstMatch(response.body) : null;
    _versions[commit] = match == null ? '' : match[1]!.trim();
  }

  TopUpdate _update(String kind, String branch) {
    final commit = _heads[branch]!, version = _versions[commit] ?? '';
    final date = _date.firstMatch(version), model = _model.firstMatch(version);
    return TopUpdate(
      kind: kind,
      branch: branch,
      commit: commit.substring(0, 7), // as the device has them
      version: version,
      model: model == null ? '' : model[1]!,
      date: date == null ? null : DateTime(int.parse(date[1]!), int.parse(date[2]!), int.parse(date[3]!)),
      release: version.isNotEmpty && _release.hasMatch(branch),
      onDevice: false,
    );
  }

  /// a newer release first, then a newer commit of the branch it's on: as the device does (update.py)
  List<TopUpdate> _newer(UpdateStatus status) {
    String? newest;
    for (final branch in _heads.keys.where(_release.hasMatch)) {
      final version = _versions[_heads[branch]] ?? '';
      if (isNewer(version, newest == null ? status.version : _versions[_heads[newest]]!)) newest = branch;
    }
    final own = _heads[status.branch];
    return [
      if (newest != null) _update('release', newest),
      if (own != null && status.commit.isNotEmpty && !own.startsWith(status.commit) && newest != status.branch) _update('branch', status.branch),
    ];
  }

  /// [status] with what the phone found: the device's own look may be old, or never was. What only the device found stays: it may be
  /// from another account
  UpdateStatus on(UpdateStatus status) {
    if (ago == null || versionNumbers(status.version).isEmpty) return status;
    final found = [
      for (final update in _newer(status)) status.updates.where((u) => u.branch == update.branch && u.commit == update.commit).firstOrNull ?? update,
    ];
    final updates = [...found, ...status.updates.where((u) => found.every((f) => f.kind != u.kind))];
    return status.withUpdates([...updates.where((u) => u.kind == 'release'), ...updates.where((u) => u.kind != 'release')]);
  }

  // -- the last device, for when it isn't there --

  static const _key = 'top_installed';

  Future<void> remember(UpdateStatus status) async {
    if (versionNumbers(status.version).isEmpty) return;
    final installed = jsonEncode(status.installedJson), prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_key) != installed) await prefs.setString(_key, installed);
  }

  Future<UpdateStatus?> remembered() async {
    final kept = (await SharedPreferences.getInstance()).getString(_key);
    if (kept == null) return null;
    try {
      return UpdateStatus.fromJson(jsonDecode(kept));
    } on FormatException {
      return null;
    }
  }
}
