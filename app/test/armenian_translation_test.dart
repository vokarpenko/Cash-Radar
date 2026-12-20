import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:cash_radar/features/transactions/armenian_translation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class FakeTranslationBackend implements ArmenianTranslationBackend {
  final requests = <String, Completer<Map<String, dynamic>>>{};
  @override
  Future<Map<String, String>> load(String owner, String language) async => {};
  @override
  Future<Map<String, dynamic>> translate(
    List<String> phrases,
    String language,
  ) {
    final response = Completer<Map<String, dynamic>>();
    requests[language] = response;
    return response.future;
  }
}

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
    expect(find.text('EN/AM', findRichText: true), findsOneWidget);
    expect(find.text('Переведено · EN'), findsNothing);
    expect(
      tester.getSize(find.byType(TranslatedOperationTitle)).height,
      lessThanOrEqualTo(32),
    );
    expect(
      tester.getTopLeft(find.byTooltip('Показать оригинал')).dx,
      greaterThan(tester.getTopLeft(find.text('Payment · SHOP')).dx),
    );
    await tester.tap(find.byTooltip('Показать оригинал'));
    await tester.pump();
    expect(find.text('Վճարում · SHOP'), findsOneWidget);
    expect(find.text('Переведено · EN'), findsNothing);
    await tester.tap(find.byTooltip('Показать перевод'));
    await tester.pump();
    expect(find.text('Payment · SHOP'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  test(
    'keeps language settings per user and defaults existing settings to English',
    () async {
      SharedPreferences.setMockInitialValues({
        'cashradar.translate_armenian.first': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final controller = ArmenianTranslationController(
        prefs,
        backend: FakeTranslationBackend(),
      );
      controller.configure('first');
      expect(controller.enabled, isTrue);
      expect(controller.language, 'en');
      await controller.setLanguage('ru');
      controller.configure('second');
      expect(controller.enabled, isFalse);
      expect(controller.language, 'en');
      controller.configure('first');
      expect(controller.language, 'ru');
      controller.dispose();
    },
  );

  test('ignores late translation from the previous language', () async {
    final backend = FakeTranslationBackend();
    final controller = ArmenianTranslationController(null, backend: backend);
    controller.configure('first');
    controller.enabled = true;
    controller.addTexts(['Վճարում']);
    await Future<void>.delayed(Duration.zero);
    expect(backend.requests.containsKey('en'), isTrue);
    await controller.setLanguage('ru');
    await Future<void>.delayed(Duration.zero);
    expect(backend.requests.containsKey('ru'), isTrue);
    backend.requests['ru']!.complete({
      'target_language': 'ru',
      'translations': [
        {'original': 'Վճարում', 'translated': 'Оплата'},
      ],
    });
    await Future<void>.delayed(Duration.zero);
    backend.requests['en']!.complete({
      'target_language': 'en',
      'translations': [
        {'original': 'Վճարում', 'translated': 'Payment'},
      ],
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.language, 'ru');
    expect(controller.translations['Վճարում'], 'Оплата');
    controller.dispose();
  });
}
