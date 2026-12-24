// the stop-and-go reminders on the live view (stop_go_view.dart), and their settings on this phone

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
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/stop_go_view.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/theme.dart';
import 'package:opview/top/ui/settings_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_fonts.dart';
import 'fixed_stop_go.dart';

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

  group('the settings', () {
    late List<MethodCall> calls;
    setUp(() => calls = []);

    Future<void> show(WidgetTester tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(reminderChannel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(reminderChannel, null));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(844, 1200));
      final api = DeviceApi('10.0.0.2', client: MockClient((_) async => http.Response(jsonEncode({'settings': []}), 200)))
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
      expect([Reminders.instance.timer, Reminders.instance.background, Reminders.instance.inBackground], [false, true, true]);
    });

    testWidgets('the ones another one is needed for: there with it on', (tester) async {
      await show(tester);
      await tester.tap(toggle(T.reminderBackground));
      await tester.tap(toggle(T.reminderSound));
      await tester.pumpAndSettle();
      expect(toggle(T.reminderBackground), findsNothing);
      expect(find.byIcon(Icons.volume_up), findsNothing);
      expect(Reminders.instance.inBackground, isFalse); // nothing to hear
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

    testWidgets('iOS: what is on the screen, neither sound nor background', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await show(tester);
        expect(toggle(T.remindersShown), findsOneWidget);
        expect(toggle(T.reminderTimer), findsOneWidget);
        expect(toggle(T.reminderSound), findsNothing);
        expect(toggle(T.reminderBackground), findsNothing);
        Reminders.instance
          ..play(Reminder.leadMoved)
          ..background = true;
        expect(Reminders.instance.inBackground, isFalse);
        expect(calls, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
