import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Salted slow-ish PIN hash (PBKDF2-HMAC-SHA256 style iterations).
class PinHasher {
  static const iterations = 120000;
  static const keyLength = 32;

  static String randomSalt([int bytes = 16]) {
    final r = Random.secure();
    final b = List<int>.generate(bytes, (_) => r.nextInt(256));
    return base64UrlEncode(b);
  }

  static String hash(String pin, String salt) {
    final saltBytes = base64Url.decode(base64Url.normalize(salt));
    var block = utf8.encode(pin) + saltBytes;
    Digest digest = sha256.convert(block);
    for (var i = 1; i < iterations; i++) {
      digest = sha256.convert(digest.bytes + saltBytes);
    }
    return base64UrlEncode(Uint8List.fromList(digest.bytes));
  }

  static bool verify(String pin, String salt, String expectedHash) {
    final actual = hash(pin, salt);
    if (actual.length != expectedHash.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expectedHash.codeUnitAt(i);
    }
    return diff == 0;
  }
}
