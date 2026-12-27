// one connection at a time (webrtc_client.dart), and the pairing code with /stream (webrtcd_api.dart)

import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/services/impl/webrtc_transport.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/system/webrtc/webrtc_client.dart';
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:opview/top/api/device_api.dart';

class _Renderer extends Fake implements RTCVideoRenderer {
  @override
  MediaStream? srcObject;

  Future<void> Function() onInitialize = () async {};
  int initialized = 0;

  @override
  Future<void> initialize() {
    initialized++;
    return onInitialize();
  }

  @override
  Future<void> dispose() async {}
}

class _Channel extends RTCDataChannel {
  @override
  RTCDataChannelState? state;
  final sent = <String>[];

  @override
  Future<void> send(RTCDataChannelMessage message) async => sent.add(message.text);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Video extends Fake implements MediaStream {}

class _VideoTrack extends Fake implements MediaStreamTrack {
  @override
  String get kind => 'video';
}

RTCTrackEvent _track(MediaStream video) => RTCTrackEvent(track: _VideoTrack(), streams: [video]);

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
    late _Renderer renderer;

    setUp(() {
      renderer = _Renderer();
      made = [];
      hosts = [];
      answer = Completer<void>()..complete();
      client = WebRTCClient(
        renderer: renderer,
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

    test('the picture off, and on again: the connection\'s, or a newer one\'s that came meanwhile', () async {
      Future<_Peer> connect(MediaStream video) async {
        final connecting = client.connect('host');
        await pumpEventQueue();
        final peer = _Peer();
        made.last.complete(peer);
        await connecting;
        peer.onTrack!(_track(video));
        return peer;
      }

      final first = _Video(), second = _Video(), third = _Video();
      await connect(first);
      expect(renderer.srcObject, first);
      client.showVideo(false);
      expect(renderer.srcObject, isNull);
      client.showVideo(true);
      expect(renderer.srcObject, first);
      client.showVideo(false);
      await connect(second);
      expect(renderer.srcObject, isNull);
      client.showVideo(true);
      expect(renderer.srcObject, second);
      client.showVideo(false);
      await client.close();
      client.showVideo(true); // it's gone
      expect(renderer.srcObject, isNull);
      await connect(third);
      expect(renderer.srcObject, third);
    });

    test('only from this network: the addresses elsewhere are not tried', () async {
      const before = ['v=0', 'c=IN IP4 0.0.0.0', 'a=mid:0'], after = ['a=end-of-candidates', ''];
      String candidate(String address) => 'a=candidate:1 1 udp 2130706431 $address 40000 typ host';
      final local = ['192.168.43.1', '10.0.0.2', '172.20.10.1', '100.64.0.3', 'fe80::1', 'a1b2.local'].map(candidate);
      final away = ['8.8.8.8', '2001:db8::1', 'example.com', ''].map(candidate);
      expect(localCandidates([...before, ...away, ...local, 'a=candidate:1', ...after].join('\r\n')), [...before, ...local, ...after].join('\r\n'));
    });

    test('to the device: on the open data channel only', () async {
      expect(client.send('early'), isFalse); // not connected
      final connect = client.connect('first');
      await pumpEventQueue();
      final peer = _Peer();
      made[0].complete(peer);
      await connect;
      for (final state in [null, RTCDataChannelState.RTCDataChannelConnecting, RTCDataChannelState.RTCDataChannelClosed]) {
        peer.channel.state = state;
        expect(client.send('$state'), isFalse);
      }
      peer.channel.state = RTCDataChannelState.RTCDataChannelOpen;
      expect(client.send('now'), isTrue);
      expect(peer.channel.sent, ['now']);
      await client.close();
      expect(client.send('late'), isFalse);
      await client.dispose();
    });

    test('an interrupted connection is not a lost one', () async {
      final transport = WebRTCTransport(client: client);
      final states = <TransportState>[];
      transport.stateStream.listen(states.add);
      final connect = transport.connect('first');
      await pumpEventQueue();
      final peer = _Peer();
      made[0].complete(peer);
      await connect;
      for (final state in [
        RTCPeerConnectionState.RTCPeerConnectionStateConnected,
        RTCPeerConnectionState.RTCPeerConnectionStateDisconnected,
        RTCPeerConnectionState.RTCPeerConnectionStateConnected,
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
        RTCPeerConnectionState.RTCPeerConnectionStateClosed,
      ]) {
        peer.onConnectionState!(state);
      }
      await pumpEventQueue();
      expect(states, [
        TransportState.connected,
        TransportState.disconnected,
        TransportState.connected,
        TransportState.failed,
        TransportState.failed,
      ]);
      peer.channel.state = RTCDataChannelState.RTCDataChannelOpen;
      expect(transport.send('x'), isTrue);
      await transport.dispose();
    });

    test('the renderer set up once for the connects waiting for it, again after it failed', () async {
      renderer.onInitialize = () async => throw 'no texture';
      await expectLater(client.connect('first'), throwsA('no texture'));
      final ready = Completer<void>();
      renderer.onInitialize = () => ready.future;
      final first = client.connect('first');
      final second = client.connect('second');
      await pumpEventQueue();
      expect(renderer.initialized, 2);
      expect(made, isEmpty);
      ready.complete();
      await first;
      await pumpEventQueue();
      expect(made.length, 1); // the newer one's
      final peer = _Peer();
      made[0].complete(peer);
      await second;
      expect(hosts, ['second']);
      expect(peer.closed, isFalse);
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
