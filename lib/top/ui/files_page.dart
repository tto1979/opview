// the device's files (SFTP, device_files.dart): looked through, downloaded to this phone, sent from it, deleted. Not while driving, but for
// looking: the device records then

import 'dart:async';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_files.dart';
import 'package:opview/top/services/device_ssh.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/phone_key.dart';
import 'package:opview/top/ui/route_page.dart' show downloadsSnackBar;
import 'package:opview/top/ui/ssh_gate.dart';

class FilesPage extends StatelessWidget {
  final DeviceApi api;

  const FilesPage({super.key, required this.api});

  @override
  Widget build(BuildContext context) =>
      SshGate(api: api, frame: (body) => Scaffold(appBar: AppBar(title: Text(T.files), toolbarHeight: 48), body: SafeArea(child: body)),
          builder: (_, client) => _SftpPane(key: ObjectKey(client), api: api, client: client));
}

/// how often it's asked while something is under way whether the car was started
const _watch = Duration(seconds: 5);

/// asks the connection for the files first
class _SftpPane extends StatefulWidget {
  final DeviceApi api;
  final SSHClient client;

  const _SftpPane({super.key, required this.api, required this.client});

  @override
  State<_SftpPane> createState() => _SftpPaneState();
}

class _SftpPaneState extends State<_SftpPane> {
  late final Future<DeviceFiles> _files = _open();

  Future<DeviceFiles> _open() async =>
      DeviceFiles(await widget.client.sftp(), phone: (await PhoneKey.load(widget.api.deviceKey)).code);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _files,
        builder: (context, files) {
          final ready = files.data;
          if (ready != null) return FilesView(files: ready, offroad: widget.api.isOffroad);
          return Scaffold(
            appBar: AppBar(title: Text(T.files), toolbarHeight: 48),
            body: Center(child: files.hasError ? Text(sshError(files.error!)) : const CircularProgressIndicator()),
          );
        },
      );
}

class FilesView extends StatefulWidget {
  final DeviceFiles files;

  /// asked before anything but looking
  final Future<bool> Function() offroad;

  const FilesView({super.key, required this.files, required this.offroad});

  @override
  State<FilesView> createState() => _FilesViewState();
}

class _FilesViewState extends State<FilesView> {
  String _folder = filesHome;
  List<DeviceFile>? _list;
  String? _error;
  int _look = 0;
  final _downloader = FileDownloader();

  // what's going on: one at a time
  String? _busy;
  double? _progress; // null: unknown
  VoidCallback? _cancel;

  @override
  void initState() {
    super.initState();
    unawaited(_open(_folder));
  }

  @override
  void dispose() {
    _cancel?.call();
    wake_lock.setKeepScreenOn(this, false);
    super.dispose();
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// where [folder] really is: a link to TOP's folder is shown as that, and what's in it is asked about as such
  Future<void> _open(String folder) async {
    final look = ++_look;
    setState(() {
      if (folder != _folder) _list = null;
      _folder = folder;
      _error = null;
    });
    try {
      final real = await widget.files.real(folder);
      final list = await widget.files.list(real);
      if (!mounted || look != _look) return;
      setState(() {
        _folder = real;
        _list = list;
      });
    } catch (e) {
      if (mounted && look == _look) setState(() => _error = sshError(e));
    }
  }

  /// [work], shown with its progress, with the car off. It ends when it's cancelled, by the driver or because the car was started. False when it
  /// was, or failed, which is said
  Future<bool> _do(String what, Future<void> Function(Completer<void> stop) work) async {
    if (_busy != null) {
      _say(T.settingBusy);
      return false;
    }
    final stop = Completer<void>();
    String? why; // it was ended, not by the driver
    var asking = false, unknown = 0;
    void end() {
      if (!stop.isCompleted) stop.complete();
    }

    setState(() {
      _busy = what;
      _progress = null;
      _cancel = end;
    });
    wake_lock.setKeepScreenOn(this, true);
    Timer? watch;
    try {
      if (!await widget.offroad()) {
        _say(T.notWhileDriving);
        return false;
      }
      watch = Timer.periodic(_watch, (_) async {
        if (asking) return;
        asking = true;
        try {
          final off = await widget.offroad();
          unknown = 0;
          if (!off) why = T.stoppedDriving;
        } catch (_) {
          if (++unknown >= 3) why = T.stoppedUnknown; // out of reach for a moment is no reason yet
        } finally {
          if (why != null) end();
          asking = false;
        }
      });
      await work(stop);
      return true;
    } catch (e) {
      if (why != null) {
        _say(why!);
      } else if (!(e is DownloadException && e.cancelled)) {
        _say(sshError(e));
      }
      return false;
    } finally {
      watch?.cancel();
      wake_lock.setKeepScreenOn(this, false);
      if (mounted) {
        setState(() {
          _busy = null;
          _cancel = null;
        });
      }
    }
  }

  void _moved(int bytes, int total) {
    final progress = total > 0 ? bytes / total : null;
    // not each chunk
    if (mounted && (progress == null) == (_progress == null) && ((progress ?? 0) - (_progress ?? 0)).abs() < 0.01) return;
    if (mounted) setState(() => _progress = progress);
  }

  Future<void> _download(DeviceFile file) async {
    var saved = '';
    final done = await _do('${T.downloadingFile} ${file.name}', (stop) async {
      unawaited(stop.future.then((_) => _downloader.cancel()));
      saved = await widget.files.download(file, _downloader, onProgress: _moved);
    });
    if (done && mounted) ScaffoldMessenger.of(context).showSnackBar(downloadsSnackBar(T.downloaded(saved)));
  }

  /// asked each time: where to, how big it is, and what's left on the device then
  Future<void> _upload() async {
    final folder = _folder;
    final PickedFile? picked;
    try {
      picked = await pickFile();
    } catch (_) {
      _say(T.fileNotRead);
      return;
    }
    if (picked == null) return;
    final (:file, :name) = picked;
    try {
      final path = pathIn(folder, safeFileName(name));
      final size = await file.length();
      final there = await widget.files.exists(path);
      final target = there ? await widget.files.target(path) : path; // of a link
      final room = await widget.files.room(parentOf(target));
      if (!mounted) return;
      if (room != null && room - size < deviceSpare) {
        _say(T.deviceNoRoom(_bytes(size), _bytes(room)));
        return;
      }
      final what = [
        T.uploadTo(target),
        T.uploadSize(_bytes(size), room == null ? null : _bytes(room)),
        if (room != null && size >= 100 * 1024 * 1024 && room - size < deviceKeepsFree) T.uploadDrives,
        if (there) T.uploadOver,
        if (isPartOfTop(target)) T.partOfTop,
      ].join('\n\n');
      if (!await _sure(T.upload, what, there ? T.overwrite : T.upload)) return;
      final done = await _do(T.uploading(nameOf(target)),
          (stop) => widget.files.upload(file, target, onProgress: (sent) => _moved(sent, size), cancelled: stop.future));
      if (done) _say(T.uploaded(target));
      if (mounted && _folder == folder) await _open(folder);
    } catch (e) {
      _say(sshError(e));
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  static String _bytes(int bytes) => bytes <= 0 ? '0 B' : formatBytes(bytes);

  Future<void> _delete(DeviceFile file) async {
    if (!canDelete(file.path)) {
      _say(T.cannotDelete(file.path));
      return;
    }
    var what = file.path;
    if (file.isFolder && !file.isLink) {
      FolderSize? size;
      final counted = await _do(
          T.counting, (stop) async => size = await widget.files.sizeOf(file.path, stopped: () => stop.isCompleted));
      if (!counted || size == null) return;
      what = '$what\n${T.folderHas(size!.files, formatBytes(size!.bytes))}';
    }
    if (!mounted) return;
    if (!await _sure(T.deleteWhat(file.name), [what, T.deleteForGood, if (isPartOfTop(file.path)) T.partOfTop].join('\n\n'), T.delete)) return;
    await _do(T.deleting(file.name), (stop) => widget.files.delete(file, stopped: () => stop.isCompleted));
    if (mounted) await _open(_folder);
  }

  Future<bool> _sure(String title, String what, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(what),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _menu(DeviceFile file) async {
    final action = await showModalBottomSheet<Future<void> Function()>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(file.name), subtitle: Text(_details(file))),
            if (!file.isFolder && FileDownloader.available)
              ListTile(
                  leading: const Icon(Icons.download),
                  title: Text(T.download),
                  onTap: () => Navigator.pop(context, () => _download(file))),
            ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(T.delete),
                enabled: canDelete(file.path),
                subtitle: canDelete(file.path) ? null : Text(T.cannotDelete(file.path)),
                onTap: () => Navigator.pop(context, () => _delete(file))),
          ]),
        ),
      ),
    );
    if (action != null && mounted) await action();
  }

  String _details(DeviceFile file) {
    String two(int n) => n.toString().padLeft(2, '0');
    final changed = file.changed;
    return [
      if (!file.isFolder) _bytes(file.size),
      if (changed != null) '${changed.year}-${two(changed.month)}-${two(changed.day)} ${two(changed.hour)}:${two(changed.minute)}',
      if (file.isLink) T.isLink,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => PopScope(
        // back: to the folder it's in first
        canPop: _folder == filesHome || _folder == '/',
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(_open(parentOf(_folder)));
        },
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(icon: const Icon(Icons.close), tooltip: T.close, onPressed: () => Navigator.of(context).pop()),
            title: Text(T.files),
            toolbarHeight: 48,
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.bookmark_border),
                tooltip: T.places,
                onSelected: _open,
                itemBuilder: (_) => [
                  for (final (path, name) in [(drivesFolder, T.drives), (topFolder, 'openpilot'), (filesHome, filesHome)])
                    PopupMenuItem(value: path, child: Text(name == path ? name : '$name\n$path')),
                ],
              ),
            ],
          ),
          floatingActionButton: canPickFiles && _busy == null
              ? FloatingActionButton.extended(onPressed: _upload, icon: const Icon(Icons.upload_file), label: Text(T.upload))
              : null,
          body: SafeArea(
            child: Column(children: [
              _path(),
              const Divider(height: 1),
              Expanded(child: _files()),
              if (_busy != null) _working(),
            ]),
          ),
        ),
      );

  Widget _path() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true, // its end is what matters
        child: Row(children: [
          for (final (depth, path) in pathsTo(_folder).indexed) ...[
            if (depth > 1) const Text('/'),
            TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 40)),
              onPressed: () => _open(path),
              child: Text(path == '/' ? '/' : nameOf(path)),
            ),
          ],
        ]),
      );

  Widget _files() {
    final list = _list, error = _error;
    return RefreshIndicator(
      onRefresh: () => _open(_folder),
      child: ListView(padding: const EdgeInsets.only(bottom: 88), children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: () => _open(_folder), child: Text(T.retry)),
            ]),
          )
        else if (list == null)
          const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
        else ...[
          if (list.isEmpty) Padding(padding: const EdgeInsets.all(48), child: Text(T.folderEmpty, textAlign: TextAlign.center)),
          for (final file in list)
            ListTile(
              leading: Icon(file.isFolder ? Icons.folder : Icons.insert_drive_file_outlined),
              title: Text(file.name),
              subtitle: Text(_details(file)),
              trailing: IconButton(icon: const Icon(Icons.more_vert), onPressed: _busy == null ? () => _menu(file) : null),
              onTap: file.isFolder ? () => _open(file.path) : (_busy == null ? () => _menu(file) : null),
            ),
        ],
      ]),
    );
  }

  Widget _working() {
    final cancel = _cancel, progress = _progress;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, spacing: 8, children: [
              Text(progress == null ? _busy! : '${_busy!}  ${(progress * 100).floor()}%', overflow: TextOverflow.ellipsis),
              LinearProgressIndicator(value: progress),
            ]),
          ),
          if (cancel != null) TextButton(onPressed: cancel, child: Text(T.cancel)),
        ]),
      ),
    );
  }
}
