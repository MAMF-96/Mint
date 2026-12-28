import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/dates.dart';
import 'package:mint/models/money.dart';
import 'package:mint/models/reports.dart';
import 'package:mint/services/auth_service.dart';
import 'package:mint/services/backup/csv.dart';
import 'package:mint/services/text_parser.dart';

void main() {
  test('money parses, formats and respects currency decimals', () {
    expect(parseMoney('1,234.56', 'EGP'), 123456);
    expect(parseMoney('٨٥٫٥', 'EGP'), 8550);
    expect(parseMoney('1.5', 'KWD'), 1500);
    expect(parseMoney('-20', 'EGP'), -2000);
    for (final bad in ['', 'abc', '1.2.3', '-', '.']) {
      expect(parseMoney(bad, 'EGP'), isNull, reason: bad);
    }
    expect(formatMoney(123450, 'EGP'), 'EGP 1,234.50');
    expect(formatMoney(-500000, 'EGP'), '−EGP 5,000');
    expect(moneyToInput(123400, 'EGP'), '1234');
    expect(moneyToInput(123450, 'EGP'), '1234.50');
  });

  test('conversion handles decimals and never guesses a missing rate', () {
    const rates = Rates('EGP', {'USD': 50, 'KWD': 160});
    expect(rates.toBase(10000, 'USD'), 500000);
    expect(rates.convert(1000, 'KWD', 'USD'), 320);
    expect(rates.toBase(100, 'EUR'), isNull);
  });

  test('dates clamp to month ends without drifting', () {
    final start = DateTime(2027, 1, 31);
    expect(occurrenceDate(start, Frequency.monthly, 1), DateTime(2027, 2, 28));
    expect(occurrenceDate(start, Frequency.monthly, 2), DateTime(2027, 3, 31));
    expect(occurrenceDate(DateTime(2028, 2, 29), Frequency.yearly, 1), DateTime(2029, 2, 28));
    expect(nextDayOfMonth(31, DateTime(2027, 2, 10)), DateTime(2027, 2, 28));
    expect(nextDayOfMonth(5, DateTime(2026, 12, 10)), DateTime(2027, 1, 5));
    expect(nextDayOfMonth(10, DateTime(2026, 12, 10, 18)), DateTime(2026, 12, 10));
  });

  test('safe to spend sets aside bills due this month', () {
    const budget = Budget(id: 1, workspaceId: 1, amount: 1000000, alertPercent: 80, carried: 0);
    Upcoming bill(int amount, DateTime date, {bool spending = true}) =>
        Upcoming(UpcomingKind.recurring, 1, 'x', date, amount, 'EGP', isSpending: spending);
    int safe(int spent, List<Upcoming> bills) => safeToSpend(
        overall: BudgetStatus(budget, spent), upcoming: bills, rates: const Rates('EGP', {}),
        today: DateTime(2026, 1, 22), end: DateTime(2026, 2));
    expect(safe(400000, []), 60000);
    expect(safe(400000, [
      bill(100000, DateTime(2026, 1, 20)), // late
      bill(100000, DateTime(2026, 1, 31)),
      bill(100000, DateTime(2026, 2)), // next month
      bill(100000, DateTime(2026, 1, 30), spending: false), // a transfer
    ]), 40000);
    expect(safe(950000, [bill(100000, DateTime(2026, 1, 25))]), lessThan(0));
  });

  test('a comma is a thousands separator unless it can only be a decimal one', () {
    for (final (text, value) in [('1,250', 125000), ('12,50', 1250), ('1.250,75', 125075), ('1,250.75', 125075), ('0,500', 50), ('1,234,567', 123456700), ('١٢٫٥', 1250), ('-7,5', -750)]) {
      expect(parseMoney(text, 'EGP'), value, reason: text);
    }
    expect(plainNumber('48,5'), '48.5');
  });

  test('Islamic dates and seasons', () {
    // 1 Ramadan 1446 and 10 Dhu al-Hijja 1445, as the tabular calendar gives them.
    expect(daysBetween(hijriToDate(1446, 9, 1), DateTime(2025, 3, 1)).abs(), lessThan(2));
    expect(daysBetween(hijriToDate(1445, 12, 10), DateTime(2024, 6, 16)).abs(), lessThan(2));
    final ramadan = nextSeason(Season.ramadan, DateTime(2026, 12, 27));
    expect(daysBetween(ramadan, DateTime(2027, 2, 8)).abs(), lessThan(2));
    // On the day itself the next one is a lunar year away.
    expect(daysBetween(ramadan, nextSeason(Season.ramadan, ramadan)), inInclusiveRange(354, 355));
    expect(nextSeason(Season.school, DateTime(2026, 9, 20)), DateTime(2027, 9, 20));
    for (var y = 2020; y < 2060; y++) {
      for (final s in Season.values) {
        final day = DateTime(y, 6, 15), next = nextSeason(s, day);
        expect(daysBetween(day, next), inInclusiveRange(1, 366), reason: '$s $y');
      }
    }
  });

  test('prices compare with the oldest of the last 12 months', () {
    const item = PriceItem(id: 1, workspaceId: 1, name: 'Oil', currency: 'EGP');
    PricePoint point(int id, int amount, DateTime date) => PricePoint(id: id, itemId: 1, amount: amount, date: date, place: '');
    final today = DateTime(2026, 12, 27);
    final all = [point(1, 4000, DateTime(2025, 1, 1)), point(2, 6000, DateTime(2026, 2, 1)), point(3, 8500, DateTime(2026, 12, 1))];
    expect(PriceStatus(item, all, today).change, closeTo(0.4167, 0.001));
    expect(PriceStatus(item, all.take(1), today).change, isNull);
    expect(averageChange([PriceStatus(item, all, today), PriceStatus(item, const [], today)]), closeTo(0.4167, 0.001));
    expect(averageChange(const []), isNull);
  });

  test('budget months start on payday', () {
    final p = Period.containing(DateTime(2027, 1, 24), 25);
    expect((p.start, p.end), (DateTime(2026, 12, 25), DateTime(2027, 1, 25)));
    expect(p.contains(DateTime(2027, 1, 25)), isFalse);
    expect(p.shift(1), Period.containing(DateTime(2027, 1, 25), 25));
  });

  test('quick notes in English and Arabic', () {
    expect(parseQuickNote('coffee 85', 'EGP'), (title: 'coffee', amount: 8500, currency: 'EGP', isIncome: false));
    expect(parseQuickNote('قهوة ٨٥ جنيه', 'EGP'), (title: 'قهوة', amount: 8500, currency: 'EGP', isIncome: false));
    expect(parseQuickNote('hotel 120 usd', 'EGP')?.currency, 'USD');
    expect(parseQuickNote('مرتب 20,000', 'EGP'), (title: 'مرتب', amount: 2000000, currency: 'EGP', isIncome: true));
    expect(parseQuickNote('coffee', 'EGP'), isNull);
    expect(parseQuickNote('h2o 15', 'EGP')?.amount, 1500);
  });

  group('bank SMS', () {
    void check(String body, int? amount, {bool income = false, String? card, String? merchant, String currency = 'EGP'}) {
      final p = parseBankSms(body);
      expect(p?.amount, amount, reason: body);
      if (amount == null) return;
      expect(p!.isIncome, income, reason: body);
      expect(p.currency, currency, reason: body);
      expect(p.cardDigits, card, reason: body);
      if (merchant != null) expect(p.merchant, merchant, reason: body);
    }

    test('purchases', () {
      check('Your credit card ending with 1234 was used for a purchase of EGP 450.75 at CARREFOUR MAADI on 12/11. Available limit EGP 20,000.00',
          45075, card: '1234', merchant: 'CARREFOUR MAADI');
      check('تم خصم مبلغ 250.00 جم من بطاقة رقم **** 5678 عند طلبات بتاريخ 12/11 الرصيد المتاح 1000 جم',
          25000, card: '5678', merchant: 'طلبات');
      check('Card ****9876 charged USD 9.99 at NETFLIX.COM', 999, card: '9876', currency: 'USD', merchant: 'NETFLIX.COM');
    });

    test('money in', () {
      check('Your account 1122 has been credited with EGP 15,000.00 salary', 1500000, income: true, card: '1122');
      check('تم إيداع ٥٠٠ جنيه في حسابك', 50000, income: true);
      check('Refund of EGP 100 for your purchase at AMAZON', 10000, income: true, merchant: 'AMAZON');
    });

    test('ignores codes, failures and chatter', () {
      check('Your OTP is 123456 for purchase of EGP 500 at NOON', null);
      check('Transaction declined: purchase of EGP 500 at NOON', null);
      check('كود التفعيل 1234 لعملية شراء 500 جنيه', null);
      check('See you at 5, bring 200 EGP', null);
      check('Your available balance is EGP 5,000', null);
    });
  });

  test('CSV round-trips and defuses formulas', () {
    final rows = [
      ['a,b', 'say "hi"', 'line\nbreak', '', 'قهوة'],
      ['=HYPERLINK("x")', '-5.50', '+cmd', '@x', 'plain'],
    ];
    final text = toCsv(rows);
    expect(text, contains("'=HYPERLINK"));
    expect(text, contains(',-5.50,'));
    expect(parseCsv('\uFEFF$text'), rows);
    expect(parseCsv('date;amount\n2027-01-01;5\n\n'), [['date', 'amount'], ['2027-01-01', '5']]);
  });

  test('PBKDF2 matches the published vector and lockout grows', () {
    final hash = pbkdf2('password', 'salt'.codeUnits, 4096);
    expect(hash.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    expect([4, 5, 6, 40].map((n) => lockoutFor(n).inSeconds), [0, 30, 60, 3600]);
  });
}
