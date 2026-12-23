// one connection at a time (webrtc_client.dart), and the pairing code with /stream (webrtcd_api.dart)

import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/system/webrtc/webrtc_client.dart';
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:opview/top/api/device_api.dart';

class _Renderer extends Fake implements RTCVideoRenderer {
  @override
  MediaStream? srcObject;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> dispose() async {}
}

class _Channel extends RTCDataChannel {
  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transceiver extends Fake implements RTCRtpTransceiver {}

class _Peer extends RTCPeerConnection {
  final channel = _Channel();
  bool closed = false;
  bool answered = false;

  @override
  Future<RTCDataChannel> createDataChannel(String label, RTCDataChannelInit dataChannelDict) async => channel;

  @override
  Future<RTCRtpTransceiver> addTransceiver(
          {MediaStreamTrack? track, RTCRtpMediaType? kind, RTCRtpTransceiverInit? init}) async =>
      _Transceiver();

  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic>? constraints]) async => RTCSessionDescription('v=0', 'offer');

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    if (closed) throw 'closed';
    answered = true;
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WebRTCClient', () {
    late List<Completer<RTCPeerConnection>> made;
    late List<String> hosts;
    late Completer<void> answer;
    late WebRTCClient client;

    setUp(() {
      made = [];
      hosts = [];
      answer = Completer<void>()..complete();
      client = WebRTCClient(
        renderer: _Renderer(),
        makePeerConnection: (_) {
          made.add(Completer<RTCPeerConnection>());
          return made.last.future;
        },
        exchange: (host, offerSdp, {String camera = 'road', String? token}) async {
          hosts.add(host);
          await answer.future;
          return {'sdp': 'v=0', 'type': 'answer'};
        },
      );
    });

    test('a newer connect() while the first one is still made: the first is closed, not in its place', () async {
      final states = <RTCPeerConnectionState>[];
      final messages = <String>[];
      client.stateStream.listen(states.add);
      client.dataStream.listen(messages.add);
      final first = client.connect('first');
      await pumpEventQueue();
      final second = client.connect('second');
      await pumpEventQueue();
      final a = _Peer(), b = _Peer();
      made[1].complete(b);
      await second;
      made[0].complete(a);
      await first;
      expect(a.closed, isTrue);
      expect(b.closed, isFalse);
      expect(b.answered, isTrue);
      expect(hosts, ['second']);
      b.onConnectionState!(RTCPeerConnectionState.RTCPeerConnectionStateConnected);
      b.channel.onMessage!(RTCDataChannelMessage('{}'));
      await pumpEventQueue();
      expect(states, [RTCPeerConnectionState.RTCPeerConnectionStateConnected]);
      expect(messages, ['{}']);
      await client.close();
      expect(b.closed, isTrue);
      b.onConnectionState!(RTCPeerConnectionState.RTCPeerConnectionStateClosed); // its own closing isn't a lost connection
      b.channel.onMessage!(RTCDataChannelMessage('{}'));
      await pumpEventQueue();
      expect(states.length, 1);
      expect(messages.length, 1);
      await client.dispose();
    });

    test('closed while it is made, or while the device answers: nothing left open, no error', () async {
      final early = client.connect('early');
      await pumpEventQueue();
      await client.close();
      final a = _Peer();
      made[0].complete(a);
      await early;
      expect(a.closed, isTrue);
      expect(hosts, isEmpty);

      answer = Completer<void>();
      final late_ = client.connect('late');
      await pumpEventQueue();
      final b = _Peer();
      made[1].complete(b);
      await pumpEventQueue();
      expect(hosts, ['late']);
      await client.close();
      answer.complete();
      await late_;
      expect(b.closed, isTrue);
      expect(b.answered, isFalse);
      await client.dispose();
    });
  });

  group('/stream', () {
    late http.Request sent;
    http.Client device(int status, Object body) => MockClient((req) async {
          sent = req;
          return http.Response(jsonEncode(body), status);
        });
    const ok = {'sdp': 'v=0', 'type': 'answer'};

    test('the pairing code only when it is given', () async {
      expect(await postStream('10.0.0.2', 'v=0', client: device(200, ok)), ok);
      expect(sent.url.toString(), 'http://10.0.0.2:5001/stream');
      expect(sent.headers.containsKey(tokenHeader.toLowerCase()) || sent.headers.containsKey(tokenHeader), isFalse);
      await postStream('10.0.0.2', 'v=0', token: '123456', client: device(200, ok));
      expect(sent.headers[tokenHeader], '123456');
    });

    test('refused: why, by the code', () async {
      await expectLater(
        postStream('10.0.0.2', 'v=0', client: device(401, {'error': 'pairing code required', 'code': 'unpaired'})),
        throwsA(isA<StreamRefused>().having((e) => e.unpaired, 'unpaired', isTrue)),
      );
      await expectLater(
        postStream('10.0.0.2', 'v=0', client: device(429, {'error': 'x', 'code': 'too_many_attempts', 'retry_after': 42})),
        throwsA(isA<StreamRefused>()
            .having((e) => e.unpaired, 'unpaired', isFalse)
            .having((e) => e.retryAfter, 'retryAfter', 42)),
      );
      for (final (status, body) in [(401, <String, Object>{}), (500, {'error': 'exception'}), (403, {'error': 'opview is off'})]) {
        await expectLater(
          postStream('10.0.0.2', 'v=0', client: device(status, body)),
          throwsA(allOf(isA<Exception>(), isNot(isA<StreamRefused>()))),
          reason: '$status',
        );
      }
    });
  });
}
