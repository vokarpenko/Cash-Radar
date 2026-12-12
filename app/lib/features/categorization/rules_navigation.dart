import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_navigation.dart';
import 'ai_rules_repository.dart';
import 'rules_repository.dart';

const rulesPath = '/settings/categories/rules';

enum RulesSection {
  manual('manual', 'Мои правила', 'Название или код MCC', Icons.rule_rounded),
  aliases(
    'aliases',
    'Алиасы',
    'Разные названия одного места',
    Icons.link_rounded,
  ),
  memories(
    'corrections',
    'Исправления',
    'Запомненные категории',
    Icons.history_rounded,
  ),
  transfers(
    'transfers',
    'Свои переводы',
    'ACBA и Альфа-Банк',
    Icons.swap_horiz_rounded,
  ),
  suggestions(
    'suggestions',
    'Предложения AI',
    'Проверить выбор категории',
    Icons.fact_check_outlined,
    AiList.suggestions,
  ),
  matches(
    'matches',
    'AI-соответствия',
    'Сохранённые категории от AI',
    Icons.auto_awesome_outlined,
    AiList.matches,
  ),
  skipped(
    'skipped',
    'Пропущенные названия',
    'AI не смог выбрать категорию',
    Icons.pause_circle_outline,
    AiList.skipped,
  );

  const RulesSection(
    this.path,
    this.title,
    this.subtitle,
    this.icon, [
    this.aiList,
  ]);
  final String path, title, subtitle;
  final IconData icon;
  final AiList? aiList;
  String get location => '$rulesPath/$path';

  static String? pageTitle(String path) {
    if (path == rulesPath) return 'Правила категорий';
    return values
        .where((section) => section.location == path)
        .firstOrNull
        ?.title;
  }
}

class RulesNavigation extends StatelessWidget {
  const RulesNavigation({super.key, this.selected, this.data, this.controller});
  final RulesSection? selected;
  final RuleData? data;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView(
      controller: controller,
      primary: false,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        for (final ai in [false, true]) ...[
          if (ai) const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              ai ? 'Категоризация с AI' : 'Мои настройки',
              style: theme.textTheme.titleMedium,
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final section in RulesSection.values.where(
                  (s) => (s.aiList != null) == ai,
                ))
                  _item(context, section, colors),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _item(BuildContext context, RulesSection item, ColorScheme colors) {
    final active = item == selected;
    final count = switch (item) {
      RulesSection.manual => data?.rules.length,
      RulesSection.aliases => data?.aliases.length,
      RulesSection.memories => data?.memories.length,
      _ => null,
    };
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: active
            ? colors.primaryContainer.withValues(alpha: .18)
            : Colors.transparent,
        child: InkWell(
          onTap: () {
            if (active) return;
            if (MediaQuery.sizeOf(context).width >= desktopBreakpoint) {
              context.go(item.location);
            } else {
              context.openDetail(item.location);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(
                  item.icon,
                  size: 21,
                  color: active ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      if (selected == null)
                        Text(
                          item.subtitle,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                if (count != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      '$count',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                if (selected == null)
                  const Icon(Icons.chevron_right_rounded, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
