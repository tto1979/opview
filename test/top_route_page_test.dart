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
    await tester.pumpAndSettle(); // slides in; the 3 s start once it's in
    expect(find.text('Downloaded: x'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2500));
    expect(find.text('Downloaded: x'), findsOneWidget); // still there before 3 s
    await tester.pump(const Duration(milliseconds: 600)); // 3 s: slides out
    await tester.pumpAndSettle();
    expect(find.text('Downloaded: x'), findsNothing);
  });
}
