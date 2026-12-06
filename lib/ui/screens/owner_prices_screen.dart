import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../app_state.dart';
import '../../core/colombo_time.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';

/// Owner-only selling price changes with price history snapshot.
class OwnerPricesScreen extends StatefulWidget {
  const OwnerPricesScreen({super.key});

  @override
  State<OwnerPricesScreen> createState() => _OwnerPricesScreenState();
}

class _OwnerPricesScreenState extends State<OwnerPricesScreen> {
  List<(Product, Pack)> rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = context.read<AppState>().db;
    final products = await (db.select(db.products)
          ..where((p) => p.isSellable.equals(true) & p.isActive.equals(true)))
        .get();
    final packs = await db.select(db.packs).get();
    final byProduct = <String, Pack>{};
    for (final p in packs) {
      if (p.isDefaultSell) byProduct[p.productId] = p;
    }
    setState(() {
      rows = [
        for (final prod in products)
          if (byProduct[prod.id] != null) (prod, byProduct[prod.id]!),
      ];
    });
  }

  Future<void> _edit(Product product, Pack pack) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session == null || !app.session!.isOwner) {
      app.flashError(s.ownerOnlyReceive);
      return;
    }
    final ctrl = TextEditingController(text: (pack.sellingPriceCents / 100).toStringAsFixed(0));
    final newRs = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.editPrice}\n${s.productName(product.nameSi, product.nameEn)}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: s.sellingPrice),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(s.save)),
        ],
      ),
    );
    if (newRs == null || newRs.isEmpty) return;
    final cents = Money.lkr(num.parse(newRs)).cents;
    final now = ColomboTime.now();
    await app.db.transaction(() async {
      await (app.db.update(app.db.packs)..where((p) => p.id.equals(pack.id))).write(
        PacksCompanion(sellingPriceCents: Value(cents)),
      );
      await app.db.into(app.db.priceHistory).insert(PriceHistoryCompanion.insert(
            id: const Uuid().v4(),
            packId: pack.id,
            sellingPriceCents: cents,
            purchaseCostCents: pack.purchaseCostCents,
            unitsPerPack: pack.unitsPerPack,
            effectiveFrom: now,
            changedBy: app.session!.user.id,
          ));
    });
    app.flashOk(s.priceUpdated);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    if (app.session?.isOwner != true) {
      return Center(child: Text(s.ownerOnlyReceive));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: rows.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(s.prices, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          );
        }
        final (product, pack) = rows[i - 1];
        return ListTile(
          title: Text(s.productName(product.nameSi, product.nameEn)),
          subtitle: Text(s.isSi ? product.nameEn : product.nameSi),
          trailing: Text(
            Money(pack.sellingPriceCents).lkrLabel,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          onTap: () => _edit(product, pack),
        );
      },
    );
  }
}
