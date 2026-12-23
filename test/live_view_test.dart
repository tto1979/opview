// nothing to show while connected (UIState.feed): the view says so instead of staying at the last speed

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_state.dart';

void main() {
  setUp(() => T.zh = false);

  group('feed', () {
    late UIState s;
    late double t0;
    setUp(() {
      s = UIState();
      t0 = topNow();
      s.startFeed(t0);
    });

    test('live while driving data comes, waiting when it stops', () {
      expect(s.updateFeed(t0 + 2), isFalse); // a moment for the first
      expect(s.feed, Feed.live);
      s.applyDeviceState({'started': true});
      s.applyModelV2({});
      final t = topNow();
      expect(s.updateFeed(t + feedTimeout - 0.5), isFalse);
      expect(s.updateFeed(t + feedTimeout + 0.5), isTrue);
      expect(s.feed, Feed.waiting);
      expect(s.updateFeed(t + feedTimeout + 1), isFalse); // told once
      s.applyModelV2({});
      expect(s.feed, Feed.live); // at once
    });

    test('nothing at all since it connected', () {
      expect(s.updateFeed(t0 + feedTimeout + 0.5), isTrue);
      expect(s.feed, Feed.waiting);
    });

    test('the car off', () {
      s.applyDeviceState({'started': false});
      expect(s.updateFeed(t0 + 0.5), isTrue); // off already when it connected
      expect(s.feed, Feed.parked);
      s.applyDeviceState({'started': true}); // openpilot starting
      s.updateFeed(t0 + 10);
      expect(s.feed, Feed.waiting);
      s.applyModelV2({});
      s.applySelfdriveState({'enabled': false}); // sets `started`
      s.applyDeviceState({'started': false});
      final t = topNow();
      expect(s.updateFeed(t + 1), isFalse);
      expect(s.updateFeed(t + feedTimeout + 0.5), isTrue);
      expect(s.feed, Feed.parked);
    });
  });

  testWidgets('said on the live view', (tester) async {
    final s = UIState()..isConnected = true;
    await tester.binding.setSurfaceSize(const Size(844, 390));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: ListenableBuilder(listenable: s, builder: (context, _) => AugmentedRoadView(uiState: s, videoRenderer: null)),
    ));
    expect(find.text(T.carOff), findsNothing);
    expect(find.text(T.noDrivingData), findsNothing);
    s
      ..feed = Feed.parked
      ..notifyNow();
    await tester.pump();
    expect(find.text(T.carOff), findsOneWidget);
    s
      ..feed = Feed.waiting
      ..notifyNow();
    await tester.pump();
    expect(find.text(T.carOff), findsNothing);
    expect(find.text(T.noDrivingData), findsOneWidget);
    s.applyModelV2({});
    await tester.pump();
    expect(find.text(T.noDrivingData), findsNothing);
    s.isConnected = false; // the connecting overlay instead
    s.feed = Feed.parked;
    s.notifyNow();
    await tester.pump();
    expect(find.text(T.carOff), findsNothing);
  });
}
