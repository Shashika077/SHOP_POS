/// Exact money in LKR cents (1 LKR = 100 cents). Never use floating point for money.
class Money implements Comparable<Money> {
  final int cents;

  const Money(this.cents);

  /// Amount entered on a price or cost form, in rupees.
  static Money? tryAmount(String input) {
    final value = input.trim();
    if (!RegExp(r'^(?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2})(?:\.\d{1,2})?$').hasMatch(value)) {
      return null;
    }
    final amount = Money.parse(value);
    return amount.cents <= 2147483647 ? amount : null;
  }

  factory Money.lkr(num rupees) {
    if (rupees is int) return Money(rupees * 100);
    return Money((rupees * 100).round());
  }

  factory Money.parse(String input) {
    final cleaned = input.trim().replaceAll(',', '');
    if (cleaned.isEmpty) return const Money(0);
    final parts = cleaned.split('.');
    final whole = int.parse(parts[0].isEmpty ? '0' : parts[0]);
    var frac = 0;
    if (parts.length > 1) {
      final f = parts[1].padRight(2, '0').substring(0, 2);
      frac = int.parse(f);
    }
    final sign = cleaned.startsWith('-') ? -1 : 1;
    return Money(sign * (whole.abs() * 100 + frac));
  }

  Money operator +(Money other) => Money(cents + other.cents);
  Money operator -(Money other) => Money(cents - other.cents);
  Money operator *(int qty) => Money(cents * qty);

  bool get isNegative => cents < 0;
  bool get isZero => cents == 0;

  String get formatted {
    final sign = cents < 0 ? '-' : '';
    final abs = cents.abs();
    final whole = abs ~/ 100;
    final frac = (abs % 100).toString().padLeft(2, '0');
    return '$sign$whole.$frac';
  }

  String get lkrLabel => 'Rs. $formatted';

  /// Everyday change wording: whole rupees without decimals when exact.
  String get changeRupees {
    if (cents % 100 == 0) return '${cents ~/ 100}';
    return formatted;
  }

  @override
  int compareTo(Money other) => cents.compareTo(other.cents);

  @override
  bool operator ==(Object other) => other is Money && other.cents == cents;

  @override
  int get hashCode => cents.hashCode;

  @override
  String toString() => 'Money($formatted)';
}
