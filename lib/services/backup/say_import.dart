import 'package:drift/drift.dart';

import '../../data/db/database.dart';
import '../../l10n/tr.dart';
import '../../models/dates.dart';
import '../../models/money.dart';
import 'csv_mapping.dart';

/// An account named in a file from the app Say.
class SayAccount {
  SayAccount(this.name, this.currency, this.known, {required this.fresh});
  final String name, currency;

  /// The same account in Mint, if there is one.
  final Account? known;

  /// Nothing was recorded in it in Mint yet, so the file decides its balance.
  final bool fresh;

  /// Say keeps a balance set by hand, the first one too, as an "Adjustment" row.
  int opening = 0;
  int moved = 0;

  /// All adjustments, also those Mint leaves out.
  int adjusted = 0;
  AccountType type = AccountType.bank;
  int get balance => opening + moved;
}

typedef _Row = ({
  TxType type, DateTime date, int amount, String currency, SayAccount? from, SayAccount? to, int? toAmount, //
  String category, String title, String note,
});

/// One side of a transfer. [out] is null where the file does not tell.
class _Leg {
  _Leg(this.kind, this.out, this.id, this.date, this.account, this.amount, this.title, this.note);
  final String kind, id, title, note;
  final DateTime date;
  final SayAccount account;
  final int amount;
  bool? out;
  bool used = false;
}

/// The CSV that Say exports: a few lines of totals, then one row per
/// transaction. It names accounts and categories, but has nothing about
/// budgets, bills, goals or gam'eyas.
class SayImport {
  SayImport._(this.db, this.ws);
  final MintDatabase db;
  final int ws;
  final accounts = <SayAccount>[];
  final problems = <String>[];
  final _rows = <_Row>[];

  /// The categories to add.
  final _categories = <(String, bool)>{};
  int duplicates = 0;

  /// Adjustments of accounts that already have a balance in Mint.
  int adjustmentsLeft = 0;

  /// The period the file covers, null when it is everything.
  String? period;

  int get count => _rows.length;
  int get newCategories => _categories.length;
  Iterable<SayAccount> get fresh => accounts.where((a) => a.fresh);

  static const _columns = ['date', 'description', 'amount', 'currency', 'account', 'category', 'type', 'hint'];

  static bool isSay(CsvTable t) => {for (final h in t.header) h.toLowerCase()}.containsAll(_columns);

  /// Say's names for categories that Mint has under another one.
  static const _sameAs = {
    ('food', false): 'eating out', ('transportation', false): 'transport', ('utilities', false): 'bills & utilities',
    ('mobile & internet', false): 'phone & internet', ('rent', false): 'rent & home', ('home', false): 'rent & home',
    ('family', false): 'family & gifts', ('gifts', false): 'family & gifts', ('other', true): 'other income', //
  };

  static const _icons = {
    'restaurants': 'food', 'delivery': 'food', 'fuel': 'transport', 'car care': 'transport', 'clothes': 'shopping',
    'pharmacy': 'health', 'gym & sports': 'health', 'personal care': 'health', 'work': 'business', //
  };

  /// Checks the file without saving anything.
  static Future<SayImport> read(MintDatabase db, int ws, CsvTable table, String baseCurrency) async {
    final result = SayImport._(db, ws);
    final columns = {for (final (i, h) in table.header.indexed) h.toLowerCase(): i};
    final top = table.rows.first;
    if (table.first > 0 && table.cell(top, 0).toLowerCase() == 'scope') {
      final period = table.cell(top, 1);
      if (period.isNotEmpty && period.toLowerCase() != 'all time') result.period = period;
    }
    final known = await (db.select(db.accounts)..where((a) => a.workspaceId.equals(ws))).get();
    final txns = await db.ledgerDao.watchTransactions(ws).first;
    final used = {for (final t in txns) ...[t.accountId, t.toAccountId]};

    SayAccount account(String name, String currency) {
      bool same(String n, String c) => n.toLowerCase() == name.toLowerCase() && c == currency;
      final seen = result.accounts.where((a) => same(a.name, a.currency) || same(a.name, '')).firstOrNull ??
          result.accounts.where((a) => a.currency == currency && a.name == '$name ($currency)').firstOrNull;
      if (seen != null) return seen;
      Account? find(String n) =>
          known.where((a) => a.name.toLowerCase() == n.toLowerCase() && a.currency == currency).firstOrNull;
      // The name is taken by an account in another currency.
      final taken = known.any((a) => a.name.toLowerCase() == name.toLowerCase()) ||
          result.accounts.any((a) => a.name.toLowerCase() == name.toLowerCase());
      final own = find(name) == null && taken ? '$name ($currency)' : name;
      final match = find(own);
      final a = SayAccount(own, currency, match,
          fresh: match == null || match.openingBalance == 0 && !used.contains(match.id))
        ..type = match?.type ?? _typeOf(name);
      result.accounts.add(a);
      return a;
    }

    final rows = <_Row>[];
    final legs = <_Leg>[];
    final dayFirst = table.dayFirst(columns['date']) ?? true;
    for (final (n, row) in table.data) {
      String cell(String name) => table.cell(row, columns[name]);
      final date = parseCsvDate(cell('date'), dayFirst: dayFirst);
      if (date == null) {
        result.problems.add('Row {n}: the date "{value}" cannot be read'.tr({'n': n, 'value': cell('date')}));
        continue;
      }
      final name = cell('account');
      final currency = cell('currency').isEmpty ? baseCurrency : cell('currency').toUpperCase();
      final signed = parseMoney(cell('amount'), currency);
      if (signed == null || signed == 0) {
        result.problems.add('Row {n}: the amount "{value}" cannot be read'.tr({'n': n, 'value': cell('amount')}));
        continue;
      }
      final type = cell('type').toLowerCase();
      final to = name.isEmpty ? null : account(name, currency);
      final title = cell('description'), hint = cell('hint');
      final note = hint == title ? '' : hint;
      bool? out;
      switch (type) {
        case 'adjustment':
          if (to == null) continue; // Moves no balance.
          to.adjusted += signed;
          to.fresh ? to.opening += signed : result.adjustmentsLeft++;
          continue;
        case 'expense' || 'income' || 'refund':
          out = (type == 'expense') == (signed > 0);
          if (cell('counted').toLowerCase() != 'no') {
            rows.add((
              type: out ? TxType.expense : TxType.income, date: date, amount: signed.abs(), currency: currency,
              from: to, to: null, toAmount: null, category: cell('category'), title: title, note: note, //
            ));
            continue;
          }
        case 'transfer in' || 'atm in':
          out = false;
        case 'transfer out' || 'atm out' || 'atm' || 'savings':
          out = true;
        case 'transfer' || 'card payment':
          out = null;
        default:
          result.problems.add('Row {n}: type "{value}" is not known'.tr({'n': n, 'value': cell('type')}));
          continue;
      }
      if (to == null) {
        result.problems.add('Row {n}: this transfer names no account'.tr({'n': n}));
        continue;
      }
      if (type == 'atm in') to.type = AccountType.cash;
      legs.add(_Leg(type.split(' ').first, out, cell('transfer id'), date, to, signed.abs(), title, note));
    }

    // A card payment does not tell its direction. The card is the one being paid,
    // or the account that owes, by what each holds without these rows.
    final net = <SayAccount, int>{for (final a in result.accounts) a: a.adjusted};
    bool pays(SayAccount a, SayAccount b) {
      final aCard = a.type == AccountType.card, bCard = b.type == AccountType.card;
      return aCard == bCard ? net[a]! >= net[b]! : bCard;
    }

    for (final r in rows) {
      if (r.from case final a?) net[a] = net[a]! + (r.type.isOut ? -r.amount : r.amount);
    }
    for (final l in legs) {
      if (l.out case final out?) net[l.account] = net[l.account]! + (out ? -l.amount : l.amount);
    }
    // Rows of one transfer share an ID; older files have none.
    final waiting = <Object, List<_Leg>>{};
    for (final l in legs) {
      // Spending that is not counted is no transfer: only its ID can tell its other side.
      if (l.id.isEmpty && const {'expense', 'income', 'refund'}.contains(l.kind)) continue;
      final key = l.id.isNotEmpty ? l.id : (l.kind, l.date, l.amount, l.account.currency);
      final others = waiting.putIfAbsent(key, () => []);
      final other = others
          .where((o) => o.account != l.account && (o.out == null || l.out == null || o.out != l.out))
          .firstOrNull;
      if (other == null) {
        others.add(l);
        continue;
      }
      others.remove(other);
      final lOut = l.out ?? (other.out == null ? pays(l.account, other.account) : !other.out!);
      final (from, to) = lOut ? (l, other) : (other, l);
      l.used = other.used = true;
      rows.add((
        type: TxType.transfer, date: from.date, amount: from.amount, currency: from.account.currency,
        from: from.account, to: to.account, toAmount: to.amount, category: '',
        title: from.title.isEmpty ? to.title : from.title, note: from.note.isEmpty ? to.note : from.note, //
      ));
    }
    for (final l in legs.where((l) => !l.used)) {
      // In a file for part of the time, a bank account can look as if it owes.
      final owes = net[l.account]! < 0 && (result.period == null || l.account.type == AccountType.card);
      final out = l.out ?? !owes;
      rows.add((
        type: TxType.transfer, date: l.date, amount: l.amount, currency: l.account.currency,
        from: out ? l.account : null, to: out ? null : l.account, toAmount: out ? null : l.amount,
        category: '', title: l.title, note: l.note, //
      ));
    }

    final names = {for (final a in known) a.id: a.name.toLowerCase()};
    // Counted, because the same coffee can be bought twice in a day.
    final existing = <Object, int>{};
    for (final t in txns) {
      final id = (dayOf(t.date), t.type, t.amount, t.currency, names[t.accountId], names[t.toAccountId], t.title);
      existing[id] = (existing[id] ?? 0) + 1;
    }
    final categories = await db.ledgerDao.watchCategories(ws).first;
    for (final r in rows) {
      final id = (dayOf(r.date), r.type, r.amount, r.currency, r.from?.name.toLowerCase(), r.to?.name.toLowerCase(), r.title);
      if (existing[id] case final left? when left > 0) {
        existing[id] = left - 1;
        result.duplicates++;
        continue;
      }
      result._rows.add(r);
      r.from?.moved += r.type.isOut ? -r.amount : r.amount;
      r.to?.moved += r.toAmount!;
      if (r.category.isNotEmpty && _category(categories, r.category, r.type.isIncome) == null) {
        final income = r.type.isIncome;
        if (!result._categories.any((c) => c.$2 == income && c.$1.toLowerCase() == r.category.toLowerCase())) {
          result._categories.add((r.category, income));
        }
      }
    }
    return result;
  }

  static Category? _category(List<Category> all, String name, bool income) {
    Category? named(String? n) => all.where((c) => c.isIncome == income && c.name.toLowerCase() == n).firstOrNull;
    final n = name.toLowerCase();
    return named(n) ?? named(_sameAs[(n, income)]);
  }

  static AccountType _typeOf(String name) {
    bool has(String words) => RegExp(words, caseSensitive: false).hasMatch(name);
    if (has('cash(?!back)|كاش|نقد')) return has('vodafone|فودافون|orange|etisalat') ? AccountType.wallet : AccountType.cash;
    if (has('wallet|محفظ|fawry|فوري')) return AccountType.wallet;
    return has(r'credit|visa|master ?card|\bcard\b|فيزا|بطاق|كريدت') ? AccountType.card : AccountType.bank;
  }

  Future<void> save() => db.transaction(() async {
        final ids = <SayAccount, int>{};
        for (final a in accounts) {
          if (a.known case final known?) {
            ids[a] = known.id;
            if (a.fresh && a.opening != 0) {
              await (db.update(db.accounts)..where((t) => t.id.equals(known.id)))
                  .write(AccountsCompanion(openingBalance: Value(a.opening)));
            }
          } else {
            ids[a] = await db.into(db.accounts).insert(AccountsCompanion.insert(
                workspaceId: ws, name: a.name, type: a.type, currency: a.currency, openingBalance: Value(a.opening)));
          }
        }
        for (final (name, income) in _categories) {
          final icon = _icons[name.toLowerCase()];
          await db.into(db.categories).insert(CategoriesCompanion.insert(
              workspaceId: ws, name: name, isIncome: Value(income), icon: icon == null ? const Value.absent() : Value(icon)));
        }
        final categories = await db.ledgerDao.watchCategories(ws).first;
        await db.batch((b) => b.insertAll(db.transactions, [
              for (final r in _rows)
                TransactionsCompanion.insert(
                  workspaceId: ws,
                  type: r.type,
                  amount: r.amount,
                  currency: r.currency,
                  accountId: Value(ids[r.from]),
                  accountAmount: r.amount,
                  toAccountId: Value(ids[r.to]),
                  toAmount: Value(r.toAmount),
                  categoryId: Value(r.category.isEmpty ? null : _category(categories, r.category, r.type.isIncome)?.id),
                  date: r.date,
                  title: Value(r.title),
                  note: Value(r.note),
                ),
            ]));
      });
}
