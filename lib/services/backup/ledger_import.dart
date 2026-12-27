import 'package:drift/drift.dart';

import '../../data/db/database.dart';
import '../../l10n/tr.dart';
import '../../models/dates.dart';
import '../../models/money.dart';
import '../../repositories/ledger_repository.dart';
import 'csv_mapping.dart';

/// An account named in the file.
class LedgerAccount {
  LedgerAccount(this.name, this.currency, this.known, this.owned, {required this.fresh}) : asset = owned?.kind;
  final String name, currency;

  /// What this is when it is something owned, not an account. The file cannot tell.
  AssetKind? asset;

  /// The same thing in Mint, if it is there already. Its value stays.
  final Asset? owned;

  /// The same account in Mint, if there is one.
  final Account? known;

  /// Nothing was recorded in it in Mint yet, so the file decides its balance.
  final bool fresh;

  /// The file keeps a balance set by hand, the first one too, as an "Adjustment" row.
  int opening = 0;
  int moved = 0;

  /// All adjustments, also those Mint leaves out.
  int adjusted = 0;
  AccountType type = AccountType.bank;
  int get balance => opening + moved;
}

typedef _Row = ({
  TxType type, DateTime date, int amount, String currency, LedgerAccount? from, LedgerAccount? to, int? toAmount, //
  String category, String title, String note,
});

/// One side of a transfer. [out] is null where the file does not tell.
class _Leg {
  _Leg(this.kind, this.out, this.id, this.date, this.account, this.amount, this.title, this.note);
  final String kind, id, title, note;
  final DateTime date;
  final LedgerAccount account;
  final int amount;
  bool? out;
  bool used = false;
}

/// A CSV with a whole ledger: a few lines of totals, then one row per
/// transaction, with signed balance adjustments and transfers in two rows. It
/// names accounts and categories, but has nothing about budgets, bills, goals
/// or gam'eyas, and does not tell a bank account from a flat.
class LedgerImport {
  LedgerImport._(this.db, this.ws);
  final MintDatabase db;
  final int ws;
  final accounts = <LedgerAccount>[];
  final problems = <String>[];

  /// All rows of the file, and those that will be added.
  final _all = <_Row>[], _rows = <_Row>[];
  late final List<Txn> _txns;
  late final List<Category> _known;
  late final Map<int, String> _names;

  /// The categories to add.
  final _categories = <(String, bool)>{};
  int duplicates = 0;

  /// Adjustments of accounts that already have a balance in Mint.
  int adjustmentsLeft = 0;

  /// The period the file covers, null when it is everything.
  String? period;

  int get count => _rows.length;
  int get newCategories => _categories.length;
  Iterable<LedgerAccount> get fresh => accounts.where((a) => a.fresh);

  /// Says what [a] is: one of [AccountType] or [AssetKind].
  void setKind(LedgerAccount a, Enum kind) {
    a.asset = kind is AssetKind ? kind : null;
    if (kind is AccountType) a.type = kind;
    _settle();
  }

  static const _columns = ['date', 'description', 'amount', 'currency', 'account', 'category', 'type', 'hint'];

  static bool fits(CsvTable t) => {for (final h in t.header) h.toLowerCase()}.containsAll(_columns);

  /// The file's names for categories that Mint has under another one.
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
  static Future<LedgerImport> read(MintDatabase db, int ws, CsvTable table, String baseCurrency) async {
    final result = LedgerImport._(db, ws);
    final columns = {for (final (i, h) in table.header.indexed) h.toLowerCase(): i};
    final top = table.rows.first;
    if (table.first > 0 && table.cell(top, 0).toLowerCase() == 'scope') {
      final period = table.cell(top, 1);
      if (period.isNotEmpty && period.toLowerCase() != 'all time') result.period = period;
    }
    final known = await (db.select(db.accounts)..where((a) => a.workspaceId.equals(ws))).get();
    final assets = await (db.select(db.assets)..where((a) => a.workspaceId.equals(ws))).get();
    final txns = await db.ledgerDao.watchTransactions(ws).first;
    final used = {for (final t in txns) ...[t.accountId, t.toAccountId]};

    LedgerAccount account(String name, String currency) {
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
      final owned = match != null
          ? null
          : assets.where((x) => x.name.toLowerCase() == own.toLowerCase() && x.currency == currency).firstOrNull;
      final a = LedgerAccount(own, currency, match, owned,
          fresh: match == null || match.openingBalance == 0 && !used.contains(match.id))
        ..type = match?.type ?? _typeOf(name);
      if (match == null) a.asset ??= _assetOf(name);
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
    final net = <LedgerAccount, int>{for (final a in result.accounts) a: a.adjusted};
    bool pays(LedgerAccount a, LedgerAccount b) {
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

    return result
      .._all.addAll(rows)
      .._txns = txns
      .._known = await db.ledgerDao.watchCategories(ws).first
      .._names = {for (final a in known) a.id: a.name.toLowerCase()}
      .._settle();
  }

  /// Works out what is new and what each account ends up with. Something owned
  /// takes no transactions: they become its value, and the other side stays.
  void _settle() {
    _rows.clear();
    _categories.clear();
    duplicates = 0;
    for (final a in accounts) {
      a.moved = 0;
    }
    // Counted, because the same coffee can be bought twice in a day.
    final existing = <Object, int>{};
    for (final t in _txns) {
      final id = (dayOf(t.date), t.type, t.amount, t.currency, _names[t.accountId], _names[t.toAccountId], t.title);
      existing[id] = (existing[id] ?? 0) + 1;
    }
    for (final r in _all) {
      final from = r.from?.asset == null ? r.from : null, to = r.to?.asset == null ? r.to : null;
      if (from == null) r.from?.moved += r.type.isOut ? -r.amount : r.amount;
      if (to == null) r.to?.moved += r.toAmount!;
      if (r.type == TxType.transfer && from == null && to == null) continue;
      final id = (dayOf(r.date), r.type, r.amount, r.currency, from?.name.toLowerCase(), to?.name.toLowerCase(), r.title);
      if (existing[id] case final left? when left > 0) {
        existing[id] = left - 1;
        duplicates++;
        continue;
      }
      _rows.add((
        type: r.type, date: r.date, amount: r.amount, currency: r.currency, from: from, to: to,
        toAmount: to == null ? null : r.toAmount, category: r.category, title: r.title, note: r.note, //
      ));
      from?.moved += r.type.isOut ? -r.amount : r.amount;
      to?.moved += r.toAmount!;
      if (r.category.isNotEmpty && _category(_known, r.category, r.type.isIncome) == null) {
        final income = r.type.isIncome;
        if (!_categories.any((c) => c.$2 == income && c.$1.toLowerCase() == r.category.toLowerCase())) {
          _categories.add((r.category, income));
        }
      }
    }
  }

  static Category? _category(List<Category> all, String name, bool income) {
    Category? named(String? n) => all.where((c) => c.isIncome == income && c.name.toLowerCase() == n).firstOrNull;
    final n = name.toLowerCase();
    return named(n) ?? named(_sameAs[(n, income)]);
  }

  /// A first guess, which the user checks before anything is saved.
  static AssetKind? _assetOf(String name) {
    bool has(String words) => RegExp(words, caseSensitive: false).hasMatch(name);
    // Banks with a house or land in their name.
    if (has(r'bank|بنك|تمويل|finance|\bcard\b|visa|فيزا|بطاق')) return null;
    if (has('certificate|شهاد')) return AssetKind.certificate;
    if (has(r'\b(flat|apartment|house|villa|chalet|land|property|real estate|shop)\b|شق[ةه]|عقار|فيلا|شالي|عمار[ةه]|(^|\s)(ال)?([أا]رض|بيت|محل)(\s|$)')) {
      return AssetKind.property;
    }
    if (has(r'\b(car|vehicle|motorcycle|scooter)\b|عربي[ةه]|سيار[ةه]|موتوسيكل')) return AssetKind.vehicle;
    if (has(r'\b(thndr|fund|funds|stocks?|shares|crypto|bitcoin|investments?)\b|ثاندر|صندوق|[أا]سهم|استثمار')) return AssetKind.investment;
    return null;
  }

  static AccountType _typeOf(String name) {
    bool has(String words) => RegExp(words, caseSensitive: false).hasMatch(name);
    if (has('cash(?!back)|كاش|نقد')) return has('vodafone|فودافون|orange|etisalat') ? AccountType.wallet : AccountType.cash;
    if (has('wallet|محفظ|fawry|فوري')) return AccountType.wallet;
    return has(r'credit|visa|master ?card|\bcard\b|فيزا|بطاق|كريدت') ? AccountType.card : AccountType.bank;
  }

  Future<void> save() => db.transaction(() async {
        final ids = <LedgerAccount, int>{};
        for (final a in accounts) {
          if (a.asset case final kind?) {
            if (a.owned != null) continue;
            if (a.balance < 0) throw RuleException('{name} is below zero, so it stays an account.'.tr({'name': a.name}));
            await db.into(db.assets).insert(AssetsCompanion.insert(
                workspaceId: ws, name: a.name, kind: kind, quantity: 1, unitPrice: a.balance,
                currency: a.currency));
            continue;
          }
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
                  toAccountId: Value(r.to == null ? null : ids[r.to]),
                  toAmount: Value(r.toAmount),
                  categoryId: Value(r.category.isEmpty ? null : _category(categories, r.category, r.type.isIncome)?.id),
                  date: r.date,
                  title: Value(r.title),
                  note: Value(r.note),
                ),
            ]));
      });
}
