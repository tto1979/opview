import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/ui/route_page.dart';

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
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // slides in
    expect(find.text('Downloaded: x'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('Downloaded: x'), findsOneWidget); // still there before 3 s
    await tester.pump(const Duration(seconds: 1)); // 3 s after it came in: slides out
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Downloaded: x'), findsNothing);
  });
}
