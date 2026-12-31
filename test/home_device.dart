// a TOP device with its first page's API: the car, openpilot kept off, some settings, this phone's SSH key

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

class HomeDevice {
  bool hasHome = true; // /api/init says so
  bool offroad = true;
  bool offroadMode = false;
  bool engaged = false;
  bool carLocked = false; // the car can't be changed
  bool twins = false; // two sections of one name
  bool away = false;
  bool zh = false; // what it says
  String car = 'TOYOTA_PRIUS_V';
  String maps = ''; // how its maps' update went, or goes
  bool mapsUnderWay = false;
  Map<String, Object?>? next; // a TOP it gets ready

  /// setting -> value
  final values = <String, Object?>{
    'OpenpilotEnabledToggle': true, 'IsMetric': true, 'LongitudinalPersonality': 1, 'ExperimentalMode': false, 'SmoothStops': true, //
    'NNFF': false, 'LagLearningOff': false, 'CarModel': '[-Not selected-]', 'SpeedLimitValueOffset': 0, 'OpviewStreamPairing': true,
  };
  final refused = <String>{}; // settings the device doesn't take

  String ssh = 'none'; // this phone's key: none, waiting, allowed
  bool sshOn = true;
  String? sshRefuses; // a code
  String? homeRefuses; // one for /api/home/offroad_mode
  String hostKey = 'ssh-ed25519 AAAA';
  String key = 'ab' * 32; // it proves with
  String dongleId = 'abc123';

  final asked = <String>[];
  final coded = <String>[]; // of those, the ones with the pairing code
  final posts = <(String, String)>[]; // where, and the JSON

  int times(String path) => asked.where((p) => p == path).length;

  static http.Response _ok(Object? body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: _json);

  Map<String, dynamic> get init => {
        'isOffroad': offroad || offroadMode,
        'top': {'api': 1, 'pairing': true, 'device_type': 'tici', 'dongle_id': dongleId, 'version': '1.0.0.1 DEV. - 2026.12.30', if (hasHome) 'home': true},
      };

  Map<String, dynamic> _proving(Uri asked) {
    final nonce = asked.queryParameters['nonce'], says = init;
    return nonce == null ? says : {...says, 'top': {...says['top'] as Map, 'proof': deviceProof(key, nonce, asked.host)}};
  }

  Map<String, Object?> get _home => {
        'offroad': offroad || offroadMode,
        'offroad_mode': offroadMode,
        'car_model': values['CarModel'] == '[-Not selected-]' ? '' : values['CarModel'],
        'car': car,
      };

  List<Object> get _sections {
    String t(String zhText, String en) => zh ? zhText : en;
    Map<String, Object?> item(String key, String title, [Map<String, Object?> more = const {}]) =>
        {'key': key, 'type': 'toggle_item', 'title': title, 'current_value': values[key], 'enabled': true, ...more};
    return [
      {
        'title': t('裝置', 'Device'),
        'settings': [
          item('OpenpilotEnabledToggle', t('啟用 openpilot', 'Enable openpilot')),
          item('IsMetric', t('使用公制', 'Use Metric System')),
        ]
      },
      {
        'title': t('加減速與跟車', 'Speed and Following'),
        'settings': [
          item('LongitudinalPersonality', t('駕駛風格', 'Driving Personality'), {
            'type': 'text_spin_button_item',
            'options': zh ? ['積極', '標準', '從容'] : ['Aggressive', 'Standard', 'Relaxed'],
          }),
          item('ExperimentalMode', t('實驗模式', 'Experimental Mode')),
          item('SmoothStops', t('平順煞停', 'Smooth Stops')),
        ]
      },
      {
        'title': t('車輛', 'Car'),
        'settings': [
          item('CarModel', t('車型', 'Car Model'), {
            'type': 'select_item',
            'options': ['[-Not selected-]', 'TOYOTA_PRIUS_V', 'TOYOTA_RAV4_TSS2', 'TOYOTA_RAV4_TSS2_2022'],
            if (carLocked) ...{'enabled': false, 'disabled_reason': 'Change this after the car is off.'},
          }),
        ]
      },
      {
        'title': t('轉向與變換車道', 'Steering and Lane Changes'),
        'settings': [
          item('NNFF', t('NNFF 橫向控制', 'NNFF')),
          // an option of the one before: there with it on
          if (values['NNFF'] == true) item('LagLearningOff', t('關閉延遲學習', 'Disable Lag Learning')),
        ]
      },
      {
        'title': t('速限', 'Speed Limit'),
        'settings': [
          item('SpeedLimitValueOffset', t('偏移', 'Offset'), {'type': 'spin_button_item', 'min_val': -30, 'max_val': 30, 'step': 1, 'suffix': ' km/h'}),
          item('OsmDbUpdate', t('更新地圖', 'Database Update'),
              {'type': 'button_item', 'current_value': maps, 'enabled': !mapsUnderWay, 'button': t('更新', 'UPDATE')}),
        ]
      },
      if (twins)
        for (final name in ['First', 'Second'])
          {
            'title': 'Twins',
            'settings': [item(name, name, {'current_value': true})]
          },
      {
        'title': t('手機連線與行程檔案', 'Phone and Drive Files'),
        'settings': [
          item('OpviewStreamPairing', t('opview 即時畫面需要配對碼', 'opview Live View Needs Pairing')),
        ]
      },
    ];
  }

  Map<String, Object?> get _ssh => {'enabled': sshOn, 'user': 'comma', 'port': 22, 'ready': true, 'state': ssh, 'code': 'not what the phone shows'};

  late final client = MockClient((req) async {
    asked.add(req.url.path);
    if (req.headers.containsKey(tokenHeader)) coded.add(req.url.path);
    if (away) throw http.ClientException('No route to host');
    final path = req.url.path;
    final body = req.method == 'POST' && req.body.isNotEmpty ? jsonDecode(req.body) as Map : const {};
    if (path.startsWith('/api/ssh/')) {
      final refuses = sshRefuses;
      if (refuses != null) return _ok({'error': 'x', 'code': refuses}, 409);
      switch (path.split('/').last) {
        case 'request':
          posts.add((path, req.body));
          ssh = 'waiting';
        case 'forget':
          posts.add((path, req.body));
          ssh = 'none';
        case 'host':
          return _ok({'host_key': hostKey, 'proof': sshHostProof(key, '${body['nonce']}', hostKey)});
      }
      return _ok(_ssh);
    }
    if (req.method == 'POST') {
      posts.add((path, req.body));
      if (path == '/api/home/offroad_mode') {
        if (engaged && body['enabled'] == true) return _ok({'error': 'x', 'code': 'engaged'}, 409);
        if (homeRefuses != null) return _ok({'error': 'x', 'code': homeRefuses}, 409);
        offroadMode = body['enabled'] == true;
        return _ok(_home);
      }
      final setting = path.split('/').last;
      if (refused.contains(setting)) return _ok({'error': 'no'}, 409);
      values[setting] = body['value'];
      return _ok({'status': 'success', 'value': body['value']});
    }
    return switch (path) {
      '/api/init' => _ok(_proving(req.url)),
      '/api/home' when hasHome => _ok(_home),
      '/api/settings' => _ok({'settings': _sections}),
      '/api/routes' => _ok({'routes': <Object>[]}),
      '/api/files' => _ok({'files': <Object>[]}),
      '/api/device_key' => _ok({'key': key}),
      '/api/nav' => _ok(<String, Object>{}),
      '/api/update' => _ok({
          'offroad': true,
          'installed': {'version': '1.0.0.1 DEV.', 'branch': 'perf-1.0.0.1', 'commit': 'c3a6fe3', 'topview': '0.2.1', 'topview_out': true},
          'updates': <Object>[],
          'checked_ago': 42,
          'later': next,
        }),
      _ => _ok({'error': 'not found'}, 404),
    };
  });

  DeviceApi api({String address = '10.0.0.2'}) => DeviceApi(address, client: client)
    ..token = '123456'
    ..info = DeviceInfo.fromInit(init);
}
