import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../l10n/app_strings.dart';
import '../theme/app_theme.dart';

class LangToggle extends StatelessWidget {
  final bool compact;
  /// When true, styles for light backgrounds (login). When false and compact, styles for AppBar.
  final bool onLight;
  const LangToggle({super.key, this.compact = false, this.onLight = false});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final next = app.lang == AppLang.si ? 'EN' : 'සිං';
    if (compact) {
      final fg = onLight ? AppTheme.berry : Colors.white;
      final border = onLight ? AppTheme.berry.withValues(alpha: 0.35) : Colors.white70;
      final bg = onLight ? Colors.white : Colors.white.withValues(alpha: 0.14);
      return Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: app.toggleLang,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: border),
            ),
            child: Text(
              next,
              style: TextStyle(fontWeight: FontWeight.w800, color: fg, fontSize: 13),
            ),
          ),
        ),
      );
    }
    return SegmentedButton<AppLang>(
      segments: [
        ButtonSegment(value: AppLang.si, label: Text(app.s.sinhala)),
        ButtonSegment(value: AppLang.en, label: Text(app.s.english)),
      ],
      selected: {app.lang},
      onSelectionChanged: (v) => app.setLang(v.first),
    );
  }
}
