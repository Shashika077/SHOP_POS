import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/lang_toggle.dart';
import 'inventory/item_editor.dart';
import 'owner_catalog_screen.dart';
import 'owner_home_screen.dart';
import 'owner_prices_screen.dart';
import 'receive_screen.dart';
import 'reports_screen.dart';
import 'sell_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final owner = app.session?.isOwner == true;
    final tabs = <_Tab>[
      if (owner)
        _Tab(
          s.navHome,
          Icons.space_dashboard_outlined,
          OwnerHomeScreen(
            onNavigate: _go,
            onOpenReceive: _openReceive,
            onOpenPrices: _openPrices,
            onOpenCatalog: _openCatalog,
          ),
        ),
      _Tab(s.navSell, Icons.storefront_outlined, const SellScreen()),
      // Owner manages stock; cashiers can create sellable items / recipes.
      _Tab(
        owner ? s.manageItems : s.addItem,
        Icons.playlist_add_check_rounded,
        const OwnerCatalogScreen(),
      ),
      if (owner)
        _Tab(
          s.navStock,
          Icons.inventory_2_outlined,
          StockScreen(
            onAddItem: () async {
              await editItem(context, stock: true);
            },
            onEditItem: (product) async {
              await editItem(context, existing: product);
            },
            onOpenReceive: _openReceive,
          ),
        ),
      if (owner)
        _Tab(s.navReports, Icons.bar_chart_rounded, const ReportsScreen()),
      _Tab(s.navSettings, Icons.tune_rounded, const SettingsScreen()),
    ];
    if (index >= tabs.length) index = 0;
    final role = owner
        ? (s.isSi ? 'හිමිකරු' : 'Owner')
        : (s.isSi ? 'කැෂියර්' : 'Cashier');
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 1000;
        return Scaffold(
          body: SafeArea(
            bottom: desktop,
            child: Row(
              children: [
                if (desktop) _sidebar(app, tabs, role),
                Expanded(
                  child: Column(
                    children: [
                      _header(app, desktop, role, tabs[index].label),
                      Expanded(child: tabs[index].page),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: desktop
              ? null
              : DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppTheme.border)),
                  ),
                  child: NavigationBar(
                    selectedIndex: index,
                    labelBehavior:
                        NavigationDestinationLabelBehavior.alwaysShow,
                    onDestinationSelected: _go,
                    destinations: [
                      for (final t in tabs)
                        NavigationDestination(
                          icon: Icon(t.icon, color: AppTheme.muted),
                          selectedIcon: Icon(t.icon, color: AppTheme.berry),
                          label: t.label,
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }

  Widget _header(AppState app, bool desktop, String role, String title) {
    final name = app.session?.user.displayName ?? role;
    return Container(
      constraints: const BoxConstraints(minHeight: 76),
      padding: EdgeInsets.symmetric(
        horizontal: desktop ? 28 : 16,
        vertical: 14,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          if (!desktop) ...[
            _brandMark(app, 40),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  desktop ? title : app.shopDisplayName,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  desktop ? app.s.posSubtitle : role,
                  style: const TextStyle(fontSize: 12, color: AppTheme.muted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const LangToggle(compact: true, onLight: true),
          if (desktop) ...[
            const SizedBox(width: 24),
            const SizedBox(height: 30, child: VerticalDivider()),
            const SizedBox(width: 20),
            CircleAvatar(
              radius: 19,
              backgroundColor: AppTheme.berry.withValues(alpha: 0.08),
              child: const Icon(
                Icons.person_outline_rounded,
                size: 22,
                color: AppTheme.berry,
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    role,
                    style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: app.s.logout,
              onPressed: app.signOut,
              icon: const Icon(Icons.logout_rounded, size: 21),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sidebar(AppState app, List<_Tab> tabs, String role) {
    final s = app.s;
    return Container(
      width: 232,
      color: AppTheme.ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 30, 18, 36),
            child: Row(
              children: [
                _brandMark(app, 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.shopDisplayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.isSi ? 'වෙළඳසැල් කළමනාකරණය' : 'SHOP MANAGEMENT',
                        style: const TextStyle(
                          color: Color(0xFFB6B9C8),
                          fontSize: 10,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 0, 20, 12),
            child: Text(
              s.isSi ? 'ප්‍රධාන මෙනුව' : 'WORKSPACE',
              style: const TextStyle(
                color: Color(0xFFB6B9C8),
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: tabs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 7),
              itemBuilder: (_, i) {
                final selected = i == index;
                return Material(
                  color: selected ? AppTheme.berry : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    selected: selected,
                    selectedColor: Colors.white,
                    textColor: const Color(0xFFC3C6D3),
                    iconColor: selected
                        ? Colors.white
                        : const Color(0xFFA4A9BD),
                    leading: Icon(tabs[i].icon, size: 22),
                    title: Text(
                      tabs[i].label,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () => _go(i),
                  ),
                );
              },
            ),
          ),
          Container(
            margin: const EdgeInsets.all(18),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      app.openShift != null
                          ? Icons.check_circle_outline_rounded
                          : Icons.pause_circle_outline_rounded,
                      color: app.openShift != null
                          ? const Color(0xFF79D4B9)
                          : const Color(0xFFC3C6D3),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        app.openShift != null
                            ? s.shiftOpen
                            : s.shiftClosedLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  s.isSi
                      ? 'දත්ත මෙම උපාංගයේ සුරැකේ'
                      : 'Your work is saved on this device.',
                  style: const TextStyle(
                    color: Color(0xFFB6B9C8),
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFC3C6D3),
                alignment: Alignment.centerLeft,
              ),
              onPressed: app.signOut,
              icon: const Icon(Icons.logout_rounded, size: 20),
              label: Text(s.logout),
            ),
          ),
        ],
      ),
    );
  }

  Widget _brandMark(AppState app, double size) {
    final logo = app.shopLogoPath;
    if (logo != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Image.file(
          File(logo),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackBrand(size),
        ),
      );
    }
    return _fallbackBrand(size);
  }

  Widget _fallbackBrand(double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: AppTheme.berry,
      borderRadius: BorderRadius.circular(13),
    ),
    child: Icon(
      Icons.icecream_outlined,
      color: Colors.white,
      size: size * 0.58,
    ),
  );

  void _go(int i) => setState(() => index = i);

  Future<void> _openReceive() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const _SubPage(child: ReceiveScreen())),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openPrices() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const _SubPage(child: OwnerPricesScreen()),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openCatalog() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const _SubPage(child: OwnerCatalogScreen()),
      ),
    );
    if (mounted) setState(() {});
  }
}

class _SubPage extends StatelessWidget {
  final Widget child;
  const _SubPage({required this.child});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: Text(app.shopDisplayName),
        actions: const [
          LangToggle(compact: true, onLight: true),
          SizedBox(width: 16),
        ],
      ),
      body: SafeArea(child: child),
    );
  }
}

class _Tab {
  final String label;
  final IconData icon;
  final Widget page;
  _Tab(this.label, this.icon, this.page);
}
