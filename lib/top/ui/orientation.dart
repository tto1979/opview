// TOP: the live view is landscape only; drives & settings (DevicePage, and what it opens) also turn upright with the
// phone, with portrait layouts there (a navigation bar at the bottom instead of the rail, the drive's video above its
// segments)

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Android: MainActivity sets the activity's orientation by the sensor, also with auto-rotate off (with only
/// SystemChrome's choices, the page would then stand upright in a landscape phone holder)
const orientationChannel = MethodChannel('com.ct921.topview/orientation');

const liveOrientations = [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
const devicePageOrientations = [
  DeviceOrientation.portraitUp,
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

/// drives & settings: upright too. By the sensor on Android, else (iOS) portrait and landscape as the phone turns
Future<void> allowPortrait({MethodChannel channel = orientationChannel}) async {
  try {
    await channel.invokeMethod<void>('sensor');
    return;
  } on MissingPluginException {
    // no orientation channel (iOS)
  } on PlatformException {
    // fall back to SystemChrome
  }
  await SystemChrome.setPreferredOrientations(devicePageOrientations);
}

/// back to the live view: landscape only, as the app starts (main.dart)
Future<void> landscapeOnly() => SystemChrome.setPreferredOrientations(liveOrientations);

/// portrait layouts: the screen (or the window) taller than wide
bool isPortrait(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.height > size.width;
}
