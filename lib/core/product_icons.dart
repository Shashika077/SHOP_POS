import 'package:flutter/material.dart';

import '../ui/theme/app_theme.dart';

/// Simple built-in icon keys for products (no photo upload required).
class ProductIconOption {
  final String key;
  final IconData icon;
  final Color color;
  final Color tint;
  final String labelEn;
  final String labelSi;

  const ProductIconOption({
    required this.key,
    required this.icon,
    required this.color,
    required this.tint,
    required this.labelEn,
    required this.labelSi,
  });
}

class ProductIcons {
  static const options = <ProductIconOption>[
    ProductIconOption(
      key: 'icecream',
      icon: Icons.icecream_rounded,
      color: AppTheme.berry,
      tint: Color(0xFFFCECF0),
      labelEn: 'Ice cream',
      labelSi: 'අයිස්ක්‍රීම්',
    ),
    ProductIconOption(
      key: 'vanilla',
      icon: Icons.icecream_outlined,
      color: Color(0xFFB37625),
      tint: Color(0xFFFFF2DD),
      labelEn: 'Vanilla',
      labelSi: 'වැනිලා',
    ),
    ProductIconOption(
      key: 'chocolate',
      icon: Icons.icecream_rounded,
      color: Color(0xFF6D4C41),
      tint: Color(0xFFF3E9E4),
      labelEn: 'Chocolate',
      labelSi: 'චොකලට්',
    ),
    ProductIconOption(
      key: 'strawberry',
      icon: Icons.icecream_rounded,
      color: Color(0xFFD81B60),
      tint: Color(0xFFFCE4EC),
      labelEn: 'Strawberry',
      labelSi: 'ස්ට්‍රෝබෙරි',
    ),
    ProductIconOption(
      key: 'mango',
      icon: Icons.icecream_rounded,
      color: Color(0xFFF9A825),
      tint: Color(0xFFFFF8E1),
      labelEn: 'Mango',
      labelSi: 'අඹ',
    ),
    ProductIconOption(
      key: 'juice',
      icon: Icons.local_drink_rounded,
      color: AppTheme.mint,
      tint: Color(0xFFE5F4EF),
      labelEn: 'Juice',
      labelSi: 'යුෂ',
    ),
    ProductIconOption(
      key: 'toffee',
      icon: Icons.cookie_rounded,
      color: Color(0xFF8D65BC),
      tint: Color(0xFFF0EBF8),
      labelEn: 'Toffee',
      labelSi: 'ටොෆී',
    ),
    ProductIconOption(
      key: 'bun',
      icon: Icons.bakery_dining_rounded,
      color: Color(0xFFB37625),
      tint: Color(0xFFFFF2DD),
      labelEn: 'Short eat',
      labelSi: 'කෙටි කෑම',
    ),
    ProductIconOption(
      key: 'snack',
      icon: Icons.lunch_dining_rounded,
      color: Color(0xFF5D6D7E),
      tint: Color(0xFFEAF1F5),
      labelEn: 'Snack',
      labelSi: 'කෙටි කෑම',
    ),
    ProductIconOption(
      key: 'bag',
      icon: Icons.shopping_bag_outlined,
      color: AppTheme.mint,
      tint: Color(0xFFEAF1F5),
      labelEn: 'General',
      labelSi: 'සාමාන්‍ය',
    ),
  ];

  static ProductIconOption byKey(String? key, {String? category}) {
    if (key != null) {
      for (final o in options) {
        if (o.key == key) return o;
      }
      // Seed used sku as imageKey (vanilla/chocolate/etc.)
      for (final o in options) {
        if (key.contains(o.key)) return o;
      }
    }
    return switch (category) {
      'ice_cream' => options[0],
      'juice' => options[5],
      'toffee' => options[6],
      'short_eat' => options[7],
      _ => options.last,
    };
  }

  static (IconData, Color, Color) appearance(String? imageKey, String category) {
    final o = byKey(imageKey, category: category);
    return (o.icon, o.color, o.tint);
  }
}
