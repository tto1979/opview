// the device's files over SFTP (device_ssh.dart), as the user "comma": what the file manager shows and does

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:opview/top/services/downloader.dart';

/// where the file manager starts, and the places worth a button
const filesHome = '/data';
const drivesFolder = '/data/media/0/realdata';
const topFolder = '/data/openpilot';

/// neither these nor what they're in is deleted from the phone: without them the device doesn't start, or its settings and pairing are gone
const _needed = {'/data/openpilot', '/data/params', '/data/media/0/realdata', '/data/etc', '/data/persist', '/persist', '/data/continue.sh'};

String parentOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash <= 0 ? '/' : path.substring(0, slash);
}

String nameOf(String path) => path == '/' ? '/' : path.substring(path.lastIndexOf('/') + 1);

String pathIn(String folder, String name) => folder == '/' ? '/$name' : '$folder/$name';

/// "/data/media" -> /, /data, /data/media
List<String> pathsTo(String path) => [if (path != '/') ...pathsTo(parentOf(path)), path];

/// whether it can be deleted from here at all
bool canDelete(String path) => path.startsWith('/') && !path.split('/').contains('..') && !_needed.any((n) => n == path || n.startsWith('$path/')) && path != '/';

/// a part of TOP itself: said before it's deleted or written over
bool isPartOfTop(String path) => path.startsWith('$topFolder/') || path.startsWith('/data/params/');

class DeviceFile {
  final String path;
  final bool isFolder; // also a link to one
  final bool isLink;
  final int size;
  final DateTime? changed;

  const DeviceFile({required this.path, this.isFolder = false, this.isLink = false, this.size = 0, this.changed});

  String get name => nameOf(path);
}

/// what a folder has in it, all the way down
typedef FolderSize = ({int files, int bytes});

class DeviceFiles {
  final SftpClient _sftp;

  DeviceFiles(this._sftp);

  /// folders first, both by name
  Future<List<DeviceFile>> list(String folder) async {
    final files = <DeviceFile>[];
    for (final entry in await _sftp.listdir(folder)) {
      if (entry.filename == '.' || entry.filename == '..') continue;
      final path = pathIn(folder, entry.filename);
      var attributes = entry.attr;
      final link = attributes.isSymbolicLink;
      if (link) {
        try {
          attributes = await _sftp.stat(path); // of what it's a link to
        } on SftpStatusError {
          // to nothing
        }
      }
      final changed = attributes.modifyTime;
      files.add(DeviceFile(
        path: path,
        isFolder: attributes.isDirectory,
        isLink: link,
        size: attributes.size ?? 0,
        changed: changed == null ? null : DateTime.fromMillisecondsSinceEpoch(changed * 1000),
      ));
    }
    return files
      ..sort((a, b) => a.isFolder != b.isFolder ? (a.isFolder ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<bool> exists(String path) async {
    try {
      await _sftp.stat(path, followLink: false);
      return true;
    } on SftpStatusError catch (e) {
      if (e.code == SftpStatusCode.noSuchFile) return false;
      rethrow;
    }
  }

  /// into the phone's downloads, returns where it was saved
  Future<String> download(DeviceFile file, FileDownloader downloader, {void Function(int received, int total)? onProgress}) async {
    SftpFile? open;
    void close() => unawaited(open?.close().catchError((_) {}));
    try {
      return await downloader.take(file.name, () async {
        final opened = open = await _sftp.open(file.path);
        return (opened.read(), (await opened.stat()).size ?? -1);
      }, stop: close, onProgress: onProgress);
    } finally {
      close();
    }
  }

  /// [local] to [path], over what's there. Written beside it first: cut short, the one that was there is still whole
  Future<void> upload(File local, String path, {void Function(int sent)? onProgress, Future<void>? cancelled}) async {
    SftpFileAttrs? before;
    if (await exists(path)) {
      path = await _sftp.absolute(path); // what a link is to, not the link
      before = await _sftp.stat(path);
    }
    final temp = pathIn(parentOf(path), '.${nameOf(path)}.topview');
    final file = await _sftp.open(temp, mode: SftpFileOpenMode.create | SftpFileOpenMode.truncate | SftpFileOpenMode.write);
    var closed = false;
    try {
      final writer = file.write(local.openRead().map(Uint8List.fromList), onProgress: onProgress);
      var stopped = false;
      unawaited(cancelled?.then((_) {
        stopped = true;
        return writer.abort();
      }));
      await writer.done;
      if (stopped) throw DownloadException('cancelled', cancelled: true);
      final sent = (await file.stat()).size, size = await local.length();
      if (sent != size) throw DownloadException('incomplete: $sent of $size bytes');
      if (before?.mode case final mode?) await file.setStat(SftpFileAttrs(mode: mode)); // a script can still be run
      await file.close();
      closed = true;
      await _sftp.rename(temp, path);
    } catch (_) {
      try {
        if (!closed) await file.close();
        await _sftp.remove(temp);
      } catch (_) {
        // not there any more, or no connection to remove it with
      }
      rethrow;
    }
  }

  /// to be said before a folder is deleted
  Future<FolderSize> sizeOf(String folder) async {
    var files = 0, bytes = 0;
    for (final entry in await _sftp.listdir(folder)) {
      if (entry.filename == '.' || entry.filename == '..') continue;
      if (entry.attr.isDirectory) {
        final inside = await sizeOf(pathIn(folder, entry.filename));
        files += inside.files;
        bytes += inside.bytes;
      } else {
        files++;
        bytes += entry.attr.size ?? 0;
      }
    }
    return (files: files, bytes: bytes);
  }

  /// a file, a link (not what it's to), or a folder with all that's in it
  Future<void> delete(DeviceFile file) async {
    if (!canDelete(file.path)) throw ArgumentError(file.path);
    if (file.isFolder && !file.isLink) {
      await _deleteFolder(file.path);
    } else {
      await _sftp.remove(file.path);
    }
  }

  Future<void> _deleteFolder(String folder) async {
    for (final entry in await _sftp.listdir(folder)) {
      if (entry.filename == '.' || entry.filename == '..') continue;
      final path = pathIn(folder, entry.filename);
      if (entry.attr.isDirectory) {
        await _deleteFolder(path);
      } else {
        await _sftp.remove(path);
      }
    }
    await _sftp.rmdir(folder);
  }
}
