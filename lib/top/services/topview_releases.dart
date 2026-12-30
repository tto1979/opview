// which newer topview there is for this phone. The phone looks itself, at the repository's tags and whether that one's APK is
// there: with no device, with the car on, and whatever TOP the device has. In the repository this one was built from (topviewRepo)

import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/update_status.dart';

const _timeout = Duration(seconds: 10);
const _retry = Duration(minutes: 1); // after one that failed, whoever asks
const _tries = 3; // tags whose APK is looked for: a release that failed leaves one without

final _tag = RegExp(r' refs/tags/v(\d{1,4}(?:\.\d{1,4}){1,3})(?:\^\{\})?$', multiLine: true);

class TopviewReleases {
  static var instance = TopviewReleases();

  final http.Client Function() _client;
  final DateTime Function() _now; // not a Stopwatch: Android's stands still while the phone sleeps

  TopviewReleases({http.Client Function()? client, DateTime Function()? now})
      : _client = client ?? http.Client.new,
        _now = now ?? DateTime.now;

  Future<void>? _looking;
  DateTime? _tried; // the last look, however it ended
  DateTime? _at; // the last one that got an answer
  String? _newer;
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

  /// the newest one that can be downloaded, when it's newer than [app]
  String? newer(String app) {
    final version = _newer;
    return version != null && isNewer(version, app) ? version : null;
  }

  /// unless it did [within] this time. Never throws. Nothing for a build that doesn't know its version
  Future<void> look(String app, {Duration within = const Duration(hours: 1)}) {
    if (versionNumbers(app).isEmpty) return Future.value();
    final tried = _tried;
    if (_looking == null && tried != null) {
      final passed = _now().difference(tried), wait = _failed && within > _retry ? _retry : within;
      if (!passed.isNegative && passed < wait) return Future.value();
    }
    return _looking ??= _look(app).whenComplete(() => _looking = null);
  }

  Future<void> _look(String app) async {
    final client = _client();
    try {
      final tags = {for (final version in await _tags(client)) if (isNewer(version, app)) version}.toList()
        ..sort((a, b) => isNewer(a, b) ? -1 : (isNewer(b, a) ? 1 : 0));
      String? newer;
      for (final version in tags.take(_tries)) {
        if (!await _isThere(client, version)) continue;
        newer = version;
        break;
      }
      _newer = newer;
      _at = _now();
      _failed = false;
    } on Exception {
      _failed = true; // what was found before still is
    } finally {
      _tried = _now();
      client.close();
    }
  }

  /// what `git ls-remote` asks for, as the device does. GitHub's API would only answer an address 60 times an hour, and a phone
  /// shares its operator's with many
  Future<List<String>> _tags(http.Client client) async {
    final response = await client.get(Uri.parse('$topviewRepo/info/refs?service=git-upload-pack')).timeout(_timeout);
    if (response.statusCode != 200 || !response.body.contains('service=git-upload-pack')) {
      throw http.ClientException('${response.statusCode}, no list of tags');
    }
    return [for (final match in _tag.allMatches(response.body)) match[1]!];
  }

  /// the tag is there some minutes before its APK
  Future<bool> _isThere(http.Client client, String version) async {
    final request = http.Request('HEAD', topviewLink(version, android: true))..followRedirects = false; // to where the file is
    final response = await client.send(request).timeout(_timeout);
    await response.stream.drain<void>().timeout(_timeout);
    if (response.statusCode == 404) return false;
    if (response.statusCode >= 400) throw http.ClientException('${response.statusCode}');
    return true;
  }
}
