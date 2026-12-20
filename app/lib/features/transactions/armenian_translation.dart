import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme_preference.dart';
import '../../shared/postgrest_pages.dart';

final _armenianPhrase = RegExp(
  r'[\u0531-\u0556\u0559-\u055F\u0560-\u0588]+(?:[ \t]+[\u0531-\u0556\u0559-\u055F\u0560-\u0588]+)*',
);

Iterable<String> armenianPhrases(String text) =>
    _armenianPhrase.allMatches(text).map((match) => match.group(0)!);

String applyArmenianTranslations(
  String text,
  Map<String, String> translations,
) => text.replaceAllMapped(
  _armenianPhrase,
  (match) => translations[match.group(0)] ?? match.group(0)!,
);

final armenianTranslationProvider = Provider<ArmenianTranslationController>((
  ref,
) {
  final controller = ArmenianTranslationController(
    ref.watch(themePreferencesProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
}, dependencies: [themePreferencesProvider]);

class ArmenianTranslationController extends ChangeNotifier {
  ArmenianTranslationController(this.preferences);
  final SharedPreferences? preferences;
  String? _owner;
  bool enabled = false;
  bool loading = false;
  bool failed = false;
  bool _cacheLoaded = false;
  bool _disposed = false;
  int _generation = 0;
  final Map<String, String> translations = {};
  final Set<String> _wanted = {};

  void configure(String? owner) {
    if (_owner == owner) return;
    _generation++;
    _owner = owner;
    enabled =
        owner != null &&
        (preferences?.getBool('cashradar.translate_armenian.$owner') ?? false);
    loading = false;
    failed = false;
    _cacheLoaded = false;
    translations.clear();
    _wanted.clear();
  }

  Future<void> setEnabled(bool value) async {
    final owner = _owner;
    if (owner == null) return;
    enabled = value;
    failed = false;
    if (!value) {
      _generation++;
      loading = false;
    }
    notifyListeners();
    try {
      await preferences?.setBool('cashradar.translate_armenian.$owner', value);
    } catch (_) {
      /* Keep the setting for this session. */
    }
    if (value) unawaited(_run());
  }

  void addTexts(Iterable<String?> texts) {
    if (!enabled || _owner == null) return;
    for (final text in texts) {
      if (text != null) {
        _wanted.addAll(armenianPhrases(text).where((s) => s.length <= 500));
      }
    }
    if (_wanted.isNotEmpty &&
        !loading &&
        !failed &&
        (!_cacheLoaded || _wanted.any((s) => !translations.containsKey(s)))) {
      unawaited(_run());
    }
  }

  void retry() {
    failed = false;
    unawaited(_run());
  }

  Future<void> _run() async {
    if (loading || !enabled || _owner == null) return;
    final generation = _generation;
    final owner = _owner!;
    loading = true;
    try {
      final client = Supabase.instance.client;
      if (!_cacheLoaded) {
        final query = client
            .from('armenian_translation_cache')
            .select('original,translated')
            .eq('user_id', owner)
            .order('original');
        final rows = await readPostgrestPages(query.range);
        if (_disposed || generation != _generation) return;
        for (final row in rows) {
          translations[row['original'] as String] = row['translated'] as String;
        }
        _cacheLoaded = true;
        notifyListeners();
      }
      while (!_disposed && generation == _generation && enabled) {
        final batch = <String>[];
        var characters = 0;
        for (final phrase in _wanted.where(
          (s) => !translations.containsKey(s),
        )) {
          if (batch.length == 5 || characters + phrase.runes.length > 5000) {
            break;
          }
          batch.add(phrase);
          characters += phrase.runes.length;
        }
        if (batch.isEmpty) break;
        final response = await client.functions.invoke(
          'translate-armenian',
          body: {'phrases': batch},
        );
        if (_disposed || generation != _generation) return;
        final data = response.data;
        if (response.status != 200 ||
            data is! Map ||
            data['translations'] is! List) {
          throw StateError('Translation unavailable');
        }
        final items = data['translations'] as List;
        for (final item in items) {
          if (item is! Map ||
              item['original'] is! String ||
              item['translated'] is! String ||
              !batch.contains(item['original'])) {
            throw StateError('Invalid translation');
          }
          translations[item['original'] as String] =
              item['translated'] as String;
        }
        notifyListeners();
        if (data['incomplete'] == true ||
            batch.any((s) => !translations.containsKey(s))) {
          throw StateError('Incomplete translation');
        }
      }
    } catch (_) {
      if (!_disposed && generation == _generation) {
        failed = true;
        notifyListeners();
      }
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}

class TranslatedOperationTitle extends ConsumerStatefulWidget {
  const TranslatedOperationTitle({
    super.key,
    required this.original,
    this.style,
    this.maxLines,
  });
  final String original;
  final TextStyle? style;
  final int? maxLines;
  @override
  ConsumerState<TranslatedOperationTitle> createState() =>
      _TranslatedOperationTitleState();
}

class _TranslatedOperationTitleState
    extends ConsumerState<TranslatedOperationTitle> {
  bool showOriginal = false;
  @override
  void didUpdateWidget(covariant TranslatedOperationTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.original != widget.original) showOriginal = false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(armenianTranslationProvider);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        if (controller.enabled) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) controller.addTexts([widget.original]);
          });
        }
        final translated = controller.enabled
            ? applyArmenianTranslations(
                widget.original,
                controller.translations,
              )
            : widget.original;
        final hasTranslation = translated != widget.original;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              showOriginal || !hasTranslation ? widget.original : translated,
              style: widget.style,
              maxLines: widget.maxLines,
              overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
            ),
            if (hasTranslation)
              TextButton.icon(
                onPressed: () => setState(() => showOriginal = !showOriginal),
                icon: Icon(
                  showOriginal ? Icons.translate : Icons.short_text,
                  size: 16,
                ),
                label: Text(
                  showOriginal ? 'Показать перевод' : 'Показать оригинал',
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
              ),
          ],
        );
      },
    );
  }
}
