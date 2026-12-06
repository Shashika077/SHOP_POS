import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/db/app_database.dart';
import 'sync_queue.dart';

class SyncClient {
  final AppDatabase db;
  final SyncQueue queue;
  String? lastSyncAt;
  String? lastError;

  SyncClient(this.db, this.queue);

  Future<String> baseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('api_base_url') ?? 'http://127.0.0.1:5000';
  }

  Future<void> setBaseUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('api_base_url', url);
  }

  Future<bool> pushPending({String? token}) async {
    final pending = await queue.pending();
    if (pending.isEmpty) {
      lastSyncAt = DateTime.now().toIso8601String();
      return true;
    }
    final url = await baseUrl();
    final shopMeta =
        await (db.select(db.appMeta)..where((m) => m.key.equals('shop_id'))).getSingleOrNull();
    final deviceMeta =
        await (db.select(db.appMeta)..where((m) => m.key.equals('device_id'))).getSingleOrNull();
    try {
      final res = await http
          .post(
            Uri.parse('$url/api/sync/events'),
            headers: {
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'shopId': shopMeta?.value,
              'deviceId': deviceMeta?.value,
              'events': pending
                  .map((e) => {
                        'id': e.id,
                        'sequence': e.sequence,
                        'eventType': e.eventType,
                        'payload': jsonDecode(e.payloadJson),
                        'createdAt': e.createdAt.toIso8601String(),
                      })
                  .toList(),
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final acked = (body['acked'] as List?)?.cast<String>() ?? [];
        await queue.markAcked(acked);
        lastSyncAt = DateTime.now().toIso8601String();
        lastError = null;
        return true;
      }
      lastError = 'HTTP ${res.statusCode}';
      return false;
    } catch (e) {
      lastError = e.toString();
      return false;
    }
  }
}
