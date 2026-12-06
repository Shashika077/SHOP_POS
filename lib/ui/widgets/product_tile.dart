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
  final VoidCallback onTap;

  const ProductTile({
    super.key,
    required this.product,
    this.pack,
    required this.onTap,
  });

  (IconData, Color, Color) get _appearance =>
      ProductIcons.appearance(product.imageKey, product.category);

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final primary = s.productName(product.nameSi, product.nameEn);
    final secondary = s.isSi ? product.nameEn : product.nameSi;
    final (icon, color, tint) = _appearance;
    final photo = MediaStore.fileExists(product.photoPath)
        ? product.photoPath
        : null;
    return Semantics(
      button: true,
      label:
          '$primary, ${pack == null ? s.noPrice : Money(pack!.sellingPriceCents).lkrLabel}',
      child: Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppTheme.border),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: tint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: photo == null
                        ? Center(child: Icon(icon, size: 48, color: color))
                        : Image.file(
                            File(photo),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                Center(child: Icon(icon, size: 48, color: color)),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  primary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppTheme.muted),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        pack == null
                            ? s.noPrice
                            : Money(pack!.sellingPriceCents).lkrLabel,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.berry,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.add_rounded, size: 19, color: color),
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
