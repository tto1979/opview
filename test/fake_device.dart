// a TOP device on the network, or one that says it is: its pairing code, and the key it proves with that it's the same one
// (top/system/opview_api/pairing.py)

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

class FakeDevice {
  final String address;
  final String dongleId;
  String code;
  String? key; // null: a TOP version before it
  String? provesAt; // the proof is for this address: passed on from the device there
  bool streamPairing;
  bool offroad;
  final asked = <http.Request>[];

  FakeDevice(this.address, {this.dongleId = 'abc123', this.code = '123456', this.key, this.provesAt, this.streamPairing = true, this.offroad = false});

  /// the codes it was sent
  Set<String> get codes => {
        for (final r in asked) ...[r.headers[tokenHeader], r.url.queryParameters['token']]
      }.whereType<String>().toSet();

  int timesAsked(String path) => asked.where((r) => r.url.path == path).length;

  http.Response answer(http.Request req) {
    asked.add(req);
    final key = this.key, nonce = req.url.queryParameters['nonce'];
    if (req.url.path == '/api/init') {
      return reply({
        'isOffroad': offroad,
        'top': {
          'api': 1, 'pairing': true, 'device_type': 'tizi', 'dongle_id': dongleId, 'hud': <String, Object>{}, 'stream_pairing': streamPairing,
          if (key != null && nonce != null) 'proof': deviceProof(key, nonce, provesAt ?? address),
        },
      });
    }
    if (req.headers[tokenHeader] != code) return reply({'error': 'pairing code required', 'code': 'unpaired'}, 401);
    return switch (req.url.path) {
      '/api/device_key' when key != null => reply({'key': key}),
      '/api/files' => reply({'path': '', 'files': <Object>[]}),
      _ => reply({'error': 'not found'}, 404),
    };
  }

  static http.Response reply(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: _json);
}

/// the network with these on it
Future<http.Response> Function(http.Request) network(List<FakeDevice> devices) => (req) async {
      for (final d in devices) {
        if (d.address == req.url.host) return req.url.port == topPort ? d.answer(req) : http.Response('Not Found', 404);
      }
      throw http.ClientException('No route to host');
    };
