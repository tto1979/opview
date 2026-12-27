// wake lock toggle via platform channel
// enables/disables FLAG_KEEP_SCREEN_ON on the native side

import 'package:flutter/services.dart';

const _channel = MethodChannel('com.ct921.topview/wake_lock');

final _wanted = <Object>{};

/// [who]: the screen stays on as long as anyone wants it to. A page that's closed after the live view is back doesn't turn it off there
Future<void> setKeepScreenOn(Object who, bool enabled) async {
  if (enabled) {
    _wanted.add(who);
  } else {
    _wanted.remove(who);
  }
  try {
    await _channel.invokeMethod('setKeepScreenOn', _wanted.isNotEmpty);
  } on PlatformException catch (_) {
    // best-effort — don't crash if the channel isn't available
  } on MissingPluginException catch (_) {
    // the same (tests)
  }
}
