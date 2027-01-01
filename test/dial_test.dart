import 'package:flutter_test/flutter_test.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/dial.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';

void main() {
  test('a gift before the salary is not taken for the salary', () {
    expect(dialIncome(50, 10000), (amount: 10000, last: true));
    expect(dialIncome(9000, 10000), (amount: 9000, last: false));
    expect(dialIncome(50, 0), (amount: 50, last: false));
    expect(dialIncome(0, 0).amount, 0);
  });

  test('a usual month comes from whole months only', () {
    final march = Period.containing(DateTime(2027, 3, 10), 1), today = DateTime(2027, 3, 10);
    usual(DateTime first, List<(DateTime, int)> spent) => usualSpending(spent: spent, first: first, period: march, today: today);
    final spent = [(DateTime(2027, 1, 5), 100), (DateTime(2027, 1, 20), 300), (DateTime(2027, 2, 10), 200), (DateTime(2027, 2, 11), 40), (DateTime(2027, 3, 2), 999)];
    expect(usual(DateTime(2027, 1, 3), spent), (month: 320, byToday: 150));
    expect(usual(DateTime(2027, 1, 20), spent), (month: 240, byToday: 200), reason: 'January was not whole');
    expect(usual(DateTime(2027, 2, 20), spent), isNull);
    expect(usual(DateTime(2027, 1, 1), [(DateTime(2027, 1, 5), 1)]), isNull, reason: 'nothing to measure against');
    expect(usualSpending(spent: const [], first: null, period: march, today: today), isNull);
  });

  test('money lasts until the day it goes below nothing', () {
    final d = DateTime(2027, 3, 10);
    expect(moneyLasts([(d, 50), (d, 0), (d, -5)]), (days: 2, more: false));
    expect(moneyLasts([(d, -1)]), (days: 0, more: false));
    expect(moneyLasts([(d, 50), (d, 1)]), (days: 2, more: true));
  });

  test('the money has to last until the salary, not some interest before it', () {
    final today = DateTime(2027, 3, 10);
    income(int day, int amount, {bool incoming = true}) =>
        Upcoming(UpcomingKind.recurring, day, '$day', DateTime(2027, 3, day), amount, 'EGP', incoming: incoming);
    final rates = Rates('EGP', const {});
    expect(nextIncome([income(9, 9000), income(12, 50), income(25, 8000), income(26, 8000), income(27, 9999, incoming: false)], today, rates)?.id, 25);
    expect(nextIncome(const [], today, rates), isNull);
  });

  test('a share stays between nothing and all', () {
    expect([shareOf(1, 2), shareOf(5, 2), shareOf(-5, 2), shareOf(1, 0), shareOf(0, 0)], [0.5, 1, 0, 1, 0]);
  });
}
