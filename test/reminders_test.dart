// the reminders on the live view (stop_go_view.dart), stop-and-go and the drop in speed on the freeway, and their settings on this
// phone

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_box.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/stop_go_view.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/theme.dart';
import 'package:opview/top/ui/settings_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_fonts.dart';
import 'fixed_reminders.dart';

void main() {
  setUpAll(loadAppFonts);
  setUp(() async {
    T.zh = true;
    SharedPreferences.setMockInitialValues({});
    await Reminders.instance.load();
  });

  /// waiting to turn, on a route: everything there is in the middle and beside it
  UIState waiting() {
    final s = UIState();
    applyTopHud(s, {'is_metric': true, 'speed_limit_mode': 1, 'tim_signals': true, 'personality_wheel': true});
    s.applyCarState({'vEgo': 0.0, 'vCruiseCluster': 60.0});
    s.top.applyCarState({'leftBlinker': true});
    s.top.applyNavInstruction({'maneuverPrimaryText': '忠孝東路', 'maneuverModifier': 'left', 'maneuverDistance': 10.0});
    return s;
  }

  Future<void> pump(WidgetTester tester, UIState s, Size size) async {
    await tester.binding.setSurfaceSize(size);
    final scale = size.height / 1080;
    await tester.pumpWidget(MaterialApp(
      theme: topTheme(),
      home: Material(
        child: Padding(
          padding: EdgeInsets.all(30 * scale),
          child: Stack(fit: StackFit.expand, children: [
            HudRenderer(uiState: s, scale: scale),
            TopHudLayer(uiState: s, scale: scale),
            StopGoView(uiState: s, scale: scale),
          ]),
        ),
      ),
    ));
  }

  Finder boxOf(String text) => find.ancestor(of: find.textContaining(text), matching: find.byType(Container)).first;

  testWidgets('on any screen: under the speed, the turn signal covered or left alone, nothing else touched', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = waiting();
    for (final zh in [true, false]) {
      T.zh = zh;
      for (final reminder in Reminder.values) {
        for (final size in const [Size(844, 390), Size(1280, 480), Size(1920, 1080), Size(1024, 768)]) {
          s.stopGo = FixedStopGo(told: reminder, seconds: 754);
          await pump(tester, s, size);
          expect(tester.takeException(), isNull);
          final scale = size.height / 1080;
          final reason = '$reminder, $size';
          final signal = tester.getRect(find.byWidgetPredicate(
              (w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName.contains('tim_turn_signal')));
          final arrow = tester.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NavArrowPainter));
          final card = (arrow.topLeft - const Offset(16, 16) * scale) & const Size(470, 214) * scale;
          final sign = Rect.fromLTWH((30 + 280) * scale, (30 + 45) * scale, 200 * scale, 204 * scale);
          final timer = tester.getRect(boxOf('12:34'));
          final told = tester.getRect(boxOf(reminder == Reminder.leadMoved ? T.leadMoved : T.greenLight));
          final middle = size.width / 2;
          expect(timer.top, greaterThanOrEqualTo(tester.getRect(find.text('km/h')).bottom - 1), reason: reason);
          for (final (name, box) in [('timer', timer), ('told', told)]) {
            expect(box.center.dx, closeTo(middle, 1), reason: '$name, $reason');
            expect(box.overlaps(card), isFalse, reason: '$name, navigation, $reason');
            expect(box.overlaps(sign), isFalse, reason: '$name, sign, $reason');
          }
          expect(timer.overlaps(signal), isFalse, reason: reason);
          expect(timer.overlaps(told), isFalse, reason: reason);
          if (told.overlaps(signal)) {
            expect(told.expandToInclude(signal), told, reason: reason); // all of it
          }
          expect(told.height, greaterThan(size.height * 0.1), reason: reason); // seen at a glance
        }
      }
    }
    s.dispose();
  });

  testWidgets('what is turned off is not there', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const size = Size(1920, 1080);
    final s = waiting()..stopGo = FixedStopGo(told: Reminder.greenLight, seconds: 7);
    await pump(tester, s, size);
    expect(find.text('停等 0:07'), findsOneWidget);
    expect(find.text(T.greenLight), findsOneWidget);
    Reminders.instance.shown = false;
    await pump(tester, s, size);
    expect(find.text('停等 0:07'), findsOneWidget);
    expect(find.text(T.greenLight), findsNothing);
    Reminders.instance.shown = true;
    Reminders.instance.timer = false;
    await pump(tester, s, size);
    expect(find.text('停等 0:07'), findsNothing);
    expect(find.text(T.greenLight), findsOneWidget);
    s.stopGo = FixedStopGo();
    await pump(tester, s, size);
    expect(find.byType(CustomPaint).evaluate().where((e) => (e.widget as CustomPaint).painter is ReminderIcon), isEmpty);
    s.dispose();
  });

  testWidgets('the speed drops ahead: on any screen, nothing else touched', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = waiting()..applyCarState({'vEgo': 28.0, 'vCruiseCluster': 100.0});
    s.top.applyFreewayTrafficTOP({'items': [
      {'kind': 'jam', 'distance': 1900.0, 'length': 6100.0, 'speed': 25.0},
      {'kind': 'accident', 'distance': 7500.0, 'lanes': '2,3,4'},
    ]});
    const jam = FreewayItem('jam', distance: 1900, length: 6100, speed: 25);
    for (final zh in [true, false]) {
      T.zh = zh;
      for (final kind in [FreewayNoticeKind.drop, FreewayNoticeKind.entered]) {
        for (final size in const [Size(844, 390), Size(1280, 480), Size(1920, 1080), Size(1024, 768)]) {
          final notice = FreewayNotice(kind, jam);
          s.freewayNotices = FixedFreewayNotices(notice);
          await pump(tester, s, size);
          expect(tester.takeException(), isNull);
          final scale = size.height / 1080;
          final told = tester.getRect(boxOf(notice.title));
          final arrow = tester.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is NavArrowPainter));
          final card = (arrow.topLeft - const Offset(16, 16) * scale) & const Size(470, 214) * scale;
          final sign = Rect.fromLTWH((30 + 280) * scale, (30 + 45) * scale, 200 * scale, 204 * scale);
          for (final (name, other) in [('navigation', card), ('sign', sign), ('traffic', tester.getRect(find.byType(FreewayBox)))]) {
            expect(told.overlaps(other), isFalse, reason: '$name, $kind, $size');
          }
          expect(told.center.dx, closeTo(size.width / 2, 1));
          expect(told.top, greaterThanOrEqualTo(tester.getRect(find.text('km/h')).bottom - 1));
          expect(told.height, greaterThan(size.height * 0.1), reason: '$kind, $size, $zh'); // seen at a glance
          expect(find.text(notice.detail(s.top.distanceText)), findsOneWidget);
        }
      }
    }
    Reminders.instance.drops = false;
    await pump(tester, s, const Size(1920, 1080));
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is SpeedDropIcon), findsNothing);
    s.dispose();
  });

  testWidgets('from the device\'s messages to what is told, by the settings', (tester) async {
    Map<String, dynamic> ahead(double distance) => {
          'road': '1',
          'kilometresUp': true,
          'kilometre': 50 - distance / 1000,
          'items': [{'kind': 'jam', 'distance': distance, 'length': 6000.0, 'speed': 25.0}],
        };
    List<FreewayNoticeKind> drive({bool selfdrive = true, int alert = 0}) {
      final told = <FreewayNoticeKind>[];
      final s = UIState()..onFreewayNotice = (n) => told.add(n.kind);
      if (selfdrive) s.applySelfdriveState({'enabled': true});
      s.applyCarState({'vEgo': 100 / 3.6});
      s.alertSize = alert;
      s
        ..applyFreewayTraffic(ahead(4900), now: 100)
        ..applyFreewayTraffic(ahead(1900), valid: false, now: 200)
        ..applyFreewayTraffic(ahead(1900), now: 201);
      s.dispose();
      return told;
    }

    expect(drive(), [FreewayNoticeKind.ahead, FreewayNoticeKind.drop]);
    expect(drive(alert: 1), [FreewayNoticeKind.drop]); // openpilot's alert first; it stays, and isn't waited for later on
    Reminders.instance.voice = false;
    expect(drive(), [FreewayNoticeKind.drop]);
    Reminders.instance.drops = false;
    expect(drive(), isEmpty);
    Reminders.instance.voice = true;
    expect(drive(), [FreewayNoticeKind.ahead]);
  });

  group('the settings', () {
    late List<MethodCall> calls;
    late Object speaks; // whether the phone spoke it, or why not
    late bool? notifies; // topview's notifications show
    setUp(() {
      calls = [];
      speaks = true;
      notifies = null;
    });

    /// [freeway]: the device's switch for it, null without Taiwan's maps
    Future<void> show(WidgetTester tester, {bool? freeway}) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(reminderChannel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'speak' => speaks,
          'canNotify' || 'askNotification' => notifies,
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(reminderChannel, null));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(844, 2000));
      final api = DeviceApi('10.0.0.2', client: MockClient((_) async => http.Response(jsonEncode({
            'settings': [
              if (freeway != null)
                {
                  'title': 'OSM',
                  'settings': [
                    {'key': 'FreewayTraffic', 'type': 'toggle_item', 'title': 'Freeway Traffic Ahead', 'current_value': freeway},
                    if (freeway) {'key': 'FreewayTrafficStatus', 'type': 'text_item', 'title': 'Traffic Data', 'current_value': 'TDX 08:30'},
                  ],
                },
            ]
          }), 200, headers: {'content-type': 'application/json; charset=utf-8'})))
        ..info = DeviceInfo.fromInit({'isOffroad': false});
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SettingsView(api: api, onUnpaired: () {}))));
      await tester.pumpAndSettle();
    }

    Finder toggle(String title) => find.widgetWithText(SwitchListTile, title);
    bool isOn(WidgetTester tester, String title) => tester.widget<SwitchListTile>(toggle(title)).value;

    testWidgets('on but for the background, kept on this phone', (tester) async {
      await show(tester);
      expect([for (final t in [T.remindersShown, T.reminderSound, T.reminderBackground, T.reminderTimer]) isOn(tester, t)],
          [true, true, false, true]);
      await tester.tap(toggle(T.reminderTimer));
      await tester.tap(toggle(T.reminderBackground));
      await tester.pumpAndSettle();
      expect(isOn(tester, T.reminderTimer), isFalse);
      expect([for (final c in calls) c.method], ['askNotification']);
      final prefs = await SharedPreferences.getInstance();
      expect([prefs.getBool('reminder_timer'), prefs.getBool('reminder_background')], [false, true]);
      await Reminders.instance.load(); // the app opened again
      expect([Reminders.instance.timer, Reminders.instance.background, Reminders.instance.inBackground(freeway: false)], [false, true, true]);
    });

    testWidgets('the background without notifications: said that it does not run, and where they are turned on', (tester) async {
      notifies = false;
      await show(tester);
      expect(find.text(T.reminderBackgroundOff), findsNothing);
      await tester.tap(toggle(T.reminderBackground)); // asked by Android, and said no to
      await tester.pumpAndSettle();
      expect(isOn(tester, T.reminderBackground), isTrue); // wanted, still
      expect(Reminders.instance.inBackground(freeway: true), isFalse);
      expect(find.text(T.reminderBackgroundOff), findsOneWidget);
      await tester.tap(find.text(T.notificationSettings));
      await tester.pumpAndSettle();
      expect([for (final c in calls) c.method], ['askNotification', 'notificationSettings']);
      notifies = true;
      await Reminders.instance.checkNotifications(); // back from there
      await tester.pumpAndSettle();
      expect(find.text(T.reminderBackgroundOff), findsNothing);
      expect(Reminders.instance.inBackground(freeway: false), isTrue);
      // turned off later on, and topview opened again
      notifies = false;
      await Reminders.instance.load();
      expect((Reminders.instance.background, Reminders.instance.inBackground(freeway: false)), (true, false));
    });

    testWidgets('the ones another one is needed for: there with it on', (tester) async {
      await show(tester);
      await tester.tap(toggle(T.reminderBackground));
      await tester.tap(toggle(T.reminderSound));
      await tester.pumpAndSettle();
      expect(toggle(T.reminderBackground), findsNothing);
      expect(find.byIcon(Icons.volume_up), findsNothing);
      expect(Reminders.instance.inBackground(freeway: false), isFalse); // nothing to hear
      await tester.tap(toggle(T.reminderSound));
      await tester.pumpAndSettle();
      expect(isOn(tester, T.reminderBackground), isTrue); // as it was
      await tester.tap(toggle(T.remindersShown));
      await tester.pumpAndSettle();
      expect(toggle(T.reminderSound), findsNothing);
      expect(toggle(T.reminderBackground), findsNothing);
      expect(toggle(T.reminderTimer), findsOneWidget);
      expect(Reminders.instance.sounds, isFalse);
    });

    testWidgets('both sounds to listen to', (tester) async {
      await show(tester);
      await tester.tap(find.text(T.leadMoved));
      await tester.tap(find.text(T.greenLight));
      expect([for (final c in calls) (c.method, c.arguments)], [('play', 'leadMoved'), ('play', 'greenLight')]);
    });

    testWidgets('the freeway\'s: under the device\'s switch while it is on', (tester) async {
      for (final off in [null, false]) {
        await show(tester, freeway: off);
        expect(toggle(T.dropReminder), findsNothing);
        expect(toggle(T.freewayVoice), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
      await show(tester, freeway: true);
      expect([isOn(tester, T.dropReminder), isOn(tester, T.freewayVoice)], [true, true]);
      expect(tester.getTopLeft(toggle(T.dropReminder)).dy, greaterThan(tester.getTopLeft(find.text('Traffic Data')).dy));
      expect(tester.getTopLeft(toggle(T.freewayVoice)).dy, lessThan(tester.getTopLeft(find.text(T.reminders)).dy));
      await tester.tap(toggle(T.dropReminder));
      await tester.tap(toggle(T.freewayVoice));
      await tester.pumpAndSettle();
      expect(find.text(T.tryIt), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect([prefs.getBool('reminder_speed_drop'), prefs.getBool('reminder_freeway_voice')], [false, false]);
      await Reminders.instance.load();
      expect([Reminders.instance.drops, Reminders.instance.voice], [false, false]);
    });

    testWidgets('the background also for the freeway\'s alone, while the device has it on', (tester) async {
      Reminders.instance
        ..shown = false
        ..background = true;
      await show(tester, freeway: false);
      expect(toggle(T.reminderBackground), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await show(tester, freeway: true);
      expect(isOn(tester, T.reminderBackground), isTrue);
      expect([for (final on in [false, true]) Reminders.instance.inBackground(freeway: on)], [false, true]);
      await tester.tap(toggle(T.dropReminder));
      await tester.pumpAndSettle();
      expect(Reminders.instance.inBackground(freeway: true), isTrue); // the voice
      await tester.tap(toggle(T.freewayVoice));
      await tester.pumpAndSettle();
      expect(Reminders.instance.inBackground(freeway: true), isFalse);
      expect(toggle(T.reminderBackground), findsNothing);
    });

    testWidgets('listened to: spoken, a sound without the voice, and said when the phone can\'t speak', (tester) async {
      await show(tester, freeway: true);
      await tester.tap(find.text(T.tryIt));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'speak');
      expect(calls.single.arguments, {'text': '注意，前方1.2公里車速驟降到時速25公里，請提早減速', 'chinese': true, 'online': false});
      expect(find.text(T.voiceMissing), findsNothing);

      calls.clear();
      speaks = false;
      await tester.tap(find.text(T.tryIt));
      await tester.pump();
      expect([for (final c in calls) c.method], ['speak', 'play']);
      expect(calls.last.arguments, 'speedDrop');
      expect(find.text(T.voiceMissing), findsOneWidget);

      calls.clear();
      Reminders.instance.voice = false;
      expect(await Reminders.instance.tell(const FreewayNotice(FreewayNoticeKind.entered, FreewayItem('jam', speed: 25))), isNull);
      expect([for (final c in calls) (c.method, c.arguments)], [('play', 'speedDrop')]);

      // what's only spoken has no sound instead
      calls.clear();
      Reminders.instance.voice = true;
      expect(await Reminders.instance.tell(const FreewayNotice(FreewayNoticeKind.ahead, FreewayItem('accident', distance: 3000))), Unspoken.unknown);
      expect(await Unspoken.unknown.isNews(), isFalse); // nothing to do about it
      expect([for (final c in calls) c.method], ['speak']);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('a voice that is only online: once it is allowed, the words say where the car is', (tester) async {
      await show(tester, freeway: true);
      speaks = 'online';
      await tester.tap(find.text(T.tryIt));
      await tester.pump();
      expect([for (final c in calls) c.method], ['speak', 'play']); // a sound instead
      expect(find.text(T.voiceOnlyOnline), findsOneWidget);
      expect(find.text(T.voiceMissing), findsNothing);
      // on the live view: until it was shown
      expect([await Unspoken.online.isNews(), await Unspoken.online.isNews()], [true, true]);
      await Unspoken.online.told();
      expect([await Unspoken.online.isNews(), await Unspoken.missing.isNews()], [false, true]);
      await tester.pumpAndSettle(const Duration(seconds: 1));

      expect(isOn(tester, T.freewayVoiceOnline), isFalse);
      await tester.tap(toggle(T.freewayVoiceOnline));
      await tester.pumpAndSettle();
      await Reminders.instance.load();
      expect(isOn(tester, T.freewayVoiceOnline), isTrue);
      calls.clear();
      speaks = true;
      await tester.tap(find.text(T.tryIt));
      await tester.pumpAndSettle();
      expect((calls.single.arguments as Map)['online'], isTrue);
      // it didn't work, or there's no voice at all
      for (final (how, text) in [('failed', T.voiceOnlineFailed), ('missing', T.voiceMissing)]) {
        await tester.pump(const Duration(seconds: 9)); // the message before is gone
        await tester.pumpAndSettle();
        speaks = how;
        await tester.tap(find.text(T.tryIt));
        await tester.pump();
        expect(find.text(text), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 1));
      }
      await tester.tap(toggle(T.freewayVoice)); // nothing to make then
      await tester.pumpAndSettle();
      expect(toggle(T.freewayVoiceOnline), findsNothing);
    });

    testWidgets('iOS: what is on the screen, neither sound nor background', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await show(tester, freeway: true);
        expect(toggle(T.remindersShown), findsOneWidget);
        expect(toggle(T.reminderTimer), findsOneWidget);
        expect(toggle(T.reminderSound), findsNothing);
        expect(toggle(T.reminderBackground), findsNothing);
        expect(toggle(T.dropReminder), findsOneWidget);
        expect(find.text(T.dropReminderHintSilent), findsOneWidget);
        expect(toggle(T.freewayVoice), findsNothing);
        expect(find.text(T.tryIt), findsNothing);
        await Reminders.instance.tell(const FreewayNotice(FreewayNoticeKind.drop, FreewayItem('jam', distance: 1200, speed: 25)));
        Reminders.instance
          ..play(Reminder.leadMoved)
          ..background = true;
        expect(Reminders.instance.inBackground(freeway: true), isFalse);
        expect(calls, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
