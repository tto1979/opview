// what's done outside a widget test's fake time (files, pictures): however long this computer takes for it

import 'package:flutter_test/flutter_test.dart';

/// waits until [there], for 20 s of real time at most: then what the test expects next says what's missing
Future<void> until(WidgetTester tester, bool Function() there) async {
  for (var i = 0; i < 1000 && !there(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 1));
  }
}
