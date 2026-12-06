import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/colombo_time.dart';
import '../../services/calendar_service.dart';
import '../theme/app_theme.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month;
  String? _selected;
  DaySchedule? _day;
  List<DaySchedule> _upcoming = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final now = ColomboTime.now();
    _month = DateTime(now.year, now.month, 1);
    _selected = ColomboTime.businessDate(now);
    _reload();
  }

  Future<void> _reload() async {
    final app = context.read<AppState>();
    if (app.session == null) return;
    setState(() => _loading = true);
    await app.calendar.ensureDefaultWeeklyHours(app.session!.shop.id);
    final day = await app.calendar.scheduleFor(app.session!, _selected!);
    final upcoming = await app.calendar.upcoming(app.session!, days: 10);
    if (!mounted) return;
    setState(() {
      _day = day;
      _upcoming = upcoming;
      _loading = false;
    });
  }

  Future<void> _pickDay(String date) async {
    setState(() => _selected = date);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final today = ColomboTime.businessDate();
    return Scaffold(
      appBar: AppBar(
        title: Text(s.shopCalendar),
        actions: [
          TextButton(
            onPressed: () async {
              final now = ColomboTime.now();
              setState(() {
                _month = DateTime(now.year, now.month, 1);
                _selected = today;
              });
              await _reload();
            },
            child: Text(s.today),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _monthHeader(s),
                const SizedBox(height: 8),
                _monthGrid(today),
                const SizedBox(height: 16),
                if (_day != null) _dayDetail(app, s, _day!),
                const SizedBox(height: 20),
                Text(
                  s.upcoming,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                for (final d in _upcoming)
                  ListTile(
                    leading: Icon(
                      d.isClosed ? Icons.event_busy : Icons.event_available,
                      color: d.isClosed ? AppTheme.berry : AppTheme.mint,
                    ),
                    title: Text(d.date),
                    subtitle: Text(
                      [
                        s.isSi
                            ? (d.isClosed ? s.closedDay : s.openDay)
                            : d.label,
                        if (d.notes.isNotEmpty) s.note,
                        if (d.reminders.isNotEmpty) s.reminder,
                      ].join(' · '),
                    ),
                    onTap: () => _pickDay(d.date),
                  ),
              ],
            ),
    );
  }

  Widget _monthHeader(dynamic s) {
    final label = '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
    return Row(
      children: [
        IconButton(
          onPressed: () {
            setState(() => _month = DateTime(_month.year, _month.month - 1, 1));
          },
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
        ),
        IconButton(
          onPressed: () {
            setState(() => _month = DateTime(_month.year, _month.month + 1, 1));
          },
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _monthGrid(String today) {
    final firstWeekday = DateTime(_month.year, _month.month, 1).weekday; // Mon=1
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final cells = <Widget>[];
    for (final label in ['M', 'T', 'W', 'T', 'F', 'S', 'S']) {
      cells.add(Center(
        child: Text(label, style: const TextStyle(color: AppTheme.muted, fontWeight: FontWeight.w700)),
      ));
    }
    for (var i = 1; i < firstWeekday; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(_month.year, _month.month, day);
      final iso = ColomboTime.businessDate(date);
      final selected = iso == _selected;
      final isToday = iso == today;
      cells.add(
        InkWell(
          onTap: () => _pickDay(iso),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            decoration: BoxDecoration(
              color: selected
                  ? AppTheme.berry.withValues(alpha: 0.12)
                  : isToday
                      ? AppTheme.mint.withValues(alpha: 0.12)
                      : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? AppTheme.berry : Colors.transparent,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '$day',
              style: TextStyle(
                fontWeight: selected || isToday ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
        ),
      );
    }
    return GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: cells,
    );
  }

  Widget _dayDetail(AppState app, dynamic s, DaySchedule day) {
    final owner = app.session?.isOwner == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${day.date} · ${s.isSi ? (day.isClosed ? s.closedDay : s.openDay) : day.label}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            if (owner) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () async {
                      await app.calendar.upsertDay(
                        session: app.session!,
                        dayDate: day.date,
                        status: 'open',
                        openTime: '09:00',
                        closeTime: '13:00',
                      );
                      await _reload();
                    },
                    child: Text(s.openDay),
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      await app.calendar.upsertDay(
                        session: app.session!,
                        dayDate: day.date,
                        status: 'closed',
                        closureReason: s.isSi ? 'නිවාඩු' : 'Holiday',
                      );
                      await _reload();
                    },
                    child: Text(s.closedDay),
                  ),
                  OutlinedButton(
                    onPressed: () => _addNote(app, day.date),
                    child: Text(s.note),
                  ),
                  OutlinedButton(
                    onPressed: () => _addReminder(app, day.date),
                    child: Text(s.reminder),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            for (final n in day.notes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.sticky_note_2_outlined),
                title: Text(n.body),
                subtitle: Text(n.visibility == 'owner' ? s.ownerOnly : s.showToStaff),
              ),
            for (final pair in day.reminders)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  pair.$2 ? Icons.check_circle : Icons.alarm,
                  color: pair.$2 ? AppTheme.mint : AppTheme.berry,
                ),
                title: Text(pair.$1.title),
                subtitle: Text('${pair.$1.dueTime} · ${pair.$1.repeatRule}'),
                trailing: pair.$2 || app.session == null
                    ? null
                    : TextButton(
                        onPressed: () async {
                          await app.calendar.completeReminder(
                            session: app.session!,
                            reminderId: pair.$1.id,
                            occurrenceDate: day.date,
                          );
                          await _reload();
                        },
                        child: Text(s.markDone),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addNote(AppState app, String date) async {
    final s = app.s;
    final body = TextEditingController();
    var visibility = 'staff';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.note),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: body, maxLines: 3),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(visibility == 'owner' ? s.ownerOnly : s.showToStaff),
                value: visibility == 'staff',
                onChanged: (v) => setLocal(() => visibility = v ? 'staff' : 'owner'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.save)),
          ],
        ),
      ),
    );
    if (ok != true || body.text.trim().isEmpty) return;
    await app.calendar.addNote(
      session: app.session!,
      dayDate: date,
      body: body.text,
      visibility: visibility,
    );
    await _reload();
  }

  Future<void> _addReminder(AppState app, String date) async {
    final s = app.s;
    final title = TextEditingController(
      text: s.isSi ? 'මාළු බනිස් ඇණවුම' : 'Order fish buns',
    );
    var weekly = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.reminder),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: title),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.isSi ? 'සෑම සතියකම' : 'Every week'),
                value: weekly,
                onChanged: (v) => setLocal(() => weekly = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.save)),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final wd = DateTime.parse(date).weekday;
    final pyWd = wd == 7 ? 6 : wd - 1;
    await app.calendar.addReminder(
      session: app.session!,
      title: title.text,
      audience: 'both',
      repeatRule: weekly ? 'weekly' : 'one_time',
      dueDate: date,
      dueTime: '16:00',
      weekday: weekly ? pyWd : null,
    );
    await _reload();
  }
}
