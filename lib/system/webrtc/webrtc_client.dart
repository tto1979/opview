// WebRTC client — PeerConnection, data channel, H264 preference
// ported from dashy web/src/js/core/webrtc.js
//
// creates a recvonly video connection with a data channel.
// H264 preferred for hardware decode on mobile.
// exposes video renderer + raw data stream.

import 'dart:async';
import 'dart:convert';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:opview/top/api/device_identity.dart' show isLocalHost;

typedef MakePeerConnection = Future<RTCPeerConnection> Function(Map<String, dynamic> configuration);
typedef ExchangeSdp = Future<Map<String, dynamic>> Function(String host, String offerSdp, {String camera, String? token});

class WebRTCClient {
  RTCPeerConnection? _pc;
  RTCDataChannel? _dataChannel;
  final RTCVideoRenderer videoRenderer;
  int _connectGen = 0; // generation counter — stale connects bail out
  MediaStream? _video; // this connection's
  bool _showVideo = true;

  final MakePeerConnection _makePeerConnection;
  final ExchangeSdp _exchange;

  /// the parameters: tests
  WebRTCClient({RTCVideoRenderer? renderer, MakePeerConnection? makePeerConnection, ExchangeSdp? exchange})
      : videoRenderer = renderer ?? RTCVideoRenderer(),
        _makePeerConnection = makePeerConnection ?? createPeerConnection,
        _exchange = exchange ?? postStream;

  // data channel messages as a stream
  final _dataController = StreamController<String>.broadcast();
  Stream<String> get dataStream => _dataController.stream;

  // connection state
  final _stateController = StreamController<RTCPeerConnectionState>.broadcast();
  Stream<RTCPeerConnectionState> get stateStream => _stateController.stream;

  bool _initialized = false;
  Future<void>? _initializing;

  /// once, the connects meanwhile wait for the same one; again after it failed
  Future<void> init() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      await videoRenderer.initialize();
      _initialized = true;
    } catch (_) {
      _initializing = null;
      rethrow;
    }
  }

  /// connect to webrtcd on the given host
  /// only one connection at a time — newer connect() cancels any in-flight one
  Future<void> connect(String host, {String camera = 'road', String? token}) async {
    final gen = ++_connectGen;
    bool superseded() => gen != _connectGen; // by a newer connect() or a close(), during any of the awaits
    await init();
    if (superseded()) return; // before _cleanup: what's open by now is the newer one's
    await _cleanup();
    if (superseded()) return;

    // create peer connection — no ICE servers needed for LAN
    final pc = await _makePeerConnection({'iceServers': []});
    if (superseded()) {
      // close() and the newer connect() didn't know of this one: it stayed open, or took the newer one's place
      await pc.close();
      return;
    }
    _pc = pc; // from here on they close it (_cleanup)

    try {
      // also handle server-created data channel (fallback)
      pc.onDataChannel = (channel) {
        if (superseded()) return;
        _dataChannel = channel;
        _setupDataChannel(channel, gen);
      };

      // video: recvonly
      pc.onTrack = (event) {
        if (superseded()) return;
        if (event.track.kind == 'video' && event.streams.isNotEmpty) {
          _video = event.streams[0];
          if (_showVideo) videoRenderer.srcObject = _video;
        }
      };

      // connection state changes — ignore if superseded
      pc.onConnectionState = (state) {
        if (!superseded()) _stateController.add(state);
      };

      // data channel for cereal messages
      final channel = await pc.createDataChannel('data', RTCDataChannelInit());
      if (superseded()) return;
      _dataChannel = channel;
      _setupDataChannel(channel, gen);

      // add recvonly video transceiver
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (superseded()) return;

      // create offer, prefer H264
      final offer = await pc.createOffer();
      if (superseded()) return;
      offer.sdp = preferH264(offer.sdp!);
      await pc.setLocalDescription(offer);
      if (superseded()) return;

      // exchange SDP with webrtcd
      final answer = await _exchange(host, offer.sdp!, camera: camera, token: token);
      if (superseded()) return;
      await pc.setRemoteDescription(
        RTCSessionDescription(localCandidates(answer['sdp'] as String), answer['type'] as String),
      );
    } catch (_) {
      if (!superseded()) rethrow; // else: its connection was closed under it
    }
  }

  /// to the device, on the data channel. False when it isn't open
  bool send(String text) {
    final channel = _dataChannel;
    if (channel == null || channel.state != RTCDataChannelState.RTCDataChannelOpen) return false;
    channel.send(RTCDataChannelMessage(text)).catchError((_) {}); // closed meanwhile
    return true;
  }

  /// the picture off and on again, the connection stays. Behind another app the renderer's surface is taken away, and
  /// flutter_webrtc 1.3.0 got a new one for the next picture while the old one was still being given back: with none
  /// coming it isn't in use then, and it starts anew when it's on again
  void showVideo(bool show) {
    if (show == _showVideo) return;
    _showVideo = show;
    final video = _video;
    if (_initialized && video != null) videoRenderer.srcObject = show ? video : null;
  }

  /// close current connection without disposing renderer
  Future<void> close() {
    _connectGen++; // invalidate any in-flight connect
    return _cleanup();
  }

  /// listen on data channel for cereal messages
  void _setupDataChannel(RTCDataChannel dc, int gen) {
    dc.onMessage = (msg) {
      if (gen != _connectGen) return;
      try {
        final text = msg.isBinary ? utf8.decode(msg.binary) : msg.text;
        if (text.isNotEmpty) {
          _dataController.add(text);
        }
      } catch (_) {}
    };
  }

  Future<void> _cleanup() async {
    // grab + null references first so concurrent calls no-op
    final pc = _pc;
    final dc = _dataChannel;
    _pc = null;
    _dataChannel = null;
    _video = null;
    if (_initialized) videoRenderer.srcObject = null;
    dc?.close();
    await pc?.close();
  }

  Future<void> dispose() async {
    _connectGen++;
    await _cleanup();
    await videoRenderer.dispose();
    await _dataController.close();
    await _stateController.close();
  }
}

/// the answer with the addresses of the phone's own network only: the live view comes from there, whatever else the device names
String localCandidates(String sdp) => sdp.split('\n').where((line) {
      if (!line.startsWith('a=candidate:')) return true;
      final parts = line.split(' '); // foundation, component, transport, priority, address, port...
      return parts.length > 5 && isLocalHost(parts[4]);
    }).join('\n');

// -- SDP rewriting (webrtc.js:302-337) --

/// reorder SDP to prefer H264 over VP8/VP9
String preferH264(String sdp) {
  final lines = sdp.split('\r\n');
  int mLineIndex = -1;
  final h264Payloads = <String>[];

  // find m=video line and H264 payload types
  for (int i = 0; i < lines.length; i++) {
    if (lines[i].startsWith('m=video')) {
      mLineIndex = i;
    } else if (lines[i].contains('H264/90000')) {
      final match = RegExp(r'a=rtpmap:(\d+) H264/90000').firstMatch(lines[i]);
      if (match != null) h264Payloads.add(match.group(1)!);
    }
  }

  if (mLineIndex == -1 || h264Payloads.isEmpty) return sdp;

  // find associated RTX payloads (apt= and rtpmap are on separate SDP lines)
  // step 1: collect all rtx payload types
  final rtxMap = <String, String>{}; // rtx payload → apt payload
  for (final line in lines) {
    final fmtp = RegExp(r'a=fmtp:(\d+) apt=(\d+)').firstMatch(line);
    if (fmtp != null) rtxMap[fmtp.group(1)!] = fmtp.group(2)!;
  }
  // step 2: keep only rtx payloads that point to our H264 payloads
  final rtxPayloads = <String>[];
  for (final entry in rtxMap.entries) {
    if (h264Payloads.contains(entry.value)) {
      // verify it's actually rtx/90000
      final isRtx = lines.any((l) => l.contains('a=rtpmap:${entry.key} rtx/90000'));
      if (isRtx) rtxPayloads.add(entry.key);
    }
  }

  // reorder m-line: H264 payloads first
  final allH264 = [...h264Payloads, ...rtxPayloads];
  final parts = lines[mLineIndex].split(' ');
  final others = parts.sublist(3).where((p) => !allH264.contains(p));
  lines[mLineIndex] = [...parts.sublist(0, 3), ...allH264, ...others].join(' ');

  return lines.join('\r\n');
}
