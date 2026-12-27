// The reminders on this phone, stop-and-go (stop_go.dart) and the freeway's (freeway_notices.dart): topview's own settings for them
// (kept here, the device has none of it), their sound and voice, and topview staying connected behind another app for them (Android:
// ReminderSound.kt, ReminderVoice.kt, ReminderService.kt)

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:shared_preferences/shared_preferences.dart';

const reminderChannel = MethodChannel('com.ct921.topview/reminders');

/// why something wasn't spoken, as ReminderVoice.kt says it
enum Unspoken {
  online, // only a voice from the internet would do, and it's not allowed
  missing, // no voice, or no engine
  failed, // the internet was to make it, and didn't
  unknown; // just this once, for all that's known

  /// and what to do about it
  String get text => switch (this) { online => T.voiceOnlyOnline, failed => T.voiceOnlineFailed, missing || unknown => T.voiceMissing };

  String get _told => 'reminder_voice_${name}_told';

  /// whether the live view is to say so: once on this phone, for each of them
  Future<bool> isNews() async => this != unknown && !((await SharedPreferences.getInstance()).getBool(_told) ?? false);

  Future<void> told() async => (await SharedPreferences.getInstance()).setBool(_told, true);
}

class Reminders extends ChangeNotifier {
  static final instance = Reminders();

  bool _shown = true;
  bool _timer = true;
  bool _sound = true;
  bool _drops = true;
  bool _voice = true;
  bool _online = false; // the words say where the car is
  bool _background = false; // it costs battery, and changes what leaving topview does
  bool _notifies = true; // Android shows topview's notifications

  /// that the car ahead moved off, or the light likely turned
  bool get shown => _shown;

  /// how long it's standing
  bool get timer => _timer;

  bool get sound => _sound;

  /// that the speed drops ahead on the freeway
  bool get drops => _drops;

  /// what's ahead on the freeway, spoken
  bool get voice => _voice;

  /// may be made by the phone's speech service on the internet, without a voice for it on the phone
  bool get online => _online;

  bool get background => _background;

  /// turned on, and not running: its notification says it runs, and stops it. Android shows none of topview's
  bool get backgroundBlocked => _background && !_notifies;

  /// neither the sound nor the background on iOS
  bool get canSound => defaultTargetPlatform == TargetPlatform.android;

  bool get sounds => canSound && _shown && _sound;

  bool get speaks => canSound && _voice;

  /// with the device's freeway traffic on
  bool get freewaySounds => canSound && (_drops || _voice);

  /// worth staying connected for behind another app: only heard there. [freeway]: the device has its traffic on
  bool inBackground({required bool freeway}) => _background && _notifies && (sounds || freeway && freewaySounds);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _shown = prefs.getBool('reminders') ?? true;
    _timer = prefs.getBool('reminder_timer') ?? true;
    _sound = prefs.getBool('reminder_sound') ?? true;
    _drops = prefs.getBool('reminder_speed_drop') ?? true;
    _voice = prefs.getBool('reminder_freeway_voice') ?? true;
    _online = prefs.getBool('reminder_voice_online') ?? false;
    _background = prefs.getBool('reminder_background') ?? false;
    _notifies = true;
    notifyListeners();
    await checkNotifications();
  }

  /// they can be turned off in Android's settings any time: looked at whenever the app is back
  Future<void> checkNotifications() => _background ? _notify('canNotify') : Future.value();

  /// Android 13 and later ask for them, once or twice
  Future<void> _askNotifications() => _notify('askNotification');

  Future<void> _notify(String method) async {
    final notifies = await _call(method) != false; // null: nothing to ask here
    if (notifies == _notifies) return;
    _notifies = notifies;
    notifyListeners();
  }

  void openNotificationSettings() => _call('notificationSettings');

  set shown(bool on) => _set('reminders', _shown = on);
  set timer(bool on) => _set('reminder_timer', _timer = on);
  set sound(bool on) => _set('reminder_sound', _sound = on);
  set drops(bool on) => _set('reminder_speed_drop', _drops = on);
  set voice(bool on) => _set('reminder_freeway_voice', _voice = on);
  set online(bool on) => _set('reminder_voice_online', _online = on);

  set background(bool on) {
    _set('reminder_background', _background = on);
    if (on) _askNotifications();
  }

  Future<void> _set(String key, bool on) async {
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(key, on);
  }

  void play(Reminder reminder) => _call('play', reminder.name);

  /// the freeway's: spoken with the voice on, else a sound for a drop in speed, also when the phone can't speak. Then: why not
  Future<Unspoken?> tell(FreewayNotice notice) async {
    Unspoken? why;
    if (speaks) {
      final spoken = await _call('speak', {'text': notice.spoken, 'chinese': T.zh, 'online': _online});
      if (spoken == true) return null;
      why = Unspoken.values.asNameMap()[spoken] ?? Unspoken.unknown;
    }
    if (notice.isDrop) await _call('play', 'speedDrop');
    return why;
  }

  /// whether to stay connected when the app is left from now on. Said before it is: Android starts the service for it
  /// only while the app is still on the screen
  void stayInBackground(bool on) => _call('background', {
        'on': on,
        'channel': T.backgroundChannel,
        'title': T.backgroundTitle,
        'text': T.backgroundText,
        'stop': T.backgroundStop,
      });

  Future<Object?> _call(String method, [Object? arguments]) async {
    if (!canSound) return null;
    try {
      return await reminderChannel.invokeMethod(method, arguments);
    } on MissingPluginException {
      // tests
    } on PlatformException catch (e) {
      debugPrint('[opview] reminders: $method: ${e.message}');
    }
    return null;
  }
}
