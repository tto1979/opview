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
      expect((status.offer, status.updates.length, status.topviewFor('0.2.1'), status.topviewDownload(android: true), status.working),
          (null, 0, null, null, false));
    }
  });

  test('asked about: a release, with the car off, not while one is installed', () {
    TopUpdate? offer(Map<String, dynamic> more) => UpdateStatus.fromJson(answer(more: more)).offer;
    expect(offer({'offroad': false}), isNull);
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

  test('downloaded already', () {
    bool ready(String branch, String commit) {
      final status = UpdateStatus.fromJson(answer(more: {'ready': {'version': '1.0.0.2 DEV.', 'branch': branch, 'commit': commit}}));
      return status.isReady(status.updates.single);
    }

    expect([ready('TOP1002', '1a2b3c4'), ready('TOP1002', 'ddddddd'), ready('TOP1001', '1a2b3c4')], [true, false, false]);
  });

  test('the topview for the TOP on the device', () {
    UpdateStatus of(Map<String, dynamic> installed) => UpdateStatus.fromJson(answer(installed: installed));
    expect(of({}).topviewFor('0.2.1'), isNull);
    expect(of({'topview': '0.2.2'}).topviewFor('0.2.1'), '0.2.2');
    expect(of({'topview': '0.2.2'}).topviewFor('0.3.0'), isNull); // the phone's is newer
    expect(of({'topview': '0.2.2'}).topviewFor(''), isNull);

    String? link(Map<String, dynamic> installed, {bool android = true}) => of(installed).topviewDownload(android: android)?.toString();
    expect(link({'topview': '0.2.2'}), 'https://github.com/CT921/opview/releases/download/v0.2.2/topview-0.2.2.apk');
    expect(link({'topview': '0.2.2'}, android: false), 'https://github.com/CT921/opview/releases');
    expect(link({'topview': '0.2.2', 'topview_out': false}), 'https://github.com/CT921/opview/releases');
    expect(link({'topview_url': 'https://github.com/ct921/opview'}), 'https://github.com/CT921/opview/releases/download/v0.2.1/topview-0.2.1.apk');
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
      expect(link({'topview_url': url}), isNull, reason: url);
    }
    // a version that would lead to another repository's: none, and nothing asked about
    for (final version in ['9.9/../../../../../a/b/releases/download/v9.9', '9.9 ', '9.9?', '9', 'v9.9', '%zz', '9.99999999999999999999']) {
      final status = of({'topview': version});
      expect((status.topview, status.topviewFor('0.2.1'), status.topviewDownload(android: true)), ('', null, null), reason: version);
    }
  });
}
