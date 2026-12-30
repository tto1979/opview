// the file manager (lib/top/ui/files_page.dart) and the terminal (terminal_page.dart), without a device: what's asked before something is
// deleted, and which keys are sent. The files themselves against a real server: ssh_server_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_files.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/ui/files_page.dart';
import 'package:opview/top/ui/terminal_page.dart';
import 'until.dart';

class _Files extends Fake implements DeviceFiles {
  final folders = <String, List<DeviceFile>>{
    '/data': const [
      DeviceFile(path: '/data/media', isFolder: true),
      DeviceFile(path: '/data/openpilot', isFolder: true),
      DeviceFile(path: '/data/notes.txt', size: 12),
    ],
    '/data/media': const [DeviceFile(path: '/data/media/old', isFolder: true)],
    '/data/openpilot': const [DeviceFile(path: '/data/openpilot/launch.sh', size: 40)],
  };
  final done = <String>[];
  Object? fails;
  final links = <String, String>{};
  int? free = 20 * 1024 * 1024 * 1024;
  Completer<void>? holds; // an upload takes until then

  Never _fail() => throw fails!;

  @override
  Future<String> real(String path) async => links[path] ?? path;

  @override
  Future<String> target(String path) async => links[path] ?? path;

  @override
  Future<int?> room(String folder) async => free;

  @override
  Future<List<DeviceFile>> list(String folder) async => fails != null ? _fail() : folders[folder] ?? const [];

  @override
  Future<bool> exists(String path) async => folders[parentOf(path)]?.any((f) => f.path == path) ?? false;

  @override
  Future<FolderSize> sizeOf(String folder, {bool Function()? stopped}) async => (files: 7, bytes: 2048);

  @override
  Future<void> delete(DeviceFile file, {bool Function()? stopped}) async => done.add('delete ${file.path}');

  @override
  Future<String> download(DeviceFile file, FileDownloader downloader, {void Function(int received, int total)? onProgress}) async {
    done.add('download ${file.path}');
    return 'Download/topview/${file.name}';
  }

  @override
  Future<void> upload(File local, String path, {void Function(int sent)? onProgress, Future<void>? cancelled}) async {
    final holds = this.holds;
    if (holds != null && await Future.any([holds.future.then((_) => false), cancelled!.then((_) => true)])) {
      throw DownloadException('cancelled', cancelled: true);
    }
    done.add('upload $path');
  }
}

/// a shell that says what it was sent
class _Session extends Fake implements SSHSession {
  final sent = <String>[];
  final output = StreamController<Uint8List>();
  final sizes = <(int, int)>[];

  @override
  Stream<Uint8List> get stdout => output.stream;

  @override
  Stream<Uint8List> get stderr => const Stream.empty();

  @override
  Future<void> get done => Completer<void>().future;

  @override
  void write(Uint8List data) => sent.add(utf8.decode(data));

  @override
  void resizeTerminal(int width, int height, [int pixelWidth = 0, int pixelHeight = 0]) => sizes.add((width, height));

  @override
  void close() {}
}

class _Shell extends Fake implements SSHClient {
  final session = _Session();
  SSHPtyConfig? pty;

  @override
  bool get isClosed => false;

  @override
  Future<SSHSession> shell({SSHPtyConfig? pty = const SSHPtyConfig(), SSHX11Config? x11, Map<String, String>? environment}) async {
    this.pty = pty;
    return session;
  }
}

void main() {
  late _Files files;
  var offroad = true, unknown = false;

  setUp(() {
    T.zh = false;
    files = _Files();
    offroad = true;
    unknown = false;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(393, 873)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FilesView(files: files, offroad: () async => unknown ? throw ApiException(0, 'x') : offroad))),
          child: const Text('open'),
        ))));
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(FilesView), findsOneWidget);
  }

  Future<void> menu(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(of: find.widgetWithText(ListTile, name), matching: find.byIcon(Icons.more_vert)));
    await settle(tester);
  }

  testWidgets('into a folder, back out of it, and then off the page', (tester) async {
    await show(tester);
    await tester.tap(find.text('media').last);
    await settle(tester);
    expect(find.text('old'), findsOneWidget);
    await tester.binding.handlePopRoute(); // the phone's back
    await settle(tester);
    expect(find.text('notes.txt'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(FilesView), findsNothing);
  });

  testWidgets('deleted after a question, which says how much a folder has in it', (tester) async {
    await show(tester);
    await menu(tester, 'notes.txt');
    await tester.tap(find.text(T.delete));
    await settle(tester);
    expect(find.text(T.deleteWhat('notes.txt')), findsOneWidget);
    await tester.tap(find.text(T.cancel));
    await settle(tester);
    expect(files.done, isEmpty);
    await tester.tap(find.text('media').last);
    await settle(tester);
    await menu(tester, 'old');
    await tester.tap(find.text(T.delete));
    await settle(tester);
    expect(find.textContaining(T.folderHas(7, '2.0 KB')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, T.delete));
    await settle(tester);
    expect(files.done, ['delete /data/media/old']);
  });

  testWidgets('what the device needs isn\'t deleted, and TOP\'s own files not without saying so', (tester) async {
    await show(tester);
    await menu(tester, 'openpilot');
    expect(find.text(T.cannotDelete('/data/openpilot')), findsOneWidget);
    await tester.tap(find.text(T.delete), warnIfMissed: false);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    await tester.tap(find.text('openpilot').last);
    await settle(tester);
    await menu(tester, 'launch.sh');
    await tester.tap(find.text(T.delete));
    await settle(tester);
    expect(find.textContaining(T.partOfTop), findsOneWidget);
    expect(files.done, isEmpty);
  });

  testWidgets('not while driving, but for looking', (tester) async {
    offroad = false;
    await show(tester);
    await menu(tester, 'notes.txt');
    await tester.tap(find.text(T.download));
    await settle(tester);
    expect(find.text(T.notWhileDriving), findsOneWidget);
    expect(files.done, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('downloaded; sent, with a question where one is there already', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var name = 'new.txt';
    late File local;
    await tester.runAsync(() async {
      local = File('${(await Directory.systemTemp.createTemp('topview_files')).path}/picked');
    });
    messenger.setMockMethodCallHandler(phoneFilesChannel, (call) async => {'path': local.path, 'name': name});
    addTearDown(() => messenger.setMockMethodCallHandler(phoneFilesChannel, null));
    await show(tester);
    await menu(tester, 'notes.txt');
    await tester.tap(find.text(T.download));
    await settle(tester);
    expect(files.done, ['download /data/notes.txt']);
    expect(find.text(T.downloaded('Download/topview/notes.txt')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);

    Future<void> upload() async {
      await until(tester, () => !local.existsSync()); // the one before is done with
      local.writeAsStringSync('x');
      await tester.tap(find.text(T.upload));
      await until(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty || find.byType(SnackBar).evaluate().isNotEmpty); // it's read
      await settle(tester);
    }

    // asked each time, with how big it is and what's free
    await upload();
    expect(files.done, hasLength(1));
    expect(find.textContaining(T.uploadTo('/data/new.txt')), findsOneWidget);
    expect(find.textContaining(T.uploadSize('1 B', '20.0 GB')), findsOneWidget);
    expect(find.textContaining(T.uploadOver), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, T.upload));
    await settle(tester);
    expect(files.done.last, 'upload /data/new.txt');
    // no room
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    files.free = 1024 * 1024 * 1024;
    await upload();
    expect(find.text(T.deviceNoRoom('1 B', '1.0 GB')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    files.free = null; // it doesn't say
    name = 'notes.txt';
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await upload();
    expect(find.textContaining(T.uploadOver), findsOneWidget);
    expect(files.done, hasLength(2));
    await tester.tap(find.widgetWithText(FilledButton, T.overwrite));
    await settle(tester);
    expect(files.done.last, 'upload /data/notes.txt');
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);

    // the car is started halfway
    files.holds = Completer();
    await upload();
    await tester.tap(find.widgetWithText(FilledButton, T.overwrite));
    await settle(tester);
    expect(find.text(T.uploading('notes.txt')), findsOneWidget);
    offroad = false;
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(find.text(T.stoppedDriving), findsOneWidget);
    expect(find.text(T.uploading('notes.txt')), findsNothing);
    expect(files.done, hasLength(3));
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);

    // or it can't be asked any more: not at the first time
    offroad = true;
    await upload();
    await tester.tap(find.widgetWithText(FilledButton, T.overwrite));
    await settle(tester);
    unknown = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(T.uploading('notes.txt')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text(T.stoppedUnknown), findsOneWidget);
    expect(files.done, hasLength(3));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a folder reached by a link is shown as what it is, and warned about as such', (tester) async {
    files.links['/data/media'] = '/data/openpilot';
    await show(tester);
    await tester.tap(find.text('media').last);
    await settle(tester);
    expect(find.text('launch.sh'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'openpilot'), findsOneWidget); // the path on top
    await menu(tester, 'launch.sh');
    await tester.tap(find.text(T.delete));
    await settle(tester);
    expect(find.textContaining(T.partOfTop), findsOneWidget);
  });

  testWidgets('a folder that can\'t be read: why', (tester) async {
    files.fails = SftpStatusError(SftpStatusCode.permissionDenied, 'Permission denied');
    await show(tester);
    expect(find.text(T.filesDenied), findsOneWidget);
    files.fails = null;
    await tester.tap(find.text(T.retry));
    await settle(tester);
    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('the terminal: what\'s typed, Enter of a phone\'s keyboard, and the keys it doesn\'t have', (tester) async {
    tester.view
      ..physicalSize = const Size(393, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shell = _Shell();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TerminalPane(client: shell))));
    await settle(tester);
    final session = shell.session;
    expect(shell.pty!.width, greaterThan(30)); // as wide as it's shown, not 80
    expect(shell.pty!.width, lessThan(80));
    session.output.add(utf8.encode('comma@tici:~\$ '));
    await settle(tester);

    Future<void> type(String text) async {
      // as the keyboard sends it: after the two characters that are always there, for its backspace to have something to take
      tester.testTextInput.updateEditingValue(TextEditingValue(text: '  $text', selection: TextSelection.collapsed(offset: 2 + text.length)));
      await tester.pump();
    }

    await type('ls');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pump();
    expect(session.sent, ['ls', '\r']);
    session.sent.clear();
    await tester.tap(find.text('Ctrl'));
    await tester.pump();
    await type('d');
    await type('d');
    expect(session.sent, ['\x04', 'd']); // for one key
    session.sent.clear();
    for (final key in [find.text('Esc'), find.text('Tab'), find.text('^C'), find.byIcon(Icons.keyboard_arrow_up), find.text('/')]) {
      await tester.ensureVisible(key);
      await tester.pump();
      await tester.tap(key);
      await tester.pump();
    }
    expect(session.sent, ['\x1b', '\t', '\x03', '\x1b[A', '/']);
    // several lines at once, by the button or by the keyboard's own paste: asked first
    session.sent.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' ? {'text': 'cd /data\nreboot\n'} : null);
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.ensureVisible(find.byIcon(Icons.paste));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.paste));
    await settle(tester);
    expect(find.text(T.pasteLines(2)), findsOneWidget);
    expect(find.text('cd /data\nreboot'), findsOneWidget);
    await tester.tap(find.text(T.cancel));
    await settle(tester);
    expect(session.sent, isEmpty);
    await tester.tap(find.byIcon(Icons.paste));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, T.paste));
    await settle(tester);
    expect(session.sent, ['cd /data\rreboot']); // the last Enter is the driver's
    session.sent.clear();
    await type('one\ntwo');
    await settle(tester);
    expect(find.text(T.pasteLines(2)), findsOneWidget);
    await tester.tap(find.text(T.cancel));
    await settle(tester);
    expect(session.sent, isEmpty);
    // turned: the device is told how big it is now
    tester.view.physicalSize = const Size(873, 360);
    await settle(tester);
    expect(session.sizes.last.$1, greaterThan(shell.pty!.width * 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
