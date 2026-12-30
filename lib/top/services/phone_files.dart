// a photo or a file picked on this phone (MainActivity's own picker channel), and the photo of the car, kept in the app's own storage

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const phoneFilesChannel = MethodChannel('com.ct921.topview/files');

/// this phone's model ("Pixel 8"), by which the device asks about it
Future<String> phoneName() async {
  try {
    return await phoneFilesChannel.invokeMethod<String>('model') ?? '';
  } on MissingPluginException {
    return defaultTargetPlatform == TargetPlatform.iOS ? 'iPhone' : '';
  }
}

/// a copy of what was picked, in the app's cache: delete it after use
typedef PickedFile = ({File file, String name});

/// Android only for now
bool get canPickFiles => defaultTargetPlatform == TargetPlatform.android;

/// with the phone's own picker, which needs no permission. Null when nothing was picked; a PlatformException when it couldn't be read, or has
/// more than [largest] bytes (null: as many as there's room for). [saved]: one topview saved, with this extension: opened where
/// those are, in [folder] (downloader.dart's saveFile), and only files with it can be picked
Future<PickedFile?> pickFile({bool photo = false, String? saved, String? folder, int? largest}) async {
  final picked = await phoneFilesChannel.invokeMapMethod<String, Object?>('pick', {
    'type': photo ? 'image/*' : '*/*',
    if (saved != null) 'saved': saved,
    if (folder != null) 'folder': folder,
    if (largest != null) 'largest': largest,
  });
  final path = picked?['path'], name = picked?['name'];
  if (path is! String) return null;
  return (file: File(path), name: name is String && name.isNotEmpty ? name : 'file');
}

/// the driver's photo of the car, one for each device
class CarPhoto {
  static Future<File?> _file(String device) async {
    try {
      final folder = await phoneFilesChannel.invokeMethod<String>('filesDir');
      return folder == null ? null : File('$folder/car_${'${sha256.convert(utf8.encode(device))}'.substring(0, 16)}.png');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Uint8List?> load(String device) async {
    try {
      final file = await _file(device);
      return file != null && await file.exists() ? await file.readAsBytes() : null;
    } on FileSystemException {
      return null;
    }
  }

  /// null: the illustration again. Written beside it first: the app closed halfway leaves the one before
  static Future<void> save(String device, Uint8List? photo) async {
    final file = await _file(device);
    if (file == null) return;
    if (photo != null) {
      final temp = File('${file.path}.new');
      await temp.writeAsBytes(photo, flush: true);
      await temp.rename(file.path);
    } else if (await file.exists()) {
      await file.delete();
    }
  }
}
