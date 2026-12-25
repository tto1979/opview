// a web page or a download in the phone's browser (MainActivity.kt, AppDelegate.swift)

import 'package:flutter/services.dart';

const linkChannel = MethodChannel('com.ct921.topview/link');

/// false: nothing opened it
Future<bool> openLink(Uri link) async {
  if (link.scheme != 'https') return false;
  try {
    return await linkChannel.invokeMethod<bool>('open', '$link') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
