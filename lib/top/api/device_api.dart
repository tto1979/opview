// device API for drives, playback, downloads and settings
//
// TOP: webrtcd port 5001, needs the device's pairing code
//      (top/system/opview_api in ct921/openpilot)
// dragonpilot: dashy port 5088, same paths and JSON, no pairing, no /api/routes

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/camera_voice_status.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

const topPort = 5001;
const dashyPort = 5088;
const tokenHeader = 'X-Opview-Token';

/// the device's codes for a refused pairing code (top/system/opview_api/README.md): it's missing or isn't the device's
/// (401: ask for it), or too many wrong ones were tried (429: the right one isn't taken either for retry_after seconds,
/// the one kept isn't forgotten)
const unpairedCode = 'unpaired';
const tooManyAttemptsCode = 'too_many_attempts';
const defaultRetryAfter = 600; // s

const _timeout = Duration(seconds: 8);
const _probeTimeout = Duration(seconds: 4);
// first /api/settings builds the car list on the device
const _settingsTimeout = Duration(seconds: 40);
// a short link is followed (up to 5 redirects), or Mapbox asked, by the device
const _navSearchTimeout = Duration(seconds: 25);

final _segmentRe = RegExp(r'^(.+)--(\d+)$');

enum ApiFlavor { top, dashy }

/// what the TOP port answered when looking for the API
enum Probe {
  ok,
  notFound, // something answers on 5001, without the opview API (TOP not updated, or not TOP)
  refused, // the device is there, nothing listens on 5001 (opview off, webrtcd not running)
  unreachable, // no answer at all (wrong IP, other network, router isolates clients)
  other,
}

class ApiException implements Exception {
  final int status; // 0: no response
  final String message;
  final String? code;
  final Probe? probe; // no_api: what the TOP port answered
  final String detail; // no_api: what each port answered, for the user to report

  ApiException(this.status, this.message, {this.code, this.probe, this.detail = ''});

  bool get unpaired => status == 401;
  bool get tooManyAttempts => code == tooManyAttemptsCode;
  bool get onroad => code == 'onroad';
  bool get noApi => code == 'no_api';

  @override
  String toString() => message;
}

class DeviceInfo {
  final ApiFlavor flavor;
  final bool isOffroad;
  final String dongleId;
  final String version;
  final String deviceType;
  final bool cameraVoice; // it takes this phone's voice for the speed camera's words

  const DeviceInfo({
    required this.flavor,
    required this.isOffroad,
    this.cameraVoice = false,
    this.dongleId = '',
    this.version = '',
    this.deviceType = '',
  });

  factory DeviceInfo.fromInit(Map<String, dynamic> j) {
    final top = j['top'];
    if (top is Map) {
      return DeviceInfo(
        flavor: ApiFlavor.top,
        isOffroad: j['isOffroad'] != false,
        dongleId: '${top['dongle_id'] ?? ''}',
        version: '${top['version'] ?? ''}',
        deviceType: '${top['device_type'] ?? ''}',
        cameraVoice: top['camera_voice'] == true,
      );
    }
    return DeviceInfo(flavor: ApiFlavor.dashy, isOffroad: j['isOffroad'] != false);
  }
}

// -- settings --

class SettingItem {
  final String key;
  final String type;
  final String title;
  final String description; // HTML (<br>, <b>, <h4>)
  final dynamic value;
  final List<String> options;
  final num minVal;
  final num maxVal;
  final num step;
  final String suffix;
  final bool slider; // spin_button_item (TOP): any value from minVal to maxVal, on a slider
  final bool enabled;
  final String? disabledReason;
  // button_item (TOP): the button's text, and the confirmation to ask before writing true
  final String button;
  final String confirm;
  final String confirmButton;

  const SettingItem({
    required this.key,
    required this.type,
    required this.title,
    this.description = '',
    this.value,
    this.options = const [],
    this.minVal = 0,
    this.maxVal = 0,
    this.step = 1,
    this.suffix = '',
    this.slider = false,
    this.enabled = true,
    this.disabledReason,
    this.button = '',
    this.confirm = '',
    this.confirmButton = '',
  });

  factory SettingItem.fromJson(Map<String, dynamic> j) {
    final reason = j['disabled_reason'];
    return SettingItem(
      key: '${j['key']}',
      type: '${j['type']}',
      title: '${j['title'] ?? j['key']}',
      description: '${j['description'] ?? ''}',
      value: j.containsKey('current_value') ? j['current_value'] : j['default'],
      options: (j['options'] as List?)?.map((o) => '$o').toList() ?? const [],
      minVal: (j['min_val'] as num?) ?? 0,
      maxVal: (j['max_val'] as num?) ?? 0,
      step: (j['step'] as num?) ?? 1,
      suffix: '${j['suffix'] ?? ''}',
      slider: j['slider'] == true,
      enabled: j['enabled'] != false,
      disabledReason: reason is String && reason.isNotEmpty ? reason : null,
      button: '${j['button'] ?? ''}',
      confirm: '${j['confirm'] ?? ''}',
      confirmButton: '${j['confirm_button'] ?? ''}',
    );
  }
}

class SettingSection {
  final String title;
  final List<SettingItem> items;

  const SettingSection(this.title, this.items);

  static List<SettingSection> listFromJson(dynamic data) {
    final sections = (data is Map ? data['settings'] : null) as List? ?? const [];
    return [
      for (final s in sections.whereType<Map>())
        SettingSection(
          '${s['title'] ?? ''}',
          [
            for (final i in (s['settings'] as List? ?? const []).whereType<Map>())
              SettingItem.fromJson(i.cast<String, dynamic>()),
          ],
        ),
    ];
  }
}

// -- drives --

class Segment {
  final String name; // <route>--<index>
  final int index;
  final Map<String, int>? files; // file name -> bytes, null until listed
  final int size;

  const Segment({required this.name, required this.index, this.files, this.size = 0});

  bool get playable => files == null || files!.containsKey('qcamera.ts');
}

class RouteInfo {
  final String route;
  final String start; // 'YYYY-MM-DD HH:MM', in the phone's time zone; '' if the device didn't know the time
  final int duration; // seconds
  final int size; // bytes, 0 if unknown
  final List<Segment> segments;

  const RouteInfo({
    required this.route,
    required this.start,
    required this.duration,
    required this.size,
    required this.segments,
  });

  bool get playable => segments.any((s) => s.playable);

  factory RouteInfo.fromJson(Map<String, dynamic> j) {
    final segments = [
      for (final s in (j['segments'] as List? ?? const []).whereType<Map>())
        Segment(
          name: '${s['name']}',
          index: (s['index'] as num?)?.toInt() ?? 0,
          files: (s['files'] as Map?)?.map((k, v) => MapEntry('$k', (v as num).toInt())),
          size: (s['size'] as num?)?.toInt() ?? 0,
        ),
    ]..sort((a, b) => a.index.compareTo(b.index));
    return RouteInfo(
      route: '${j['route']}',
      start: phoneTime(j['start_time'], '${j['start'] ?? ''}'),
      duration: (j['duration'] as num?)?.toInt() ?? segments.length * 60,
      size: (j['size'] as num?)?.toInt() ?? 0,
      segments: segments,
    );
  }
}

/// a drive's time in the phone's time zone: [seconds] since 1970, or without them (dashy, older TOP) [text], the device's
/// 'YYYY-MM-DD HH:MM', which is UTC
String phoneTime(dynamic seconds, String text) {
  final time = seconds is num
      ? DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round())
      : DateTime.tryParse('${text.replaceFirst(' ', 'T')}:00Z')?.toLocal();
  if (time == null) return text;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
}

const _rlogNames = ['rlog.zst', 'rlog.bz2', 'rlog'];

/// a segment's rlog file name, null if it has none
String? rlogOf(Map<String, int> files) {
  for (final name in _rlogNames) {
    if (files.containsKey(name)) return name;
  }
  return null;
}

/// dashy has no /api/routes: group the log root's segment folders into drives
List<RouteInfo> routesFromFiles(dynamic data) {
  final files = (data is Map ? data['files'] : null) as List? ?? const [];
  final byRoute = <String, List<Segment>>{};
  final starts = <String, String>{};
  for (final f in files.whereType<Map>()) {
    if (f['is_dir'] != true) continue;
    final m = _segmentRe.firstMatch('${f['name']}');
    if (m == null) continue;
    final route = m.group(1)!;
    byRoute.putIfAbsent(route, () => []).add(Segment(name: '${f['name']}', index: int.parse(m.group(2)!)));
    final mtime = '${f['mtime'] ?? ''}';
    final first = starts[route];
    if (first == null || mtime.compareTo(first) < 0) starts[route] = mtime;
  }
  final routes = [
    for (final e in byRoute.entries)
      RouteInfo(
        route: e.key,
        start: phoneTime(null, starts[e.key] ?? ''),
        duration: e.value.length * 60,
        size: 0,
        segments: e.value..sort((a, b) => a.index.compareTo(b.index)),
      ),
  ];
  routes.sort((a, b) => b.start.compareTo(a.start));
  return routes;
}

// -- navigation (TOP: /api/nav, top/system/opview_api/nav.py in ct921/openpilot) --

class NavPlace {
  final String name;
  final String address;
  final double latitude;
  final double longitude;

  const NavPlace({this.name = '', this.address = '', required this.latitude, required this.longitude});

  /// null without coordinates
  static NavPlace? fromJson(dynamic j) {
    if (j is! Map) return null;
    final lat = j['latitude'];
    final lon = j['longitude'];
    if (lat is! num || lon is! num) return null;
    return NavPlace(
      name: '${j['name'] ?? ''}',
      address: '${j['address'] ?? ''}',
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
    );
  }

  static List<NavPlace> listFromJson(dynamic j) =>
      (j is List ? j : const []).map(NavPlace.fromJson).whereType<NavPlace>().toList();

  Map<String, dynamic> toJson() => {'name': name, 'address': address, 'latitude': latitude, 'longitude': longitude};

  String get coordinates => '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  /// its name, the coordinates without one
  String get title => name.isNotEmpty ? name : coordinates;

  /// the device keeps 7 decimals
  bool samePlace(NavPlace other) =>
      (latitude - other.latitude).abs() < 1e-6 && (longitude - other.longitude).abs() < 1e-6;
}

class NavStatus {
  final bool enabled; // NavigationEnabled
  final NavPlace? destination;
  final String token; // the Mapbox token masked (pk.eyJ1…abcd), '' without one
  final bool offlineMap; // /data/navigation/offline.pmtiles
  final int offlineMapSize;
  final bool mapdMap; // the maps picked under Offline maps (mapd): the map without the file
  final List<NavPlace> recent;
  final List<NavPlace> favorites;

  /// the traffic ahead on Taiwan's freeways: there with Taiwan's maps picked, on a TOP version with it
  final bool freewayAvailable;
  final bool freewayEnabled; // FreewayTraffic
  final bool hasTdxKey; // the device says no more of it

  const NavStatus({
    this.enabled = false,
    this.destination,
    this.token = '',
    this.offlineMap = false,
    this.offlineMapSize = 0,
    this.mapdMap = false,
    this.recent = const [],
    this.favorites = const [],
    this.freewayAvailable = false,
    this.freewayEnabled = false,
    this.hasTdxKey = false,
  });

  factory NavStatus.fromJson(dynamic j) {
    final m = j is Map ? j : const {};
    final offline = m['offline_map'];
    final freeway = m['freeway'];
    return NavStatus(
      enabled: m['enabled'] == true,
      destination: NavPlace.fromJson(m['destination']),
      token: '${m['token'] ?? ''}',
      offlineMap: offline is Map && offline['present'] == true,
      offlineMapSize: offline is Map ? (offline['size'] as num?)?.toInt() ?? 0 : 0,
      mapdMap: offline is Map && offline['mapd'] == true,
      recent: NavPlace.listFromJson(m['recent']),
      favorites: NavPlace.listFromJson(m['favorites']),
      freewayAvailable: freeway is Map && freeway['available'] == true,
      freewayEnabled: freeway is Map && freeway['enabled'] == true,
      hasTdxKey: freeway is Map && freeway['tdx_key'] == true,
    );
  }

  bool get hasToken => token.isNotEmpty;

  bool isFavorite(NavPlace place) => favorites.any(place.samePlace);
}

/// the phone's language for Mapbox's search (the device asks again without it when Mapbox doesn't search in it)
String navSearchLanguage(String acceptLanguage) => switch (acceptLanguage) {
      'zh-TW' => 'zh-Hant',
      'zh-CN' => 'zh-Hans',
      _ => acceptLanguage,
    };

// -- client --

class DeviceApi {
  final String host;
  final String language; // Accept-Language, e.g. 'zh-TW'
  final http.Client _client;

  ApiFlavor flavor = ApiFlavor.top;
  String? token;
  DeviceInfo? info;

  DeviceApi(this.host, {this.language = 'en', http.Client? client}) : _client = client ?? http.Client();

  int get port => flavor == ApiFlavor.top ? topPort : dashyPort;
  bool get needsPairing => flavor == ApiFlavor.top;
  bool get hasRouteApi => flavor == ApiFlavor.top;

  /// pairing codes are kept per device
  String get deviceKey => pairingKey(info?.dongleId ?? '', host);

  Uri uri(String path, [Map<String, String>? query]) => Uri(
        scheme: 'http',
        host: host,
        port: port,
        path: path,
        queryParameters: (query == null || query.isEmpty) ? null : query,
      );

  /// for URLs handed to a player or the download manager, which can't add headers
  Uri _withToken(String path, [Map<String, String>? query]) {
    final q = {...?query};
    if (needsPairing && token != null) q['token'] = token!;
    return uri(path, q);
  }

  /// find which API the device has: TOP first, then dashy
  Future<DeviceInfo> connect() async {
    final details = <String>[];
    Probe? topProbe;
    for (final candidate in [ApiFlavor.top, ApiFlavor.dashy]) {
      flavor = candidate;
      Probe probe;
      String what;
      try {
        final r = await _client.get(uri('/api/init'), headers: _headers()).timeout(_probeTimeout);
        final data = r.statusCode == 200 ? _decode(r) : null;
        final found = data is Map ? DeviceInfo.fromInit(data.cast<String, dynamic>()) : null;
        // dragonpilot's webrtcd on 5001 has no /api/init, so a TOP reply here is always TOP
        if (found != null && (candidate != ApiFlavor.top || found.flavor == ApiFlavor.top)) {
          flavor = found.flavor;
          info = found;
          return found;
        }
        probe = Probe.notFound;
        what = 'HTTP ${r.statusCode}';
      } on TimeoutException {
        probe = Probe.unreachable;
        what = 'timeout';
      } catch (e) {
        final text = '$e';
        probe = classifyError(text);
        what = text.length > 120 ? text.substring(0, 120) : text;
      }
      topProbe ??= probe;
      details.add('$host:$port  $what');
    }
    flavor = ApiFlavor.top;
    throw ApiException(0, 'no api', code: 'no_api', probe: topProbe, detail: details.join('\n'));
  }

  Future<List<SettingSection>> settings() async =>
      SettingSection.listFromJson(await _json('GET', '/api/settings', timeout: _settingsTimeout));

  /// returns the value the device saved
  Future<dynamic> setParam(String key, dynamic value) async {
    final data = await _json('POST', '/api/settings/params/$key', body: {'value': value});
    return data is Map ? data['value'] : value;
  }

  /// the road the driver says the car is on, elevated or surface, where one's over the other
  Future<void> setRoadLevel(String level) async {
    await _json('POST', '/api/road_level', body: {'level': level});
  }

  Future<List<RouteInfo>> routes() async {
    if (hasRouteApi) {
      final data = await _json('GET', '/api/routes');
      final list = (data is Map ? data['routes'] : null) as List? ?? const [];
      return [for (final r in list.whereType<Map>()) RouteInfo.fromJson(r.cast<String, dynamic>())];
    }
    return routesFromFiles(await _json('GET', '/api/files', query: {'path': '/'}));
  }

  /// files of one segment, name -> bytes
  Future<Map<String, int>> segmentFiles(Segment segment) async {
    if (segment.files != null) return segment.files!;
    final data = await _json('GET', '/api/files', query: {'path': segment.name});
    final files = (data is Map ? data['files'] : null) as List? ?? const [];
    return {
      for (final f in files.whereType<Map>())
        if (f['is_dir'] != true) '${f['name']}': (f['size'] as num?)?.toInt() ?? 0,
    };
  }

  /// fresh driving state (downloads are off while driving on TOP)
  Future<bool> isOffroad() async {
    final data = await _json('GET', '/api/init');
    return !(data is Map && data['isOffroad'] == false);
  }

  /// checks the pairing code with a cheap authenticated request
  Future<void> checkPairing() async {
    await _json('GET', '/api/files', query: {'path': '/'});
  }

  // navigation: TOP only, 404 from TOP versions before it
  bool get hasNavApi => flavor == ApiFlavor.top;

  Future<NavStatus> navStatus() async => NavStatus.fromJson(await _json('GET', '/api/nav'));

  /// a Google / Apple Maps link, "lat, lon", or a name (Mapbox, needs the token on the device)
  Future<List<NavPlace>> navSearch(String query) async {
    final data = await _json('POST', '/api/nav/search',
        body: {'query': query, 'language': navSearchLanguage(language)}, timeout: _navSearchTimeout);
    return NavPlace.listFromJson(data is Map ? data['results'] : null);
  }

  /// the place as the device saved it (NavDestination, and the recent places)
  Future<NavPlace> setNavDestination(NavPlace place) async =>
      NavPlace.fromJson(await _json('POST', '/api/nav/destination', body: place.toJson())) ?? place;

  Future<void> clearNavDestination() async {
    await _json('POST', '/api/nav/destination/clear', body: const <String, dynamic>{});
  }

  Future<void> setNavFavorite(NavPlace place, bool favorite) async {
    await _json('POST', '/api/nav/favorite', body: {'action': favorite ? 'add' : 'remove', ...place.toJson()});
  }

  /// '' removes it. The device checks it with Mapbox: verified null when it couldn't (no internet), kept anyway
  Future<({String token, bool? verified})> setNavToken(String token) async {
    final data = await _json('POST', '/api/nav/token', body: {'token': token.trim()});
    final m = data is Map ? data : const {};
    final verified = m['verified'];
    return (token: '${m['token'] ?? ''}', verified: verified is bool ? verified : null);
  }

  Future<void> setFreewayTraffic(bool enabled) async {
    await _json('POST', '/api/nav/freeway', body: {'enabled': enabled});
  }

  /// the driver's key of 交通部's TDX, both '' to remove it. The device asks TDX about it: null when it couldn't, kept anyway
  Future<bool?> setTdxKey(String clientId, String clientSecret) async {
    final data = await _json('POST', '/api/nav/tdx_key', body: {'client_id': clientId.trim(), 'client_secret': clientSecret.trim()});
    final verified = data is Map ? data['verified'] : null;
    return verified is bool ? verified : null;
  }

  // software updates: TOP only, 404 from TOP versions before it
  bool get hasUpdateApi => flavor == ApiFlavor.top;

  /// the device looks for a newer TOP by itself when this is asked, now and then: checking until it has
  Future<UpdateStatus> updateStatus() async => UpdateStatus.fromJson(await _json('GET', '/api/update'));

  Future<UpdateStatus> checkUpdate() async =>
      UpdateStatus.fromJson(await _json('POST', '/api/update/check', body: const <String, dynamic>{}));

  /// downloaded, then the device restarts with it
  Future<UpdateStatus> startUpdate(TopUpdate update) async =>
      UpdateStatus.fromJson(await _json('POST', '/api/update/start', body: {'branch': update.branch, 'commit': update.commit}));

  /// what's downloaded already: the device restarts with it, if it's still the one that was shown
  Future<UpdateStatus> installUpdate(String branch, String commit) async =>
      UpdateStatus.fromJson(await _json('POST', '/api/update/install', body: {'branch': branch, 'commit': commit}));

  // the speed camera's words in this phone's voice
  bool get hasCameraVoice => info?.cameraVoice ?? false;

  Future<CameraVoiceStatus> cameraVoice() async => CameraVoiceStatus.fromJson(await _json('GET', '/api/camera_voice'));

  /// sentence by sentence, used only once the device has all of them (saveCameraVoice)
  Future<void> startCameraVoice() async => _json('POST', '/api/camera_voice/start', body: const <String, dynamic>{});

  Future<void> sendCameraVoiceClip(String name, Uint8List wav) async =>
      _json('POST', '/api/camera_voice/clip', body: {'name': name, 'wav': base64Encode(wav)});

  Future<CameraVoiceStatus> saveCameraVoice(String voice) async =>
      CameraVoiceStatus.fromJson(await _json('POST', '/api/camera_voice/save', body: {'voice': voice}));

  Future<CameraVoiceStatus> resetCameraVoice() async =>
      CameraVoiceStatus.fromJson(await _json('POST', '/api/camera_voice/reset', body: const <String, dynamic>{}));

  Uri routeManifest(String route) => _withToken('/api/manifest.m3u8', {'route': route});
  Uri fileManifest(String file) => _withToken('/api/manifest.m3u8', {'file': file});
  Uri downloadUrl(String file) => _withToken('/download/$file');

  Map<String, String> _headers() => {
        'Accept-Language': language,
        if (needsPairing && token != null) tokenHeader: token!,
      };

  Future<dynamic> _json(String method, String path,
      {Map<String, String>? query, Object? body, Duration timeout = _timeout}) async {
    final headers = _headers();
    http.Response r;
    try {
      if (method == 'POST') {
        headers['Content-Type'] = 'application/json';
        r = await _client.post(uri(path, query), headers: headers, body: jsonEncode(body)).timeout(timeout);
      } else {
        r = await _client.get(uri(path, query), headers: headers).timeout(timeout);
      }
    } on TimeoutException {
      throw ApiException(0, 'timeout', code: 'timeout');
    } catch (e) {
      throw ApiException(0, '$e', code: 'network');
    }
    final data = _decode(r);
    if (r.statusCode != 200) {
      final body = data is Map ? data : const {};
      final error = body['error'];
      final code = body['code'];
      final retryAfter = body['retry_after'];
      throw ApiException(
        r.statusCode,
        code == tooManyAttemptsCode
            ? T.pairingLocked(retryAfter is num ? retryAfter.ceil() : defaultRetryAfter)
            : error is String && error.isNotEmpty
                ? error
                : 'HTTP ${r.statusCode}',
        code: code is String ? code : null,
      );
    }
    return data;
  }

  static dynamic _decode(http.Response r) {
    if (r.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}

/// what a device's pairing code is kept under: its dongle id, the host before it's known
String pairingKey(String dongleId, String host) => dongleId.isNotEmpty ? dongleId : host;

/// pairing codes per device (pairingKey)
class PairingStore {
  static String _key(String device) => 'opview_pairing_$device';

  static Future<String?> load(String device) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key(device));
  }

  static Future<void> save(String device, String code) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(device), code);
  }

  static Future<void> clear(String device) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(device));
  }
}

/// a socket error -> what it means for finding the device
Probe classifyError(String error) {
  final e = error.toLowerCase();
  if (e.contains('refused')) return Probe.refused;
  if (e.contains('timed out') || e.contains('timeout') || e.contains('no route') || e.contains('unreachable')) {
    return Probe.unreachable;
  }
  return Probe.other;
}

/// phone locale -> Accept-Language the device understands (zh-TW / zh-CN, else the language)
String acceptLanguage(String languageCode, {String? scriptCode, String? countryCode}) {
  if (languageCode == 'zh') {
    final simplified = scriptCode == 'Hans' || countryCode == 'CN' || countryCode == 'SG';
    return simplified ? 'zh-CN' : 'zh-TW';
  }
  if (languageCode == 'pt') return 'pt-BR';
  return languageCode;
}

/// description HTML -> plain text with line breaks
String htmlToText(String html) {
  var s = html.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<h\d[^>]*>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'</h\d>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  return s.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = bytes.toDouble();
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return '${v.toStringAsFixed(v >= 100 || u == 0 ? 0 : 1)} ${units[u]}';
}
