// the app around the live view: the menu and pairing buttons, one page and one dialog of each at a time

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/app.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/services/transport.dart' show TransportState;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/device_identity.dart' show resolver;
import 'package:opview/top/api/update_status.dart' show NextTop;
import 'package:opview/top/l10n.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:opview/top/onroad/top_state.dart' show topNow;
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/services/share_receiver.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/ui/device_page.dart';
import 'package:opview/top/ui/orientation.dart';
import 'package:opview/top/ui/update_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_connection.dart';
import 'fake_github.dart';
import 'update_status_test.dart' show answer;

const _host = 'comma.local';
const _init = {
  'isOffroad': true,
  'top': {'api': 1, 'pairing': true, 'dongle_id': 'abc123', 'hud': <String, Object>{}, 'stream_pairing': true},
};

/// a moment's driving data
const _drive = '{"type": "carState", "data": {"vEgo": 20.0}}{"type": "selfdriveState", "data": {"enabled": true}}'
    '{"type": "modelV2", "data": {}}';

/// a device's answer other than what it was asked for: the status, and the JSON
typedef ApiAnswer = (int, Map<String, Object>);

void main() {
  setUp(() {
    PairingStore.close();
    resolver = (_) async => const ['192.168.43.1'];
    TopReleases.instance = FakeGitHub().topReleases(); // not reached
  });
  setUp(() => T.zh = false);

  /// the app with a TOP device that needs a pairing code this phone doesn't have; [answered]: when the device answers
  /// drives & settings (and the dialog for the code), not the live view
  Future<void> run(WidgetTester tester, Future<void> Function() body,
      {bool known = true,
      Future<void>? answered,
      FakeTransport? transport,
      Map<String, Object> init = _init,
      Map<String, Object> prefs = const {},
      Map<String, dynamic> Function(http.Request request)? update,
      ApiAnswer? Function()? refuses,
      String app = '',
      void Function(UIState state)? onState}) {
    SharedPreferences.setMockInitialValues({if (known) 'last_known_host': _host, ...prefs});
    final messenger = tester.binding.defaultBinaryMessenger;
    final channels = [
      SystemChannels.platform, // back to landscape
      orientationChannel,
      shareChannel,
      const MethodChannel('com.ct921.topview/wake_lock'),
    ];
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    tester.view
      ..physicalSize = const Size(844, 390)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = MockClient((req) async {
      await answered;
      if (req.url.path == '/api/init') return http.Response(jsonEncode(_init), 200);
      if (refuses?.call() case (final status, final body)) return http.Response(jsonEncode(body), status);
      if (update != null && req.url.path.startsWith('/api/update')) return http.Response(jsonEncode(update(req)), 200);
      return http.Response(jsonEncode({'error': 'pairing code required', 'code': 'unpaired'}), 401);
    });
    return http.runWithClient(() async {
      await tester.pumpWidget(OpviewApp(
        app: app,
        connection: (state) {
          onState?.call(state);
          return ConnectionManager(
            state,
            discovery: FakeDiscovery(),
            transport: transport ?? FakeTransport(),
            topLive: TopLive(state, client: MockClient((_) async => http.Response(jsonEncode(init), 200))),
            connectivity: const Stream.empty(),
          );
        },
      ));
      await _settle(tester);
      await body();
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    }, () => device);
  }

  final menu = find.widgetWithText(FilledButton, T.menu);
  final pair = find.widgetWithIcon(FilledButton, Icons.key);
  final dialog = find.byType(AlertDialog, skipOffstage: false);
  final page = find.byType(DevicePage, skipOffstage: false);

  testWidgets('the menu button tapped twice: one drives & settings page', (tester) async {
    await run(tester, known: false, () async {
      await tester.tap(menu);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
      // and again after it
      await tester.tap(find.text(T.back));
      await _settle(tester);
      expect(page, findsNothing);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
    });
  });

  testWidgets('the pairing code given up: a button asks for it again', (tester) async {
    await run(tester, () async {
      expect(dialog, findsOneWidget); // once by itself
      expect(pair, findsNothing);
      await tester.tap(find.text(T.cancel));
      await _settle(tester);
      expect(dialog, findsNothing);
      expect(pair, findsOneWidget);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(seconds: 1)); // tried again meanwhile
      }
      expect(dialog, findsNothing);
      await tester.tap(pair);
      await _settle(tester);
      expect(dialog, findsOneWidget);
    });
  });

  testWidgets('the code not needed any more while it is asked for: the question goes', (tester) async {
    final transport = FakeTransport();
    late UIState state;
    await run(tester, transport: transport, onState: (s) => state = s, () async {
      expect(dialog, findsOneWidget);
      state
        ..isConnected = true // as the connection says it, without the code or to another device
        ..notifyNow();
      await _settle(tester);
      expect(dialog, findsNothing);
      state
        ..isConnected = false
        ..notifyNow();
    });
  });

  testWidgets('another phone has the live view: said so, and a button takes it back', (tester) async {
    final transport = FakeTransport();
    final watch = find.widgetWithText(FilledButton, T.watchHere);
    const open = {'isOffroad': true, 'top': {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}}};
    await run(tester, transport: transport, init: open, () async {
      expect(transport.connects.length, 1);
      expect(watch, findsNothing);
      transport.data.add('{"type": "disconnect", "data": "Another device has connected, closing this session."}');
      await _settle(tester);
      expect(find.text(T.watchedElsewhere), findsOneWidget);
      expect(find.text('Connecting…'), findsNothing);
      expect(menu, findsOneWidget);
      expect(tester.takeException(), isNull); // the buttons fit
      await tester.tap(watch);
      await _settle(tester);
      expect(transport.connects.length, 2);
      expect(watch, findsNothing);
      expect(find.text(T.watchedElsewhere), findsNothing);
    });
  });

  group('left for another app', () {
    const open = {'isOffroad': true, 'top': {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}}};
    late FakeTransport transport;
    late UIState state;
    late List<MethodCall> calls; // to Android
    var notifies = true; // topview's notifications show
    Object? speaks; // how speaking went

    /// the live view, connected to a car that drives
    Future<void> watch(WidgetTester tester, Future<void> Function() body, {bool background = true, Map<String, Object> prefs = const {}}) {
      transport = FakeTransport();
      calls = [];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(reminderChannel, (call) async {
        calls.add(call);
        return switch (call.method) { 'canNotify' => notifies, 'speak' => speaks, _ => null };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(reminderChannel, null));
      return run(tester,
          transport: transport,
          init: open,
          prefs: {'reminder_background': background, ...prefs},
          onState: (s) => state = s, () async {
        state.applyDeviceState({'started': true});
        transport.data.add(_drive);
        await _settle(tester);
        expect(state.feed, Feed.live);
        await body();
      });
    }

    /// as Android says it. The ones in between come by themselves
    Future<void> lifecycle(WidgetTester tester, AppLifecycleState state) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.lifecycle.name, SystemChannels.lifecycle.codec.encodeMessage('$state'), (_) {});

    const leave = AppLifecycleState.paused;
    const back = AppLifecycleState.resumed;

    List<bool> told() => [for (final c in calls.where((c) => c.method == 'background')) (c.arguments as Map)['on'] as bool];

    /// Android says its service ended
    Future<void> stopped(WidgetTester tester) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        reminderChannel.name, reminderChannel.codec.encodeMethodCall(const MethodCall('stopped')), (_) {});

    void turnedOff() => state
      ..startFeed()
      ..applyDeviceState({'started': false});

    testWidgets('not turned on: disconnected, connected again when it is back', (tester) async {
      await watch(tester, background: false, () async {
        expect(told(), isEmpty);
        await lifecycle(tester, leave);
        expect(state.isConnected, isFalse);
        expect(transport.video, isTrue);
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.connects.length, 2);
      });
    });

    testWidgets('turned on: connected all the while, the reminders sound there too', (tester) async {
      await watch(tester, () async {
        expect(told(), [true]); // before it's left: Android needs it then
        await lifecycle(tester, leave);
        expect(state.isConnected, isTrue);
        expect(transport.video, isFalse);
        state.onReminder!(Reminder.greenLight);
        expect(calls.last.method, 'play');
        expect(calls.last.arguments, 'greenLight');
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.video, isTrue);
        expect(transport.connects.length, 1);
        expect(told(), [true]);
      });
    });

    testWidgets('its notifications turned off: nothing runs that nobody could see or stop', (tester) async {
      notifies = false;
      addTearDown(() => notifies = true);
      await watch(tester, () async {
        expect(told(), isEmpty);
        await lifecycle(tester, leave);
        expect(state.isConnected, isFalse);
        notifies = true; // in Android's settings meanwhile
        await lifecycle(tester, back);
        await _settle(tester);
        expect(told(), [true]);
        await lifecycle(tester, leave);
        expect(state.isConnected, isTrue);
        await lifecycle(tester, back);
      });
    });

    testWidgets('stopped in the notification: disconnected, and as before once it was opened again', (tester) async {
      await watch(tester, () async {
        await lifecycle(tester, leave);
        await stopped(tester);
        expect(state.isConnected, isFalse);
        expect(told(), [true, false]);
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.connects.length, 2);
        expect(told(), [true, false, true]);
      });
    });

    testWidgets('Android did not let it run: nothing stays connected', (tester) async {
      await watch(tester, () async {
        await lifecycle(tester, AppLifecycleState.inactive);
        await stopped(tester); // on its way out
        expect(told(), [true, false]);
        await lifecycle(tester, leave);
        expect(state.isConnected, isFalse);
        await lifecycle(tester, back);
      });
    });

    testWidgets('the car off for 3 minutes: over by itself', (tester) async {
      await watch(tester, () async {
        await lifecycle(tester, leave);
        turnedOff();
        for (var i = 0; i < 175; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(told(), [true]);
        expect(state.isConnected, isTrue);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(state.isConnected, isFalse);
        expect(told(), [true, false]);
        await lifecycle(tester, back);
      });
    });

    testWidgets('left with the car off: not kept connected', (tester) async {
      await watch(tester, () async {
        turnedOff();
        expect(state.updateFeed(), isTrue);
        state.notifyNow();
        expect(told(), [true, false]);
        await lifecycle(tester, leave);
        expect(state.isConnected, isFalse);
        await lifecycle(tester, back);
      });
    });

    testWidgets('for the freeway\'s alone too, while the device sends it', (tester) async {
      await watch(tester, prefs: {'reminders': false}, () async {
        expect(told(), isEmpty);
        state
          ..applyFreewayTraffic({'items': <Object>[]}, valid: false) // turned on, not on a freeway now
          ..notifyNow();
        expect(told(), [true]);
        await lifecycle(tester, leave);
        expect(state.isConnected, isTrue);
        state.onFreewayNotice!(const FreewayNotice(FreewayNoticeKind.ahead, FreewayItem('accident', distance: 3000)));
        await tester.pump();
        expect(calls.last.method, 'speak');
        expect((calls.last.arguments as Map)['text'], contains(T.zh ? '有事故' : 'an accident'));
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.connects.length, 1);
      });
    });

    testWidgets('why it was not spoken, behind another message: over once it was on the screen itself', (tester) async {
      addTearDown(() => speaks = null);
      speaks = 'online';
      await watch(tester, () async {
        final prefs = await SharedPreferences.getInstance();
        Future<void> notice() async {
          state.onFreewayNotice!(const FreewayNotice(FreewayNoticeKind.ahead, FreewayItem('accident', distance: 3000)));
          await _settle(tester);
        }

        tester
            .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
            .showSnackBar(const SnackBar(content: Text('another one'), duration: Duration(seconds: 4)));
        await _settle(tester);
        await notice();
        await notice(); // it waits already
        expect([for (final text in ['another one', T.voiceOnlyOnline]) find.text(text).evaluate().length], [1, 0]);
        expect(await Unspoken.online.isNews(), isTrue);
        await tester.pump(const Duration(seconds: 5));
        await _settle(tester);
        await _settle(tester);
        expect([for (final text in ['another one', T.voiceOnlyOnline]) find.text(text).evaluate().length], [0, 1]);
        expect(prefs.getBool('reminder_voice_online_told'), isTrue);
        await tester.pump(const Duration(seconds: 11));
        await _settle(tester);
        await _settle(tester);
        expect(find.text(T.voiceOnlyOnline), findsNothing); // and not a second time
      });
    });

    testWidgets('a freeway notice that could not be spoken: why, once it can be seen', (tester) async {
      addTearDown(() => speaks = null);
      speaks = 'online';
      await watch(tester, () async {
        state
          ..applyFreewayTraffic({'items': <Object>[]}, valid: false)
          ..notifyNow();
        Future<int> shown() async {
          state.onFreewayNotice!(const FreewayNotice(FreewayNoticeKind.ahead, FreewayItem('accident', distance: 3000)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          return find.text(T.voiceOnlyOnline).evaluate().length;
        }

        await lifecycle(tester, leave);
        expect(await shown(), 0); // Google Maps is in front
        await lifecycle(tester, back);
        await _settle(tester);
        expect(await shown(), 1);
        await tester.pump(const Duration(seconds: 1)); // its time starts once it's all there
        await tester.pump(const Duration(seconds: 11));
        await _settle(tester);
        expect(find.text(T.voiceOnlyOnline), findsNothing);
        expect(await shown(), 0); // said already
      });
    });

    testWidgets('with no sound to hear there: not either', (tester) async {
      for (final off in ['reminders', 'reminder_sound']) {
        await watch(tester, prefs: {off: false}, () async {
          expect(told(), isEmpty, reason: off);
          state.onReminder!(Reminder.leadMoved);
          expect(calls.where((c) => c.method != 'canNotify'), isEmpty, reason: off);
          await lifecycle(tester, leave);
          expect(state.isConnected, isFalse, reason: off);
          await lifecycle(tester, back);
        });
      }
    });

    testWidgets('drives & settings open: the live view was off already', (tester) async {
      await watch(tester, () async {
        await tester.tapAt(const Offset(422, 195)); // the button shows
        await _settle(tester);
        await tester.tap(menu);
        await _settle(tester);
        expect(told(), [true, false]);
        await lifecycle(tester, leave);
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.connects.length, 1);
      });
    });

    testWidgets('only the notifications pulled down over it: nothing is connected anew', (tester) async {
      await watch(tester, () async {
        await lifecycle(tester, AppLifecycleState.inactive);
        await lifecycle(tester, back);
        await _settle(tester);
        expect(transport.connects.length, 1);
        expect(state.isConnected, isTrue);
      });
    });
  });

  group('a newer TOP, with the car off', () {
    const paired = {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '192.168.43.1'};
    const open = {
      'isOffroad': true,
      'top': {'api': 1, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.', 'hud': <String, Object>{}},
    };
    setUp(() => UpdatePrompts.instance.forgetLater());

    testWidgets('asked about on the live view, and installed from its page', (tester) async {
      final asked = <String>[];
      var state = '';
      final transport = FakeTransport();
      await run(tester, transport: transport, init: open, prefs: paired, update: (req) {
        asked.add('${req.method} ${req.url.path} ${req.headers['X-Opview-Token']}');
        if (req.method == 'POST') state = 'starting';
        return answer(more: {'state': state});
      }, () async {
        expect(find.text(T.updateFound), findsOneWidget);
        expect(asked, ['GET /api/update 123456']);
        await tester.tap(find.text(T.updateNow));
        await _settle(tester);
        expect(find.byType(UpdatePage), findsOneWidget);
        expect(asked[1], 'POST /api/update/start 123456');
        expect(find.text(T.updateState('starting')), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await _settle(tester);
        expect(find.byType(UpdatePage), findsNothing);
        expect(transport.connects.length, 2); // the live view again
        expect(find.byType(AlertDialog), findsNothing);
      });
    });

    testWidgets('later: not again while the app is open. The car started: gone, and asked again after the drive', (tester) async {
      late UIState state;
      final transport = FakeTransport();
      Future<void> pass(int seconds) async {
        for (var i = 0; i < seconds; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      await run(tester, transport: transport, init: open, prefs: paired, onState: (s) => state = s, update: (_) => answer(), () async {
        expect(find.text(T.updateFound), findsOneWidget);
        state.applyDeviceState({'started': true});
        transport.data.add(_drive);
        await _settle(tester);
        expect(find.text(T.updateFound), findsNothing);
        await pass(11); // the device is looked at every 10 s. As if it were parked again, here
        expect(find.text(T.updateFound), findsNothing); // the last picture is still there, or not yet
        state
          ..startFeed()
          ..applyDeviceState({'started': false});
        await pass(15);
        expect(find.text(T.updateFound), findsOneWidget);
        await tester.tap(find.text(T.updateLater));
        await _settle(tester);
        await pass(25);
        expect(find.text(T.updateFound), findsNothing);
      });
    });

    group('and on, in P', () {
      const on = {
        'isOffroad': false,
        'top': {'api': 1, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.', 'hud': <String, Object>{}},
      };
      final question = find.text(T.updateFound);
      late UIState state;
      late FakeTransport transport;
      late List<String> asked;
      ApiAnswer? refuses;
      Map<String, Object?>? next; // it gets one ready

      setUp(() {
        transport = FakeTransport();
        asked = [];
        refuses = null;
        next = null;
      });

      Map<String, Object?> getting(String state, {bool ready = false}) =>
          {'branch': 'TOP1002', 'commit': '1a2b3c4', 'version': '1.0.0.2 DEV. - 2026.12.30', 'state': state, 'ready': ready};

      Future<void> pass(WidgetTester tester, int seconds) async {
        for (var i = 0; i < seconds; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      Future<void> gear(WidgetTester tester, String gear, {double speed = 0}) async {
        transport.data.add('{"type": "carState", "data": {"vEgo": $speed, "standstill": ${speed == 0}, "gearShifter": "$gear"}}'
            '{"type": "selfdriveState", "data": {"enabled": false}}{"type": "modelV2", "data": {}}');
        await _settle(tester);
      }

      Future<void> drive(WidgetTester tester, Future<void> Function() body, {bool later = true, String app = '', Future<void>? answered}) =>
          run(tester, transport: transport, init: on, prefs: paired, app: app, answered: answered, onState: (s) => state = s, update: (req) {
            asked.add('${req.method} ${req.url.path} ${req.body}');
            if (req.url.path.endsWith('/later')) next = getting('downloading');
            return answer(more: {'offroad': false, if (later) 'later': next});
          }, refuses: () => refuses, () async {
            state.applyDeviceState({'started': true});
            await body();
          });

      testWidgets('asked about there, got ready in the background, and the live view stays', (tester) async {
        await drive(tester, () async {
          await gear(tester, 'park');
          expect(state.feed, Feed.live);
          await pass(tester, 3);
          expect(question, findsOneWidget);
          expect(find.text(T.updateNextBootHow), findsOneWidget);
          await tester.tap(find.text(T.updateNow));
          await _settle(tester);
          expect(asked.last, startsWith('POST /api/update/later {"branch":"TOP1002","commit":"1a2b3c4"'));
          expect(find.byType(UpdatePage), findsNothing);
          expect(find.text(T.updateOnItsWay('TOP 1.0.0.2')), findsOneWidget);
          expect(transport.connects.length, 1); // never left
        });
      });

      group('downloaded', () {
        final bar = find.widgetWithText(SnackBar, T.nextReadyNews('TOP 1.0.0.2'));
        final window = find.widgetWithText(AlertDialog, T.nextReadyHow);

        testWidgets('while driving: said below the live view, once', (tester) async {
          await drive(tester, () async {
            await gear(tester, 'park');
            await pass(tester, 3);
            await tester.tap(find.text(T.updateNow));
            await _settle(tester);
            await gear(tester, 'drive', speed: 20);
            await pass(tester, 40);
            expect(bar, findsNothing);
            next = getting('waiting', ready: true);
            await pass(tester, 16);
            expect(bar, findsOneWidget);
            expect(window, findsNothing);
            await pass(tester, 60);
            expect(bar, findsNothing);
            await gear(tester, 'park');
            await pass(tester, 30);
            expect((bar.evaluate().length, window.evaluate().length), (0, 0));
            // nothing more to ask it
            final before = asked.length;
            await gear(tester, 'drive', speed: 20);
            await pass(tester, 60);
            expect(asked.length, before);
          });
        });

        testWidgets('in P: a window, once. Moved off with it open: said on the road', (tester) async {
          next = getting('waiting', ready: true); // on an earlier drive
          await drive(tester, () async {
            await gear(tester, 'park');
            await pass(tester, 8);
            expect(window, findsOneWidget);
            expect(find.widgetWithText(AlertDialog, 'TOP 1.0.0.2'), findsOneWidget);
            expect(question, findsNothing);
            await gear(tester, 'drive', speed: 20);
            expect(window, findsNothing);
            await pass(tester, 16);
            expect(bar, findsOneWidget);
          });
          UpdatePrompts.instance.forgetLater();
          transport = FakeTransport();
          await drive(tester, () async {
            await gear(tester, 'park');
            await pass(tester, 8);
            await tester.tap(find.widgetWithText(FilledButton, T.ok));
            await _settle(tester);
            expect(window, findsNothing);
            await pass(tester, 40);
            expect((bar.evaluate().length, window.evaluate().length), (0, 0));
          });
        });

        testWidgets('closed by a tap beside it: that will do', (tester) async {
          next = getting('waiting', ready: true);
          await drive(tester, () async {
            await gear(tester, 'park');
            await pass(tester, 8);
            expect(window, findsOneWidget);
            await tester.tapAt(const Offset(5, 380));
            await _settle(tester);
            expect(window, findsNothing);
            await pass(tester, 60);
            expect((bar.evaluate().length, window.evaluate().length), (0, 0));
          });
        });

        testWidgets('installed: the next one is said again', (tester) async {
          await drive(tester, () async {
            const one = NextTop(branch: 'TOP1002', commit: '1a2b3c4');
            for (final device in ['abc123', 'another']) {
              await UpdatePrompts.instance.readyTold(device, one);
            }
            await gear(tester, 'drive', speed: 20);
            await pass(tester, 8);
            expect(await UpdatePrompts.instance.readyIsNews('abc123', one), isTrue);
            expect(await UpdatePrompts.instance.readyIsNews('another', one), isFalse); // that one's own
          });
        });
      });

      testWidgets('never on the road: gone with the gear, and back in P', (tester) async {
        await drive(tester, () async {
          await gear(tester, 'drive', speed: 20);
          await pass(tester, 25);
          expect(question, findsNothing);
          await gear(tester, 'drive'); // a red light
          await pass(tester, 25);
          expect(question, findsNothing);
          await gear(tester, 'park');
          await gear(tester, 'reverse'); // only passed by
          await pass(tester, 15);
          expect(question, findsNothing);
          expect(asked.toSet(), {'GET /api/update '}); // only whether one is on its way

          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
          await gear(tester, 'drive');
          expect(question, findsNothing);
          await pass(tester, 25);
          expect(question, findsNothing);
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
          await tester.tap(find.text(T.updateLater));
          await _settle(tester);
          await pass(tester, 25);
          expect(question, findsNothing);
        });
      });

      void lose() => transport
        ..failure = Exception('gone')
        ..states.add(TransportState.failed);

      testWidgets('its connection lost with the question open: gone, it may be on the road by then', (tester) async {
        await drive(tester, () async {
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
          lose();
          await _settle(tester);
          expect(state.isConnected, isFalse);
          expect(question, findsNothing);
          await pass(tester, 60);
          expect(question, findsNothing);
          transport.failure = null; // there again
          for (var i = 0; i < 60 && !state.isConnected; i++) {
            await pass(tester, 1);
          }
          expect(state.isConnected, isTrue);
          await gear(tester, 'drive', speed: 20);
          await pass(tester, 15);
          expect(question, findsNothing);
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
        });
      });

      testWidgets('its data stopped with the question open: gone, and asked again once it comes', (tester) async {
        await drive(tester, () async {
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
          state
            ..updateFeed(topNow() + 5)
            ..notifyNow();
          expect(state.feed, Feed.waiting);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(question, findsNothing);
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
        });
      });

      testWidgets('its connection lost while the device is still asked: nothing opens', (tester) async {
        final answered = Completer<void>();
        await drive(tester, answered: answered.future, () async {
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsNothing);
          lose();
          await _settle(tester);
          expect(state.isConnected, isFalse);
          answered.complete();
          await _settle(tester);
          await pass(tester, 30);
          expect(question, findsNothing);
        });
      });

      testWidgets('a TOP that can\'t get it ready while driving: only told', (tester) async {
        await drive(tester, later: false, () async {
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget);
          expect(find.text(T.updateWhenOff), findsOneWidget);
          await tester.tap(find.text(T.ok));
          await _settle(tester);
          await pass(tester, 25);
          expect(question, findsNothing);
          expect(asked.where((a) => a.startsWith('POST')), isEmpty);
        });
      });

      testWidgets('refused by the device: said so', (tester) async {
        await drive(tester, () async {
          await gear(tester, 'park');
          await pass(tester, 3);
          refuses = (409, {'error': 'Not this one', 'code': 'update_gone'});
          await tester.tap(find.text(T.updateNow));
          await _settle(tester);
          expect(find.text('Not this one'), findsOneWidget);
          expect(find.byType(UpdatePage), findsNothing);
          expect(question, findsNothing);
        });
      });

      testWidgets('a newer topview there too, but not once the connection is lost', (tester) async {
        final github = FakeGitHub()..tags = ['v0.2.1', 'v0.3.0'];
        final topview = find.text(T.topviewNewer('0.3.0', '0.2.1'));
        TopviewReleases.instance = github.releases();
        await drive(tester, app: '0.2.1', () async {
          await gear(tester, 'drive', speed: 20);
          await pass(tester, 15);
          expect(topview, findsNothing);
          await gear(tester, 'park');
          await pass(tester, 3);
          expect(question, findsOneWidget); // TOP first
          await tester.tap(find.text(T.updateSkip));
          await _settle(tester);
          await pass(tester, 11);
          expect(topview, findsOneWidget);
          await gear(tester, 'drive');
          expect(topview, findsNothing);
          UpdatePrompts.instance.forgetLater();
          await gear(tester, 'park');
          transport
            ..failure = Exception('gone')
            ..states.add(TransportState.failed);
          await pass(tester, 60);
          expect(state.isConnected, isFalse);
          expect(topview, findsNothing); // it may be on the road by now
        });
      });
    });

    testWidgets('its connection lost with the question open: it stays, the car was off', (tester) async {
      final transport = FakeTransport();
      late UIState state;
      await run(tester, transport: transport, init: open, prefs: paired, onState: (s) => state = s, update: (_) => answer(), () async {
        expect(find.text(T.updateFound), findsOneWidget);
        transport
          ..failure = Exception('gone')
          ..states.add(TransportState.failed);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(state.isConnected, isFalse);
        expect(find.text(T.updateFound), findsOneWidget);
      });
    });

    testWidgets('without its pairing code nothing is asked, nor for the code', (tester) async {
      final asked = <String>[];
      await run(tester, init: open, update: (req) {
        asked.add(req.url.path);
        return answer();
      }, () async {
        expect(asked, isEmpty);
        expect(find.byType(AlertDialog), findsNothing);
      });
    });
  });

  group('a newer topview, found by the phone', () {
    late FakeGitHub github;
    final asked = find.text(T.topviewNewer('0.3.0', '0.2.1'));

    setUp(() {
      UpdatePrompts.instance.forgetLater();
      github = FakeGitHub()..tags = ['v0.2.1', 'v0.3.0'];
      TopviewReleases.instance = github.releases();
    });

    Future<void> pass(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('without a device: asked about by itself, once', (tester) async {
      await run(tester, known: false, app: '0.2.1', () async {
        expect(asked, findsNothing); // a car that's on may be about to show
        await pass(tester, 12);
        expect(asked, findsOneWidget);
        await tester.tap(find.text(T.updateLater));
        await _settle(tester);
        await pass(tester, 60);
        expect(asked, findsNothing);
      });
    });

    testWidgets('it has the newest one, or doesn\'t know its version: nothing', (tester) async {
      for (final app in ['0.3.0', '']) {
        await run(tester, known: false, app: app, () async {
          await pass(tester, 30);
          expect(find.byType(AlertDialog), findsNothing, reason: app);
        });
      }
    });

    testWidgets('a parked device: at once, paired or not', (tester) async {
      const init = {
        'isOffroad': true,
        'top': {'api': 1, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.', 'hud': <String, Object>{}},
      };
      for (final prefs in [
        {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '192.168.43.1'},
        const <String, Object>{},
      ]) {
        UpdatePrompts.instance.forgetLater();
        await run(tester, init: init, prefs: prefs, app: '0.2.1', update: (_) => answer(more: {'updates': <Object>[]}), () async {
          expect(asked, findsOneWidget);
        });
      }
    });

    testWidgets('a parked device with a newer TOP: that one first, and the topview not before it', (tester) async {
      const init = {
        'isOffroad': true,
        'top': {'api': 1, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.', 'hud': <String, Object>{}},
      };
      const paired = {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': '192.168.43.1'};
      final looking = answer(more: {'checking': true, 'updates': <Object>[]});
      // the phone finds it, or can't and the device does after a while
      for (final phone in [true, false]) {
        UpdatePrompts.instance.forgetLater();
        final top = FakeGitHub()..tops = phone ? {'TOP1002': ('1a2b3c4', '1.0.0.2 DEV. - 2026.12.30 (Beetle Model)')} : null;
        TopReleases.instance = top.topReleases();
        var says = looking;
        await run(tester, init: init, prefs: paired, app: '0.2.1', update: (_) => says, () async {
          if (!phone) {
            await pass(tester, 12);
            expect(find.byType(AlertDialog), findsNothing);
            says = answer();
            await pass(tester, 3);
          }
          expect(find.text(T.updateFound), findsOneWidget, reason: '$phone');
          await tester.tap(find.text(T.updateLater));
          await _settle(tester);
          await pass(tester, 15);
          expect(find.byType(AlertDialog), findsNothing, reason: '$phone');
        });
      }
    });

    testWidgets('without the device: not before the newer TOP it could have', (tester) async {
      final top = FakeGitHub()..tops = {'TOP1002': ('1a2b3c4', '1.0.0.2 DEV.')};
      for (final version in ['1.0.0.1 DEV.', '1.0.0.2 DEV.']) {
        UpdatePrompts.instance.forgetLater();
        TopReleases.instance = top.topReleases();
        final kept = jsonEncode({
          'installed': {'version': version, 'branch': 'perf', 'commit': 'eeeeeee'},
        });
        await run(tester, known: false, app: '0.2.1', prefs: {'top_installed': kept}, () async {
          await pass(tester, 12);
          expect(asked, version == '1.0.0.1 DEV.' ? findsNothing : findsOneWidget, reason: version);
        });
      }
    });

    testWidgets('never over a car that\'s on, nor when its connection is lost on the road', (tester) async {
      late UIState state;
      final transport = FakeTransport();
      const init = {
        'isOffroad': false,
        'top': {'api': 1, 'dongle_id': 'abc123', 'version': '1.0.0.1 DEV.', 'hud': <String, Object>{}},
      };
      await run(tester, transport: transport, init: init, app: '0.2.1', onState: (s) => state = s, () async {
        expect(state.isConnected, isTrue);
        state.applyDeviceState({'started': true});
        transport.data.add(_drive);
        await _settle(tester);
        expect(state.feed, Feed.live);
        await pass(tester, 20);
        expect(asked, findsNothing);
        transport
          ..failure = Exception('gone')
          ..states.add(TransportState.failed);
        await pass(tester, 60);
        expect(state.isConnected, isFalse);
        expect(asked, findsNothing);
      });
    });
  });

  testWidgets('drives & settings opened before the live view got to ask for the code: one dialog', (tester) async {
    final answered = Completer<void>();
    await run(tester, answered: answered.future, () async {
      expect(dialog, findsNothing);
      await tester.tap(menu);
      await _settle(tester);
      expect(page, findsOneWidget);
      answered.complete();
      await _settle(tester);
      expect(dialog, findsOneWidget);
    });
  });
}

/// not pumpAndSettle: a progress indicator never does
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
