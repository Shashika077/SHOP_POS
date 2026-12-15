import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/money.dart';
import '../../core/product_icons.dart';
import '../../data/db/app_database.dart';
import '../../services/media_store.dart';
import '../theme/app_theme.dart';

class ProductTile extends StatelessWidget {
  final Product product;
  final Pack? pack;
  final int inCart;
  final String stockLabel;
  final bool unavailable;
  final VoidCallback onTap;

  const ProductTile({
    super.key,
    required this.product,
    this.pack,
    this.inCart = 0,
    this.stockLabel = '',
    this.unavailable = false,
    required this.onTap,
  });

  (IconData, Color, Color) get _appearance =>
      ProductIcons.appearance(product.imageKey, product.category);

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final primary = s.productName(product.nameSi, product.nameEn);
    final selected = inCart > 0;
    final (icon, color, tint) = _appearance;
    final photo = MediaStore.fileExists(product.photoPath)
        ? product.photoPath
        : null;
    final price = pack == null
        ? s.noPrice
        : Money(pack!.sellingPriceCents).lkrLabel;
    final statusColor = unavailable ? AppTheme.berry : AppTheme.mint;
    final artwork = Center(child: Icon(icon, size: 46, color: color));
    return Semantics(
      button: true,
      label: [
        primary,
        price,
        stockLabel,
        if (selected) s.isSi ? 'කරත්තයේ $inCart' : '$inCart in cart',
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: AppTheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: selected
              ? const BorderSide(color: AppTheme.berry, width: 2)
              : const BorderSide(color: AppTheme.border),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: unavailable ? AppTheme.background : tint,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (photo == null)
                          artwork
                        else
                          Image.file(
                            File(photo),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => artwork,
                          ),
                        if (selected)
                          Positioned(
                            right: 6,
                            top: 6,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: AppTheme.berry,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Text(
                                  '×$inCart',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  primary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  stockLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          price,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ink,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: unavailable
                            ? AppTheme.background
                            : selected
                            ? AppTheme.berry
                            : AppTheme.berry.withValues(alpha: .09),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        unavailable
                            ? Icons.info_outline_rounded
                            : Icons.add_rounded,
                        size: 20,
                        color: unavailable
                            ? AppTheme.muted
                            : selected
                            ? Colors.white
                            : AppTheme.berry,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
