import 'package:cash_radar/features/transactions/armenian_translation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  test('translates only Armenian fragments and preserves other text', () {
    const original = 'Վճարում · SHOP 123 (մոբայլ բանկինգ 123) русский';
    expect(armenianPhrases(original).toList(), ['Վճարում', 'մոբայլ բանկինգ']);
    expect(
      applyArmenianTranslations(original, {
        'Վճարում': 'Payment',
        'մոբայլ բանկինգ': 'mobile banking',
      }),
      'Payment · SHOP 123 (mobile banking 123) русский',
    );
  });

  test('keeps original if no translation is available', () {
    const original = 'Փոխանցում 123 · SHOP';
    expect(applyArmenianTranslations(original, {}), original);
    expect(armenianPhrases('Русский SHOP 123'), isEmpty);
  });
  testWidgets('can switch between translation and original', (tester) async {
    final controller = ArmenianTranslationController(null);
    controller.configure('owner');
    controller.enabled = true;
    controller.translations['Վճարում'] = 'Payment';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [armenianTranslationProvider.overrideWithValue(controller)],
        child: const MaterialApp(
          home: Scaffold(
            body: TranslatedOperationTitle(original: 'Վճարում · SHOP'),
          ),
        ),
      ),
    );
    expect(find.text('Payment · SHOP'), findsOneWidget);
    await tester.tap(find.text('Показать оригинал'));
    await tester.pump();
    expect(find.text('Վճարում · SHOP'), findsOneWidget);
    await tester.tap(find.text('Показать перевод'));
    await tester.pump();
    expect(find.text('Payment · SHOP'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
