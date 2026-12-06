import 'dart:io';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/money.dart';
import '../../core/product_icons.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/inventory_service.dart';
import '../../services/media_store.dart';
import '../theme/app_theme.dart';
import '../widgets/image_pick_actions.dart';
import '../widgets/webcam_barcode_sheet.dart';

/// Owner catalogue: create/edit sellable items + ice cream flavours + stock.
class OwnerCatalogScreen extends StatefulWidget {
  const OwnerCatalogScreen({super.key});

  @override
  State<OwnerCatalogScreen> createState() => _OwnerCatalogScreenState();
}

class _OwnerCatalogScreenState extends State<OwnerCatalogScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  List<Product> sellables = [];
  List<Product> stockItems = [];
  List<Product> flavours = [];
  Map<String, int> balances = {};
  Map<String, Pack> packs = {};
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final sellableRows = await app.inventory.listSellables(activeOnly: false);
    final stockRows = await app.inventory.listStockItems(activeOnly: false);
    final bals = await app.db.select(app.db.stockBalances).get();
    final allPacks = await app.db.select(app.db.packs).get();
    final packMap = <String, Pack>{};
    for (final p in allPacks) {
      if (p.isDefaultSell) packMap[p.productId] = p;
    }
    if (!mounted) return;
    setState(() {
      sellables = sellableRows;
      stockItems = stockRows
          .where((p) => !(p.category == 'ice_cream' && !p.isSellable))
          .toList();
      flavours = stockRows
          .where((p) => p.category == 'ice_cream' && !p.isSellable)
          .toList();
      balances = {for (final b in bals) b.productId: b.quantity};
      packs = packMap;
      loading = false;
    });
  }

  Future<void> _addSellable() async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ProductEditor(mode: _EditorMode.sellable),
    );
    if (ok == true) await _load();
  }

  Future<void> _addStockItem() async {
    final app = context.read<AppState>();
    if (app.session?.isOwner != true) {
      app.flashError(app.s.ownerOnlyReceive);
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ProductEditor(mode: _EditorMode.stock),
    );
    if (ok == true) await _load();
  }

  Future<void> _addFlavour() async {
    final app = context.read<AppState>();
    if (app.session?.isOwner != true) {
      app.flashError(app.s.ownerOnlyReceive);
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ProductEditor(mode: _EditorMode.flavour),
    );
    if (ok == true) await _load();
  }

  Future<void> _edit(Product p, {required _EditorMode mode}) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ProductEditor(
        mode: mode,
        existing: p,
        existingPack: packs[p.id],
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _editRecipe(Product p) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RecipeEditor(sellable: p),
    );
    if (ok == true) await _load();
  }

  Future<void> _addVariant(Product p) async {
    final app = context.read<AppState>();
    final s = app.s;
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final flavourCtrl = TextEditingController();
    final sizeCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.variants),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: InputDecoration(labelText: s.isSi ? 'නම' : 'Name')),
            TextField(controller: flavourCtrl, decoration: InputDecoration(labelText: s.pickFlavour)),
            TextField(controller: sizeCtrl, decoration: InputDecoration(labelText: s.isSi ? 'ප්‍රමාණය' : 'Size')),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: s.isSi ? 'මිල (Rs)' : 'Price (Rs)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.save)),
        ],
      ),
    );
    if (ok != true) return;
    final rupees = double.tryParse(priceCtrl.text.trim()) ?? 0;
    try {
      await app.catalog.createVariant(
        session: app.session!,
        sellableProductId: p.id,
        nameEn: nameCtrl.text.trim().isEmpty
            ? '${flavourCtrl.text} ${sizeCtrl.text}'.trim()
            : nameCtrl.text.trim(),
        nameSi: nameCtrl.text.trim(),
        sellingPriceCents: (rupees * 100).round(),
        flavourLabel: flavourCtrl.text.trim().isEmpty ? null : flavourCtrl.text.trim(),
        sizeLabel: sizeCtrl.text.trim().isEmpty ? null : sizeCtrl.text.trim(),
      );
      app.flashOk(s.itemAdded);
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  Future<void> _addStock(Product p) async {
    final app = context.read<AppState>();
    final s = app.s;
    final ctrl = TextEditingController();
    final qty = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.addStock}\n${s.productName(p.nameSi, p.nameEn)}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: s.qtyLabel(p.stockUnit)),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (qty == null) return;
    try {
      await app.catalog.addStock(session: app.session!, productId: p.id, qty: qty);
      app.flashOk(s.stockAdded(qty, p.stockUnit));
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  VoidCallback get _addAction {
    switch (_tabs.index) {
      case 1:
        return _addStockItem;
      case 2:
        return _addFlavour;
      default:
        return _addSellable;
    }
  }

  String _addLabel(AppStrings s) {
    switch (_tabs.index) {
      case 1:
        return s.stockItems;
      case 2:
        return s.addFlavour;
      default:
        return s.addItem;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final owner = app.session?.isOwner == true;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s.navProducts,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
              ),
              if (owner || _tabs.index == 0)
                FilledButton.icon(
                  onPressed: _addAction,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_addLabel(s)),
                ),
            ],
          ),
        ),
        TabBar(
          controller: _tabs,
          onTap: (_) => setState(() {}),
          tabs: [
            Tab(text: s.sellableProducts),
            Tab(text: s.stockItems),
            Tab(text: s.flavoursTab),
          ],
        ),
        if (app.lastError != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(app.lastError!, style: const TextStyle(color: Colors.red)),
          ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : TabBarView(
                  controller: _tabs,
                  children: [
                    _list(sellables, mode: _EditorMode.sellable),
                    _list(stockItems, mode: _EditorMode.stock),
                    _list(flavours, mode: _EditorMode.flavour),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _list(List<Product> items, {required _EditorMode mode}) {
    final app = context.watch<AppState>();
    final s = app.s;
    final owner = app.session?.isOwner == true;
    if (items.isEmpty) {
      return Center(
        child: Text(
          mode == _EditorMode.flavour ? s.noFlavoursYet : s.noItemsYet,
          style: const TextStyle(color: AppTheme.muted),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, i) {
          final p = items[i];
          final pack = packs[p.id];
          final qty = balances[p.id] ?? 0;
          final (icon, color, tint) = ProductIcons.appearance(p.imageKey, p.category);
          final photo =
              MediaStore.fileExists(p.photoPath) ? p.photoPath : null;
          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              leading: CircleAvatar(
                backgroundColor: tint,
                backgroundImage:
                    photo == null ? null : FileImage(File(photo)),
                child: photo == null ? Icon(icon, color: color) : null,
              ),
              title: Text(
                s.productName(p.nameSi, p.nameEn),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.isActive ? AppTheme.ink : AppTheme.muted,
                  decoration: p.isActive ? null : TextDecoration.lineThrough,
                ),
              ),
              subtitle: Text(
                mode == _EditorMode.sellable
                    ? '${pack == null ? s.noPrice : Money(pack.sellingPriceCents).lkrLabel}'
                    : '${s.stock}: $qty ${p.baseUnit}',
              ),
              trailing: Wrap(
                spacing: 0,
                children: [
                  if (mode == _EditorMode.sellable) ...[
                    IconButton(
                      tooltip: s.recipe,
                      icon: const Icon(Icons.soup_kitchen_outlined),
                      onPressed: () => _editRecipe(p),
                    ),
                    IconButton(
                      tooltip: s.variants,
                      icon: const Icon(Icons.tune_rounded),
                      onPressed: () => _addVariant(p),
                    ),
                  ],
                  if (owner && mode != _EditorMode.sellable)
                    IconButton(
                      tooltip: s.addStock,
                      icon: const Icon(Icons.add_box_outlined),
                      onPressed: () => _addStock(p),
                    ),
                  IconButton(
                    tooltip: s.editItem,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _edit(p, mode: mode),
                  ),
                ],
              ),
              onTap: () => mode == _EditorMode.sellable
                  ? _editRecipe(p)
                  : _edit(p, mode: mode),
            ),
          );
        },
      ),
    );
  }
}

enum _EditorMode { sellable, stock, flavour }

class _ProductEditor extends StatefulWidget {
  final _EditorMode mode;
  final Product? existing;
  final Pack? existingPack;
  const _ProductEditor({
    required this.mode,
    this.existing,
    this.existingPack,
  });

  @override
  State<_ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<_ProductEditor> {
  late final TextEditingController nameEn;
  late final TextEditingController nameSi;
  late final TextEditingController price;
  late final TextEditingController opening;
  late final TextEditingController barcode;
  late final TextEditingController scoopGrams;
  late String category;
  late String stockUnit;
  late String imageKey;
  late bool isActive;
  String? photoPath;
  bool clearPhoto = false;
  bool saving = false;

  bool get isFlavour => widget.mode == _EditorMode.flavour;
  bool get isStock => widget.mode == _EditorMode.stock;
  bool get isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    final pack = widget.existingPack;
    nameEn = TextEditingController(text: p?.nameEn ?? '');
    nameSi = TextEditingController(text: p?.nameSi ?? '');
    price = TextEditingController(
      text: pack == null ? '' : (pack.sellingPriceCents / 100).toStringAsFixed(0),
    );
    opening = TextEditingController(text: isEdit ? '' : '0');
    barcode = TextEditingController(text: pack?.barcode ?? '');
    scoopGrams = TextEditingController(text: '60');
    category = p?.category ??
        (isFlavour ? 'ice_cream' : (isStock ? 'ingredient' : 'toffee'));
    stockUnit = p?.stockUnit ?? (isFlavour ? 'g' : 'piece');
    imageKey = p?.imageKey ?? (isFlavour ? 'icecream' : 'bag');
    isActive = p?.isActive ?? true;
    photoPath = MediaStore.fileExists(p?.photoPath) ? p!.photoPath : null;
    clearPhoto = false;
    if (isEdit && isFlavour) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final cfg = await context.read<AppState>().catalog.scoopConfig(p!.id);
        if (cfg != null && mounted) {
          scoopGrams.text = '${cfg.scoopGrams}';
        }
      });
    }
  }

  @override
  void dispose() {
    nameEn.dispose();
    nameSi.dispose();
    price.dispose();
    opening.dispose();
    barcode.dispose();
    scoopGrams.dispose();
    super.dispose();
  }

  Future<void> _scanBarcode() async {
    final s = context.read<AppState>().s;
    final code = await showWebcamBarcodeSheet(
      context,
      title: s.scanWithWebcam,
      hint: s.scanHintWebcam,
    );
    if (code == null || !mounted) return;
    setState(() => barcode.text = code.trim());
  }

  Future<void> _pickPhoto() async {
    final path = await pickShopOrProductImage(context);
    if (path == null || !mounted) return;
    setState(() {
      photoPath = path;
      clearPhoto = false;
    });
  }

  Future<void> _save() async {
    final app = context.read<AppState>();
    final s = app.s;
    setState(() => saving = true);
    try {
      final existingPhoto = widget.existing?.photoPath;
      final photoChanged =
          photoPath != null && photoPath != existingPhoto && !clearPhoto;
      if (isEdit) {
        final cents = price.text.trim().isEmpty
            ? null
            : Money.lkr(num.parse(price.text.trim())).cents;
        await app.catalog.updateProduct(
          session: app.session!,
          productId: widget.existing!.id,
          nameEn: nameEn.text,
          nameSi: nameSi.text,
          category: isFlavour ? 'ice_cream' : category,
          imageKey: imageKey,
          isActive: isActive,
          sellingPriceCents: cents,
          barcode: barcode.text,
          scoopGrams: isFlavour ? int.tryParse(scoopGrams.text.trim()) : null,
          photoSourcePath: photoChanged ? photoPath : null,
          clearPhoto: clearPhoto,
        );
        app.flashOk(s.itemUpdated);
      } else if (isFlavour) {
        await app.catalog.createFlavour(
          session: app.session!,
          nameEn: nameEn.text,
          nameSi: nameSi.text,
          imageKey: imageKey,
          scoopGrams: int.tryParse(scoopGrams.text.trim()) ?? 60,
          openingGrams: int.tryParse(opening.text.trim()) ?? 0,
          packPriceCents: price.text.trim().isEmpty
              ? 0
              : Money.lkr(num.parse(price.text.trim())).cents,
          barcode: barcode.text.trim().isEmpty ? null : barcode.text.trim(),
        );
        app.flashOk(s.flavourAdded);
      } else if (isStock) {
        await app.catalog.createStockItem(
          session: app.session!,
          nameEn: nameEn.text,
          nameSi: nameSi.text,
          category: category,
          baseUnit: stockUnit,
          imageKey: imageKey,
          openingQty: int.tryParse(opening.text.trim()) ?? 0,
          barcode: barcode.text.trim().isEmpty ? null : barcode.text.trim(),
        );
        app.flashOk(s.itemAdded);
      } else {
        await app.catalog.createSellableItem(
          session: app.session!,
          nameEn: nameEn.text,
          nameSi: nameSi.text,
          category: category,
          stockUnit: stockUnit,
          sellingPriceCents: Money.lkr(num.parse(price.text.trim().isEmpty ? '0' : price.text.trim())).cents,
          imageKey: imageKey,
          openingQty: int.tryParse(opening.text.trim()) ?? 0,
          barcode: barcode.text.trim().isEmpty ? null : barcode.text.trim(),
          photoSourcePath: photoPath,
        );
        app.flashOk(s.itemAdded);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      app.flashError(e.toString());
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isEdit
                  ? s.editItem
                  : (isFlavour
                      ? s.addFlavour
                      : (isStock ? s.stockItems : s.addItem)),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: nameEn,
              decoration: InputDecoration(labelText: s.nameEn),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameSi,
              decoration: InputDecoration(labelText: s.nameSi),
            ),
            if (!isFlavour) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: category,
                decoration: InputDecoration(labelText: s.category),
                items: [
                  for (final c in const [
                    'ice_cream',
                    'juice',
                    'toffee',
                    'short_eat',
                    'ingredient',
                  ])
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => category = v ?? category),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: stockUnit,
                decoration: InputDecoration(labelText: s.stockUnit),
                items: const [
                  DropdownMenuItem(value: 'piece', child: Text('piece')),
                  DropdownMenuItem(value: 'g', child: Text('g')),
                  DropdownMenuItem(value: 'ml', child: Text('ml')),
                ],
                onChanged: (v) => setState(() => stockUnit = v ?? stockUnit),
              ),
            ],
            if (!isStock) ...[
              const SizedBox(height: 10),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: isFlavour ? s.tubCostOptional : s.sellingPrice,
                ),
              ),
            ],
            if (!isEdit) ...[
              const SizedBox(height: 10),
              TextField(
                controller: opening,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: isFlavour ? s.openingGrams : s.openingQty,
                ),
              ),
            ],
            if (isFlavour) ...[
              const SizedBox(height: 10),
              TextField(
                controller: scoopGrams,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.scoopGrams),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: barcode,
                    decoration: InputDecoration(labelText: s.barcodeOptional),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: OutlinedButton.icon(
                    onPressed: _scanBarcode,
                    icon: const Icon(Icons.videocam_outlined, size: 18),
                    label: Text(s.scanWithWebcam),
                  ),
                ),
              ],
            ),
            if (!isFlavour) ...[
              const SizedBox(height: 16),
              Text(
                s.photoPreview,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (photoPath != null && !clearPhoto)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(photoPath!),
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                )
              else
                Container(
                  height: 72,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Text(
                    s.keepingIcon,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.muted, fontSize: 13),
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                    label: Text(
                      photoPath == null || clearPhoto
                          ? (kIsWeb || !Platform.isAndroid
                                ? s.chooseImage
                                : s.addPhotoOptional)
                          : s.replacePhoto,
                    ),
                  ),
                  if (photoPath != null && !clearPhoto)
                    TextButton(
                      onPressed: () => setState(() {
                        photoPath = null;
                        clearPhoto = true;
                      }),
                      child: Text(s.removePhoto),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text(s.pickIcon, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in ProductIcons.options)
                  InkWell(
                    onTap: () => setState(() => imageKey = o.key),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 72,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: o.tint,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: imageKey == o.key ? o.color : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(o.icon, color: o.color),
                          const SizedBox(height: 4),
                          Text(
                            s.isSi ? o.labelSi : o.labelEn,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (isEdit) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.itemActive),
                value: isActive,
                onChanged: (v) => setState(() => isActive = v),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: saving ? null : _save,
              child: saving
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(s.save),
            ),
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecipeEditor extends StatefulWidget {
  final Product sellable;
  const _RecipeEditor({required this.sellable});

  @override
  State<_RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<_RecipeEditor> {
  List<Product> stockItems = [];
  final List<_DraftLine> lines = [];
  bool loading = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final stock = await app.inventory.listStockItems();
    final existing = await (app.db.select(app.db.recipeIngredients)
          ..where(
            (r) =>
                r.sellableProductId.equals(widget.sellable.id) &
                r.variantId.isNull(),
          ))
        .get();
    if (!mounted) return;
    setState(() {
      stockItems = stock;
      lines
        ..clear()
        ..addAll([
          for (final e in existing)
            _DraftLine(
              stockItemId: e.stockItemId ?? '',
              placeholderName: e.placeholderName,
              placeholderUnit: e.placeholderUnit,
              qty: e.qtyInBaseUnit,
            ),
        ]);
      if (lines.isEmpty) {
        lines.add(_DraftLine(stockItemId: stock.isEmpty ? '' : stock.first.id, qty: 1));
      }
      loading = false;
    });
  }

  Future<void> _save() async {
    final app = context.read<AppState>();
    setState(() => saving = true);
    try {
      await app.inventory.setRecipe(
        session: app.session!,
        sellableProductId: widget.sellable.id,
        lines: [
          for (final l in lines)
            if (l.qty > 0 &&
                (l.stockItemId.isNotEmpty ||
                    (l.placeholderName?.trim().isNotEmpty ?? false)))
              RecipeLine(
                stockItemId:
                    l.stockItemId.isEmpty ? null : l.stockItemId,
                placeholderName: l.stockItemId.isEmpty ? l.placeholderName : null,
                placeholderUnit: l.stockItemId.isEmpty
                    ? (l.placeholderUnit ?? 'piece')
                    : null,
                qtyInBaseUnit: l.qty,
              ),
        ],
      );
      app.flashOk(app.s.saveRecipe);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      app.flashError(e.toString());
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: loading
          ? const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${s.recipe} — ${s.productName(widget.sellable.nameSi, widget.sellable.nameEn)}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 14),
                  for (var i = 0; i < lines.length; i++) ...[
                    if (lines[i].stockItemId.isEmpty) ...[
                      TextFormField(
                        initialValue: lines[i].placeholderName ?? '',
                        decoration: InputDecoration(
                          labelText: s.isSi ? 'අමුද්‍රව්‍ය නම' : 'Ingredient name',
                        ),
                        onChanged: (v) => lines[i].placeholderName = v,
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: DropdownButtonFormField<String>(
                            // ignore: deprecated_member_use
                            value: lines[i].stockItemId.isEmpty
                                ? null
                                : lines[i].stockItemId,
                            decoration: InputDecoration(labelText: s.addIngredient),
                            items: [
                              for (final p in stockItems)
                                DropdownMenuItem(
                                  value: p.id,
                                  child: Text(
                                    '${s.productName(p.nameSi, p.nameEn)} (${p.baseUnit})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() {
                              lines[i].stockItemId = v ?? '';
                              if (v != null && v.isNotEmpty) {
                                lines[i].placeholderName = null;
                              }
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            initialValue: '${lines[i].qty}',
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: () {
                                if (lines[i].stockItemId.isEmpty) {
                                  return '${s.isSi ? 'ප්‍රමාණය' : 'Qty'} (${lines[i].placeholderUnit ?? 'piece'})';
                                }
                                final p = stockItems.cast<Product?>().firstWhere(
                                      (x) => x?.id == lines[i].stockItemId,
                                      orElse: () => null,
                                    );
                                final unit = p?.baseUnit ?? p?.stockUnit ?? '';
                                return '${s.isSi ? 'ප්‍රමාණය' : 'Qty'} ($unit)';
                              }(),
                            ),
                            onChanged: (v) => lines[i].qty = int.tryParse(v.trim()) ?? 0,
                          ),
                        ),
                        IconButton(
                          onPressed: lines.length <= 1
                              ? null
                              : () => setState(() => lines.removeAt(i)),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => setState(() {
                      lines.add(_DraftLine(
                        stockItemId: stockItems.isEmpty ? '' : stockItems.first.id,
                        qty: 1,
                      ));
                    }),
                    icon: const Icon(Icons.add),
                    label: Text(s.addIngredient),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => setState(() {
                      lines.add(_DraftLine(
                        stockItemId: '',
                        placeholderName: s.isSi ? 'නව අමුද්‍රව්‍ය' : 'New ingredient',
                        placeholderUnit: 'piece',
                        qty: 1,
                      ));
                    }),
                    icon: const Icon(Icons.help_outline),
                    label: Text(s.isSi ? 'නොවිසඳූ අමුද්‍රව්‍ය' : 'Unresolved ingredient'),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: saving ? null : _save,
                    child: Text(s.saveRecipe),
                  ),
                  TextButton(
                    onPressed: saving ? null : () => Navigator.pop(context, false),
                    child: Text(s.cancel),
                  ),
                ],
              ),
            ),
    );
  }
}

class _DraftLine {
  String stockItemId;
  String? placeholderName;
  String? placeholderUnit;
  int qty;
  _DraftLine({
    required this.stockItemId,
    required this.qty,
    this.placeholderName,
    this.placeholderUnit,
  });
}
