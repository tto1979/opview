// TOP's software update as the device tells it (/api/update, top/system/opview_api/update.py), and which topview the TOP on the
// device goes with. No widgets: see update_prompt.dart and update_page.dart

import 'package:opview/top/api/answers.dart';
import 'package:opview/top/version.dart';

/// where this topview's newer ones are. The device names a place too (top/TOPVIEW), but any device could: nothing is downloaded
/// from elsewhere
final topviewRepo = 'https://github.com/$appRepo';

/// [version]'s APK for Android. The page with all of them else, and without one
Uri topviewLink(String? version, {required bool android}) =>
    Uri.parse(android && version != null ? '$topviewRepo/releases/download/v$version/topview-$version.apk' : '$topviewRepo/releases');

final _topviewVersion = RegExp(r'^\d{1,4}(\.\d{1,4}){1,3}$');

/// "0.2.1", "1.0.0.1 DEV. - 2026.12.24 (Scarab Model)": the numbers at its start, [] without any
List<int> versionNumbers(String version) =>
    [for (final n in (RegExp(r'^\d{1,9}(\.\d{1,9})+').stringMatch(version.trim()) ?? '').split('.')) if (n.isNotEmpty) int.parse(n)];

/// whether [version] is newer than [than]. false when one of them isn't known
bool isNewer(String version, String than) {
  final a = versionNumbers(version), b = versionNumbers(than);
  if (a.isEmpty || b.isEmpty) return false;
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// "1.0.0.1" of "1.0.0.1 DEV. - 2026.12.24 (Scarab Model)"
String shortVersion(String version) => versionNumbers(version).join('.');

/// a newer TOP
class TopUpdate {
  final String kind; // release: a newer version. branch: a newer commit of the branch the device is on
  final String branch;
  final String commit;
  final String version; // '' for a development branch's
  final String model;
  final DateTime? date;
  final String summary; // the commit's title
  final bool release; // not a development branch
  final bool onDevice; // the device found it. Else the phone did
  final bool carOn; // the driver said yes to it with the car on: openpilot is kept offroad for it
  final bool nextBoot; // got ready while driving, for the next boot

  const TopUpdate({
    this.kind = 'release',
    required this.branch,
    required this.commit,
    this.version = '',
    this.model = '',
    this.date,
    this.summary = '',
    this.release = true,
    this.onDevice = true,
    this.carOn = false,
    this.nextBoot = false,
  });

  /// the driver said yes
  TopUpdate accepted({bool carOn = false, bool nextBoot = false}) => TopUpdate(
      kind: kind,
      branch: branch,
      commit: commit,
      version: version,
      model: model,
      date: date,
      summary: summary,
      release: release,
      onDevice: onDevice,
      carOn: carOn,
      nextBoot: nextBoot);

  factory TopUpdate.fromJson(Map<String, dynamic> j) {
    final date = numberOf(j['date']);
    return TopUpdate(
      kind: '${j['kind'] ?? ''}',
      branch: '${j['branch'] ?? ''}',
      commit: '${j['commit'] ?? ''}',
      version: '${j['version'] ?? ''}',
      model: '${j['model'] ?? ''}',
      date: date != null && date.abs() < 1e11 ? DateTime.fromMillisecondsSinceEpoch(date.toInt() * 1000) : null,
      summary: '${j['summary'] ?? ''}',
      release: j['release'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'branch': branch,
        'commit': commit,
        'version': version,
        'model': model,
        'date': date == null ? null : date!.millisecondsSinceEpoch ~/ 1000,
        'summary': summary,
        'release': release,
      };

  /// what "skip this one" is kept under
  String get id => 'top $branch $commit';

  /// "TOP 1.0.0.2", the branch's name for a development one
  String get name => version.isEmpty ? branch : 'TOP ${shortVersion(version)}';

  /// "2026-12-30 · Scarab Model · TOP1002", what the commit is about for a development branch
  String get detail => [
        if (date != null) '${date!.year}-${'${date!.month}'.padLeft(2, '0')}-${'${date!.day}'.padLeft(2, '0')}',
        if (version.isEmpty) summary else model,
        if (version.isNotEmpty) branch else commit,
      ].where((s) => s.isNotEmpty).join(' · ');
}

/// one that the device gets ready while driving, over as many drives as it takes, and has with the next boot (update_ahead.py)
class NextTop {
  final String branch;
  final String commit;
  final String version; // '' until it's downloaded
  final String state; // waiting, downloading, preparing, installing
  final bool ready;
  final int? percent;
  final bool agnos; // the device's AGNOS changes with it
  final int? bytes; // of that one still to come, null while it isn't known
  final bool ask; // which waits for a yes to a metered connection
  final String error; // what it waits for that doesn't come by itself, a code

  const NextTop(
      {this.branch = '',
      this.commit = '',
      this.version = '',
      this.state = '',
      this.ready = false,
      this.percent,
      this.agnos = false,
      this.bytes,
      this.ask = false,
      this.error = ''});

  static NextTop? fromJson(dynamic j) => j is! Map
      ? null
      : NextTop(
          branch: '${j['branch'] ?? ''}',
          commit: '${j['commit'] ?? ''}',
          version: '${j['version'] ?? ''}',
          state: '${j['state'] ?? ''}',
          ready: j['ready'] == true,
          percent: intOf(j['percent']),
          agnos: j['agnos'] == true,
          bytes: intOf(j['bytes']),
          ask: j['ask'] == true,
          error: '${j['error'] ?? ''}');

  bool get busy => state == 'downloading' || state == 'preparing' || state == 'installing';

  bool isFor(TopUpdate update) => branch == update.branch && commit == update.commit;

  /// "TOP 1.0.0.2", its branch until that's known
  String get name => version.isEmpty ? branch : 'TOP ${shortVersion(version)}';
}

class UpdateStatus {
  final bool offroad;
  final bool disabled; // DisableUpdates on the device
  final bool metered; // the device's connection
  final String version; // installed
  final String branch;
  final String commit;
  final String topview; // the one it goes with, '' unless it's a version and nothing else: it's in the download's address
  final String topviewUrl;
  final bool topviewOut; // it can be downloaded
  final List<TopUpdate> updates; // the most important first
  final bool checking;
  final int? checkedAgo; // s, null: not since the device started
  final bool checkFailed;
  final String state; // '', starting, downloading, finalizing, restarting
  final String target; // the branch of the last one asked for
  final String targetCommit; // '' from a TOP version that doesn't say
  final String? readyVersion; // downloaded: installed with the next boot
  final String readyBranch;
  final String readyCommit;
  final String failed; // how the last update ended, a code
  final String error;
  final bool hasNext; // the device can get one ready while driving
  final NextTop? next;

  const UpdateStatus({
    this.offroad = true,
    this.disabled = false,
    this.metered = false,
    this.version = '',
    this.branch = '',
    this.commit = '',
    this.topview = '',
    this.topviewUrl = '',
    this.topviewOut = false,
    this.updates = const [],
    this.checking = false,
    this.checkedAgo,
    this.checkFailed = false,
    this.state = '',
    this.target = '',
    this.targetCommit = '',
    this.readyVersion,
    this.readyBranch = '',
    this.readyCommit = '',
    this.failed = '',
    this.error = '',
    this.hasNext = false,
    this.next,
  });

  factory UpdateStatus.fromJson(dynamic j) {
    final m = j is Map ? j : const {};
    final installed = m['installed'] is Map ? m['installed'] as Map : const {};
    final topview = '${installed['topview'] ?? ''}';
    final ready = m['ready'];
    final version = '${installed['version'] ?? ''}';
    // nor is one that's downloaded, and older by the version it has there
    bool older(TopUpdate u) =>
        isNewer(version, u.version) ||
        ready is Map && isNewer(version, '${ready['version'] ?? ''}') && '${ready['branch']}' == u.branch && '${ready['commit']}' == u.commit;
    return UpdateStatus(
      offroad: m['offroad'] == true,
      disabled: m['disabled'] == true,
      metered: m['metered'] == true,
      version: version,
      branch: '${installed['branch'] ?? ''}',
      commit: '${installed['commit'] ?? ''}',
      topview: _topviewVersion.hasMatch(topview) ? topview : '',
      topviewUrl: '${installed['topview_url'] ?? ''}',
      topviewOut: installed['topview_out'] == true,
      // an older one isn't an update, whatever the device says
      updates: [for (final u in mapsOf(m['updates']).map(TopUpdate.fromJson)) if (!older(u)) u],
      checking: m['checking'] == true,
      checkedAgo: intOf(m['checked_ago']),
      checkFailed: m['check_failed'] == true,
      state: '${m['state'] ?? ''}',
      target: '${m['target'] ?? ''}',
      targetCommit: '${m['target_commit'] ?? ''}',
      readyVersion: ready is Map ? '${ready['version'] ?? ''}' : null,
      readyBranch: ready is Map ? '${ready['branch'] ?? ''}' : '',
      readyCommit: ready is Map ? '${ready['commit'] ?? ''}' : '',
      failed: '${m['failed'] ?? ''}',
      error: '${m['error'] ?? ''}',
      hasNext: m.containsKey('later'),
      next: NextTop.fromJson(m['later']),
    );
  }

  UpdateStatus withUpdates(List<TopUpdate> updates) => UpdateStatus(
      offroad: offroad,
      disabled: disabled,
      metered: metered,
      version: version,
      branch: branch,
      commit: commit,
      topview: topview,
      topviewUrl: topviewUrl,
      topviewOut: topviewOut,
      updates: updates,
      checking: checking,
      checkedAgo: checkedAgo,
      checkFailed: checkFailed,
      state: state,
      target: target,
      targetCommit: targetCommit,
      readyVersion: readyVersion,
      readyBranch: readyBranch,
      readyCommit: readyCommit,
      failed: failed,
      error: error,
      hasNext: hasNext,
      next: next);

  /// what it has, and what it found, for fromJson()
  Map<String, dynamic> get installedJson => {
        'disabled': disabled,
        'updates': [for (final update in updates) update.toJson()],
        'installed': {'version': version, 'branch': branch, 'commit': commit, 'topview': topview, 'topview_url': topviewUrl},
      };

  bool get working => state.isNotEmpty;

  /// the car was started when it was downloaded and about to restart: it's installed with the next boot. Not another one of its branch, which
  /// the device got since
  bool get withNextBoot =>
      failed == 'update_onroad' && readyVersion != null && readyBranch == target && (targetCommit.isEmpty || readyCommit == targetCommit);

  /// what the driver is asked about: a release
  TopUpdate? get offer => !disabled && !working ? updates.where((u) => u.release).firstOrNull : null;

  /// what's downloaded is older than what the device has: got on the device itself, by picking its branch
  bool get readyIsOlder => readyVersion != null && isNewer(version, readyVersion!);

  /// the device gets [update] ready for its next boot. Releases only (it refuses the others), and not one that only takes a restart
  bool nextBootFor(TopUpdate update) => hasNext && update.release && !(offroad && isReady(update));

  /// downloaded already: the device only has to restart
  bool isReady(TopUpdate update) => readyVersion != null && readyBranch == update.branch && readyCommit == update.commit;

  /// the topview for the TOP that's on the device, when [app]'s version is an older one
  String? topviewFor(String app) => isNewer(topview, app) ? topview : null;

  /// it's topview that the device goes with, not another app of its own (GitHub doesn't tell capitals apart)
  bool get topviewIsOurs =>
      topview.isNotEmpty && ['https://github.com/$officialRepo', topviewRepo].any((r) => r.toLowerCase() == topviewUrl.toLowerCase());

  /// and the device found it where this one's are
  bool get topviewIsThere => topviewOut && topview.isNotEmpty && topviewUrl.toLowerCase() == topviewRepo.toLowerCase();
}
