import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'category_colors.dart';

IconData categoryIcon(String name, String kind) {
  final value = name.trim().toLowerCase();
  if (value.contains('продукт')) return Icons.shopping_basket_outlined;
  if (value.contains('ресторан') || value.contains('кафе') || value == 'еда') {
    return Icons.restaurant_outlined;
  }
  if (value.contains('доставк')) return Icons.delivery_dining_outlined;
  if (value.contains('такси')) return Icons.local_taxi_outlined;
  if (value.contains('транспорт')) return Icons.directions_bus_outlined;
  if (value.contains('автомоб')) return Icons.directions_car_outlined;
  if (value.contains('топлив') || value.contains('бензин')) {
    return Icons.local_gas_station_outlined;
  }
  if (value.contains('техник')) return Icons.devices_outlined;
  if (value.contains('снятие наличных')) return Icons.local_atm_outlined;
  if (value.contains('комисси')) return Icons.percent_outlined;
  if (value.contains('перевод')) return Icons.swap_horiz_rounded;
  if (value.contains('здоров') || value.contains('аптек')) {
    return Icons.medical_services_outlined;
  }
  if (value.contains('связ') || value.contains('интернет')) {
    return Icons.wifi_outlined;
  }
  if (value.contains('развлечен')) return Icons.movie_outlined;
  if (value.contains('путешеств')) return Icons.flight_outlined;
  if (value.contains('жиль') || value.contains('аренда')) {
    return Icons.home_outlined;
  }
  if (value.contains('коммунальн')) return Icons.water_drop_outlined;
  if (value.contains('подар')) return Icons.card_giftcard_outlined;
  if (value.contains('одежд')) return Icons.checkroom_outlined;
  if (value.contains('покупк')) return Icons.shopping_bag_outlined;
  if (value.contains('питом') || value.contains('животн')) {
    return Icons.pets_outlined;
  }
  if (value.contains('зарплат')) return Icons.payments_outlined;
  return kind == 'income'
      ? Icons.account_balance_wallet_outlined
      : Icons.category_outlined;
}

class CategoryBadge extends ConsumerWidget {
  const CategoryBadge(
    this.name, {
    required this.kind,
    this.categoryId,
    super.key,
  }) : _iconOnly = false,
       previewNew = false;
  const CategoryBadge.icon(
    this.name, {
    required this.kind,
    this.categoryId,
    this.previewNew = false,
    super.key,
  }) : _iconOnly = true;

  final String kind;
  final bool _iconOnly;

  final String name;
  final String? categoryId;
  final bool previewNew;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = ref.watch(categoryColorsProvider);
    final accent = previewNew
        ? colors.next
        : colors.accent(name, kind, id: categoryId);
    final background = Color.alphaBlend(
      accent.withValues(alpha: dark ? .46 : .34),
      theme.colorScheme.surface,
    );
    final foreground = Color.alphaBlend(
      accent.withValues(alpha: dark ? .24 : .42),
      dark ? Colors.white : Colors.black,
    );
    final icon = Icon(
      categoryIcon(name, kind),
      color: foreground,
      size: _iconOnly ? 22 : 15,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(_iconOnly ? 12 : 8),
      ),
      child: _iconOnly
          ? SizedBox.square(dimension: 40, child: icon)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
