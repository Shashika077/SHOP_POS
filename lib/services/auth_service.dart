import '../core/colombo_time.dart';
import '../core/pin_hasher.dart';
import '../data/db/app_database.dart';
import 'package:drift/drift.dart';

class AuthSession {
  final User user;
  final Shop shop;
  final Device device;

  AuthSession({required this.user, required this.shop, required this.device});

  bool get isOwner => user.role == 'owner';
  bool get isCashier => user.role == 'cashier';
}

class AuthException implements Exception {
  final String messageSi;
  final String messageEn;
  AuthException(this.messageSi, [this.messageEn = '']);
  @override
  String toString() => messageEn.isNotEmpty ? messageEn : messageSi;
}

class AuthService {
  final AppDatabase db;
  static const maxAttempts = 5;
  static const lockMinutes = 5;

  AuthService(this.db);

  Future<AuthSession> signIn({required String pin, String? preferredRole}) async {
    final users = await (db.select(db.users)..where((u) => u.isActive.equals(true))).get();
    if (users.isEmpty) {
      throw AuthException('පරිශීලකයන් නැත', 'No users');
    }

    final now = ColomboTime.now();
    User? matched;
    for (final u in users) {
      if (preferredRole != null && u.role != preferredRole) continue;
      if (u.lockedUntil != null && u.lockedUntil!.isAfter(now)) {
        throw AuthException('තාවකාලිකව අගුළු දමා ඇත. මදක් රැඳී සිටින්න.', 'Locked');
      }
      if (PinHasher.verify(pin, u.pinSalt, u.pinHash)) {
        matched = u;
        break;
      }
    }

    if (matched == null) {
      // Increment failures on all users when PIN wrong (small shop).
      for (final u in users) {
        final fails = u.failedAttempts + 1;
        await (db.update(db.users)..where((x) => x.id.equals(u.id))).write(
          UsersCompanion(
            failedAttempts: Value(fails),
            lockedUntil: fails >= maxAttempts
                ? Value(now.add(const Duration(minutes: lockMinutes)))
                : const Value(null),
          ),
        );
      }
      throw AuthException('PIN වැරදියි', 'Wrong PIN');
    }

    await (db.update(db.users)..where((x) => x.id.equals(matched!.id))).write(
      const UsersCompanion(failedAttempts: Value(0), lockedUntil: Value(null)),
    );

    final shop = await (db.select(db.shops)..where((s) => s.id.equals(matched!.shopId)))
        .getSingle();
    final devices = await (db.select(db.devices)..where((d) => d.shopId.equals(shop.id))).get();
    final device = devices.firstWhere(
      (d) => d.isActiveCounter,
      orElse: () => devices.first,
    );

    return AuthSession(user: matched, shop: shop, device: device);
  }

  void requireOwner(AuthSession session) {
    if (!session.isOwner) {
      throw AuthException('හිමිකරුට පමණයි', 'Owner only');
    }
  }
}
