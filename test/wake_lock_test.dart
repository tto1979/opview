// the screen kept on (wake_lock_service.dart): by the live view, and by the pages over it

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/wake_lock_service.dart';

void main() {
  test('on as long as anyone wants it to be', () async {
    final said = <Object?>[];
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.ct921.topview/wake_lock'), (call) async => said.add(call.arguments));
    final live = Object(), page = Object();
    await setKeepScreenOn(live, true);
    await setKeepScreenOn(live, false); // another page is opened over it
    await setKeepScreenOn(page, true);
    await setKeepScreenOn(live, true); // back again, before that page is gone
    await setKeepScreenOn(page, false);
    await setKeepScreenOn(live, false);
    await setKeepScreenOn(live, false);
    expect(said, [true, false, true, true, true, false, false]);
  });
}
