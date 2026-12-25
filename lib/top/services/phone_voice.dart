// this phone's own voice with Taiwan's accent, for the device to speak with (camera_voice_page.dart). Android: PhoneVoice.kt

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const voiceChannel = MethodChannel('com.ct921.topview/voice');

class PhoneVoice {
  /// not on iOS
  static bool get available => defaultTargetPlatform == TargetPlatform.android;

  /// their names, '' for one the phone doesn't name. Empty: it has none with Taiwan's accent
  static Future<List<String>> voices() async => (await _call<List<Object?>>('voices'))?.whereType<String>().toList() ?? const [];

  /// a WAV file, null when the phone couldn't
  static Future<Uint8List?> synthesize(String text, String voice) => _call('synthesize', {'text': text, 'voice': voice});

  /// here, on this phone. Whether it's heard
  static Future<bool> listen(String text, String voice) async => await _call<bool>('listen', {'text': text, 'voice': voice}) ?? false;

  /// opens the screen where the phone gets more voices. Whether there is one
  static Future<bool> getVoices() async => await _call<bool>('getVoices') ?? false;

  /// the one other apps speak with, as set in the phone's text-to-speech settings
  static bool isDefault(String voice) => voice.endsWith('-language');

  /// the phone's engine isn't needed any more
  static Future<void> close() => _call<void>('close');

  static Future<R?> _call<R>(String method, [Object? arguments]) async {
    if (!available) return null;
    try {
      return await voiceChannel.invokeMethod<R>(method, arguments);
    } on MissingPluginException {
      // tests
    } on PlatformException catch (e) {
      debugPrint('[opview] phone voice: $method: ${e.message}');
    }
    return null;
  }
}
