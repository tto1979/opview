// The stop-and-go reminders on this phone: topview's own settings for them (kept here, the device has none of it), their
// sound, and topview staying connected behind another app for it (Android: ReminderSound.kt, ReminderService.kt)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:shared_preferences/shared_preferences.dart';

const reminderChannel = MethodChannel('com.ct921.topview/reminders');

class Reminders extends ChangeNotifier {
  static final instance = Reminders();

  bool _shown = true;
  bool _timer = true;
  bool _sound = true;
  bool _background = false; // it costs battery, and changes what leaving topview does

  /// that the car ahead moved off, or the light likely turned
  bool get shown => _shown;

  /// how long it's standing
  bool get timer => _timer;

  bool get sound => _sound;
  bool get background => _background;

  /// neither the sound nor the background on iOS
  bool get canSound => defaultTargetPlatform == TargetPlatform.android;

  bool get sounds => canSound && _shown && _sound;

  /// worth staying connected for behind another app: only heard there
  bool get inBackground => sounds && _background;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _shown = prefs.getBool('reminders') ?? true;
    _timer = prefs.getBool('reminder_timer') ?? true;
    _sound = prefs.getBool('reminder_sound') ?? true;
    _background = prefs.getBool('reminder_background') ?? false;
    notifyListeners();
  }

  set shown(bool on) => _set('reminders', _shown = on);
  set timer(bool on) => _set('reminder_timer', _timer = on);
  set sound(bool on) => _set('reminder_sound', _sound = on);

  set background(bool on) {
    _set('reminder_background', _background = on);
    // Android 13 and later ask for the notification that says it runs, and stops it. It runs without it too
    if (on) _call('askNotification');
  }

  Future<void> _set(String key, bool on) async {
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(key, on);
  }

  void play(Reminder reminder) => _call('play', reminder.name);

  /// whether to stay connected when the app is left from now on. Said before it is: Android starts the service for it
  /// only while the app is still on the screen
  void stayInBackground(bool on) => _call('background', {
        'on': on,
        'channel': T.backgroundChannel,
        'title': T.backgroundTitle,
        'text': T.backgroundText,
        'stop': T.backgroundStop,
      });

  Future<void> _call(String method, [Object? arguments]) async {
    if (!canSound) return;
    try {
      await reminderChannel.invokeMethod(method, arguments);
    } on MissingPluginException {
      // tests
    } on PlatformException catch (e) {
      debugPrint('[opview] reminders: $method: ${e.message}');
    }
  }
}
