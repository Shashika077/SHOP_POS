import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../app_state.dart';
import '../../../core/colombo_time.dart';
import '../../../core/money.dart';
import '../../../core/product_icons.dart';
import '../../../core/stock_math.dart';
import '../../../data/db/app_database.dart';
import '../../../l10n/app_strings.dart';
import '../../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/image_pick_actions.dart';
import '../../widgets/pack_quantity_fields.dart';
import '../../widgets/webcam_barcode_sheet.dart';
import 'recipe_fields.dart';

/// Open a stock record, a selling item, or an additional size of an existing item.
Future<String?> editItem(BuildContext context, {
  Product? existing, bool stock = false, bool variant = false,
}) async {
  final app = context.read<AppState>();
  final isStock = existing != null ? !existing.isSellable : stock;
  if (isStock && app.session?.isOwner != true) return null;
  final id = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ItemEditor(existing: existing, stock: isStock, variant: variant),
  );
  if (id != null && context.mounted) {
    final message = existing == null || variant ? app.s.itemAdded : app.s.itemUpdated;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
  }
  return id;
}

class _ItemEditor extends StatefulWidget {
  final Product? existing;
  final bool stock;
  final bool variant;
  const _ItemEditor({this.existing, required this.stock, required this.variant});

  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  final name = TextEditingController();
  final secondName = TextEditingController();
  final barcode = TextEditingController();
  final price = TextEditingController();
  final cost = TextEditingController();
  final scoop = TextEditingController(text: '60');
  final flavour = TextEditingController();
  final size = TextEditingController();
  final draft = RecipeDraft();
  late final bool primarySi;
  late String category;
  late String baseUnit;
  late String imageKey;
  late bool active;
  String? photo;
  DateTime? expiry;
  PackQuantity? opening = const PackQuantity(packs: 0, unitsPerPack: 1);
  int unitsPerPack = 1;
  bool loading = true;
  bool saving = false;
  String? error;
  bool get editing => widget.existing != null && !widget.variant;
  bool get isScoop => widget.stock && category == 'ice_cream' && baseUnit == 'g';

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    primarySi = context.read<AppState>().s.isSi;
    if (editing) {
      name.text = primarySi ? p!.nameSi : p!.nameEn;
      if (p.nameEn != p.nameSi) secondName.text = primarySi ? p.nameEn : p.nameSi;
    }
    category = p?.category ?? (widget.stock ? 'ingredient' : 'other');
    baseUnit = p?.baseUnit ?? 'piece';
    imageKey = p?.imageKey ?? 'bag';
    active = p?.isActive ?? true;
    photo = p?.photoPath;
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final p = widget.existing;
    if (!widget.stock) await draft.load(app, p);
    if (p != null) {
      final pack = await app.catalog.defaultPack(p.id);
      final cfg = isScoop ? await app.catalog.scoopConfig(p.id) : null;
      if (!mounted) return;
      unitsPerPack = pack?.unitsPerPack ?? 1;
      barcode.text = pack?.barcode ?? '';
      if (pack != null && !widget.stock && editing) {
        price.text = Money(pack.sellingPriceCents).changeRupees;
      }
      if (cfg != null) scoop.text = '${cfg.scoopGrams}';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  void dispose() {
    for (final c in [name, secondName, barcode, price, cost, scoop, flavour, size]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _scan() async {
    final s = context.read<AppState>().s;
    final code = await showWebcamBarcodeSheet(context, title: s.scanWithWebcam, hint: s.scanHintWebcam);
    if (code != null && mounted) barcode.text = code.trim();
  }

  Future<void> _pickPhoto() async {
    final path = await pickShopOrProductImage(context);
    if (path != null && mounted) setState(() => photo = path);
  }

  Future<void> _chooseExpiry() async {
    final today = DateUtils.dateOnly(ColomboTime.now());
    final date = await showDatePicker(context: context, initialDate: expiry ?? today,
      firstDate: today, lastDate: DateTime(today.year + 30));
    if (date != null && mounted) setState(() => expiry = date);
  }

  String? _validate(AppStrings s) {
    if (name.text.trim().isEmpty) {
      return s.isSi ? 'නම ඇතුළත් කරන්න.' : 'Enter an item name.';
    }
    if (!widget.stock) {
      if ((Money.tryAmount(price.text)?.cents ?? 0) <= 0) return s.checkPrice;
      if (editing && !active) return null;
      return draft.validate(s);
    }
    if (isScoop && parseStockAmount(scoop.text, 'g') == null) {
      return s.isSi ? 'ස්කූප් එකක ග්‍රෑම් ගණන ඇතුළත් කරන්න.' : 'Enter the grams in one scoop.';
    }
    if (editing) return null;
    if (opening == null) {
      return s.isSi ? 'පැකට් ගණන හා ප්‍රමාණය පරීක්ෂා කරන්න.' : 'Check the pack count and pack size.';
    }
    if (cost.text.trim().isNotEmpty && Money.tryAmount(cost.text) == null) {
      return s.isSi ? 'මුළු වියදම පරීක්ෂා කරන්න.' : 'Check the total purchase cost.';
    }
    if (opening!.total == 0 && (cost.text.trim().isNotEmpty || expiry != null)) {
      return s.isSi ? 'පළමුව පැකට් ගණන ඇතුළත් කරන්න.' : 'Enter a pack count before adding a cost or expiry date.';
    }
    return null;
  }

  Future<void> _save() async {
    if (saving || loading) return;
    FocusScope.of(context).unfocus();
    final app = context.read<AppState>();
    final s = app.s;
    final session = app.session!;
    final issue = _validate(s);
    if (issue != null) {
      setState(() => error = issue);
      return;
    }
    setState(() { saving = true; error = null; });
    final main = name.text.trim();
    final second = secondName.text.trim().isEmpty ? main : secondName.text.trim();
    final en = primarySi ? second : main;
    final si = primarySi ? main : second;
    final cents = Money.tryAmount(price.text)?.cents;
    final code = barcode.text.trim();
    final scoopGrams = isScoop ? int.parse(scoop.text.trim()) : null;
    try {
      final String id;
      if (widget.variant) {
        id = await app.db.transaction(() async {
          final productId = widget.existing!.id;
          final id = await app.catalog.createVariant(
            session: session, sellableProductId: productId, nameEn: en, nameSi: si,
            sellingPriceCents: cents!,
            flavourLabel: flavour.text.trim(), sizeLabel: size.text.trim(),
          );
          await app.inventory.setRecipe(session: session, sellableProductId: productId,
              variantId: id, lines: draft.lines!);
          return id;
        });
      } else if (editing) {
        final p = widget.existing!;
        id = p.id;
        await app.catalog.updateProduct(
          session: session, productId: id, nameEn: en, nameSi: si,
          category: category, imageKey: imageKey, isActive: active,
          sellingPriceCents: cents, barcode: code, scoopGrams: scoopGrams,
          photoSourcePath: photo == p.photoPath ? null : photo,
          clearPhoto: photo == null && p.photoPath != null,
          recipe: widget.stock || !active ? null : draft.lines,
        );
      } else if (widget.stock) {
        id = await app.catalog.createStockItem(
          session: session, nameEn: en, nameSi: si, category: category,
          baseUnit: baseUnit, imageKey: imageKey, photoSourcePath: photo,
          unitsPerPack: opening!.unitsPerPack, openingQty: opening!.total,
          openingCostCents: Money.tryAmount(cost.text)?.cents ?? 0,
          expiryDate: expiry, reorderLevel: StockMath.reorderLevel(baseUnit),
          scoopGrams: scoopGrams, barcode: code.isEmpty ? null : code,
        );
      } else {
        id = await app.catalog.createSellableItem(
          session: session, nameEn: en, nameSi: si, category: category,
          stockUnit: 'piece', sellingPriceCents: cents!, imageKey: imageKey,
          photoSourcePath: photo, barcode: code.isEmpty ? null : code,
          recipe: draft.lines!,
        );
      }
      if (mounted) Navigator.pop(context, id);
    } on AuthException catch (e) {
      if (mounted) setState(() { error = s.isSi ? e.messageSi : e.messageEn; saving = false; });
    } catch (e, stack) {
      debugPrint('Saving item failed: $e\n$stack');
      if (mounted) {
        setState(() {
          error = s.isSi ? 'සුරැකීමට නොහැකි විය. නැවත උත්සාහ කරන්න.' : 'Could not save this item. Please try again.';
          saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final mobile = MediaQuery.sizeOf(context).width < 650;
    final title = widget.variant ? (s.isSi ? 'නව විකල්පයක්' : 'Add a variant') :
        editing ? s.editItem : widget.stock ? s.newStockItem : s.newSellingItem;
    final body = PopScope(
      canPop: !saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(mobile ? 16 : 26, mobile ? 6 : 16, 12, mobile ? 6 : 16),
            child: Row(children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
              IconButton(onPressed: saving ? null : () => Navigator.pop(context), tooltip: s.close,
                icon: const Icon(Icons.close_rounded)),
            ]),
          ),
          const Divider(),
          Expanded(
            child: loading ? const Center(child: CircularProgressIndicator()) :
            ColoredBox(
              color: AppTheme.background,
              child: LayoutBuilder(builder: (_, box) {
                final wide = box.maxWidth >= 820;
                final details = _card(_details(s));
                final form = widget.stock ? _openingStock(s) : RecipeFields(
                  draft: draft,
                  createStock: app.session?.isOwner == true
                    ? () => editItem(context, stock: true) : null,
                );
                final right = _card(form);
                return SingleChildScrollView(
                  padding: EdgeInsets.all(mobile ? 12 : 20),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  child: wide
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(flex: 9, child: details),
                        const SizedBox(width: 16),
                        Expanded(flex: 11, child: right),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [details, const SizedBox(height: 12), right]),
                );
              }),
            ),
          ),
          const Divider(),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: mobile ? 12 : 24, vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(error!, semanticsLabel: error, style: const TextStyle(
                    color: AppTheme.berry, fontWeight: FontWeight.w600)),
                ),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: Text(s.cancel)),
                const SizedBox(width: 12),
                Flexible(
                  child: FilledButton.icon(
                    key: const ValueKey('save-item'),
                    onPressed: saving || loading ? null : _save,
                    icon: saving ? const SizedBox.square(dimension: 18,child: CircularProgressIndicator(strokeWidth: 2)) :
                      const Icon(Icons.check_rounded),
                    label: Text(s.save),
                  ),
                ),
              ]),
            ]),
          ),
        ],
      ),
    );
    if (mobile) return Dialog.fullscreen(child: SafeArea(child: body));
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1020, maxHeight: 740), child: body),
    );
  }

  Widget _card(Widget child) => Card(
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );

  Widget _details(AppStrings s) {
    final si = s.isSi;
    final categories = <String>{
      ...StockMath.defaultCategories.where((c) => widget.stock || !{'ingredient','packaging','dairy','toppings','fruit'}.contains(c)),
      'other', category,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        widget.variant
            ? s.productName(widget.existing!.nameSi, widget.existing!.nameEn)
            : widget.stock
                ? (si ? '1. තොග අයිතමය' : '1. Inventory item')
                : (si ? '1. විකුණුම් අයිතමය' : '1. Selling item'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 18),
      TextField(
        key: const ValueKey('item-name'), controller: name, textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: s.itemName,
          hintText: widget.variant ? (si ? 'විශාල' : 'Large')
            : widget.stock ? (si ? 'වැනිලා අයිස්ක්‍රීම්' : 'Vanilla ice cream')
            : (si ? 'වැනිලා කෝන්' : 'Vanilla cone'),
        ),
      ),
      if (!widget.stock) ...[
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('item-price'), controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: s.sellingPrice, hintText: '150.00'),
        ),
      ],
      if (!widget.variant) ...[
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          key: const ValueKey('item-category'),
          initialValue: category, isExpanded: true,
          decoration: InputDecoration(labelText: s.category),
          items: [for (final c in categories) DropdownMenuItem(value: c, child: Text(s.categoryName(c)))],
          onChanged: draft.chooseFlavour ? null : (v) {
            if (v == null) return;
            setState(() {
              if (imageKey == ProductIcons.byKey(null, category: category).key) {
                imageKey = ProductIcons.byKey(null, category: v).key;
              }
              category = v;
            });
          },
        ),
      ],
      if (editing) SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero, title: Text(s.itemActive),
        value: active, onChanged: (v) => setState(() => active = v),
      ),
      const SizedBox(height: 6),
      ExpansionTile(
        tilePadding: EdgeInsets.zero, childrenPadding: const EdgeInsets.only(top: 8),
        shape: const Border(), collapsedShape: const Border(),
        title: Text(widget.variant ? (si ? 'තවත් විස්තර' : 'More details') :
            (si ? 'ඡායාරූපය, කේතය සහ තවත්' : 'Photo, barcode and more'),
            style: const TextStyle(fontSize: 14,fontWeight: FontWeight.w600)),
        children: [
          TextField(controller: secondName, decoration: InputDecoration(labelText: primarySi ? s.nameEn : s.nameSi)),
          const SizedBox(height: 14),
          if (widget.variant) ...[
            TextField(controller: flavour, decoration: InputDecoration(labelText: si ? 'රසය' : 'Flavour')),
            const SizedBox(height: 14),
            TextField(controller: size, decoration: InputDecoration(labelText: si ? 'ප්‍රමාණය' : 'Size')),
          ] else ...[
            TextField(controller: barcode, decoration: InputDecoration(
              labelText: s.barcodeOptional,
              suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner_rounded), tooltip: s.scanWithWebcam, onPressed: _scan),
            )),
            const SizedBox(height: 14),
            if (photo != null) LocalImagePreview(path: photo, height: 108, fallback: Text(s.keepingIcon)),
            Wrap(spacing: 8, children: [
              TextButton.icon(onPressed: _pickPhoto, icon: const Icon(Icons.add_a_photo_outlined),
                label: Text(photo == null ? s.chooseImage : s.replacePhoto)),
              if (photo != null) TextButton(onPressed: () => setState(() => photo = null), child: Text(s.removePhoto)),
            ]),
            Text(s.pickIcon, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(spacing: 6,runSpacing: 6,children: [
              for (final option in ProductIcons.options) IconButton(
                isSelected: imageKey == option.key,
                tooltip: si ? option.labelSi : option.labelEn, icon: Icon(option.icon),
                style: IconButton.styleFrom(
                  foregroundColor: option.color, backgroundColor: option.tint,
                  side: imageKey == option.key ? BorderSide(width: 2, color: option.color) : null,
                ),
                onPressed: () => setState(() => imageKey = option.key),
              ),
            ]),
          ],
        ],
      ),
    ]);
  }

  Widget _openingStock(AppStrings s) {
    final si = s.isSi;
    final labels = {
      'piece': si ? 'කැබලි' : 'Pieces',
      'ml': si ? 'පරිමාව (L / ml)' : 'Volume (L / ml)',
      'g': si ? 'බර (kg / g)' : 'Weight (kg / g)',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(editing ? s.stockUnit : s.openingQty, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 16),
      if (editing) ...[
        Text(labels[baseUnit] ?? baseUnit, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(si ? 'නව තොග ලැබීම් සඳහා තොග පිටුව භාවිත කරන්න.'
          : 'Use Receive stock to add a delivery.'),
        Text('${si ? 'එක් පැකට්ටුවක' : 'Pack size'} · ${stockQuantityLabel(unitsPerPack, baseUnit, si)}'),
      ] else ...[
        DropdownButtonFormField<String>(
          key: const ValueKey('stock-unit'), initialValue: baseUnit, isExpanded: true,
          decoration: InputDecoration(labelText: si ? 'මනින ආකාරය' : 'How do you measure it?'),
          items: [for (final u in labels.entries) DropdownMenuItem(value: u.key, child: Text(u.value))],
          onChanged: (v) {
            if (v == null || v == baseUnit) return;
            setState(() {
              baseUnit = v;
              opening = PackQuantity(packs: 0, unitsPerPack: v == 'piece' ? 1 : 1000);
            });
          },
        ),
        const SizedBox(height: 16),
        PackQuantityFields(
          baseUnit: baseUnit, initialPacks: 0, allowZero: true,
          initialUnitsPerPack: baseUnit == 'piece' ? 1 : 1000,
          onChanged: (value) => opening = value,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: cost, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: si ? 'මුළු වියදම Rs (විකල්ප)' : 'Total cost in Rs (optional)'),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Flexible(child: TextButton.icon(
            onPressed: _chooseExpiry, icon: const Icon(Icons.event_outlined),
            label: Text(expiry == null ? (si ? 'කල් ඉකුත් වන දිනය' : 'Add expiry date') :
              '${si ? 'කල් ඉකුත් වීම' : 'Expires'} ${ColomboTime.businessDate(expiry)}'),
          )),
          if (expiry != null) IconButton(
            tooltip: s.clearCart, onPressed: () => setState(() => expiry = null),
            icon: const Icon(Icons.close),
          ),
        ]),
      ],
      if (isScoop) ...[
        const SizedBox(height: 12),
        TextField(controller: scoop, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: s.scoopGrams)),
      ],
    ]);
  }
}
