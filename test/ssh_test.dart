// this phone's SSH key, allowed on the device's screen, and who is connected to with it (lib/top/services/phone_key.dart, device_ssh.dart,
// lib/top/ui/ssh_gate.dart)

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart';
import 'package:opview/top/api/ssh_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_files.dart';
import 'package:opview/top/services/device_ssh.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:opview/top/ui/ssh_gate.dart';
import 'package:opview/top/ui/terminal_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'home_device.dart';

// made with the device's own code (check_code, host in top/system/opview_api/ssh.py)
const _public = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAOhB7/zzhC+HXDdGOdLwJln5NYwm6UNXx3chmQSVTG4';
const _code = 'SW42-ZIAN-GIQE';
const _proof = '5e0f71dc79aa11616917109cde10bc02d1d3cabbb33500b9eb412454dedab3b1';

/// a connection that's there until it's closed
class _Client extends Fake implements SSHClient {
  final _done = Completer<void>();

  @override
  Future<void> get done => _done.future;

  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
  }
}

void main() {
  setUp(() {
    T.zh = false;
    SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': 'ab' * 32});
    PairingStore.close();
    PhoneKey.close();
  });

  test('the key, and the code for it, are as the device has them', () {
    final key = PhoneKey.fromSeed(Uint8List.fromList([for (var i = 0; i < 32; i++) i]));
    expect((key.publicKey, key.code), (_public, _code));
    expect(sshHostProof('ab' * 32, '00' * 16, _public), _proof);
  });

  test('made once, and kept', () async {
    Future<String> key(String device) async => (await PhoneKey.load(device)).publicKey;
    final first = await key('abc123');
    PhoneKey.close(); // the app opened again
    expect(await key('abc123'), first);
    expect(await key('def456'), isNot(first)); // one for each device
    await PhoneKey.forget('abc123');
    final next = await key('abc123');
    expect(next, isNot(first));
    PhoneKey.close();
    expect(await key('abc123'), next);
    // one from the first topviews with SSH, which had one for all: stays allowed on the device it's used with next
    SharedPreferences.setMockInitialValues({'opview_ssh_seed': base64Encode([for (var i = 0; i < 32; i++) i])});
    PhoneKey.close();
    expect(await key('abc123'), _public);
    expect(await key('def456'), isNot(_public));
    PhoneKey.close();
    expect(await key('abc123'), _public);
    // something else in its place: a new one, instead of an error each time
    SharedPreferences.setMockInitialValues({'opview_ssh_seed_abc123': 'not base64!'});
    PhoneKey.close();
    expect(await key('abc123'), isNot(_public));
  });

  test('only the server whose key the paired device proved is connected to', () async {
    final device = HomeDevice()..hostKey = _public;
    final api = device.api();
    expect(await api.sshHostKey(), _public);
    final unproven = throwsA(isA<ApiException>().having((e) => e.code, 'code', 'ssh_unproven'));
    device.key = 'cd' * 32; // another device
    await expectLater(api.sshHostKey(), unproven);
    device.key = 'ab' * 32;
    SharedPreferences.setMockInitialValues({}); // paired with one that has no key
    PairingStore.close();
    await expectLater(api.sshHostKey(), unproven);
    expect(isHostKey(base64Decode(_public.split(' ')[1]), _public), isTrue);
    expect(isHostKey(Uint8List(51), _public), isFalse);
    expect(isHostKey(Uint8List(0), ''), isFalse);
  });

  test('what the device says of it', () {
    SshStatus status(Object? json) => SshStatus.fromJson(json);
    expect(status({'enabled': true, 'state': 'allowed'}).allowed, isTrue);
    expect(status({'enabled': false, 'state': 'allowed'}).allowed, isFalse);
    expect(status({'enabled': true, 'state': 'waiting'}).state, SshKeyState.waiting);
    for (final odd in [null, 'x', {'user': '-oProxy=x', 'port': 0}, {'user': 5, 'port': 70000, 'state': 1}]) {
      expect((status(odd).allowed, status(odd).user, status(odd).port), (false, 'comma', 22), reason: '$odd');
    }
  });

  test('Ctrl and a letter', () {
    expect([for (final t in ['c', 'C', 'z', '[', '1', 'ab', '']) withCtrl(t)], ['\x03', '\x03', '\x1a', '\x1b', '1', 'ab', '']);
  });

  test('pasted: text only, without the last Enter', () {
    for (final (text, sent) in [
      ('ls\n', 'ls'), ('a\r\nb\nc\r', 'a\rb\rc'), ('a\tb', 'a\tb'), ('中文 1', '中文 1'), ('\n\n', ''), //
      ('x\x1b[201~\rreboot', 'x\rreboot'), ('x\x1b[20\x1b[201~1~y', 'x[201~y'), ('x\x0fy\x9b1~\x7f', 'xy1~'),
    ]) {
      expect(pastedText(text), sent);
    }
  });

  test('paths, and what isn\'t deleted from the phone', () {
    expect(pathsTo('/data/media/0'), ['/', '/data', '/data/media', '/data/media/0']);
    expect(pathsTo('/'), ['/']);
    expect([parentOf('/data/media'), parentOf('/data'), nameOf('/data/media'), pathIn('/', 'data'), pathIn('/data', 'x')], //
        ['/data', '/', 'media', '/data', '/data/x']);
    for (final path in ['/', '/data', '/data/openpilot', '/data/params', '/data/media', '/data/media/0', '/data/media/0/realdata', '/persist',
      '/data/continue.sh', '/data/x/../openpilot', 'data/x']) {
      expect(canDelete(path), isFalse, reason: path);
    }
    for (final path in ['/data/media/0/realdata/00000001--abc--0', '/data/openpilot/x.py', '/data/openpilot2', '/data/media/0/osm', '/tmp/x']) {
      expect(canDelete(path), isTrue, reason: path);
    }
    expect([isPartOfTop('/data/openpilot/x.py'), isPartOfTop('/data/params/d/X'), isPartOfTop('/data/continue.sh'), isPartOfTop('/data/media/0/x')],
        [true, true, true, false]);
  });

  group('the way in', () {
    late HomeDevice device;
    late List<_Client> clients;
    late List<Object> fails; // the next tries

    setUp(() {
      device = HomeDevice();
      clients = [];
      fails = [];
    });

    Future<void> settle(WidgetTester tester, [int seconds = 1]) async {
      for (var i = 0; i < seconds * 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> show(WidgetTester tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async => call.method == 'model' ? 'Pixel 8' : null);
      addTearDown(() => messenger.setMockMethodCallHandler(phoneFilesChannel, null));
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: SshGate(
            api: device.api(),
            builder: (_, client) => const Text('in'),
            connect: (api, key, status) async {
              if (fails.isNotEmpty) throw fails.removeAt(0);
              clients.add(_Client());
              return clients.last;
            },
          ),
        ),
      ));
      await settle(tester);
    }

    testWidgets('the first time: asked, compared by the phone\'s own code, allowed there', (tester) async {
      await show(tester);
      expect(find.text(T.sshFirst), findsOneWidget);
      expect(device.posts, isEmpty); // not by itself
      await tester.tap(find.text(T.sshAsk));
      await tester.tap(find.text(T.sshAsk)); // once, however often
      await settle(tester);
      final key = await PhoneKey.load('abc123');
      expect(device.posts.single.$1, '/api/ssh/request');
      expect(jsonDecode(device.posts.single.$2), {'key': key.publicKey, 'name': 'Pixel 8'});
      expect(find.text(key.code), findsOneWidget); // not what the answer says it is
      await settle(tester, 5);
      expect(clients, isEmpty);
      device.ssh = 'allowed';
      // SSH only starts with that: tried again meanwhile
      fails = [ApiException(409, 'x', code: 'ssh_off'), ApiException(0, 'x', code: sshNoAnswerCode)];
      await settle(tester, 10);
      expect(find.text('in'), findsOneWidget);
      // and the next time straight in
      await show(tester);
      expect(find.text('in'), findsOneWidget);
      expect(clients.first.isClosed, isTrue); // with its page
    });

    testWidgets('given up: nobody is asked on the device any more', (tester) async {
      device.ssh = 'waiting';
      await show(tester);
      await tester.tap(find.text(T.cancel));
      await settle(tester);
      expect(device.posts.single.$1, '/api/ssh/forget');
      expect(find.text(T.sshFirst), findsOneWidget);
    });

    testWidgets('why not, and tried again', (tester) async {
      await show(tester);
      for (final (code, why) in [('onroad', T.sshOnroad), ('ssh_busy', T.sshBusy), ('ssh_wait', T.sshWait)]) {
        device.sshRefuses = code;
        await tester.tap(find.text(T.sshAsk));
        await settle(tester);
        expect(find.text(why), findsOneWidget);
        device.sshRefuses = null;
        await tester.tap(find.text(T.retry));
        await settle(tester);
      }
      device
        ..ssh = 'allowed'
        ..sshOn = false; // turned off on the device
      await show(tester);
      expect(find.text(T.sshOff), findsOneWidget);
      device.sshOn = true;
      fails = [ApiException(0, T.sshRefused, code: 'ssh')];
      await tester.tap(find.text(T.retry));
      await settle(tester);
      expect(find.text(T.sshRefused), findsOneWidget);
      await tester.tap(find.text(T.retry));
      await settle(tester);
      expect(find.text('in'), findsOneWidget);
    });

    testWidgets('the connection lost: said, and made again', (tester) async {
      device.ssh = 'allowed';
      await show(tester);
      clients.single.close();
      await settle(tester);
      expect(find.text(T.sshLost), findsOneWidget);
      await tester.tap(find.text(T.retry));
      await settle(tester);
      expect(find.text('in'), findsOneWidget);
      expect(clients, hasLength(2));
    });
  });
}
