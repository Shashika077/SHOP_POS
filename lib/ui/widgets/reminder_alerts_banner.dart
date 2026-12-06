import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../data/db/app_database.dart';
import '../screens/calendar_screen.dart';
import '../theme/app_theme.dart';

/// Today's and overdue calendar tasks — always visible in-app even without device notifications.
class ReminderAlertsBanner extends StatefulWidget {
  const ReminderAlertsBanner({super.key});

  @override
  State<ReminderAlertsBanner> createState() => _ReminderAlertsBannerState();
}

class _ReminderAlertsBannerState extends State<ReminderAlertsBanner> {
  List<(CalendarReminder, String, bool)> _alerts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (app.session == null) return;
    final alerts = await app.calendar.homeAlerts(app.session!);
    if (!mounted) return;
    setState(() => _alerts = alerts);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    if (_alerts.isEmpty) return const SizedBox.shrink();
    return Material(
      color: const Color(0xFFFFF6E8),
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const CalendarScreen()),
          );
          await _load();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.alarm, color: AppTheme.berry, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.isSi ? 'අද / ප්‍රමාද කාර්ය' : 'Today / overdue tasks',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    for (final a in _alerts.take(3))
                      Text(
                        '${a.$2}: ${a.$1.title}${a.$3 ? (s.isSi ? ' (ප්‍රමාද)' : ' (overdue)') : ''}',
                        style: const TextStyle(fontSize: 12, color: AppTheme.ink),
                      ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const CalendarScreen()),
                  );
                  await _load();
                },
                child: Text(s.shopCalendar),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
