// a TOP that's got ready while driving, followed until it's there and that was said (lib/top/services/next_watch.dart)

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/next_watch.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Said = (String, UpdateStatus);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _Said says({bool? ready}) =>
      ('abc123', UpdateStatus(hasNext: true, next: ready == null ? null : NextTop(branch: 'TOP1003', commit: '1a2b3c4', ready: ready)));

  late int now; // s
  late List<int> looks;
  late List<String> told;

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now++;
      await tester.pump(const Duration(seconds: 1));
    }
  }

  NextWatch watching(Future<_Said?> Function(int look) look, {bool Function()? canSay}) {
    now = 0;
    looks = [];
    told = [];
    final watch = NextWatch(() {
      looks.add(now);
      return look(looks.length);
    }, (device, next) async {
      if (canSay?.call() == false) return;
      told.add('$device ${next.branch}');
      await UpdatePrompts.instance.readyTold(device, next);
    });
    watch.start();
    addTearDown(watch.stop);
    return watch;
  }

  testWidgets('until it is ready, and said once', (tester) async {
    final watch = watching((look) async => says(ready: look > 3));
    await pass(tester, 300);
    expect(looks, [5, 20, 35, 50]);
    expect(told, ['abc123 TOP1003']);
    watch.start(); // connected again
    await pass(tester, 300);
    expect((looks.length, told.length), (5, 1));
  });

  testWidgets('when it can\'t be said now: later', (tester) async {
    var can = false;
    watching((_) async => says(ready: true), canSay: () => can);
    await pass(tester, 60);
    expect(told, isEmpty);
    can = true;
    await pass(tester, 15);
    expect(told, hasLength(1));
  });

  testWidgets('the device can\'t be asked yet, or is away: tried again', (tester) async {
    watching((look) async => look < 3 ? null : says(ready: true));
    await pass(tester, 300);
    expect(looks, [5, 65, 125]);
    expect(told, hasLength(1));
    final watch = watching((look) async => look < 3 ? throw ApiException(0, 'timeout') : says(ready: false));
    await pass(tester, 51);
    expect(looks, [5, 20, 35, 50]);
    watch.stop();
    await pass(tester, 60);
    expect(looks, hasLength(4));
  });

  testWidgets('something else goes wrong, looking or saying it: it goes on', (tester) async {
    var broken = true;
    watching((look) async => look == 1 ? throw StateError('x') : says(ready: true), canSay: () => broken ? throw StateError('y') : true);
    await pass(tester, 70);
    expect((looks.length, told.length), (2, 0));
    broken = false;
    await pass(tester, 60);
    expect(told, hasLength(1));
  });

  testWidgets('nothing on its way, or refused: not asked again', (tester) async {
    for (final answer in [() async => says(), () async => throw ApiException(401, 'x', code: 'unpaired')]) {
      watching((_) => answer());
      await pass(tester, 300);
      expect(looks, [5]);
    }
  });
}
