/// Asia/Colombo business dates (UTC+5:30, no DST).
class ColomboTime {
  static const offset = Duration(hours: 5, minutes: 30);

  static DateTime now() => DateTime.now().toUtc().add(offset);

  static String businessDate([DateTime? instant]) {
    final local = instant ?? now();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime toUtcStamp(DateTime colomboLocal) =>
      colomboLocal.subtract(offset).toUtc();
}
