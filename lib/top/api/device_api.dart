// device API for drives, playback, downloads and settings
//
// TOP: webrtcd port 5001, needs the device's pairing code
//      (top/system/opview_api in ct921/openpilot)
// dragonpilot: dashy port 5088, same paths and JSON, no pairing, no /api/routes

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/camera_voice_status.dart';
import 'package:opview/top/api/device_identity.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/api/ssh_status.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/secrets.dart';

const topPort = 5001;
const dashyPort = 5088;
const tokenHeader = 'X-Opview-Token';

/// the device's codes for a refused pairing code (top/system/opview_api/README.md): it's missing or isn't the device's
/// (401: ask for it), or too many wrong ones were tried (429: the right one isn't taken either for retry_after seconds,
/// the one kept isn't forgotten)
const unpairedCode = 'unpaired';
const tooManyAttemptsCode = 'too_many_attempts';
const defaultRetryAfter = 600; // s

/// who answers now isn't the device it was connected to (DeviceApi.check): another one has its address, or it says it's the same one and
/// can't prove it. Not sent the pairing code, as if nobody answered
const anotherDeviceCode = 'another_device';
const unprovenCode = 'unproven';

const _timeout = Duration(seconds: 8);
const _probeTimeout = Duration(seconds: 4);
// first /api/settings builds the car list on the device
const _settingsTimeout = Duration(seconds: 40);
// it may look at the car's messages for a few seconds, and load what reads them first
const _offroadTimeout = Duration(seconds: 15);
// a short link is followed (up to 5 redirects), or Mapbox asked, by the device
const _navSearchTimeout = Duration(seconds: 25);

/// the longest answer that's read: the drives of a full disk are some hundred kB
const _longestAnswer = 16 * 1024 * 1024;
const _longestInit = 256 * 1024;

/// turned off on the device only, whatever it says about them here: whoever has the pairing code could open the live view and the drives to
/// the whole network. (An older TOP lets them be turned off from here.)
const onlyOnDevice = {'OpviewStreamPairing', 'FleetManagerPairing'};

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

  /// not something of the device's API: malformed, or longer than any of its answers
  factory ApiException.badAnswer() => ApiException(502, T.badAnswer, code: 'bad_answer');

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
  final bool home; // it says which car it is, and lets a phone in over SSH (/api/home, /api/ssh)
  final String? proof; // that it's the device the app was paired with (device_identity.dart)

  const DeviceInfo({
    required this.flavor,
    required this.isOffroad,
    this.cameraVoice = false,
    this.home = false,
    this.proof,
    this.dongleId = '',
    this.version = '',
    this.deviceType = '',
  });

  factory DeviceInfo.fromInit(Map<String, dynamic> j) {
    final top = j['top'];
    if (top is Map) {
      return DeviceInfo(
        flavor: ApiFlavor.top,
        isOffroad: j['isOffroad'] == true, // not said: not known to be parked
        dongleId: dongleIdOf(top['dongle_id']),
        version: '${top['version'] ?? ''}',
        deviceType: '${top['device_type'] ?? ''}',
        cameraVoice: top['camera_voice'] == true,
        home: top['home'] == true,
        proof: proofOf(top),
      );
    }
    return DeviceInfo(flavor: ApiFlavor.dashy, isOffroad: j['isOffroad'] == true);
  }
}

/// top.proof of /api/init, null without one
String? proofOf(Map<Object?, Object?> top) {
  final proof = top['proof'];
  return proof is String ? proof : null;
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

  /// a number between two others: without a range that makes sense it's only shown
  bool get hasRange => maxVal > minVal;

  /// what the button does goes on by now, with its progress as the value: the device takes no other then, and gives no reason
  bool get underWay => type == 'button_item' && !enabled && disabledReason == null;

  /// the device can have another value without a setting that's changed: its maps, speed limits, freeway traffic
  bool get changesByItself => type == 'button_item' || type == 'text_item';

  factory SettingItem.fromJson(Map<String, dynamic> j) {
    final reason = j['disabled_reason'], enabled = j['enabled'], step = numberOf(j['step']);
    final value = j.containsKey('current_value') ? j['current_value'] : j['default'];
    final locked = onlyOnDevice.contains(j['key']) && value == true;
    // one like 1e300 to 1e301 can't be drawn. Not a number at all: no range
    num? bound(String name) => j[name] == null ? 0 : numberOf(j[name])?.clamp(-1e9, 1e9);
    final minVal = bound('min_val'), maxVal = bound('max_val');
    final range = minVal != null && maxVal != null;
    return SettingItem(
      key: '${j['key']}',
      type: '${j['type']}',
      title: '${j['title'] ?? j['key']}',
      description: '${j['description'] ?? ''}',
      value: value is num ? numberOf(value) : value,
      options: [for (final o in listOf(j['options'])) '$o'],
      minVal: range ? minVal : 0,
      maxVal: range ? maxVal : 0,
      step: step != null && step > 0 ? step : 1,
      suffix: '${j['suffix'] ?? ''}',
      slider: j['slider'] == true,
      // dashy doesn't say it. Anything else than true or nothing isn't a yes
      enabled: !locked && (enabled == null || enabled == true),
      disabledReason: reason is String && reason.isNotEmpty ? reason : (locked ? T.onlyOnDevice : null),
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

  static List<SettingSection> listFromJson(dynamic data) => [
        for (final s in mapsOf(data is Map ? data['settings'] : null))
          SettingSection('${s['title'] ?? ''}', [for (final i in mapsOf(s['settings'])) SettingItem.fromJson(i)]),
      ];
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
    Map<String, int>? sizes(Object? files) => files is Map ? {for (final f in files.entries) '${f.key}': intOf(f.value) ?? 0} : null;
    final segments = [
      for (final s in mapsOf(j['segments']))
        Segment(name: '${s['name']}', index: intOf(s['index']) ?? 0, files: sizes(s['files']), size: intOf(s['size']) ?? 0),
    ]..sort((a, b) => a.index.compareTo(b.index));
    return RouteInfo(
      route: '${j['route']}',
      start: phoneTime(j['start_time'], '${j['start'] ?? ''}'),
      duration: intOf(j['duration']) ?? segments.length * 60,
      size: intOf(j['size']) ?? 0,
      segments: segments,
    );
  }
}

/// a drive's time in the phone's time zone: [seconds] since 1970, or without them (dashy, older TOP) [text], the device's
/// 'YYYY-MM-DD HH:MM', which is UTC
String phoneTime(dynamic seconds, String text) {
  final time = seconds is num && seconds.abs() < 1e11 // any year up to some thousand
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
  final byRoute = <String, List<Segment>>{};
  final starts = <String, String>{};
  for (final f in mapsOf(data is Map ? data['files'] : null)) {
    if (f['is_dir'] != true) continue;
    final m = _segmentRe.firstMatch('${f['name']}');
    final index = int.tryParse(m?.group(2) ?? '');
    if (m == null || index == null) continue;
    final route = m.group(1)!;
    byRoute.putIfAbsent(route, () => []).add(Segment(name: '${f['name']}', index: index));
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
    final lat = numberOf(j['latitude']);
    final lon = numberOf(j['longitude']);
    if (lat == null || lon == null) return null;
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
      offlineMapSize: offline is Map ? intOf(offline['size']) ?? 0 : 0,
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

  final Lookup _lookup;

  ApiFlavor flavor = ApiFlavor.top;
  String? token;
  DeviceInfo? _info;
  DeviceInfo? get info => _info;

  /// what it's called from then on, too
  set info(DeviceInfo? info) {
    _info = info;
    if (info != null) T.device = deviceModel(info.deviceType);
  }

  /// this one didn't prove to be the device this phone was paired with (loadPairing): the code kept wasn't taken for it, and it's only paired
  /// again when the driver says so. The device's code was reset, it has an older TOP now, or it's another device
  bool unproven = false;

  Answerer? _answerer; // of /api/init
  String? _address; // where that was: everything else goes there, not to a name (addressesOf)

  /// it proved to be the paired device the last time it was asked. False without a key to tell by (an older TOP, or one behind a router
  /// that changes its address)
  bool proven = false;

  /// it didn't answer since: by the time something does there, that can be another device. Asked who it is before it's sent the code again
  bool _lost = false;

  /// the code that was entered for this device before it had a key to prove itself with, or before this app asked for it: only sent once
  /// the driver says that this is the device (pairing.dart)
  String? toConfirm;

  DeviceApi(this.host, {this.language = 'en', http.Client? client, Lookup lookup = lookUp})
      : _client = client ?? http.Client(),
        _lookup = lookup;

  int get port => flavor == ApiFlavor.top ? topPort : dashyPort;
  bool get needsPairing => flavor == ApiFlavor.top;
  bool get hasRouteApi => flavor == ApiFlavor.top;

  /// where it answered, for what else is asked there (SSH)
  String get address => _address ?? host;

  /// pairing codes are kept per device
  String get deviceKey => pairingKey(info?.dongleId ?? '', host);

  Uri uri(String path, [Map<String, String>? query]) => Uri(
        scheme: 'http',
        host: address,
        port: port,
        path: path,
        queryParameters: (query == null || query.isEmpty) ? null : query,
      );

  /// takes the pairing code kept for the device that answered (connect), if it's the one it was paired with
  Future<void> loadPairing() async {
    final kept = await PairingStore.forDevice(deviceKey, _answerer ?? Answerer(address: host, nonce: ''));
    token = kept.code;
    unproven = kept.unproven;
    toConfirm = kept.toConfirm;
    final key = token == null ? null : await PairingStore.loadKey(deviceKey);
    proven = key != null && (_answerer?.provenWith(key) ?? false);
  }

  /// the device didn't take [token]: it isn't its code any more. Neither kept nor sent again, it would count as a wrong one each time
  Future<void> forgetCode() async {
    if (token == null) return; // none was sent: the one kept may well be right (see unproven)
    token = null;
    await PairingStore.clear(deviceKey);
  }

  /// the driver has just entered [token], and the device took it. What was kept of this device isn't true any more
  Future<void> keepPairing() async {
    final code = token;
    if (!needsPairing || code == null) return;
    unproven = false;
    toConfirm = null;
    final proof = _answerer?.proof; // an older TOP has none
    String? key;
    for (var tries = proof == null ? 0 : 2; tries > 0 && key == null; tries--) {
      try {
        final data = await _json('GET', '/api/device_key');
        final said = data is Map ? data['key'] : null;
        if (isDeviceKey(said)) key = said as String;
      } on ApiException {
        // again, else with the next question for the code
      }
    }
    // one that doesn't prove it now wouldn't later either (behind a router that changes its address, say): confirmed each time, then
    proven = key != null && (_answerer?.provenWith(key) ?? false);
    await PairingStore.save(deviceKey, code, address: address, key: proven ? key : null, keyless: proof == null);
  }

  /// [text], from a player that has the code in the video's address (_manifest), without it
  String withoutCode(String text) => token == null ? text : text.replaceAll(token!, '······');

  /// find which API the device has: TOP first, then dashy. What was known of it stays when nobody answers
  Future<DeviceInfo> connect() async {
    final flavorBefore = flavor, addressBefore = _address;
    try {
      return await _find();
    } catch (_) {
      flavor = flavorBefore;
      _address = addressBefore;
      rethrow;
    }
  }

  Future<DeviceInfo> _find() async {
    final addresses = await addressesOf(host, _lookup);
    if (addresses == null) throw ApiException(400, T.notLocal, code: 'not_local');
    final details = <String>[if (addresses.isEmpty) '$host  name not found'];
    Probe? topProbe = addresses.isEmpty ? Probe.other : null;
    for (final (candidate, address) in [for (final c in [ApiFlavor.top, ApiFlavor.dashy]) for (final a in addresses) (c, a)]) {
      flavor = candidate;
      _address = address;
      Probe probe;
      String what;
      try {
        final nonce = candidate == ApiFlavor.top ? newNonce() : null; // dashy has no pairing
        final r = await _client.getUpTo(_longestInit, uri('/api/init', {if (nonce != null) 'nonce': nonce}),
            headers: {'Accept-Language': language}).timeout(_probeTimeout);
        final data = r.statusCode == 200 ? _decode(r) : null;
        final found = data is Map ? DeviceInfo.fromInit(data.cast<String, dynamic>()) : null;
        // dragonpilot's webrtcd on 5001 has no /api/init, so a TOP reply here is always TOP
        if (found != null && (candidate != ApiFlavor.top || found.flavor == ApiFlavor.top)) {
          flavor = found.flavor;
          info = found;
          _answerer = Answerer(address: address, nonce: nonce ?? '', proof: found.proof);
          _lost = false;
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
      details.add('$address:$port  $what');
    }
    throw ApiException(0, 'no api', code: 'no_api', probe: topProbe, detail: details.join('\n'));
  }

  /// who's at its address now, and what it does, asked without the pairing code: the device it was connected to, or an ApiException. When
  /// there's a key to tell by, it has to prove it anew
  Future<DeviceInfo> check() async {
    final nonce = needsPairing ? newNonce() : null;
    final http.Response r;
    try {
      r = await _client.getUpTo(_longestInit, uri('/api/init', {if (nonce != null) 'nonce': nonce}),
          headers: {'Accept-Language': language}).timeout(_probeTimeout);
    } on TimeoutException {
      _lost = true;
      throw ApiException(0, 'timeout', code: 'timeout');
    } catch (e) {
      _lost = true;
      throw ApiException(0, '$e', code: 'network');
    }
    final data = r.statusCode == 200 ? _decode(r) : null;
    final found = data is Map ? DeviceInfo.fromInit(data.cast<String, dynamic>()) : null;
    final before = info?.dongleId ?? '';
    if (found == null || found.flavor != flavor || before.isNotEmpty && found.dongleId != before) {
      _lost = true;
      throw ApiException(0, T.anotherDevice, code: anotherDeviceCode);
    }
    final answerer = Answerer(address: address, nonce: nonce ?? '', proof: found.proof);
    final key = needsPairing && token != null ? await PairingStore.loadKey(deviceKey) : null;
    if (key != null && !answerer.provenWith(key)) {
      _lost = true;
      proven = false;
      throw ApiException(0, T.unprovenDevice, code: unprovenCode);
    }
    proven = key != null;
    info = found;
    _answerer = answerer;
    _lost = false;
    return found;
  }

  Future<List<SettingSection>> settings() async =>
      _read(await _json('GET', '/api/settings', timeout: _settingsTimeout), SettingSection.listFromJson);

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
      return _read(await _json('GET', '/api/routes'),
          (data) => [for (final r in mapsOf(data is Map ? data['routes'] : null)) RouteInfo.fromJson(r)]);
    }
    return _read(await _json('GET', '/api/files', query: {'path': '/'}), routesFromFiles);
  }

  /// files of one segment, name -> bytes
  Future<Map<String, int>> segmentFiles(Segment segment) async {
    if (segment.files != null) return segment.files!;
    final data = await _json('GET', '/api/files', query: {'path': segment.name});
    return {
      for (final f in mapsOf(data is Map ? data['files'] : null))
        if (f['is_dir'] != true) '${f['name']}': intOf(f['size']) ?? 0,
    };
  }

  /// fresh driving state (downloads are off while driving on TOP). Only when the device says so: an answer without it isn't a yes
  Future<bool> isOffroad() async => (await check()).isOffroad;

  /// checks the pairing code with a cheap authenticated request
  Future<void> checkPairing() async {
    await _json('GET', '/api/files', query: {'path': '/'});
  }

  /// whether the device takes [token]
  Future<bool> pairingWorks() async {
    try {
      await checkPairing();
      return true;
    } on ApiException catch (e) {
      if (e.unpaired) return false;
      rethrow;
    }
  }

  // the first page, and SSH: on a TOP that has them (top.home)
  bool get hasHomeApi => info?.home ?? false;

  Future<HomeStatus> homeStatus() async => _read(await _json('GET', '/api/home'), HomeStatus.fromJson);

  /// openpilot kept off with the car on, as "Go Offroad" on the device. Refused while it steers (or that isn't known), and the way back with
  /// the car on anywhere but in P
  Future<HomeStatus> setOffroadMode(bool enabled) async => _read(
      await _json('POST', '/api/home/offroad_mode', body: {'enabled': enabled}, timeout: _offroadTimeout), HomeStatus.fromJson);

  /// how it is with this phone's public key on the device
  Future<SshStatus> sshStatus(String key) async => _read(await _json('POST', '/api/ssh/key', body: {'key': key}), SshStatus.fromJson);

  /// asks for [key] to be allowed, by somebody at the device
  Future<SshStatus> requestSsh(String key, String name) async =>
      _read(await _json('POST', '/api/ssh/request', body: {'key': key, 'name': name}), SshStatus.fromJson);

  Future<void> forgetSsh(String key) async => _json('POST', '/api/ssh/forget', body: {'key': key});

  /// the key that the device's SSH server has, which it proved to be the paired device with. No other one is connected to
  Future<String> sshHostKey() async {
    final nonce = newNonce();
    final data = await _json('POST', '/api/ssh/host', body: {'nonce': nonce});
    final hostKey = data is Map ? data['host_key'] : null, proof = data is Map ? data['proof'] : null;
    final key = await PairingStore.loadKey(deviceKey);
    if (hostKey is! String || key == null || proof != sshHostProof(key, nonce, hostKey)) {
      throw ApiException(403, T.sshUnproven, code: 'ssh_unproven');
    }
    return hostKey;
  }

  // navigation: TOP only, 404 from TOP versions before it
  bool get hasNavApi => flavor == ApiFlavor.top;

  Future<NavStatus> navStatus() async => _read(await _json('GET', '/api/nav'), NavStatus.fromJson);

  /// a Google / Apple Maps link, "lat, lon", or a name (Mapbox, needs the token on the device)
  Future<List<NavPlace>> navSearch(String query) async => (await navFind(query)).places;

  /// navSearch, and whether it's the place that the link in it is for, and what's written with the link names that very place too
  Future<({List<NavPlace> places, bool named})> navFind(String query) async {
    final data = await _json('POST', '/api/nav/search',
        body: {'query': query, 'language': navSearchLanguage(language)}, timeout: _navSearchTimeout);
    return (places: NavPlace.listFromJson(data is Map ? data['results'] : null), named: data is Map && data['source'] == 'link' && data['same_name'] == true);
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
  Future<UpdateStatus> updateStatus() async => _read(await _json('GET', '/api/update'), UpdateStatus.fromJson);

  Future<UpdateStatus> checkUpdate() async =>
      _read(await _json('POST', '/api/update/check', body: const <String, dynamic>{}), UpdateStatus.fromJson);

  /// downloaded, then the device restarts with it
  Future<UpdateStatus> startUpdate(TopUpdate update) async =>
      _read(await _json('POST', '/api/update/start', body: {'branch': update.branch, 'commit': update.commit}), UpdateStatus.fromJson);

  /// what's downloaded already: the device restarts with it, if it's still the one that was shown
  Future<UpdateStatus> installUpdate(String branch, String commit) async =>
      _read(await _json('POST', '/api/update/install', body: {'branch': branch, 'commit': commit}), UpdateStatus.fromJson);

  /// got ready while driving, for the next boot (UpdateStatus.hasNext). [metered]: its AGNOS too, over a hotspot
  Future<UpdateStatus> updateWithNextBoot(String branch, String commit, {bool metered = false}) async => _read(
      await _json('POST', '/api/update/later', body: {'branch': branch, 'commit': commit, if (metered) 'metered': true}), UpdateStatus.fromJson);

  Future<UpdateStatus> cancelNextBoot() async =>
      _read(await _json('POST', '/api/update/cancel', body: const <String, dynamic>{}), UpdateStatus.fromJson);

  // the speed camera's words in this phone's voice
  bool get hasCameraVoice => info?.cameraVoice ?? false;

  Future<CameraVoiceStatus> cameraVoice() async => _read(await _json('GET', '/api/camera_voice'), CameraVoiceStatus.fromJson);

  /// sentence by sentence, used only once the device has all of them (saveCameraVoice)
  Future<void> startCameraVoice() async => _json('POST', '/api/camera_voice/start', body: const <String, dynamic>{});

  Future<void> sendCameraVoiceClip(String name, Uint8List wav) async =>
      _json('POST', '/api/camera_voice/clip', body: {'name': name, 'wav': base64Encode(wav)});

  Future<CameraVoiceStatus> saveCameraVoice(String voice) async =>
      _read(await _json('POST', '/api/camera_voice/save', body: {'voice': voice}), CameraVoiceStatus.fromJson);

  Future<CameraVoiceStatus> resetCameraVoice() async =>
      _read(await _json('POST', '/api/camera_voice/reset', body: const <String, dynamic>{}), CameraVoiceStatus.fromJson);

  /// [codeInAddress]: for a player that doesn't send headers with each of the video's files. The device puts it in theirs then
  Uri routeManifest(String route, {bool codeInAddress = false}) => _manifest({'route': route}, codeInAddress);
  Uri fileManifest(String file, {bool codeInAddress = false}) => _manifest({'file': file}, codeInAddress);
  Uri downloadUrl(String file) => uri('/download/$file');

  Uri _manifest(Map<String, String> of, bool codeInAddress) =>
      uri('/api/manifest.m3u8', {...of, if (codeInAddress && needsPairing && token != null) 'token': token!});

  /// the pairing code, for what's fetched elsewhere (the player, downloads)
  Map<String, String> get codeHeader => {if (needsPairing && token != null) tokenHeader: token!};

  Map<String, String> _headers() => {'Accept-Language': language, ...codeHeader};

  /// [data] as [read] understands it. What it can't isn't the device's answer: said so, instead of a page that never gets there
  static R _read<R>(dynamic data, R Function(dynamic data) read) {
    try {
      return read(data);
    } catch (_) {
      throw ApiException.badAnswer();
    }
  }

  Future<dynamic> _json(String method, String path,
      {Map<String, String>? query, Object? body, Duration timeout = _timeout}) async {
    if (_lost && codeHeader.isNotEmpty) await check();
    final headers = _headers();
    http.Response r;
    try {
      if (method == 'POST') {
        headers['Content-Type'] = 'application/json';
        r = await _client.postUpTo(_longestAnswer, uri(path, query), headers: headers, body: jsonEncode(body)).timeout(timeout);
      } else {
        r = await _client.getUpTo(_longestAnswer, uri(path, query), headers: headers).timeout(timeout);
      }
    } on TimeoutException {
      _lost = true;
      throw ApiException(0, 'timeout', code: 'timeout');
    } on TooLong {
      throw ApiException.badAnswer();
    } catch (e) {
      _lost = true;
      throw ApiException(0, '$e', code: 'network');
    }
    final data = _decode(r);
    if (r.statusCode != 200) {
      final body = data is Map ? data : const {};
      final error = body['error'];
      final code = body['code'];
      final retryAfter = numberOf(body['retry_after']);
      throw ApiException(
        r.statusCode,
        code == tooManyAttemptsCode
            ? T.pairingLocked(retryAfter?.ceil() ?? defaultRetryAfter)
            : error is String && error.isNotEmpty
                ? error
                : 'HTTP ${r.statusCode}',
        code: code is String ? code : null,
      );
    }
    if (data == null && method == 'GET') throw ApiException.badAnswer();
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

/// a device's own id, '' for anything that isn't one: it's part of what its code is kept under
String dongleIdOf(Object? said) => RegExp(r'^[A-Za-z0-9]{1,32}$').stringMatch('${said ?? ''}') ?? '';

/// what a device's pairing code is kept under: its dongle id, the host before it's known
String pairingKey(String dongleId, String host) => dongleId.isNotEmpty ? dongleId : host;

/// what's kept of a device for the one that answered as it
class KeptPairing {
  final String? code; // may be sent to it. Null without one, or when it isn't proven
  final bool unproven; // there's a key, and it didn't prove to have it
  final String? toConfirm; // the code, when there's no key, and the driver hasn't said since that this is the device

  const KeptPairing({this.code, this.unproven = false, this.toConfirm});
}

/// pairing codes per device (pairingKey), and the key each device proves with that it's the same one (device_identity.dart), kept on this
/// phone alone (secrets.dart)
class PairingStore {
  static String _key(String device) => 'opview_pairing_$device';
  static String _deviceKey(String device) => 'opview_device_key_$device';
  static String _keyless(String device) => 'opview_keyless_$device';

  /// the addresses kept of a device without a key: at home, in the car...
  static const _places = 4;

  /// "device address" that the driver confirmed since the app was opened, without a key to know the device by
  static final _confirmed = <String>{};

  /// the code for the device that says it's [device], once it has proved it
  static Future<KeptPairing> forDevice(String device, Answerer answerer) async {
    final code = await load(device);
    final key = await loadKey(device);
    if (code != null && key == null) {
      // it can't be told from another one that says it's it. Where the driver confirmed it, until the app is closed. An older TOP, that has
      // no key, later too. Else asked, not sent by itself
      final at = answerer.address;
      final same = _confirmed.contains('$device $at') || answerer.proof == null && (await _keylessAt(device)).contains(at);
      return same ? KeptPairing(code: code) : KeptPairing(toConfirm: code);
    }
    if (key == null) return const KeptPairing();
    return answerer.provenWith(key) ? KeptPairing(code: code) : const KeptPairing(unproven: true);
  }

  static Future<String?> loadKey(String device) => Secrets.read(_deviceKey(device));

  static Future<String?> load(String device) => Secrets.read(_key(device));

  static Future<List<String>> _keylessAt(String device) async => (await Secrets.read(_keyless(device)))?.split(' ') ?? const [];

  /// the driver entered it, for the device at [address]. With the device's [key]; [keyless]: its TOP has none
  static Future<void> save(String device, String code, {required String address, String? key, bool keyless = false}) async {
    final before = keyless && await load(device) == code ? await _keylessAt(device) : const <String>[];
    final places = [...before.where((a) => a != address), address];
    _confirmed.removeWhere((c) => c.startsWith('$device '));
    if (key == null) _confirmed.add('$device $address');
    await Secrets.write(_key(device), code);
    await Secrets.write(_deviceKey(device), key);
    await Secrets.write(_keyless(device), keyless ? places.skip(max(0, places.length - _places)).join(' ') : null);
  }

  /// the code isn't the device's any more. Its key stays: whoever says next that it's this device has to prove it
  static Future<void> clear(String device) async {
    _confirmed.removeWhere((c) => c.startsWith('$device '));
    await Secrets.write(_key(device), null);
  }

  /// when the app is started (Secrets.moveOut)
  static Future<void> moveOut() =>
      Secrets.moveOut((key) => [_key(''), _deviceKey(''), _keyless('')].any((start) => key.startsWith(start)));

  /// as if the app were opened anew
  @visibleForTesting
  static void close() {
    _confirmed.clear();
    Secrets.close();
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
