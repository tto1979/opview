// what's in a repository on GitHub, as anyone sees it: its branches and tags. Asked for as git does. GitHub's API would only answer an
// address 60 times an hour, and a phone shares its operator's with many

import 'dart:async';
import 'package:http/http.dart' as http;

const gitHubTimeout = Duration(seconds: 10);
const _retry = Duration(minutes: 1); // after one that failed, whoever asks

final _ref = RegExp(r'^[0-9a-f]{4}([0-9a-f]{40}) (refs/[^\s\u0000]+)', multiLine: true);

/// "refs/heads/main", "refs/tags/v0.3.0", each with what it's at. [repo]: https://github.com/<owner>/<name>
Future<Map<String, String>> refsOf(http.Client client, String repo) async {
  final response = await client.get(Uri.parse('$repo/info/refs?service=git-upload-pack')).timeout(gitHubTimeout);
  if (response.statusCode != 200 || !response.body.contains('service=git-upload-pack')) {
    throw http.ClientException('$repo: ${response.statusCode}, no list of refs');
  }
  return {for (final match in _ref.allMatches(response.body)) match[2]!: match[1]!};
}

/// something there that's looked at now and then, by whoever wants to know
abstract class GitHubLooks {
  final http.Client Function() _client;
  final DateTime Function() _now; // not a Stopwatch: Android's stands still while the phone sleeps

  GitHubLooks({http.Client Function()? client, DateTime Function()? now})
      : _client = client ?? http.Client.new,
        _now = now ?? DateTime.now;

  Future<void>? _looking;
  DateTime? _tried; // the last look, however it ended
  DateTime? _at; // the last one that got an answer
  bool _failed = false;

  bool get looking => _looking != null;

  /// the last look didn't get an answer: no internet, most likely
  bool get failed => _failed;

  /// s since the last one that did, null without any
  int? get ago {
    final at = _at;
    if (at == null) return null;
    final passed = _now().difference(at).inSeconds;
    return passed < 0 ? 0 : passed; // the phone's clock was set back
  }

  /// [ask], unless that was done [within] this time. Never throws
  Future<void> lookWith(Future<void> Function(http.Client client) ask, Duration within) {
    final tried = _tried;
    if (_looking == null && tried != null) {
      final passed = _now().difference(tried), wait = _failed && within > _retry ? _retry : within;
      if (!passed.isNegative && passed < wait) return Future.value();
    }
    return _looking ??= _look(ask).whenComplete(() => _looking = null);
  }

  Future<void> _look(Future<void> Function(http.Client client) ask) async {
    final client = _client();
    try {
      await ask(client);
      _at = _now();
      _failed = false;
    } on Exception {
      _failed = true; // what was found before still is
    } finally {
      _tried = _now();
      client.close();
    }
  }
}
