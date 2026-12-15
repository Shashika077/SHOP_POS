import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../app_state.dart';
import '../../core/barcode_util.dart';
import '../../core/money.dart';
import '../../core/product_icons.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/auth_service.dart';
import '../../services/inventory_service.dart';
import '../../services/sales_service.dart';
import '../theme/app_theme.dart';
import '../widgets/product_tile.dart';
import '../widgets/webcam_barcode_sheet.dart';

class _SaleOption {
  final ProductVariant? variant;
  final Product? flavour;
  final int scoopCount;
  final SellableAvailability stock;

  const _SaleOption({
    this.variant,
    this.flavour,
    this.scoopCount = 0,
    required this.stock,
  });

  int? remaining(Map<String, int> reserved) =>
      stock.canSell ? stock.maxQuantityAfter(reserved) : 0;
}

class SellScreen extends StatefulWidget {
  const SellScreen({super.key});
  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  List<Product> products = [];
  List<Product> flavours = [];
  Map<String, Pack> packs = {};
  Map<String, List<_SaleOption>> _options = {};
  Future<void> _edits = Future.value();
  final _search = TextEditingController();
  String _category = 'all';
  bool _loading = true;
  bool _checkingOut = false;
  String? _loadError;

  /// Kept across failed checkout retries for the same cart attempt.
  String? _pendingSaleId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final db = app.db;
      final ps = await app.inventory.listSellables();
      final allPacks =
          await (db.select(db.packs)..where(
                (p) => p.isDefaultSell.equals(true) & p.isActive.equals(true),
              ))
              .get();
      final flavourRows = (await app.catalog.listFlavours())
          .where((p) => p.baseUnit == 'g')
          .toList();
      final variants = await (db.select(
        db.productVariants,
      )..where((v) => v.isActive.equals(true))).get();
      final options = <String, List<_SaleOption>>{};
      for (final p in ps) {
        if (!mounted) return;
        final legacy = await app.inventory.usesLegacyScoops(p);
        final scoops = p.sku == 'scoop_double' ? 2 : 1;
        options[p.id] = [
          if (legacy)
            for (final f in flavourRows)
              _SaleOption(
                flavour: f,
                scoopCount: scoops,
                stock: await app.inventory.sellableStatus(
                  product: p,
                  flavourProductIds: [f.id],
                  scoopCount: scoops,
                ),
              )
          else
            _SaleOption(stock: await app.inventory.sellableStatus(product: p)),
          for (final v in variants)
            // The original single scoop includes a duplicate vanilla default.
            if (v.sellableProductId == p.id &&
                !(p.sku == 'scoop_single' && v.isDefault))
              _SaleOption(
                variant: v,
                stock: await app.inventory.sellableStatus(
                  product: p,
                  variantId: v.id,
                ),
              ),
        ];
      }
      if (!mounted) return;
      setState(() {
        products = ps;
        packs = {for (final p in allPacks) p.productId: p};
        flavours = flavourRows;
        _options = options;
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  // This is a preview only. Adding and paying both validate against live stock.
  Map<String, int> _reserved(List<CartItem> cart) {
    final reserved = <String, int>{};
    for (final line in cart) {
      final options = _options[line.product.id];
      if (options == null) continue;
      final choice = options
          .where(
            (o) =>
                o.variant?.id == line.variant?.id &&
                o.flavour?.id == line.flavourProductIds.firstOrNull,
          )
          .firstOrNull;
      if (choice == null) continue;
      for (final e in choice.stock.requiredByItem.entries) {
        reserved[e.key] = (reserved[e.key] ?? 0) + e.value * line.quantity;
      }
    }
    return reserved;
  }

  // A second tap or USB scan must see the first addition, even on a slow device.
  void _edit(Future<void> Function(AppState app) action) {
    if (_checkingOut) return;
    _edits = _edits.then((_) async {
      if (!mounted) return;
      final app = context.read<AppState>();
      try {
        await action(app);
      } catch (e) {
        if (mounted) app.flashError(_error(e, app.s));
      }
    });
  }

  String _error(Object e, AppStrings s) =>
      e is AuthException && s.isSi ? e.messageSi : e.toString();

  Future<bool> _canSell(AppState app, List<CartItem> cart) async {
    final status = await app.sales.validateCart(cart);
    if (!mounted) return false;
    if (status.canSell) return true;
    final messages = app.s.isSi ? status.detailsSi : status.detailsEn;
    app.flashError(
      messages.isNotEmpty
          ? messages.join('\n')
          : (app.s.isSi ? 'විකිණීමට නොහැක' : 'Item unavailable'),
    );
    return false;
  }

  Future<void> _addOne(
    AppState app,
    CartItem item, {
    bool scanned = false,
  }) async {
    final extra = CartItem(
      product: item.product,
      pack: item.pack,
      variant: item.variant,
      flavourProductIds: item.flavourProductIds,
      scoopCount: item.scoopCount,
    );
    if (!await _canSell(app, [...app.cart, extra])) return;
    final existing = app.cart
        .where(
          (line) =>
              line.product.id == item.product.id &&
              line.variant?.id == item.variant?.id &&
              line.pack?.id == item.pack?.id &&
              line.scoopCount == item.scoopCount &&
              listEquals(line.flavourProductIds, item.flavourProductIds),
        )
        .firstOrNull;
    _pendingSaleId = null;
    if (existing == null) {
      app.addToCart(extra);
    } else {
      app.updateCartQuantity(existing, existing.quantity + 1);
    }
    if (scanned) {
      final p = item.product;
      app.flashOk(app.s.scannedAdded(app.s.productName(p.nameSi, p.nameEn)));
    } else if (app.lastError != null || app.lastSuccess != null) {
      app.flashOk('');
    }
  }

  void _changeQuantity(CartItem line, int delta) => _edit((app) async {
    if (!app.cart.contains(line)) return;
    if (delta > 0) {
      await _addOne(app, line);
    } else {
      _pendingSaleId = null;
      app.updateCartQuantity(line, line.quantity - 1);
      app.flashOk('');
    }
  });

  void _clearCart() => _edit((app) async {
    _pendingSaleId = null;
    app.clearCart();
    app.flashOk('');
  });

  Future<void> _onProduct(Product p, {Pack? scannedPack}) async {
    final app = context.read<AppState>();
    final pack = scannedPack ?? packs[p.id];
    if (pack == null || pack.sellingPriceCents <= 0) {
      app.flashError(app.s.noPrice);
      return;
    }
    final options = _options[p.id] ?? [];
    if (options.isEmpty) {
      app.flashError(
        app.s.isSi
            ? 'අයිස්ක්‍රීම් රසයක් එක් කරන්න'
            : 'Ask the owner to add an ice cream flavour.',
      );
      return;
    }
    final choice = options.length == 1 && options.first.flavour == null
        ? options.first
        : await _pickOption(p, pack, options);
    if (!mounted || choice == null) return;
    await _addOne(
      app,
      CartItem(
        product: p,
        pack: pack,
        variant: choice.variant,
        flavourProductIds: [if (choice.flavour != null) choice.flavour!.id],
        scoopCount: choice.scoopCount,
      ),
      scanned: scannedPack != null,
    );
  }

  Future<void> _scanWithWebcam() async {
    final app = context.read<AppState>();
    final s = app.s;
    final code = await showWebcamBarcodeSheet(
      context,
      title: s.scanToSell,
      hint: s.scanHintWebcam,
    );
    if (code == null || !mounted) return;
    _edit((_) => _sellByCode(code));
  }

  Future<void> _sellByCode(String raw) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (!BarcodeUtil.looksLikeProductCode(raw)) {
      app.flashError(s.paymentOrUnknown);
      return;
    }
    final pack = await app.stock.findPackByBarcode(raw);
    if (!mounted) return;
    if (pack == null &&
        products.any(
          (p) => '${p.nameEn} ${p.nameSi}'.toLowerCase().contains(
            raw.toLowerCase(),
          ),
        )) {
      return;
    }
    if (_search.text.trim() == raw) setState(_search.clear);
    final product = products.where((p) => p.id == pack?.productId).firstOrNull;
    if (pack == null || !pack.isActive || product == null) {
      app.flashError(s.scannedUnknown);
      return;
    }
    await _onProduct(product, scannedPack: pack);
  }

  Future<_SaleOption?> _pickOption(
    Product p,
    Pack pack,
    List<_SaleOption> options,
  ) {
    final app = context.read<AppState>();
    final s = app.s;
    final reserved = _reserved(app.cart);
    return showDialog<_SaleOption>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          options.every((o) => o.flavour != null)
              ? s.pickFlavour
              : s.productName(p.nameSi, p.nameEn),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        content: SizedBox(
          width: 380,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: options.length,
            itemBuilder: (_, i) {
              final option = options[i];
              final f = option.flavour;
              final v = option.variant;
              final visual = ProductIcons.byKey(
                f?.imageKey ?? p.imageKey,
                category: p.category,
              );
              final remaining = option.remaining(reserved);
              final amount = Money(
                v?.sellingPriceCents ?? pack.sellingPriceCents,
              );
              return ListTile(
                leading: Icon(visual.icon, color: visual.color),
                title: Text(
                  f != null
                      ? s.productName(f.nameSi, f.nameEn)
                      : v != null
                      ? s.productName(v.nameSi, v.nameEn)
                      : (s.isSi ? 'සාමාන්‍ය' : 'Regular'),
                ),
                subtitle: Text(
                  remaining == null
                      ? amount.lkrLabel
                      : '${amount.lkrLabel} · ${_stockLabel(option, remaining, s)}',
                  style: TextStyle(
                    color: remaining == 0 ? AppTheme.berry : AppTheme.muted,
                  ),
                ),
                trailing: Icon(
                  remaining == 0
                      ? Icons.info_outline
                      : Icons.add_circle_outline,
                ),
                onTap: () => Navigator.pop(ctx, option),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
        ],
      ),
    );
  }

  String _stockLabel(_SaleOption option, int remaining, AppStrings s) {
    if (option.stock.status == SellableAvailabilityStatus.missingIngredient) {
      return s.needsRecipe;
    }
    if (remaining == 0) {
      if (option.stock.canSell) {
        return s.isSi ? 'සියල්ල කරත්තයේ' : 'All in cart';
      }
      return s.isSi ? 'තොග අවසන්' : 'Sold out';
    }
    return s.stockAvailable('$remaining');
  }

  Future<void> _checkout() async {
    if (_checkingOut) return;
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session == null || app.openShift == null) {
      app.flashError(s.noShift);
      return;
    }
    setState(() => _checkingOut = true);
    try {
      await _edits;
      if (!mounted || app.cart.isEmpty) return;
      if (_pendingSaleId == null && !await _canSell(app, app.cart)) return;
      if (!mounted) return;
      final tendered = await showDialog<int>(
        context: context,
        builder: (ctx) => _PayDialog(total: app.sales.totalOf(app.cart)),
      );
      if (tendered == null || !mounted) return;
      _pendingSaleId ??= const Uuid().v4();
      final changeCents = tendered - app.sales.totalOf(app.cart).cents;
      final sale = await app.sales.checkout(
        session: app.session!,
        shiftId: app.openShift!.id,
        items: List.of(app.cart),
        paymentType: 'cash',
        tenderedCents: tendered,
        forcedSaleId: _pendingSaleId,
      );
      _pendingSaleId = null;
      app.clearCart();
      app.rememberSale(sale.id);
      if (mounted) await _load();
      final synced = await app.syncNow();
      if (!synced) {
        app.flashOk(s.saleSavedOffline);
      } else {
        app.flashOk(s.saleOk(sale.billNumber));
      }
      if (!mounted) return;
      final action = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _SaleCompleteDialog(
          billNumber: sale.billNumber,
          totalCents: sale.totalCents,
          changeCents: changeCents,
          offline: !synced,
        ),
      );
      if (!mounted) return;
      if (action == 'reprint' || action == 'last') {
        try {
          await app.receipts.previewPdf(sale.id, isSi: s.isSi);
        } catch (e) {
          app.flashError(e.toString());
        }
      }
    } catch (e) {
      app.flashError(_error(e, s));
    } finally {
      if (mounted) setState(() => _checkingOut = false);
    }
  }

  Future<void> _showLastReceipt() async {
    final app = context.read<AppState>();
    final s = app.s;
    final id = app.lastSaleId;
    if (id == null) {
      app.flashError(s.noLastReceipt);
      return;
    }
    try {
      await app.receipts.previewPdf(id, isSi: s.isSi);
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  Future<void> _showCart() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.76,
        child: _OrderPanel(
          flavours: flavours,
          busy: _checkingOut,
          onCheckout: () {
            Navigator.pop(ctx);
            _checkout();
          },
          onClearCart: _clearCart,
          onChange: _changeQuantity,
          inSheet: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 840 && constraints.maxHeight >= 440;
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        return Column(
          children: [
            if (!keyboardOpen &&
                (app.lastSuccess?.isNotEmpty == true ||
                    app.lastError?.isNotEmpty == true))
              _Notice(
                text: app.lastError?.isNotEmpty == true
                    ? app.lastError!
                    : app.lastSuccess!,
                error: app.lastError?.isNotEmpty == true,
                onClose: () => app.lastError?.isNotEmpty == true
                    ? app.flashError('')
                    : app.flashOk(''),
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _catalogue(app)),
                  if (wide)
                    Container(
                      width: 350,
                      margin: const EdgeInsets.fromLTRB(0, 24, 24, 24),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: _OrderPanel(
                        flavours: flavours,
                        busy: _checkingOut,
                        onCheckout: _checkout,
                        onClearCart: _clearCart,
                        onChange: _changeQuantity,
                      ),
                    ),
                ],
              ),
            ),
            if (!wide && !keyboardOpen)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: AppTheme.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: _checkingOut ? null : _showCart,
                          icon: const Icon(Icons.shopping_bag_outlined),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          label: Text(
                            '${s.isSi ? 'කරත්තය' : 'Cart'} (${app.cart.fold<int>(0, (n, item) => n + item.quantity)})\n${app.sales.totalOf(app.cart).lkrLabel}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: app.cart.isEmpty || _checkingOut
                              ? null
                              : _checkout,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(Icons.payments_outlined, size: 20),
                          label: Text(s.pay),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _catalogue(AppState app) {
    final s = app.s;
    final reserved = _reserved(app.cart);
    final quantities = <String, int>{};
    for (final item in app.cart) {
      final id = item.product.id;
      quantities[id] = (quantities[id] ?? 0) + item.quantity;
    }
    final query = _search.text.trim().toLowerCase();
    final filtered = products
        .where(
          (p) =>
              (_category == 'all' || p.category == _category) &&
              '${p.nameEn} ${p.nameSi} ${p.sku}'.toLowerCase().contains(query),
        )
        .toList();
    final categories = ['all', ...products.map((p) => p.category).toSet()];
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        final inset = compact ? 12.0 : 24.0;
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final minWidth = compact ? 148.0 : 170.0;
        final columns =
            ((constraints.maxWidth - inset * 2 + 12) /
                    (minWidth * textScale.clamp(1.0, 1.5)))
                .floor()
                .clamp(1, 6);
        final chips = [
          for (final category in categories)
            ChoiceChip(
              showCheckmark: false,
              avatar: Icon(
                _categoryIcon(category),
                size: 18,
                color: _category == category ? Colors.white : AppTheme.muted,
              ),
              label: Text(_categoryLabel(category, s)),
              selected: _category == category,
              selectedColor: AppTheme.ink,
              labelStyle: TextStyle(
                color: _category == category ? Colors.white : AppTheme.ink,
                fontWeight: FontWeight.w600,
              ),
              side: BorderSide(
                color: _category == category ? AppTheme.ink : AppTheme.border,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              onSelected: (_) => setState(() => _category = category),
            ),
        ];
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, compact ? 8 : 16, inset, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.isSi ? 'නව ඇණවුමක්' : 'New sale',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _checkingOut ? null : _showLastReceipt,
                          icon: const Icon(
                            Icons.receipt_long_outlined,
                            size: 19,
                          ),
                          label: Text(s.lastReceipt),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() {}),
                            textInputAction: TextInputAction.search,
                            onSubmitted: (value) {
                              final text = value.trim();
                              if (text.isEmpty || text.contains(' ')) return;
                              _edit((_) => _sellByCode(text));
                            },
                            decoration: InputDecoration(
                              hintText: compact
                                  ? (s.isSi ? 'භාණ්ඩ සොයන්න' : 'Search items')
                                  : (s.isSi
                                        ? 'භාණ්ඩ සොයන්න හෝ කේතය ඇතුළත් කරන්න'
                                        : 'Search items or enter a barcode'),
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                color: AppTheme.muted,
                              ),
                              suffixIcon: query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: s.isSi
                                          ? 'සෙවීම මකන්න'
                                          : 'Clear search',
                                      onPressed: () => setState(_search.clear),
                                      icon: const Icon(Icons.close_rounded),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.tonalIcon(
                          onPressed: _checkingOut || _loading
                              ? null
                              : _scanWithWebcam,
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: Text(s.isSi ? 'ස්කෑන්' : 'Scan'),
                          style: FilledButton.styleFrom(
                            foregroundColor: AppTheme.berry,
                            backgroundColor: AppTheme.berry.withValues(
                              alpha: .09,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            minimumSize: const Size(48, 54),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (compact)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(spacing: 8, children: chips),
                      )
                    else
                      Wrap(spacing: 8, children: chips),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_loadError != null || filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.search_off_rounded,
                        size: 42,
                        color: AppTheme.muted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _loadError ??
                            (s.isSi ? 'අයිතම හමු නොවීය' : 'No products found'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _loadError != null
                            ? _load
                            : () => setState(() {
                                _search.clear();
                                _category = 'all';
                              }),
                        child: Text(
                          _loadError != null
                              ? s.refresh
                              : s.isSi
                              ? 'සියල්ල පෙන්වන්න'
                              : 'Show all products',
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent:
                        (compact ? 212 : 232) +
                        ((textScale - 1).clamp(0, 3) * 150),
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final p = filtered[i];
                    final options = _options[p.id] ?? [];
                    final choices = options.where(
                      (o) => o.remaining(reserved) != 0,
                    );
                    final single = options.singleOrNull;
                    final remaining = single?.remaining(reserved);
                    final pack = packs[p.id];
                    final hasPrice = pack != null && pack.sellingPriceCents > 0;
                    return ProductTile(
                      product: p,
                      pack: hasPrice ? pack : null,
                      inCart: quantities[p.id] ?? 0,
                      unavailable: choices.isEmpty || !hasPrice,
                      stockLabel: options.isEmpty
                          ? (s.isSi ? 'රසයක් එක් කරන්න' : 'Add a flavour')
                          : single != null && remaining != null
                          ? _stockLabel(single, remaining, s)
                          : choices.isEmpty
                          ? (s.isSi ? 'තොග අවසන්' : 'Sold out')
                          : options.every((o) => o.flavour != null)
                          ? s.pickFlavour
                          : options.length > 1
                          ? (s.isSi ? 'විකල්ප තෝරන්න' : 'Choose option')
                          : (s.isSi ? 'ඇත' : 'Available'),
                      onTap: () => _edit((_) => _onProduct(p)),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

String _categoryLabel(String category, AppStrings s) => switch (category) {
  'all' => s.isSi ? 'සියලු අයිතම' : 'All items',
  _ => s.categoryName(category),
};
IconData _categoryIcon(String category) => switch (category) {
  'all' => Icons.grid_view_rounded,
  'ice_cream' => Icons.icecream_outlined,
  'juice' || 'drinks' => Icons.local_drink_outlined,
  'toffee' => Icons.cookie_outlined,
  'short_eat' => Icons.bakery_dining_outlined,
  _ => Icons.shopping_bag_outlined,
};

class _OrderPanel extends StatelessWidget {
  final List<Product> flavours;
  final bool busy;
  final VoidCallback onCheckout;
  final VoidCallback onClearCart;
  final void Function(CartItem, int) onChange;
  final bool inSheet;
  const _OrderPanel({
    required this.flavours,
    required this.busy,
    required this.onCheckout,
    required this.onClearCart,
    required this.onChange,
    this.inSheet = false,
  });

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final count = app.cart.fold<int>(0, (n, item) => n + item.quantity);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 12, 16),
          child: Row(
            children: [
              const Icon(Icons.receipt_long_outlined, color: AppTheme.berry),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.isSi ? 'වත්මන් ඇණවුම' : 'Current order',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: app.cart.isEmpty || busy ? null : onClearCart,
                child: Text(s.clearCart),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        if (inSheet && app.lastError?.isNotEmpty == true)
          _Notice(
            text: app.lastError!,
            error: true,
            onClose: () => app.flashError(''),
          ),
        Expanded(
          child: app.cart.isEmpty
              ? SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 48,
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: const BoxDecoration(
                            color: AppTheme.background,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.shopping_bag_outlined,
                            size: 36,
                            color: AppTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          s.emptyCart,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          s.isSi
                              ? 'ආරම්භ කිරීමට අයිතමයක් තෝරන්න.'
                              : 'Add a few favourites to get started.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppTheme.muted,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  itemCount: app.cart.length,
                  separatorBuilder: (_, _) =>
                      const Divider(color: AppTheme.border, height: 1),
                  itemBuilder: (_, index) {
                    final item = app.cart[index];
                    final variant = item.variant;
                    String? flavour;
                    if (item.flavourProductIds.isNotEmpty) {
                      final id = item.flavourProductIds.first;
                      for (final f in flavours) {
                        if (f.id == id) {
                          flavour = s.productName(f.nameSi, f.nameEn);
                          break;
                        }
                      }
                      flavour ??= id;
                    }
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.background,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  _categoryIcon(item.product.category),
                                  size: 22,
                                  color: AppTheme.berry,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.productName(
                                        item.product.nameSi,
                                        item.product.nameEn,
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      [
                                        if (variant != null)
                                          s.productName(
                                            variant.nameSi,
                                            variant.nameEn,
                                          ),
                                        ?flavour,
                                        Money(item.unitPriceCents).lkrLabel,
                                      ].join(' · '),
                                      style: const TextStyle(
                                        color: AppTheme.muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              _QuantityButton(
                                icon: item.quantity == 1
                                    ? Icons.delete_outline_rounded
                                    : Icons.remove_rounded,
                                tooltip: s.isSi
                                    ? 'අඩු කරන්න'
                                    : 'Decrease quantity',
                                onPressed: busy
                                    ? null
                                    : () => onChange(item, -1),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Text(
                                  '${item.quantity}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              _QuantityButton(
                                icon: Icons.add_rounded,
                                tooltip: s.isSi
                                    ? 'වැඩි කරන්න'
                                    : 'Increase quantity',
                                onPressed: busy
                                    ? null
                                    : () => onChange(item, 1),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  Money(item.lineTotalCents).lkrLabel,
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppTheme.border)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.isSi ? 'මුළු මුදල ($count)' : 'Total ($count items)',
                        style: const TextStyle(
                          color: AppTheme.muted,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        app.sales.totalOf(app.cart).lkrLabel,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: app.cart.isEmpty || busy ? null : onCheckout,
                  icon: Icon(
                    busy ? Icons.hourglass_top : Icons.payments_outlined,
                    size: 20,
                  ),
                  label: Text(s.pay),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _QuantityButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  const _QuantityButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });
  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    icon: Icon(icon, size: 18),
    style: IconButton.styleFrom(
      backgroundColor: AppTheme.background,
      foregroundColor: AppTheme.ink,
      minimumSize: const Size(46, 46),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

class _Notice extends StatelessWidget {
  final String text;
  final bool error;
  final VoidCallback onClose;
  const _Notice({
    required this.text,
    required this.error,
    required this.onClose,
  });
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: error ? const Color(0xFFFCECF0) : const Color(0xFFE5F4EF),
    padding: const EdgeInsets.only(left: 20, right: 8),
    child: Row(
      children: [
        Icon(
          error
              ? Icons.error_outline_rounded
              : Icons.check_circle_outline_rounded,
          color: error ? AppTheme.berry : AppTheme.mint,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 78),
            child: SingleChildScrollView(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  color: error ? AppTheme.berry : AppTheme.mint,
                ),
              ),
            ),
          ),
        ),
        IconButton(
          onPressed: onClose,
          tooltip: context.read<AppState>().s.close,
          icon: const Icon(Icons.close_rounded, size: 18),
        ),
      ],
    ),
  );
}

class _PayDialog extends StatefulWidget {
  final Money total;
  const _PayDialog({required this.total});
  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  final tenderCtrl = TextEditingController();
  bool _submitted = false;

  @override
  void dispose() {
    tenderCtrl.dispose();
    super.dispose();
  }

  void _setCash(Money amount) {
    tenderCtrl.text = amount.changeRupees;
    FocusScope.of(context).unfocus();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final amount = tenderCtrl.text.trim();
    final validAmount = RegExp(r'^\d{1,12}(?:\.\d{0,2})?$').hasMatch(amount);
    final tendered = validAmount ? Money.parse(amount).cents : 0;
    final sufficient = validAmount && tendered >= widget.total.cents;
    final change = sufficient ? tendered - widget.total.cents : 0;
    return AlertDialog(
      title: Text(s.takeCash),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.cashOnlyHint,
                style: const TextStyle(color: AppTheme.muted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Text(
                widget.total.lkrLabel,
                style: const TextStyle(
                  color: AppTheme.berry,
                  fontWeight: FontWeight.w800,
                  fontSize: 32,
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: tenderCtrl,
                autofocus: MediaQuery.sizeOf(context).width >= 650,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: s.tendered,
                  prefixText: '${s.rs} ',
                  errorMaxLines: 2,
                  errorText: _submitted && !sufficient
                      ? (s.isSi
                            ? 'ප්‍රමාණවත් මුදලක් ඇතුල් කරන්න'
                            : 'Enter an amount that covers the total')
                      : null,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: () => _setCash(widget.total),
                    child: Text(s.exactAmount),
                  ),
                  for (final note in const [
                    100,
                    500,
                    1000,
                    5000,
                  ].where((n) => n * 100 > widget.total.cents).take(2))
                    OutlinedButton(
                      onPressed: () => _setCash(Money.lkr(note)),
                      child: Text('${s.rs} $note'),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 18,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.mint.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  sufficient
                      ? (change == 0
                            ? s.noChangeDue
                            : s.giveChange(Money(change).changeRupees))
                      : (s.isSi
                            ? 'ලැබුණු මුදල ඇතුල් කරන්න'
                            : 'Enter cash received'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: change > 0 ? 26 : 18,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.mint,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: () {
            setState(() => _submitted = true);
            if (!sufficient) return;
            Navigator.pop(context, tendered);
          },
          child: Text(s.takeCash),
        ),
      ],
    );
  }
}

class _SaleCompleteDialog extends StatelessWidget {
  final String billNumber;
  final int totalCents;
  final int changeCents;
  final bool offline;
  const _SaleCompleteDialog({
    required this.billNumber,
    required this.totalCents,
    required this.changeCents,
    required this.offline,
  });

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.saleComplete,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 10),
              const Icon(
                Icons.check_circle_rounded,
                color: AppTheme.mint,
                size: 40,
              ),
              const SizedBox(height: 10),
              Text(
                billNumber,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              if (offline) ...[
                const SizedBox(height: 8),
                Text(
                  s.saleSavedOffline,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppTheme.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                Money(totalCents).lkrLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.mint.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  changeCents == 0
                      ? s.noChangeDue
                      : s.giveChange(Money(changeCents).changeRupees),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: changeCents > 0 ? 28 : 18,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.mint,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => Navigator.pop(context, 'next'),
                child: Text(s.nextSale),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, 'last'),
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: Text(s.lastReceipt),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'reprint'),
                child: Text(s.reprintBill),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
