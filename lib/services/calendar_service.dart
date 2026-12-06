import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class DaySchedule {
  final String date;
  final CalendarDay? override;
  final ShopWeeklyHour? weekly;
  final List<CalendarNote> notes;
  final List<(CalendarReminder reminder, bool done)> reminders;
  final bool isClosed;
  final String label; // Open | Closed | …

  DaySchedule({
    required this.date,
    required this.override,
    required this.weekly,
    required this.notes,
    required this.reminders,
    required this.isClosed,
    required this.label,
  });
}

class CalendarService {
  final AppDatabase db;
  final SyncQueue sync;
  CalendarService(this.db, this.sync);

  Future<void> ensureDefaultWeeklyHours(String shopId) async {
    final existing = await (db.select(db.shopWeeklyHours)
          ..where((h) => h.shopId.equals(shopId)))
        .get();
    if (existing.isNotEmpty) return;
    for (var wd = 0; wd < 7; wd++) {
      final sunday = wd == 6;
      await db.into(db.shopWeeklyHours).insert(ShopWeeklyHoursCompanion.insert(
            shopId: shopId,
            weekday: wd,
            isClosed: Value(sunday),
            openTime: Value(sunday ? null : '09:00'),
            closeTime: Value(sunday ? null : '21:00'),
          ));
    }
  }

  Future<List<ShopWeeklyHour>> weeklyHours(String shopId) =>
      (db.select(db.shopWeeklyHours)..where((h) => h.shopId.equals(shopId))).get();

  Future<void> setWeeklyHours({
    required AuthSession session,
    required int weekday,
    required bool isClosed,
    String? openTime,
    String? closeTime,
  }) async {
    AuthService(db).requireOwner(session);
    await db.into(db.shopWeeklyHours).insertOnConflictUpdate(
          ShopWeeklyHoursCompanion.insert(
            shopId: session.shop.id,
            weekday: weekday,
            isClosed: Value(isClosed),
            openTime: Value(isClosed ? null : openTime),
            closeTime: Value(isClosed ? null : closeTime),
          ),
        );
    await _syncCalendar(session, 'weekly_hours', {
      'weekday': weekday,
      'isClosed': isClosed,
      'openTime': openTime,
      'closeTime': closeTime,
    });
  }

  Future<void> upsertDay({
    required AuthSession session,
    required String dayDate,
    required String status,
    String? openTime,
    String? closeTime,
    String? closureReason,
    String? reopenDate,
  }) async {
    AuthService(db).requireOwner(session);
    final existing = await (db.select(db.calendarDays)
          ..where((d) =>
              d.shopId.equals(session.shop.id) & d.dayDate.equals(dayDate)))
        .getSingleOrNull();
    final id = existing?.id ?? _uuid.v4();
    await db.into(db.calendarDays).insertOnConflictUpdate(
          CalendarDaysCompanion.insert(
            id: id,
            shopId: session.shop.id,
            dayDate: dayDate,
            status: status,
            openTime: Value(openTime),
            closeTime: Value(closeTime),
            closureReason: Value(closureReason),
            reopenDate: Value(reopenDate),
            updatedAt: ColomboTime.now(),
          ),
        );
    await _syncCalendar(session, 'calendar_day', {
      'id': id,
      'dayDate': dayDate,
      'status': status,
      'openTime': openTime,
      'closeTime': closeTime,
      'closureReason': closureReason,
      'reopenDate': reopenDate,
    });
  }

  Future<void> addNote({
    required AuthSession session,
    required String dayDate,
    required String body,
    required String visibility,
  }) async {
    AuthService(db).requireOwner(session);
    final id = _uuid.v4();
    await db.into(db.calendarNotes).insert(CalendarNotesCompanion.insert(
          id: id,
          shopId: session.shop.id,
          dayDate: dayDate,
          body: body.trim(),
          visibility: visibility,
          createdBy: session.user.id,
          updatedAt: ColomboTime.now(),
        ));
    await _syncCalendar(session, 'calendar_note', {
      'id': id,
      'dayDate': dayDate,
      'body': body.trim(),
      'visibility': visibility,
    });
  }

  Future<void> updateNote({
    required AuthSession session,
    required String noteId,
    required String body,
    required String visibility,
  }) async {
    AuthService(db).requireOwner(session);
    await (db.update(db.calendarNotes)..where((n) => n.id.equals(noteId))).write(
      CalendarNotesCompanion(
        body: Value(body.trim()),
        visibility: Value(visibility),
        updatedAt: Value(ColomboTime.now()),
      ),
    );
    await _syncCalendar(session, 'calendar_note_update', {
      'id': noteId,
      'body': body.trim(),
      'visibility': visibility,
    });
  }

  Future<CalendarReminder> addReminder({
    required AuthSession session,
    required String title,
    required String audience,
    required String repeatRule,
    required String dueDate,
    String dueTime = '16:00',
    int? weekday,
  }) async {
    AuthService(db).requireOwner(session);
    final id = _uuid.v4();
    await db.into(db.calendarReminders).insert(CalendarRemindersCompanion.insert(
          id: id,
          shopId: session.shop.id,
          title: title.trim(),
          audience: audience,
          repeatRule: repeatRule,
          dueDate: dueDate,
          dueTime: Value(dueTime),
          weekday: Value(weekday),
          createdAt: ColomboTime.now(),
        ));
    await _syncCalendar(session, 'calendar_reminder', {
      'id': id,
      'title': title.trim(),
      'audience': audience,
      'repeatRule': repeatRule,
      'dueDate': dueDate,
      'dueTime': dueTime,
      'weekday': weekday,
    });
    return (db.select(db.calendarReminders)..where((r) => r.id.equals(id)))
        .getSingle();
  }

  /// Mark this occurrence Done. Weekly reminders advance to next week.
  Future<void> completeReminder({
    required AuthSession session,
    required String reminderId,
    required String occurrenceDate,
  }) async {
    final reminder = await (db.select(db.calendarReminders)
          ..where((r) => r.id.equals(reminderId)))
        .getSingle();
    final existing = await (db.select(db.calendarReminderCompletions)
          ..where((c) =>
              c.reminderId.equals(reminderId) &
              c.occurrenceDate.equals(occurrenceDate)))
        .getSingleOrNull();
    if (existing != null) return; // idempotent / no duplicate after reconnect

    await db.into(db.calendarReminderCompletions).insert(
          CalendarReminderCompletionsCompanion.insert(
            id: _uuid.v4(),
            reminderId: reminderId,
            occurrenceDate: occurrenceDate,
            completedBy: session.user.id,
            completedAt: ColomboTime.now(),
          ),
        );

    if (reminder.repeatRule == 'weekly') {
      final parts = occurrenceDate.split('-').map(int.parse).toList();
      final next = DateTime(parts[0], parts[1], parts[2]).add(const Duration(days: 7));
      final nextDate = ColomboTime.businessDate(next);
      await (db.update(db.calendarReminders)..where((r) => r.id.equals(reminderId)))
          .write(CalendarRemindersCompanion(dueDate: Value(nextDate)));
    }

    await _syncCalendar(session, 'calendar_task_done', {
      'reminderId': reminderId,
      'occurrenceDate': occurrenceDate,
      'nextDueDate': reminder.repeatRule == 'weekly'
          ? ColomboTime.businessDate(
              DateTime.parse(occurrenceDate).add(const Duration(days: 7)),
            )
          : null,
    });
  }

  Future<DaySchedule> scheduleFor(AuthSession session, String dayDate) async {
    await ensureDefaultWeeklyHours(session.shop.id);
    final parts = dayDate.split('-').map(int.parse).toList();
    final dt = DateTime(parts[0], parts[1], parts[2]);
    final pyWd = dt.weekday == 7 ? 6 : dt.weekday - 1;
    final weekly = await (db.select(db.shopWeeklyHours)
          ..where((h) =>
              h.shopId.equals(session.shop.id) & h.weekday.equals(pyWd)))
        .getSingleOrNull();
    final override = await (db.select(db.calendarDays)
          ..where((d) =>
              d.shopId.equals(session.shop.id) & d.dayDate.equals(dayDate)))
        .getSingleOrNull();

    var notes = await (db.select(db.calendarNotes)
          ..where((n) =>
              n.shopId.equals(session.shop.id) & n.dayDate.equals(dayDate)))
        .get();
    if (!session.isOwner) {
      notes = notes.where((n) => n.visibility == 'staff').toList();
    }

    final reminders = await (db.select(db.calendarReminders)
          ..where((r) =>
              r.shopId.equals(session.shop.id) &
              r.active.equals(true) &
              r.dueDate.equals(dayDate)))
        .get();
    final visible = reminders.where((r) {
      if (session.isOwner) return true;
      return r.audience == 'staff' || r.audience == 'both';
    });
    final pairs = <(CalendarReminder, bool)>[];
    for (final r in visible) {
      final done = await (db.select(db.calendarReminderCompletions)
            ..where((c) =>
                c.reminderId.equals(r.id) &
                c.occurrenceDate.equals(dayDate)))
          .getSingleOrNull();
      pairs.add((r, done != null));
    }

    final isClosed = override != null
        ? override.status == 'closed'
        : (weekly?.isClosed ?? false);
    final label = isClosed ? 'Closed' : 'Open';
    return DaySchedule(
      date: dayDate,
      override: override,
      weekly: weekly,
      notes: notes,
      reminders: pairs,
      isClosed: isClosed,
      label: label,
    );
  }

  Future<List<DaySchedule>> upcoming(AuthSession session, {int days = 14}) async {
    final out = <DaySchedule>[];
    var d = ColomboTime.now();
    for (var i = 0; i < days; i++) {
      final iso = ColomboTime.businessDate(d);
      out.add(await scheduleFor(session, iso));
      d = d.add(const Duration(days: 1));
    }
    return out;
  }

  Future<List<(CalendarReminder, String occurrence, bool overdue)>> homeAlerts(
    AuthSession session,
  ) async {
    final today = ColomboTime.businessDate();
    final reminders = await (db.select(db.calendarReminders)
          ..where((r) =>
              r.shopId.equals(session.shop.id) & r.active.equals(true)))
        .get();
    final out = <(CalendarReminder, String, bool)>[];
    for (final r in reminders) {
      if (!session.isOwner && r.audience == 'owner') continue;
      if (session.isOwner == false && r.audience == 'owner') continue;
      final due = r.dueDate;
      final done = await (db.select(db.calendarReminderCompletions)
            ..where((c) =>
                c.reminderId.equals(r.id) & c.occurrenceDate.equals(due)))
          .getSingleOrNull();
      if (done != null) continue;
      if (due.compareTo(today) <= 0) {
        out.add((r, due, due.compareTo(today) < 0));
      }
    }
    out.sort((a, b) => a.$2.compareTo(b.$2));
    return out;
  }

  Future<void> _syncCalendar(
    AuthSession session,
    String kind,
    Map<String, dynamic> payload,
  ) async {
    await sync.enqueueInTransaction(
      shopId: session.shop.id,
      deviceId: session.device.id,
      eventType: 'calendar_upsert',
      payload: {'kind': kind, ...payload},
    );
  }
}
