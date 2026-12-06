import 'package:cools_spot/core/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('smoke money', () {
    expect(Money.lkr(10).cents, 1000);
  });
}
