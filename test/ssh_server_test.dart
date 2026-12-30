// the terminal's connection and the file manager against a real SSH server: OpenSSH's sshd, as the device has, started here for the test.
// Skipped where there's none

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/ssh_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_files.dart';
import 'package:opview/top/services/device_ssh.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'home_device.dart';

const _sshd = '/usr/sbin/sshd';

void main() {
  final skip = !Platform.isLinux || !File(_sshd).existsSync() ? 'no sshd here' : null;
  late Directory folder;
  late HomeDevice device;
  late PhoneKey key;
  Process? server;
  var status = const SshStatus();

  setUpAll(() async {
    if (skip != null) return;
    T.zh = false;
    SharedPreferences.setMockInitialValues({'opview_device_key_abc123': 'ab' * 32});
    folder = await Directory.systemTemp.createTemp('topview_ssh');
    key = await PhoneKey.load('abc123');
    final host = '${folder.path}/host_key';
    final made = await Process.run('ssh-keygen', ['-q', '-t', 'ed25519', '-N', '', '-f', host]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    await File('${folder.path}/keys').writeAsString('${key.publicKey} topview test\n');
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    await File('${folder.path}/config').writeAsString('''
Port $port
ListenAddress 127.0.0.1
HostKey $host
AuthorizedKeysFile ${folder.path}/keys
PidFile none
StrictModes no
UsePAM no
PasswordAuthentication no
KbdInteractiveAuthentication no
Subsystem sftp internal-sftp
''');
    final started = server = await Process.start(_sshd, ['-D', '-e', '-f', '${folder.path}/config']);
    final log = StringBuffer();
    started.stderr.transform(utf8.decoder).listen(log.write);
    unawaited(started.stdout.drain<void>());
    for (var i = 0; i < 50 && !'$log'.contains('listening'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect('$log', contains('listening'));
    final user = '${(await Process.run('id', ['-un'])).stdout}'.trim();
    status = SshStatus(enabled: true, state: SshKeyState.allowed, user: user, port: port);
    device = HomeDevice()..hostKey = (await File('$host.pub').readAsString()).split(' ').take(2).join(' ');
  });

  tearDownAll(() async {
    if (skip != null) return;
    server?.kill();
    await folder.delete(recursive: true);
  });

  Future<SSHClient> connect([PhoneKey? other]) async {
    final client = await connectSsh(device.api(address: '127.0.0.1'), other ?? key, status);
    addTearDown(client.close);
    return client;
  }

  test('in with this phone\'s key, and a command run', () async {
    final client = await connect();
    expect(utf8.decode(await client.run('echo topview')).trim(), 'topview');
    final session = await client.shell(pty: const SSHPtyConfig(width: 100, height: 30));
    final output = StringBuffer();
    unawaited(session.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).forEach(output.write));
    session.write(utf8.encode('stty size; exit\n'));
    await session.done.timeout(const Duration(seconds: 10));
    expect('$output', contains('30 100'));
  }, skip: skip);

  test('not with another key, nor to another server', () async {
    final other = PhoneKey.fromSeed(Uint8List(32));
    await expectLater(connect(other), throwsA(isA<ApiException>().having((e) => e.message, 'message', T.sshRefused)));
    final hostKey = device.hostKey;
    device.hostKey = other.publicKey; // what the paired device says its own is
    await expectLater(connect(), throwsA(isA<ApiException>().having((e) => e.message, 'message', T.sshUnproven)));
    device.hostKey = hostKey;
    final before = status;
    status = SshStatus(user: before.user, port: 1); // nobody there
    await expectLater(connect(), throwsA(isA<ApiException>().having((e) => e.code, 'code', sshNoAnswerCode)));
    status = before;
  }, skip: skip);

  test('files: listed, sent, written over, downloaded, deleted', () async {
    final there = await Directory('${folder.path}/device').create();
    final phone = await Directory('${folder.path}/phone').create();
    final files = DeviceFiles(await (await connect()).sftp());
    await Directory('${there.path}/b folder/inside').create(recursive: true);
    await File('${there.path}/b folder/inside/one').writeAsString('1');
    await File('${there.path}/b folder/two').writeAsString('22');
    await File('${there.path}/script.sh').writeAsString('#!/bin/sh\n');
    await Process.run('chmod', ['755', '${there.path}/script.sh']);
    await Link('${there.path}/a link').create('${there.path}/b folder');
    await Link('${there.path}/to nothing').create('${there.path}/gone');

    final list = await files.list(there.path);
    expect([for (final f in list) (f.name, f.isFolder, f.isLink)],
        [('a link', true, true), ('b folder', true, false), ('script.sh', false, false), ('to nothing', false, true)]);
    expect(list[2].size, 10);
    expect(await files.sizeOf('${there.path}/b folder'), (files: 2, bytes: 3));

    // some MB, so that it goes in many pieces
    final bytes = Uint8List.fromList([for (var i = 0; i < 3000000; i++) (i * 7 + (i >> 8)) & 0xff]);
    final local = await File('${phone.path}/picked').writeAsBytes(bytes);
    final path = pathIn(there.path, '行程 1.bin');
    expect(await files.exists(path), isFalse);
    var sent = 0;
    await files.upload(local, path, onProgress: (n) => sent = n);
    expect(sent, bytes.length);
    expect(await files.exists(path), isTrue);
    expect(await File(path).readAsBytes(), bytes);

    // over one that's there: it can still be run
    await local.writeAsString('#!/bin/sh\necho new\n');
    await files.upload(local, '${there.path}/script.sh');
    expect(await File('${there.path}/script.sh').readAsString(), '#!/bin/sh\necho new\n');
    expect((await File('${there.path}/script.sh').stat()).mode & 0x1ff, 0x1ed); // 755

    // cancelled: what was there stays, and nothing beside it
    await local.writeAsBytes(bytes);
    final cancelled = Completer<void>()..complete();
    await expectLater(files.upload(local, '${there.path}/script.sh', cancelled: cancelled.future),
        throwsA(isA<DownloadException>().having((e) => e.cancelled, 'cancelled', true)));
    expect(await File('${there.path}/script.sh').readAsString(), '#!/bin/sh\necho new\n');
    expect([for (final f in await files.list(there.path)) f.name], hasLength(5));

    List<int>? saved;
    final downloader = FileDownloader(
      tempDir: () async => phone.path,
      free: () async => null,
      save: (temp, name) async {
        saved = await File(temp).readAsBytes();
        return 'Download/topview/$name';
      },
    );
    final file = (await files.list(there.path)).firstWhere((f) => f.path == path);
    var got = 0;
    expect(await files.download(file, downloader, onProgress: (n, total) => got = n), 'Download/topview/行程 1.bin');
    expect(got, bytes.length);
    expect(saved, bytes);
    expect(phone.listSync().map((f) => f.path.split('/').last), ['picked']); // nothing left of it

    Future<void> delete(String name) async =>
        files.delete((await files.list(there.path)).firstWhere((f) => f.name == name));
    await delete('a link');
    expect(await File('${there.path}/b folder/two').exists(), isTrue); // not what it was to
    await delete('b folder');
    await delete('to nothing');
    await delete('行程 1.bin');
    expect([for (final f in await files.list(there.path)) f.name], ['script.sh']);

    // through a link: where it really is
    await Directory('${there.path}/top').create();
    await File('${there.path}/top/launch.sh').writeAsString('old');
    await Link('${there.path}/way').create('${there.path}/top');
    await Link('${there.path}/file way').create('${there.path}/top/launch.sh');
    expect(await files.real('${there.path}/way'), '${there.path}/top');
    expect(await files.target('${there.path}/file way'), '${there.path}/top/launch.sh');
    expect(await files.target('${there.path}/new'), '${there.path}/new');
    await local.writeAsString('new');
    await files.upload(local, '${there.path}/file way');
    expect(await File('${there.path}/top/launch.sh').readAsString(), 'new');
    expect(await FileSystemEntity.isLink('${there.path}/file way'), isTrue);
    // a link to where the device's own things are is no way to delete them: "/" and "data" of it is "/data"
    await Link('${there.path}/root').create('/');
    await expectLater(files.delete(DeviceFile(path: '${there.path}/root/data', isFolder: true)),
        throwsA(isA<ProtectedPath>().having((e) => e.path, 'path', '/data')));

    final room = (await files.room(there.path))!;
    final df = int.parse('${(await Process.run('df', ['--output=avail', '-B1', there.path])).stdout}'.trim().split('\n').last);
    expect((room - df).abs(), lessThan(1 << 30));

    // stopped halfway, as when the car is started: the rest stays
    await Directory('${there.path}/many').create();
    for (var i = 0; i < 5; i++) {
      await File('${there.path}/many/$i').writeAsString('x');
    }
    var asked = 0;
    await expectLater(files.delete(DeviceFile(path: '${there.path}/many', isFolder: true), stopped: () => ++asked > 2), throwsA(isA<DownloadException>()));
    expect(Directory('${there.path}/many').listSync(), hasLength(3));

    await expectLater(files.list('${there.path}/nowhere'), throwsA(predicate((e) => sshError(e!) == T.filesGone)));
  }, skip: skip);
}
