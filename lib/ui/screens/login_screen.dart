import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/money.dart';
import '../theme/app_theme.dart';
import '../widgets/lang_toggle.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const _maxPin = 6;
  String _pin = '';
  bool _busy = false;

  void _tap(String digit) {
    if (_pin.length >= _maxPin || _busy) return;
    setState(() => _pin += digit);
  }

  void _back() {
    if (_pin.isEmpty || _busy) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    if (_pin.isEmpty || _busy) return;
    setState(() => _busy = true);
    final app = context.read<AppState>();
    await app.signIn(_pin);
    // Resume an open shift after re-login; only ask for cash when starting fresh.
    if (app.session != null && app.openShift == null && mounted) {
      final floatCents = await _askOpeningCash(app);
      if (floatCents != null) {
        try {
          await app.ensureShift(floatCents);
        } catch (error) {
          app.flashError(error.toString());
        }
      } else {
        app.signOut();
      }
    }
    if (!mounted) return;
    setState(() {
      _pin = '';
      _busy = false;
    });
  }

  Future<int?> _askOpeningCash(AppState app) async {
    final s = app.s;
    final ctrl = TextEditingController();
    return showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(s.openingCashAsk),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.openingCashHint,
              style: const TextStyle(color: AppTheme.muted, height: 1.45),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: s.amountRs,
                prefixText: '${s.rs} ',
              ),
              onSubmitted: (_) {
                final text = ctrl.text.trim();
                if (text.isEmpty) return;
                Navigator.pop(ctx, Money.parse(text).cents);
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () {
              final text = ctrl.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(ctx, Money.parse(text).cents);
            },
            child: Text(s.openShiftAction),
          ),
        ],
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final character = event.character;
    if (character != null && RegExp(r'^\d$').hasMatch(character)) {
      _tap(character);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final compact = MediaQuery.sizeOf(context).height < 760;
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(wide ? 32 : 20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1120),
                        child: wide
                            ? IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      flex: 6,
                                      child: _WelcomePanel(isSi: s.isSi),
                                    ),
                                    const SizedBox(width: 28),
                                    Expanded(
                                      flex: 5,
                                      child: _loginCard(app, compact),
                                    ),
                                  ],
                                ),
                              )
                            : Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 460,
                                  ),
                                  child: Column(
                                    children: [
                                      Row(
                                        children: [
                                          const _BrandMark(size: 44),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              s.brand,
                                              style: const TextStyle(
                                                fontSize: 22,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.ink,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 24),
                                      _loginCard(app, compact),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _loginCard(AppState app, bool compact) {
    final s = app.s;
    return Container(
      padding: EdgeInsets.all(compact ? 24 : 32),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppTheme.border),
        boxShadow: [
          BoxShadow(
            color: AppTheme.ink.withValues(alpha: 0.035),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.berry.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  color: AppTheme.berry,
                ),
              ),
              const Spacer(),
              const LangToggle(compact: true, onLight: true),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            s.isSi ? 'නැවත සාදරයෙන් පිළිගනිමු' : 'Welcome back',
            style: const TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              color: AppTheme.ink,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            s.isSi
                ? 'ආරම්භ කිරීමට ඔබේ PIN ඇතුල් කරන්න.'
                : 'Enter your PIN to start your day.',
            style: const TextStyle(
              fontSize: 14,
              color: AppTheme.muted,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 26),
          Semantics(
            label: s.enterPin,
            value: s.isSi
                ? 'ඉලක්කම් ${_pin.length}'
                : '${_pin.length} digits entered',
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_maxPin, (i) {
                final filled = i < _pin.length;
                return Flexible(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    height: 48,
                    constraints: const BoxConstraints(maxWidth: 48),
                    decoration: BoxDecoration(
                      color: filled
                          ? AppTheme.berry.withValues(alpha: 0.05)
                          : AppTheme.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: filled
                            ? AppTheme.berry.withValues(alpha: 0.45)
                            : AppTheme.border,
                      ),
                    ),
                    child: Center(
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: filled ? AppTheme.berry : AppTheme.border,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          if (app.lastError != null && app.lastError!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              app.lastError!,
              style: const TextStyle(
                color: AppTheme.berry,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 22),
          _Keypad(
            busy: _busy,
            compact: compact,
            onDigit: _tap,
            onBack: _back,
            onOk: _submit,
            canSubmit: _pin.isNotEmpty,
            backLabel: s.isSi ? 'මකන්න' : 'Delete digit',
            submitLabel: s.isSi ? 'ඇතුල් වන්න' : 'Sign in',
          ),
          const SizedBox(height: 20),
          Center(
            child: Text(
              s.demoHint,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.muted,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  final double size;
  const _BrandMark({this.size = 52});
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: AppTheme.berry,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Icon(Icons.icecream_rounded, color: Colors.white, size: size * 0.55),
  );
}

class _WelcomePanel extends StatelessWidget {
  final bool isSi;
  const _WelcomePanel({required this.isSi});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(28),
    child: Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF252839), Color(0xFF181C2A)],
        ),
      ),
      padding: const EdgeInsets.all(40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const _BrandMark(),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSi ? 'කූල්ස් ස්පොට්' : 'Cools Spot',
                      style: const TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isSi ? 'විකුණුම් පද්ධතිය' : 'POINT OF SALE',
                      style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.6,
                        color: Color(0xFFB9BDCC),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 44),
          Container(
            width: 150,
            height: 150,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(40),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: const Icon(
              Icons.storefront_rounded,
              size: 86,
              color: Color(0xFFF7B7C6),
            ),
          ),
          const SizedBox(height: 32),
          Text(
            isSi
                ? 'ඔබේ වෙළඳසැල.\nඑකම තැනකින්.'
                : 'Your shop.\nAll in one place.',
            style: TextStyle(
              fontSize: isSi ? 34 : 42,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.22,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isSi ? 'විකුණුම්, තොග සහ දෛනික වාර්තා පහසුවෙන් කළමනාකරණය කරන්න.' : 'Keep sales moving, stock organized, and every day under control.',
            style: const TextStyle(
              fontSize: 16,
              color: Color(0xFFB9BDCC),
              height: 1.7,
            ),
          ),
          const SizedBox(height: 40),
          Wrap(
            spacing: 20,
            runSpacing: 14,
            children: [
              _feature(
                Icons.point_of_sale_rounded,
                isSi ? 'විකුණුම්' : 'Sales',
              ),
              _feature(Icons.inventory_2_outlined, isSi ? 'තොගය' : 'Inventory'),
              _feature(Icons.bar_chart_rounded, isSi ? 'වාර්තා' : 'Reports'),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _feature(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: const Color(0xFFF7B7C6)),
      const SizedBox(width: 7),
      Text(
        label,
        style: const TextStyle(fontSize: 13, color: Color(0xFFD3D6E1)),
      ),
    ],
  );
}

class _Keypad extends StatelessWidget {
  final bool busy;
  final bool compact;
  final bool canSubmit;
  final void Function(String) onDigit;
  final VoidCallback onBack;
  final VoidCallback onOk;
  final String backLabel;
  final String submitLabel;
  const _Keypad({
    required this.busy,
    required this.compact,
    required this.canSubmit,
    required this.onDigit,
    required this.onBack,
    required this.onOk,
    required this.backLabel,
    required this.submitLabel,
  });

  @override
  Widget build(BuildContext context) {
    const keys = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['back', '0', 'ok'],
    ];
    return Column(
      children: [
        for (final row in keys)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                for (var i = 0; i < row.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: _key(row[i])),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _key(String key) {
    final confirm = key == 'ok';
    final back = key == 'back';
    final enabled = !busy && (!confirm || canSubmit);
    return Semantics(
      label: confirm
          ? submitLabel
          : back
          ? backLabel
          : key,
      button: true,
      enabled: enabled,
      child: ExcludeSemantics(
        child: Material(
          color: confirm ? AppTheme.berry : AppTheme.background,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: enabled
                ? (confirm
                      ? onOk
                      : back
                      ? onBack
                      : () => onDigit(key))
                : null,
            child: SizedBox(
              height: compact ? 54 : 62,
              child: Center(
                child: busy && confirm
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : confirm || back
                    ? Icon(
                        confirm
                            ? Icons.login_rounded
                            : Icons.backspace_outlined,
                        size: 22,
                        color: confirm ? Colors.white : AppTheme.muted,
                      )
                    : Text(
                        key,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.ink,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
