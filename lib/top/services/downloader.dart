// drive downloads: the app fetches the file itself (same connection as the API and the player) into its cache,
// then MainActivity puts it into Download/topview. The system's download manager runs in another process on its
// own network choice and stalled on the device's LAN address.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/answers.dart' show requestTo;

const _channel = MethodChannel('com.ct921.topview/download');

/// no data for this long: give up instead of hanging
const _stallTimeout = Duration(seconds: 30);

/// bytes. The biggest of a drive's files, a minute of the road camera, is some 80 MB
const _largest = 2 * 1024 * 1024 * 1024;

/// bytes that stay free on the phone, however many files are downloaded
const _spare = 1024 * 1024 * 1024;

class DownloadException implements Exception {
  final String message;
  final int? status; // the device's HTTP status
  final bool cancelled;
  final bool timedOut;
  final bool tooBig;
  final bool noRoom;

  DownloadException(this.message, {this.status, this.cancelled = false, this.timedOut = false, this.tooBig = false, this.noRoom = false});

  @override
  String toString() => message;
}

typedef SaveDownload = Future<String> Function(String tempPath, String name);

/// a file name without a way out of its folder (the names come from the device)
String safeFileName(String name) {
  final safe = name.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_').replaceFirst(RegExp(r'^\.+'), '');
  return safe.isEmpty ? 'download' : safe;
}

/// for what's only there while it's worked on
Future<String> cacheDir() async {
  try {
    return await _channel.invokeMethod<String>('cacheDir') ?? Directory.systemTemp.path;
  } on MissingPluginException {
    return Directory.systemTemp.path;
  }
}

/// free bytes on the phone, null when it doesn't say
Future<int?> _freeSpace() async {
  try {
    return await _channel.invokeMethod<int>('freeSpace');
  } catch (_) {
    return null;
  }
}

Future<String> _saveToDownloads(String tempPath, String name, [String? folder]) async {
  try {
    return await _channel.invokeMethod<String>('saveToDownloads', {'path': tempPath, 'name': name, if (folder != null) 'folder': folder}) ?? '';
  } on MissingPluginException {
    throw DownloadException('not supported on this platform');
  } on PlatformException catch (e) {
    throw DownloadException(e.message ?? e.code);
  }
}

int _files = 0;

/// for a file on its way, which no other one has: two pages can download one of the same name
String _ownName() => 'topview_${DateTime.now().microsecondsSinceEpoch}_${_files++}.part';

/// one download at a time, cancellable
class FileDownloader {
  final http.Client Function() _newClient;
  final Future<String> Function() _tempDir;
  final SaveDownload _save;
  final Future<int?> Function() _free;

  void Function()? _stop; // the active one's
  bool _cancelled = false;

  FileDownloader({http.Client Function()? newClient, Future<String> Function()? tempDir, SaveDownload? save, Future<int?> Function()? free})
      : _newClient = newClient ?? http.Client.new,
        _tempDir = tempDir ?? cacheDir,
        _save = save ?? _saveToDownloads,
        _free = free ?? _freeSpace;

  /// not on iOS: nothing there puts a file into the phone's downloads
  static bool get available => defaultTargetPlatform == TargetPlatform.android;

  bool get busy => _stop != null;

  /// downloads [url] as [name], returns where it was saved; [onProgress] gets bytes so far and the total (-1 unknown). More than [largest]
  /// bytes aren't taken, nor more than there's room for: they'd fill the phone
  Future<String> fetch(Uri url, String name,
      {Map<String, String> headers = const {}, int largest = _largest, void Function(int received, int total)? onProgress}) async {
    final client = _newClient();
    try {
      return await take(name, () async {
        final response = await client.send(requestTo('GET', url, headers)).timeout(_stallTimeout);
        if (response.statusCode != 200) {
          throw DownloadException('HTTP ${response.statusCode}', status: response.statusCode); // the rest of it isn't waited for
        }
        return (response.stream, response.contentLength ?? -1);
      }, stop: client.close, largest: largest, onProgress: onProgress);
    } finally {
      client.close();
    }
  }

  /// the same for what [open] gives: the bytes, and how many there are (-1 unknown). [stop] ends them, when it's cancelled
  Future<String> take(String name, Future<(Stream<List<int>>, int)> Function() open,
      {required void Function() stop, int largest = _largest, void Function(int received, int total)? onProgress}) async {
    _cancelled = false;
    name = safeFileName(name);
    _stop = stop;
    final temp = File('${await _tempDir()}/${_ownName()}');
    IOSink? sink;
    try {
      final (bytes, total) = await open();
      final free = await _free();
      final room = free == null ? largest : max(0, (free - _spare) ~/ 2); // it's there twice while it's put into Download
      void check(int bytes) {
        if (bytes > largest) throw DownloadException('more than $largest bytes', tooBig: true);
        if (bytes > room) throw DownloadException('room for $room bytes', noRoom: true);
      }

      check(total);
      sink = temp.openWrite();
      var received = 0;
      await for (final chunk in bytes.timeout(_stallTimeout)) {
        if (_cancelled) throw DownloadException('cancelled', cancelled: true);
        received += chunk.length;
        check(received);
        sink.add(chunk);
        onProgress?.call(received, total);
      }
      await sink.close();
      sink = null;
      if (_cancelled) throw DownloadException('cancelled', cancelled: true);
      if (total > 0 && received != total) throw DownloadException('incomplete: $received of $total bytes');
      return await _save(temp.path, name);
    } on DownloadException {
      rethrow;
    } on TimeoutException {
      throw DownloadException('timeout', timedOut: true);
    } catch (e) {
      if (_cancelled) throw DownloadException('cancelled', cancelled: true);
      throw DownloadException('$e');
    } finally {
      await sink?.close();
      _stop = null;
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // the cache is cleaned up by the system anyway
      }
    }
  }

  void cancel() {
    _cancelled = true;
    _stop?.call();
  }
}

/// a file made here ([bytes]) into the phone's downloads, into a [folder] of its own in topview's there, returns where
Future<String> saveFile(String name, List<int> bytes, {required String folder}) async {
  final temp = File('${await cacheDir()}/${_ownName()}');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    return await _saveToDownloads(temp.path, safeFileName(name), folder);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

/// the phone's downloads (its files app)
Future<void> openDownloads() async {
  try {
    await _channel.invokeMethod('openDownloads');
  } catch (_) {
    // no downloads app: nothing to open
  }
}
