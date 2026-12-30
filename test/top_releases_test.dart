// the phone's own look for a newer TOP (lib/top/services/top_releases.dart)

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_github.dart';
import 'update_status_test.dart' show answer;

const _refs = 'GET https://github.com/CT921/openpilot/info/refs?service=git-upload-pack';
String _file(String digits) =>
    'GET https://raw.githubusercontent.com/CT921/openpilot/${FakeGitHub.sha(digits)}/openpilot/common/version.h';

void main() {
  late FakeGitHub github;
  late DateTime now;
  late TopReleases tops;

  /// a device on TOP1001, b1513ce
  UpdateStatus status({Map<String, dynamic> installed = const {}, Map<String, dynamic> more = const {'updates': <Object>[]}}) =>
      UpdateStatus.fromJson(answer(installed: installed, more: more));
  List<(String, String, String, bool)> found(UpdateStatus status) => [for (final u in tops.on(status).updates) (u.kind, u.branch, u.commit, u.release)];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    github = FakeGitHub()
      ..tops = {
        'main': ('aaaaaaa', null),
        'TOP010110': ('1111111', '0.10.1.10 DEV.'),
        'TOP01130': ('2222222', '0.11.3.0 DEV.'),
        'TOP814': ('3333333', null), // of before version.h was there
        'TOP1000': ('04df1e4', '1.0.0.0 DEV. - 2026.12.17 (Scarab Model)'),
        'TOP1001': ('b1513ce', '1.0.0.1 DEV. - 2026.12.24 (Scarab Model)'),
        'TOP1002': ('04491f4', '1.0.0.2 DEV. - 2026.12.30 (Scarab Model)'),
        'TOP1003-C3': ('4444444', '1.0.0.3 DEV.'),
        'perf-1.0.0.1': ('7a756d4', '1.0.0.1 DEV.'),
      };
    now = DateTime(2026, 12, 30, 21);
    tops = github.topReleases(now: () => now);
  });

  test('the newest release, whatever the device says or doesn\'t', () async {
    await tops.look();
    expect(github.asked.first, _refs);
    expect(github.asked.skip(1).toSet(), {_file('04491f4'), _file('b1513ce'), _file('04df1e4'), _file('3333333')});
    final update = tops.on(status(more: {'updates': <Object>[], 'offroad': false, 'checked_ago': null})).offer!;
    expect((update.kind, update.branch, update.commit, update.release, update.onDevice), ('release', 'TOP1002', '04491f4', true, false));
    expect((update.name, update.detail, update.id), ('TOP 1.0.0.2', '2026-12-30 · Scarab Model · TOP1002', 'top TOP1002 04491f4'));
    // a development branch on the device, and one of 0.x
    expect(found(status(installed: {'branch': 'perf-1.0.0.1', 'commit': '7a756d4'})), [('release', 'TOP1002', '04491f4', true)]);
    expect(found(status(installed: {'branch': 'TOP01130', 'commit': '2222222', 'version': '0.11.3.0 DEV.'})), [('release', 'TOP1002', '04491f4', true)]);
  });

  test('nothing newer', () async {
    await tops.look();
    expect(found(status(installed: {'branch': 'TOP1002', 'commit': '04491f4', 'version': '1.0.0.2 DEV.'})), isEmpty);
    expect(found(status(installed: {'branch': 'main', 'commit': 'aaaaaaa', 'version': '1.0.0.3 DEV.'})), isEmpty);
    expect(found(status(installed: {'version': ''})), isEmpty); // not known what it has
  });

  test('its branch has another commit: a release built again is asked about, a development branch only listed', () async {
    await tops.look();
    final again = status(installed: {'branch': 'TOP1002', 'commit': 'fffffff', 'version': '1.0.0.2 DEV.'});
    expect(found(again), [('branch', 'TOP1002', '04491f4', true)]);
    expect(tops.on(again).offer!.version, '1.0.0.2 DEV. - 2026.12.30 (Scarab Model)');
    final development = status(installed: {'branch': 'main', 'commit': 'fffffff', 'version': '1.0.0.2 DEV.'});
    expect(found(development), [('branch', 'main', 'aaaaaaa', false)]);
    expect(tops.on(development).offer, isNull);
  });

  test('with what the device found', () async {
    // the same: the device's, which it takes at once
    github.tops!['TOP1002'] = ('1a2b3c4', '1.0.0.2 DEV.');
    await tops.look();
    final same = tops.on(status(more: {})).updates.single;
    expect((same.onDevice, same.model), (true, 'Beetle Model'));
    // another one by now: the phone's look is the newer
    github.tops!['TOP1003'] = ('5555555', '1.0.0.3 DEV.');
    now = now.add(const Duration(hours: 1));
    await tops.look();
    expect(found(status(more: {})), [('release', 'TOP1003', '5555555', true)]);
    // the phone knows of none: it may be from another account
    github.tops!.removeWhere((branch, _) => branch.startsWith('TOP100'));
    await tops.look(within: Duration.zero);
    expect(found(status(more: {})), [('release', 'TOP1002', '1a2b3c4', true)]);
  });

  test('a version is read once, the branches every hour', () async {
    await tops.look();
    final asked = github.asked.length;
    now = now.add(const Duration(minutes: 59));
    await tops.look();
    expect(github.asked.length, asked);
    now = now.add(const Duration(minutes: 1));
    await tops.look();
    expect(github.asked.skip(asked), [_refs]);
  });

  test('not reached: as the device says', () async {
    github.tops = null;
    await tops.look();
    expect((tops.failed, tops.ago), (true, null));
    expect(found(status(more: {})), [('release', 'TOP1002', '1a2b3c4', true)]);
  });

  test('the last device is known without it', () async {
    expect(await tops.remembered(), isNull);
    await tops.remember(status(more: {}));
    final found = (await tops.remembered())!.offer!; // by the device: the phone may not get to it
    expect((found.id, found.detail, found.version), ('top TOP1002 1a2b3c4', '2026-12-30 · Beetle Model · TOP1002', '1.0.0.2 DEV. - 2026.12.30'));
    await tops.remember(status(installed: {'topview': '0.2.2'}, more: {'disabled': true}));
    await tops.remember(const UpdateStatus()); // one that doesn't say what it has
    final kept = (await tops.remembered())!;
    expect((kept.version, kept.branch, kept.commit, kept.topview, kept.topviewIsOurs, kept.disabled),
        ('1.0.0.1 DEV. - 2026.12.24 (Scarab Model)', 'TOP1001', 'b1513ce', '0.2.2', true, true));
    SharedPreferences.setMockInitialValues({'top_installed': '{'});
    expect(await tops.remembered(), isNull);
  });
}
