// GitHub without GitHub: topview's tags and which of them have their APK, and TOP's branches with their versions, as TopviewReleases and
// TopReleases ask for them

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:opview/top/services/topview_releases.dart';

class FakeGitHub {
  /// null: not reached
  List<String>? tags;

  /// tags without an APK (yet)
  final building = <String>{};

  /// openpilot's branches: the first of their last commit's digits, and its version, null for one without. Null: not reached
  Map<String, (String, String?)>? tops;

  final asked = <String>[];

  static String sha(String digits) => digits.padRight(40, '0');

  static http.Response _refs(Map<String, String> refs) => http.Response(
      '001e# service=git-upload-pack\n0000014e${sha('abc')} HEAD\u0000multi_ack symref=HEAD:refs/heads/release\n'
      '${[for (final MapEntry(:key, :value) in refs.entries) '003e${sha(value)} $key\n'].join()}0000',
      200);

  late final client = MockClient((req) async {
    asked.add('${req.method} ${req.url}');
    if (req.url.path.contains('/openpilot/')) {
      final tops = this.tops;
      if (tops == null) throw http.ClientException('Failed host lookup');
      if (req.url.host == 'github.com') return _refs({for (final MapEntry(:key, :value) in tops.entries) 'refs/heads/$key': value.$1});
      final version = tops.values.where((t) => sha(t.$1) == req.url.pathSegments[2]).firstOrNull?.$2;
      return version == null ? http.Response('404: Not Found', 404) : http.Response('#define COMMA_VERSION "$version"\n', 200);
    }
    final tags = this.tags;
    if (tags == null) throw http.ClientException('Failed host lookup');
    if (req.method == 'HEAD') {
      final tag = req.url.pathSegments[4];
      return http.Response('', tags.contains(tag) && !building.contains(tag) ? 302 : 404);
    }
    return _refs({
      'refs/heads/v9.9.9': 'b06',
      for (final tag in tags) ...{'refs/tags/$tag': 'b06', 'refs/tags/$tag^{}': 'c07'},
    });
  });

  TopviewReleases releases({DateTime Function()? now}) => TopviewReleases(client: () => client, now: now);
  TopReleases topReleases({DateTime Function()? now}) => TopReleases(client: () => client, now: now);
}
