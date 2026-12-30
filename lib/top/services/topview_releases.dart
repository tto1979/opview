// which newer topview there is for this phone. The phone looks itself, at the repository's tags and whether that one's APK is
// there: with no device, with the car on, and whatever TOP the device has. In the repository this one was built from (topviewRepo)

import 'package:http/http.dart' as http;
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/github.dart';

const _tries = 3; // tags whose APK is looked for: a release that failed leaves one without

final _tag = RegExp(r'^refs/tags/v(\d{1,4}(?:\.\d{1,4}){1,3})$');

class TopviewReleases extends GitHubLooks {
  static var instance = TopviewReleases();

  TopviewReleases({super.client, super.now});

  String? _newer;

  /// the newest one that can be downloaded, when it's newer than [app]
  String? newer(String app) {
    final version = _newer;
    return version != null && isNewer(version, app) ? version : null;
  }

  /// unless it did [within] this time. Never throws. Nothing for a build that doesn't know its version
  Future<void> look(String app, {Duration within = const Duration(hours: 1)}) =>
      versionNumbers(app).isEmpty ? Future.value() : lookWith((client) => _look(client, app), within);

  Future<void> _look(http.Client client, String app) async {
    final refs = await refsOf(client, topviewRepo);
    final tags = refs.keys.map(_tag.firstMatch).nonNulls.map((match) => match[1]!).where((v) => isNewer(v, app)).toList()
      ..sort((a, b) => isNewer(a, b) ? -1 : (isNewer(b, a) ? 1 : 0));
    String? newer;
    for (final version in tags.take(_tries)) {
      if (!await _isThere(client, version)) continue;
      newer = version;
      break;
    }
    _newer = newer;
  }

  /// the tag is there some minutes before its APK
  Future<bool> _isThere(http.Client client, String version) async {
    final request = http.Request('HEAD', topviewLink(version, android: true))..followRedirects = false; // to where the file is
    final response = await client.send(request).timeout(gitHubTimeout);
    await response.stream.drain<void>().timeout(gitHubTimeout);
    if (response.statusCode == 404) return false;
    if (response.statusCode >= 400) throw http.ClientException('${response.statusCode}');
    return true;
  }
}
