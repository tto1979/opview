import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/route_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_device.dart';

void main() {
  testWidgets('the "downloaded" snack bar goes away after 3 s when not tapped', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(downloadsSnackBar('Downloaded: x')),
            child: const Text('show'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('show'));
    await tester.pumpAndSettle(); // slides in; the 3 s start once it's in
    expect(find.text('Downloaded: x'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2500));
    expect(find.text('Downloaded: x'), findsOneWidget); // still there before 3 s
    await tester.pump(const Duration(milliseconds: 600)); // 3 s: slides out
    await tester.pumpAndSettle();
    expect(find.text('Downloaded: x'), findsNothing);
  });

  testWidgets("a video that doesn't play since the device's code was reset: said so, and the old code isn't kept", (tester) async {
    T.zh = false;
    PairingStore.close();
    final key = 'ab' * 32;
    SharedPreferences.setMockInitialValues({'opview_pairing_abc123': '123456', 'opview_device_key_abc123': key});
    final prefs = await SharedPreferences.getInstance();
    const drive = RouteInfo(route: 'a', start: '', duration: 60, size: 0, segments: [Segment(name: 'a--0', index: 0)]);
    for (final code in ['123456', '654321']) {
      final device = FakeDevice('192.168.43.1', key: key, code: code);
      final api = DeviceApi(device.address, client: MockClient(network([device])));
      await api.connect();
      await api.loadPairing();
      // no player here: it fails as it does for any other reason
      await tester.pumpWidget(MaterialApp(home: RoutePage(key: ValueKey(code), api: api, route: drive)));
      await tester.pumpAndSettle();
      final reset = code != '123456';
      expect(find.text(T.loadFailed(T.downloadReason(401))), reset ? findsOneWidget : findsNothing);
      expect(prefs.getString('opview_pairing_abc123'), reset ? null : '123456');
      expect(device.codes, {'123456'});
    }
    await tester.pumpWidget(const SizedBox());
  });
}
