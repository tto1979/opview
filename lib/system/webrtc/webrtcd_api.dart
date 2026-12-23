// webrtcd API client
// POST /stream to negotiate WebRTC session
// ported from openpilot system/webrtc/webrtcd.py

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opview/data/models.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/onroad/top_live.dart';

// everything the stock UI subscribes to
const bridgeServicesOut = [
  'carState',
  'selfdriveState',
  'controlsState',
  'modelV2',
  'liveCalibration',
  'radarState',
  'longitudinalPlan',
  'deviceState',
  'roadCameraState',
];

/// TOP: the device didn't take the pairing code for the live view (its OpviewStreamPairing)
class StreamRefused implements Exception {
  final String code; // unpairedCode or tooManyAttemptsCode (device_api.dart)
  final int retryAfter; // s, with too many attempts

  const StreamRefused(this.code, {this.retryAfter = defaultRetryAfter});

  bool get unpaired => code == unpairedCode;

  @override
  String toString() => 'pairing code refused: $code';
}

/// exchange SDP with webrtcd, returns answer SDP. [token]: the device's pairing code, when it asks for it here
Future<Map<String, dynamic>> postStream(String host, String offerSdp,
    {String camera = 'road', String? token, http.Client? client}) async {
  final request = StreamRequest(
    sdp: offerSdp,
    cameras: [camera],
    bridgeServicesOut: [...bridgeServicesOut, ...extraBridgeServices], // + TOP's on TOP devices
  );

  final url = Uri.parse('http://$host:5001/stream');
  final post = client?.post ?? http.post;
  final response = await post(
    url,
    headers: {'Content-Type': 'application/json', if (token != null) tokenHeader: token},
    body: jsonEncode(request.toJson()),
  ).timeout(const Duration(seconds: 10));

  if (response.statusCode != 200) {
    throw _refusal(response) ?? Exception('webrtcd returned ${response.statusCode}: ${response.body}');
  }

  return jsonDecode(response.body) as Map<String, dynamic>;
}

StreamRefused? _refusal(http.Response response) {
  if (response.statusCode != 401 && response.statusCode != 429) return null;
  try {
    final body = jsonDecode(response.body);
    final code = body is Map ? body['code'] : null;
    if (code == unpairedCode) return const StreamRefused(unpairedCode);
    if (code == tooManyAttemptsCode) {
      final retryAfter = body['retry_after'];
      return StreamRefused(tooManyAttemptsCode, retryAfter: retryAfter is num ? retryAfter.ceil() : defaultRetryAfter);
    }
  } on FormatException {
    // not the device's API
  }
  return null;
}
