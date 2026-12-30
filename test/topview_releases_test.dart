// the phone's own look for a newer topview (lib/top/services/topview_releases.dart)

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'fake_github.dart';

const _refs = 'GET https://github.com/CT921/opview/info/refs?service=git-upload-pack';
String _apk(String version) => 'HEAD https://github.com/CT921/opview/releases/download/v$version/topview-$version.apk';

void main() {
  late FakeGitHub github;
  late DateTime now;
  late TopviewReleases releases;

  setUp(() {
    github = FakeGitHub();
    now = DateTime(2026, 12, 30, 20);
    releases = github.releases(now: () => now);
  });

  test('the newest, by its numbers and not as text', () async {
    github.tags = ['v0.2.1', 'v0.10.0', 'v0.9.9', 'v0.3.0'];
    await releases.look('0.3.0');
    expect((releases.newer('0.3.0'), releases.failed, releases.ago), ('0.10.0', false, 0));
    expect(github.asked, [_refs, _apk('0.10.0')]);
    expect(releases.newer('0.10.0'), isNull); // installed meanwhile
  });

  test('nothing newer: no APK asked for', () async {
    github.tags = ['v0.2.1', 'v0.3.0'];
    for (final app in ['0.3.0', '0.3.1']) {
      releases = github.releases(now: () => now);
      await releases.look(app);
      expect((releases.newer(app), releases.failed), (null, false), reason: app);
    }
    expect(github.asked, [_refs, _refs]);
  });

  test('a tag whose APK isn\'t there yet, or never came: the one before it', () async {
    github
      ..tags = ['v0.2.1', 'v0.3.0', 'v0.3.1']
      ..building.add('v0.3.1');
    await releases.look('0.2.1');
    expect(releases.newer('0.2.1'), '0.3.0');
    releases = github.releases(now: () => now);
    await releases.look('0.3.0');
    expect((releases.newer('0.3.0'), releases.ago), (null, 0));
  });

  test('tags that aren\'t releases', () async {
    github.tags = ['v0.4.0-beta', '0.5.0', 'v6', 'v0.7.0/../../../a', 'topv0.8.0', 'v0.99999.0', 'v0.2.1'];
    await releases.look('0.2.1');
    expect((releases.newer('0.2.1'), releases.failed, github.asked.length), (null, false, 1));
  });

  test('not again for an hour, but at once when it\'s asked for. After one that failed: a minute', () async {
    github.tags = ['v0.3.0'];
    await releases.look('0.3.0');
    github.tags = ['v0.3.0', 'v0.3.1'];
    now = now.add(const Duration(minutes: 59));
    await releases.look('0.3.0');
    expect((releases.newer('0.3.0'), releases.ago), (null, 59 * 60));
    await releases.look('0.3.0', within: Duration.zero);
    expect((releases.newer('0.3.0'), releases.ago), ('0.3.1', 0));

    github.tags = null;
    now = now.add(const Duration(hours: 1));
    await releases.look('0.3.0');
    expect((releases.failed, releases.newer('0.3.0'), releases.ago), (true, '0.3.1', 3600)); // what was found still is
    final asked = github.asked.length;
    now = now.add(const Duration(seconds: 59));
    await releases.look('0.3.0');
    expect(github.asked.length, asked);
    github.tags = ['v0.3.0', 'v0.4.0'];
    now = now.add(const Duration(seconds: 1));
    await releases.look('0.3.0');
    expect((releases.failed, releases.newer('0.3.0')), (false, '0.4.0'));

    // the phone's clock was set back: not until it's there again
    now = now.subtract(const Duration(days: 1));
    github.tags = ['v0.5.0'];
    expect(releases.ago, 0);
    await releases.look('0.3.0');
    expect(releases.newer('0.3.0'), '0.5.0');
  });

  test('asked twice at once: one look', () async {
    github.tags = ['v0.3.0'];
    final looks = [releases.look('0.3.0'), releases.look('0.3.0', within: Duration.zero)];
    expect(releases.looking, isTrue);
    await Future.wait(looks);
    expect((releases.looking, github.asked.length), (false, 1));
  });

  test('a build that doesn\'t know its version: never', () async {
    github.tags = ['v0.3.0'];
    await releases.look('');
    expect((github.asked, releases.ago, releases.newer('')), (isEmpty, null, null));
  });

  test('an answer that isn\'t GitHub\'s list: failed, not "nothing newer"', () async {
    for (final (status, body) in [(200, '<html>Sign in to this Wi-Fi</html>'), (404, 'Not Found'), (429, ''), (500, '')]) {
      final releases = TopviewReleases(client: () => MockClient((_) async => http.Response(body, status)));
      await releases.look('0.3.0');
      expect((releases.failed, releases.ago), (true, null), reason: '$status');
    }
    // nor is an APK missing that couldn't be asked for
    final odd = TopviewReleases(
        client: () => MockClient((req) async => req.method == 'HEAD' ? http.Response('', 503) : github.client.send(req).then(http.Response.fromStream)));
    github.tags = ['v0.3.1'];
    await odd.look('0.3.0');
    expect((odd.failed, odd.ago), (true, null));
  });
}
