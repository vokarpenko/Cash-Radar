import 'dart:async';

import 'package:cash_radar/shared/mobile_refresh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final count in [1, 30]) {
    testWidgets('Android refresh keeps scroll in bounds with $count rows', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final request = Completer<void>();
        var calls = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MobileRefresh(
                onRefresh: () {
                  calls++;
                  return request.future;
                },
                child: ListView.builder(
                  itemCount: count,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 80, child: Text('Row $index')),
                ),
              ),
            ),
          ),
        );
        final scrollable = find.byType(Scrollable).first;
        final position = tester.state<ScrollableState>(scrollable).position;
        final gesture = await tester.startGesture(tester.getCenter(scrollable));
        await gesture.moveBy(const Offset(0, 1000));
        await tester.pump();
        expect(position.pixels, position.minScrollExtent);
        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 1);
        request.complete();
        await tester.pumpAndSettle();
        expect(position.pixels, position.minScrollExtent);
        expect(find.text('Row 0'), findsOneWidget);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        final bottomGesture = await tester.startGesture(
          tester.getCenter(scrollable),
        );
        await bottomGesture.moveBy(const Offset(0, -1000));
        await tester.pump();
        expect(position.pixels, position.maxScrollExtent);
        await bottomGesture.up();
        await tester.pumpAndSettle();
        expect(position.pixels, position.maxScrollExtent);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
