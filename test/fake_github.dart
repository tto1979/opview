// GitHub without GitHub: a repository's tags and which of them have their APK, as TopviewReleases asks for them

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/services/topview_releases.dart';

class FakeGitHub {
  /// null: not reached
  List<String>? tags;

  /// tags without an APK (yet)
  final building = <String>{};

  final asked = <String>[];

  late final client = MockClient((req) async {
    asked.add('${req.method} ${req.url}');
    final tags = this.tags;
    if (tags == null) throw http.ClientException('Failed host lookup');
    if (req.method == 'HEAD') {
      final tag = req.url.pathSegments[4];
      return http.Response('', tags.contains(tag) && !building.contains(tag) ? 302 : 404);
    }
    const sha = 'b061e1e325eb153ec54788b86290a4811a207640';
    final refs = [
      for (final tag in tags) ...['refs/tags/$tag', 'refs/tags/$tag^{}'],
    ];
    return http.Response(
        '001e# service=git-upload-pack\n0000014e$sha HEAD\u0000multi_ack symref=HEAD:refs/heads/release\n'
        '0044$sha refs/heads/v9.9.9\n${[for (final ref in refs) '003e$sha $ref\n'].join()}0000',
        200);
  });

  TopviewReleases releases({DateTime Function()? now}) => TopviewReleases(client: () => client, now: now);
}
