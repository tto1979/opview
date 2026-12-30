// what the device tells of its software update (lib/top/api/update_status.dart): versions compared, what's asked about, the links

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/update_status.dart';

/// the device's answer (top/system/opview_api/README.md)
Map<String, dynamic> answer({Map<String, dynamic> more = const {}, Map<String, dynamic> installed = const {}}) => {
      'offroad': true,
      'disabled': false,
      'metered': false,
      'installed': {
        'version': '1.0.0.1 DEV. - 2026.12.24 (Scarab Model)',
        'branch': 'TOP1001',
        'commit': 'b1513ce',
        'topview': '0.2.1',
        'topview_url': 'https://github.com/CT921/opview',
        'topview_out': true,
        ...installed,
      },
      'updates': [
        {
          'kind': 'release',
          'branch': 'TOP1002',
          'commit': '1a2b3c4',
          'version': '1.0.0.2 DEV. - 2026.12.30',
          'model': 'Beetle Model',
          'date': DateTime(2026, 12, 30, 12).millisecondsSinceEpoch ~/ 1000,
          'summary': 'Update to T.O.P v1.0.0.2 DEV. - 2026.12.30',
          'release': true,
        }
      ],
      'checking': false,
      'checked_ago': 42,
      'check_failed': false,
      'state': '',
      'target': '',
      'ready': null,
      'failed': '',
      'error': '',
      ...more,
    };

void main() {
  test('versions, by their numbers', () {
    expect(versionNumbers('1.0.0.1 DEV. - 2026.12.24 (Scarab Model)'), [1, 0, 0, 1]);
    expect(shortVersion('1.0.0.10 DEV. - 2027.1.1'), '1.0.0.10');
    for (final none in ['', 'DEV. 1.0', 'x', 'local build', '7']) {
      expect(versionNumbers(none), isEmpty, reason: none);
    }
    for (final (a, b, newer) in [
      ('0.2.2', '0.2.1', true),
      ('0.2.10', '0.2.9', true),
      ('0.10.0', '0.9.9', true),
      ('1.0', '0.9.9', true),
      ('0.2.1', '0.2.1', false),
      ('0.2', '0.2.0', false),
      ('0.2.0', '0.2', false),
      ('0.2.1', '0.2.2', false),
      ('0.2.2', '', false), // a local build
      ('', '0.2.1', false),
    ]) {
      expect(isNewer(a, b), newer, reason: '$a, $b');
    }
  });

  test('as the device tells it', () {
    final status = UpdateStatus.fromJson(answer());
    expect((status.version, status.branch, status.commit, status.checkedAgo), ('1.0.0.1 DEV. - 2026.12.24 (Scarab Model)', 'TOP1001', 'b1513ce', 42));
    final update = status.updates.single;
    expect((update.name, update.detail, update.id), ('TOP 1.0.0.2', '2026-12-30 · Beetle Model · TOP1002', 'top TOP1002 1a2b3c4'));
    expect(status.offer, same(update));
    expect(status.isReady(update), isFalse);

    // an answer that isn't one: nothing to ask about, and nothing that throws
    for (final odd in [null, [], 'x', <String, dynamic>{}, {'installed': 5, 'updates': 'x', 'ready': [], 'state': null}]) {
      final status = UpdateStatus.fromJson(odd);
      expect((status.offer, status.updates.length, status.topviewFor('0.2.1'), status.topviewIsThere, status.topviewIsOurs, status.working),
          (null, 0, null, false, false, false));
    }
  });

  test('asked about: a release, not while one is installed', () {
    TopUpdate? offer(Map<String, dynamic> more) => UpdateStatus.fromJson(answer(more: more)).offer;
    expect(offer({'offroad': false})!.branch, 'TOP1002');
    expect(offer({'disabled': true}), isNull);
    expect(offer({'state': 'downloading'}), isNull);
    expect(offer({'updates': <Object>[]}), isNull);
    const development = {'kind': 'branch', 'branch': 'main-1.0.0.1', 'commit': 'ccccccc', 'version': '', 'summary': 'Freeway traffic: more', 'release': false};
    expect(offer({'updates': [development]}), isNull);
    final updates = [development, ...answer()['updates'] as List];
    expect(offer({'updates': updates})!.branch, 'TOP1002');
    final other = UpdateStatus.fromJson(answer(more: {'updates': [development]})).updates.single;
    expect((other.name, other.detail), ('main-1.0.0.1', 'Freeway traffic: more · ccccccc'));
  });

  test('one that is got ready while driving', () {
    expect((UpdateStatus.fromJson(answer()).hasNext, UpdateStatus.fromJson(answer(more: {'later': null})).hasNext), (false, true));
    final status = UpdateStatus.fromJson(answer(more: {
      'later': {'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2 DEV.', 'state': 'downloading', 'percent': 45, 'agnos': true, 'bytes': 5, 'ask': true},
    }));
    final next = status.next!;
    expect((next.name, next.busy, next.percent, next.ready, next.ask, next.bytes), ('TOP 1.0.0.2', true, 45, false, true, 5));
    expect((next.isFor(status.updates.single), status.withUpdates(const []).next), (true, next));
    final odd = UpdateStatus.fromJson(answer(more: {'later': {'branch': 5, 'percent': 'x', 'ready': 'yes'}})).next!;
    expect((odd.name, odd.busy, odd.percent, odd.ready, odd.isFor(status.updates.single)), ('5', false, null, false, false));
    expect(UpdateStatus.fromJson(answer(more: {'later': 'x'})).next, isNull);
  });

  test('which are got ready while driving: releases, by a device that can', () {
    const development = {'kind': 'branch', 'branch': 'main-1.0.0.2', 'commit': 'ccccccc', 'version': '', 'summary': 'more', 'release': false};
    const downloaded = {'ready': {'version': '1.0.0.2 DEV.', 'branch': 'TOP1002', 'commit': '1a2b3c4'}};
    bool can(Map<String, dynamic> more, {bool dev = false}) {
      final status = UpdateStatus.fromJson(answer(more: {...more, 'updates': dev ? [development] : answer()['updates']}));
      return status.nextBootFor(status.updates.single);
    }

    expect([can({'later': null}), can({'later': null, 'offroad': false}), can({}), can({'offroad': false})], [true, true, false, false]);
    expect([can({'later': null}, dev: true), can({'later': null, 'offroad': false}, dev: true)], [false, false]); // refused there
    expect([can({'later': null, ...downloaded}), can({'later': null, 'offroad': false, ...downloaded})], [false, true]); // only a restart
  });

  test('downloaded already', () {
    bool ready(String branch, String commit) {
      final status = UpdateStatus.fromJson(answer(more: {'ready': {'version': '1.0.0.2 DEV.', 'branch': branch, 'commit': commit}}));
      return status.isReady(status.updates.single);
    }

    expect([ready('TOP1002', '1a2b3c4'), ready('TOP1002', 'ddddddd'), ready('TOP1001', '1a2b3c4')], [true, false, false]);
  });

  test('downloaded, and older than what the device has', () {
    bool older(Object? ready) => UpdateStatus.fromJson(answer(more: {'ready': ready})).readyIsOlder;
    expect([older(null), older({'version': '1.0.0.0'}), older({'version': '1.0.0.2 DEV.'}), older({'version': '1.0.0.1 DEV.'}), older({'version': ''})],
        [false, true, false, false, false]);
    // nor by way of the list, where it has another version, or none
    for (final version in ['1.0.0.2', '']) {
      List<String> listed(String readyVersion, {String commit = '1a2b3c4'}) => [
            for (final u in UpdateStatus.fromJson(answer(more: {
              'updates': [
                {'kind': 'release', 'branch': 'TOP1000', 'commit': commit, 'version': version, 'release': true},
              ],
              'ready': {'version': readyVersion, 'branch': 'TOP1000', 'commit': '1a2b3c4'},
            })).updates)
              u.branch
          ];
      expect((listed('1.0.0.0').length, listed('1.0.0.2').length, listed('1.0.0.0', commit: 'ddddddd').length), (0, 1, 1));
    }
  });

  test('the topview for the TOP on the device', () {
    UpdateStatus of(Map<String, dynamic> installed) => UpdateStatus.fromJson(answer(installed: installed));
    expect(of({}).topviewFor('0.2.1'), isNull);
    expect(of({'topview': '0.2.2'}).topviewFor('0.2.1'), '0.2.2');
    expect(of({'topview': '0.2.2'}).topviewFor('0.3.0'), isNull); // the phone's is newer
    expect(of({'topview': '0.2.2'}).topviewFor(''), isNull);

    expect('${topviewLink('0.2.2', android: true)}', 'https://github.com/CT921/opview/releases/download/v0.2.2/topview-0.2.2.apk');
    for (final (version, android) in [('0.2.2', false), (null, true), (null, false)]) {
      expect('${topviewLink(version, android: android)}', 'https://github.com/CT921/opview/releases', reason: '$version, $android');
    }
    (bool, bool) found(Map<String, dynamic> installed) => (of(installed).topviewIsThere, of(installed).topviewIsOurs);
    expect(found({'topview': '0.2.2'}), (true, true));
    expect(found({'topview': '0.2.2', 'topview_out': false}), (false, true));
    expect(found({'topview_url': 'https://github.com/ct921/opview'}), (true, true));
    for (final url in [
      '',
      'http://github.com/CT921/opview',
      'https://github.com/a/opview',
      'https://github.com/CT921/opview/../../a/b',
      'https://github.com/CT921/opview?',
      'https://example.com/CT921/opview',
      'javascript:alert(1)',
      '::',
    ]) {
      expect(found({'topview_url': url}), (false, false), reason: url);
    }
    // a version that would lead to another repository's: none, and nothing asked about
    for (final version in ['9.9/../../../../../a/b/releases/download/v9.9', '9.9 ', '9.9?', '9', 'v9.9', '%zz', '9.99999999999999999999']) {
      final status = of({'topview': version});
      expect((status.topview, status.topviewFor('0.2.1'), status.topviewIsThere), ('', null, false), reason: version);
    }
  });

  test('an older version is no update, whatever the device says', () {
    UpdateStatus offered(String version, {String installed = '1.0.0.1 DEV. - 2026.12.24'}) => UpdateStatus.fromJson(answer(installed: {
          'version': installed,
        }, more: {
          'updates': [{'kind': 'release', 'branch': 'TOP1', 'commit': '1a2b3c4', 'version': version, 'release': true}],
        }));
    for (final version in ['1.0.0.2 DEV.', '1.0.0.1 DEV.', '1.0.0.1.1', '2.0', '']) {
      expect(offered(version).offer?.branch, 'TOP1', reason: version);
    }
    for (final version in ['1.0.0.0 DEV. - 2027.1.1', '0.11.3', '0.99']) {
      expect(offered(version).updates, isEmpty, reason: version);
      expect(offered(version).offer, isNull);
    }
    expect(offered('0.11.3', installed: '').updates.length, 1); // nothing to compare it with
  });

  test('installed with the next boot: the one asked for, not another of its branch', () {
    UpdateStatus after({String? asked, String ready = '1a2b3c4', String branch = 'TOP1002', String failed = 'update_onroad'}) =>
        UpdateStatus.fromJson(answer(more: {
          'failed': failed, 'target': 'TOP1002', if (asked != null) 'target_commit': asked,
          'ready': {'version': '1.0.0.2 DEV.', 'branch': branch, 'commit': ready},
        }));
    expect(after(asked: '1a2b3c4').withNextBoot, isTrue);
    expect(after().withNextBoot, isTrue); // a TOP version that doesn't say
    expect(after(asked: '1a2b3c4', ready: 'fffffff').withNextBoot, isFalse);
    expect(after(asked: '1a2b3c4', branch: 'TOP814').withNextBoot, isFalse);
    expect(after(asked: '1a2b3c4', failed: 'update_failed').withNextBoot, isFalse);
  });
}
