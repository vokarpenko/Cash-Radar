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

abstract interface class ArmenianTranslationBackend {
  Future<Map<String, String>> load(String owner, String language);
  Future<Map<String, dynamic>> translate(List<String> phrases, String language);
}

class SupabaseArmenianTranslationBackend implements ArmenianTranslationBackend {
  @override
  Future<Map<String, String>> load(String owner, String language) async {
    final table = language == 'ru'
        ? 'armenian_translation_cache_ru'
        : 'armenian_translation_cache';
    final query = Supabase.instance.client
        .from(table)
        .select('original,translated')
        .eq('user_id', owner)
        .order('original');
    final rows = await readPostgrestPages(query.range);
    return {
      for (final row in rows)
        row['original'] as String: row['translated'] as String,
    };
  }

  @override
  Future<Map<String, dynamic>> translate(
    List<String> phrases,
    String language,
  ) async {
    final response = await Supabase.instance.client.functions.invoke(
      'translate-armenian',
      body: {'phrases': phrases, 'target_language': language},
    );
    if (response.status != 200 || response.data is! Map) {
      throw StateError('Translation unavailable');
    }
    return Map<String, dynamic>.from(response.data as Map);
  }
}

class ArmenianTranslationController extends ChangeNotifier {
  ArmenianTranslationController(
    this.preferences, {
    ArmenianTranslationBackend? backend,
  }) : backend = backend ?? SupabaseArmenianTranslationBackend();
  final SharedPreferences? preferences;
  final ArmenianTranslationBackend backend;
  String? _owner;
  bool enabled = false;
  String language = 'en';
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
    language =
        preferences?.getString(
              'cashradar.translate_armenian_language.$owner',
            ) ==
            'ru'
        ? 'ru'
        : 'en';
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

  Future<void> setLanguage(String value) async {
    final owner = _owner;
    if (owner == null ||
        (value != 'en' && value != 'ru') ||
        value == language) {
      return;
    }
    _generation++;
    language = value;
    loading = false;
    failed = false;
    _cacheLoaded = false;
    translations.clear();
    notifyListeners();
    try {
      await preferences?.setString(
        'cashradar.translate_armenian_language.$owner',
        value,
      );
    } catch (_) {
      // Keep the choice for this session when local storage is unavailable.
    }
    if (enabled && _owner == owner && language == value) unawaited(_run());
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
    final target = language;
    loading = true;
    try {
      if (!_cacheLoaded) {
        final rows = await backend.load(owner, target);
        if (_disposed || generation != _generation) return;
        translations.addAll(rows);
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
        final data = await backend.translate(batch, target);
        if (_disposed || generation != _generation) return;
        if (data['target_language'] != target ||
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
        final complete = armenianPhrases(
          widget.original,
        ).every(controller.translations.containsKey);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              showOriginal || !hasTranslation ? widget.original : translated,
              style: widget.style,
              maxLines: widget.maxLines,
              overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
            ),
            if (hasTranslation && complete && !showOriginal)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      'Переведено · ${controller.language.toUpperCase()}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(
                          context,
                        ).colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ),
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
