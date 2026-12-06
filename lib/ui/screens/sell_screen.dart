import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../app_state.dart';
import '../../core/barcode_util.dart';
import '../../core/money.dart';
import '../../core/product_icons.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/sales_service.dart';
import '../theme/app_theme.dart';
import '../widgets/product_tile.dart';
import '../widgets/webcam_barcode_sheet.dart';

class SellScreen extends StatefulWidget {
  const SellScreen({super.key});
  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  List<Product> products = [];
  List<Product> flavours = [];
  Map<String, Pack> packs = {};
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
    try {
      final db = context.read<AppState>().db;
      final ps =
          await (db.select(db.products)..where(
                (p) => p.isSellable.equals(true) & p.isActive.equals(true),
              ))
              .get();
      final allPacks = await db.select(db.packs).get();
      final map = <String, Pack>{};
      for (final p in allPacks) {
        if (p.isDefaultSell) map[p.productId] = p;
      }
      final catalog = context.read<AppState>().catalog;
      final flavourRows = await catalog.listFlavours();
      if (!mounted) return;
      setState(() {
        products = ps;
        packs = map;
        flavours = flavourRows;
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

  Future<void> _onProduct(Product p) async {
    final app = context.read<AppState>();
    final pack = packs[p.id];
    if (pack == null) {
      app.flashError(app.s.noPrice);
      return;
    }
    String? flavour;
    final scoopCount = p.sku == 'scoop_double'
        ? 2
        : p.sku == 'scoop_single'
        ? 1
        : 0;
    if (scoopCount > 0) {
      flavour = await _pickFlavour();
      if (flavour == null || !mounted) return;
    }
    final status = await app.inventory.sellableStatus(
      product: p,
      flavourProductIds: flavour == null ? [] : [flavour],
      scoopCount: scoopCount,
      quantity: 1,
    );
    if (!status.canSell) {
      final msg = app.s.isSi
          ? (status.detailsSi.isEmpty
              ? 'විකුණීමට සූදානම් නැත'
              : status.detailsSi.join('; '))
          : (status.detailsEn.isEmpty
              ? 'Not ready to sell'
              : status.detailsEn.join('; '));
      app.flashError(msg);
      return;
    }
    for (final item in app.cart) {
      if (item.product.id == p.id &&
          item.pack?.id == pack.id &&
          item.scoopCount == scoopCount &&
          (flavour == null
              ? item.flavourProductIds.isEmpty
              : item.flavourProductIds.length == 1 &&
                    item.flavourProductIds.first == flavour)) {
        app.updateCartQuantity(item, item.quantity + 1);
        return;
      }
    }
    app.addToCart(
      CartItem(
        product: p,
        pack: pack,
        flavourProductIds: flavour == null ? [] : [flavour],
        scoopCount: scoopCount,
      ),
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
    await _sellByCode(code);
  }

  Future<void> _sellByCode(String raw) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (!BarcodeUtil.looksLikeProductCode(raw)) {
      app.flashError(s.paymentOrUnknown);
      return;
    }
    final pack = await app.stock.findPackByBarcode(raw);
    if (pack == null) {
      app.flashError(s.scannedUnknown);
      return;
    }
    Product? product;
    for (final p in products) {
      if (p.id == pack.productId) {
        product = p;
        break;
      }
    }
    product ??= await (app.db.select(app.db.products)
          ..where((p) => p.id.equals(pack.productId)))
        .getSingleOrNull();
    if (product == null || !product.isSellable || !product.isActive) {
      app.flashError(s.scannedUnknown);
      return;
    }
    packs[product.id] = pack;
    await _onProduct(product);
    if (mounted) {
      app.flashOk(s.scannedAdded(s.productName(product.nameSi, product.nameEn)));
    }
  }

  Future<String?> _pickFlavour() async {
    final app = context.read<AppState>();
    final s = app.s;
    if (flavours.isEmpty) {
      app.flashError(
        s.isSi
            ? 'රස නැත — හිමිකරු Manage items වෙතින් එකතු කරන්න'
            : 'No flavours — owner can add them in Manage items',
      );
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.pickFlavour),
        content: SizedBox(
          width: 360,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final f in flavours)
                ListTile(
                  leading: Icon(
                    ProductIcons.byKey(f.imageKey, category: f.category).icon,
                    color: ProductIcons.byKey(f.imageKey, category: f.category).color,
                  ),
                  title: Text(s.productName(f.nameSi, f.nameEn)),
                  subtitle: Text(s.isSi ? f.nameEn : f.nameSi),
                  onTap: () => Navigator.pop(ctx, f.id),
                ),
            ],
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

  Future<void> _checkout() async {
    if (_checkingOut) return;
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session == null || app.openShift == null) {
      app.flashError(s.noShift);
      return;
    }
    if (app.cart.isEmpty) return;
    _pendingSaleId ??= const Uuid().v4();
    final saleAttemptId = _pendingSaleId!;
    try {
      final pay = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (ctx) => _PayDialog(total: app.sales.totalOf(app.cart)),
      );
      if (pay == null || !mounted) return;
      setState(() => _checkingOut = true);
      final tendered = pay['tendered'] as int;
      final changeCents = tendered - app.sales.totalOf(app.cart).cents;
      final sale = await app.sales.checkout(
        session: app.session!,
        shiftId: app.openShift!.id,
        items: List.of(app.cart),
        paymentType: 'cash',
        tenderedCents: tendered,
        forcedSaleId: saleAttemptId,
      );
      _pendingSaleId = null;
      app.clearCart();
      app.rememberSale(sale.id);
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
      app.flashError(e.toString());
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
    final app = context.read<AppState>();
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
          onClearCart: () {
            _pendingSaleId = null;
            app.clearCart();
          },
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
        final wide = constraints.maxWidth >= 950;
        return Column(
          children: [
            if (app.lastSuccess?.isNotEmpty == true ||
                app.lastError?.isNotEmpty == true)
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
                  Expanded(child: _catalogue(s)),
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
                        onClearCart: () {
                          _pendingSaleId = null;
                          app.clearCart();
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (!wide)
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
                          onPressed: _showCart,
                          icon: const Icon(Icons.shopping_bag_outlined),
                          label: Text(
                            '${app.cart.fold<int>(0, (n, item) => n + item.quantity)} ${s.isSi ? 'අයිතම' : 'items'}\n${app.sales.totalOf(app.cart).lkrLabel}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: app.cart.isEmpty || _checkingOut
                            ? null
                            : _checkout,
                        icon: const Icon(Icons.payments_outlined, size: 20),
                        label: Text(s.pay),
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

  Widget _catalogue(AppStrings s) {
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
        final inset = constraints.maxWidth < 600 ? 16.0 : 24.0;
        final columns = ((constraints.maxWidth - inset * 2 + 12) / 175)
            .floor()
            .clamp(1, 5);
        final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 24, inset, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.isSi ? 'නව ඇණවුමක්' : 'Make a new order',
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      s.isSi
                          ? 'අයිතමයක් තෝරන්න හෝ බාර්කෝඩ් ස්කෑන් කරන්න. මුදල් පමණි.'
                          : 'Tap or scan a product. Cash only.',
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: _scanWithWebcam,
                            icon: const Icon(Icons.videocam_outlined),
                            label: Text(s.scanWithWebcam),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _showLastReceipt,
                          icon: const Icon(Icons.receipt_long_outlined, size: 18),
                          label: Text(s.lastReceipt),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (value) {
                        final text = value.trim();
                        if (text.isEmpty) return;
                        // USB scanners often type a code then Enter.
                        if (!text.contains(' ')) {
                          _sellByCode(text);
                          _search.clear();
                          setState(() {});
                        }
                      },
                      decoration: InputDecoration(
                        hintText: s.isSi
                            ? 'සොයන්න හෝ කේතය ස්කෑන්/ටයිප් කරන්න'
                            : 'Search, or scan/type a barcode',
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          color: AppTheme.muted,
                        ),
                        suffixIcon: query.isEmpty
                            ? IconButton(
                                tooltip: s.scanWithWebcam,
                                onPressed: _scanWithWebcam,
                                icon: const Icon(Icons.qr_code_scanner_rounded),
                              )
                            : IconButton(
                                tooltip: s.clearCart,
                                onPressed: () => setState(_search.clear),
                                icon: const Icon(Icons.close_rounded),
                              ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final category in categories)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                showCheckmark: false,
                                avatar: Icon(
                                  _categoryIcon(category),
                                  size: 18,
                                  color: _category == category
                                      ? Colors.white
                                      : AppTheme.muted,
                                ),
                                label: Text(_categoryLabel(category, s)),
                                selected: _category == category,
                                selectedColor: AppTheme.berry,
                                backgroundColor: Colors.white,
                                labelStyle: TextStyle(
                                  color: _category == category
                                      ? Colors.white
                                      : AppTheme.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                                side: BorderSide(
                                  color: _category == category
                                      ? AppTheme.berry
                                      : AppTheme.border,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                onSelected: (_) =>
                                    setState(() => _category = category),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _categoryLabel(_category, s),
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          '${filtered.length} ${s.isSi ? 'අයිතම' : 'products'}',
                          style: const TextStyle(
                            color: AppTheme.muted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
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
                    mainAxisExtent: 252 + ((textScale - 1).clamp(0, 3) * 110),
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) => ProductTile(
                    product: filtered[i],
                    pack: packs[filtered[i].id],
                    onTap: () => _onProduct(filtered[i]),
                  ),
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
  'ice_cream' => s.isSi ? 'අයිස්ක්‍රීම්' : 'Ice cream',
  'juice' => s.isSi ? 'බීම' : 'Drinks',
  'toffee' => s.isSi ? 'රසකැවිලි' : 'Sweets',
  'short_eat' => s.isSi ? 'කෙටි කෑම' : 'Snacks',
  _ => category.replaceAll('_', ' '),
};
IconData _categoryIcon(String category) => switch (category) {
  'all' => Icons.grid_view_rounded,
  'ice_cream' => Icons.icecream_outlined,
  'juice' => Icons.local_drink_outlined,
  'toffee' => Icons.cookie_outlined,
  'short_eat' => Icons.bakery_dining_outlined,
  _ => Icons.shopping_bag_outlined,
};

class _OrderPanel extends StatelessWidget {
  final List<Product> flavours;
  final bool busy;
  final VoidCallback onCheckout;
  final VoidCallback onClearCart;
  const _OrderPanel({
    required this.flavours,
    required this.busy,
    required this.onCheckout,
    required this.onClearCart,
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
                                      flavour ??
                                          Money(item.unitPriceCents).lkrLabel,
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
                                    : () => app.updateCartQuantity(
                                        item,
                                        item.quantity - 1,
                                      ),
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
                                    : () => app.updateCartQuantity(
                                        item,
                                        item.quantity + 1,
                                      ),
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
                  icon: busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.payments_outlined, size: 20),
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
      minimumSize: const Size(40, 40),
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
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: error ? AppTheme.berry : AppTheme.mint,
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

  void _setExact() {
    tenderCtrl.text = (widget.total.cents / 100).toStringAsFixed(
      widget.total.cents % 100 == 0 ? 0 : 2,
    );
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
      title: Text(s.paymentTitle(widget.total.lkrLabel)),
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
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: s.tendered,
                  prefixText: '${s.rs} ',
                  errorText: _submitted && !sufficient
                      ? (s.isSi
                            ? 'ප්‍රමාණවත් මුදලක් ඇතුල් කරන්න'
                            : 'Enter an amount that covers the total')
                      : null,
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: _setExact,
                  child: Text(s.exactAmount),
                ),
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
            Navigator.pop(context, {'tendered': tendered});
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
        child: Padding(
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
