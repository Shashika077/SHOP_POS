import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/product_icons.dart';
import '../../data/db/app_database.dart';
import '../theme/app_theme.dart';

class StockIcon extends StatelessWidget {
  const StockIcon(this.product, {super.key});
  final Product product;

  @override
  Widget build(BuildContext context) {
    final (icon, color, tint) = ProductIcons.appearance(
      product.imageKey,
      product.category,
    );
    final fallback = Icon(icon, color: color);
    final path = product.photoPath;
    return Container(
      width: 44,
      height: 44,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(12),
      ),
      child: path == null || path.isEmpty
          ? fallback
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

/// A delivery can offer multiple packs of one item. Prepared waste uses one
/// entry per selling item, then a flavour if the recipe requires one.
Future<T?> pickInventoryEntry<T>(
  BuildContext context, {
  required String title,
  required List<T> entries,
  required Product Function(T) productOf,
  String Function(T)? detail,
}) async {
  final s = context.read<AppState>().s;
  var query = '';
  return showDialog<T>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final results = entries.where((item) {
          final product = productOf(item);
          return '${product.nameSi} ${product.nameEn} ${product.sku} ${detail?.call(item) ?? ''}'
              .toLowerCase()
              .contains(query);
        }).toList();
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 16,
          ),
          child: SizedBox(
            width: 480,
            height: 560,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: s.close,
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: TextField(
                    onChanged: (value) =>
                        update(() => query = value.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: s.search,
                      prefixIcon: const Icon(Icons.search),
                    ),
                  ),
                ),
                Expanded(
                  child: results.isEmpty
                      ? Center(
                          child: Text(
                            s.isSi ? 'භාණ්ඩ හමු නොවීය' : 'No matching items',
                          ),
                        )
                      : ListView.builder(
                          itemCount: results.length,
                          itemBuilder: (context, index) {
                            final item = results[index];
                            final product = productOf(item);
                            return ListTile(
                              onTap: () => Navigator.pop(ctx, item),
                              leading: StockIcon(product),
                              title: Text(
                                s.productName(product.nameSi, product.nameEn),
                              ),
                              subtitle: detail == null
                                  ? null
                                  : Text(detail(item)),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                color: AppTheme.muted,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
