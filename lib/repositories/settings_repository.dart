import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/draft.dart';
import '../models/dial.dart';
import '../models/home_card.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../models/payoff.dart';
import '../models/prices.dart';
import '../services/capture.dart';
import '../services/native.dart';
import '../services/text_parser.dart';
import 'capture_repository.dart';
import 'ledger_repository.dart';
import 'planning_repository.dart';

class AppSettings {
  AppSettings(this._v);
  final Map<String, String> _v;

  /// What waits to be confirmed, oldest first.
  List<Draft> get drafts => [
        for (final k in _v.keys.where((k) => k.startsWith(Draft.prefix)).toList()..sort()) ?Draft.read(k, _v[k]!),
      ];

  String get baseCurrency => _v['baseCurrency'] ?? 'EGP';

  /// First day of the budget month, e.g. payday. 1-28.
  int get monthStartDay => (int.tryParse(_v['monthStartDay'] ?? '') ?? 1).clamp(1, 28);
  String get themeMode => switch (_v['themeMode']) {
        final t? when const {'light', 'dark'}.contains(t) => t,
        _ => 'system', // Also for a name from a damaged backup, which would stop the app from opening.
      };
  /// The phone's language until one is chosen in Settings.
  bool get arabic => (_v['language'] ?? WidgetsBinding.instance.platformDispatcher.locale.languageCode) == 'ar';
  bool get reminders => _v['reminders'] == 'true';
  /// On until the user turns it off, here or, before 1.9.4, for cash withdrawals.
  bool get autoSms => (_v['autoSmsSince'] ?? _v['autoCashSince']) != '';

  /// Clear bank SMS since then are recorded without asking. Null while that is off, or not started.
  DateTime? get autoSmsSince => switch (int.tryParse(_v['autoSmsSince'] ?? '')) {
        final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
        null => null,
      };
  /// The account each sender of messages without a card number writes about: see [senderKey].
  Map<String, int> get smsSenders {
    try {
      return (jsonDecode(_v['smsSenders'] ?? '{}') as Map).cast<String, int>().map(MapEntry.new);
    } catch (_) {
      return const {}; // From a damaged backup.
    }
  }
  bool get smsImport => _v['smsImport'] == 'true';

  /// Looks for the logo of a company as its name is typed.
  bool get findLogos => _v['findLogos'] != 'false';

  /// What the dial on Home was last left on.
  DialView? get homeDial => DialView.values.asNameMap()[_v['homeDial']];

  /// Asks GitHub for a newer Mint when the app opens. Only this, [onlinePrices] and [findLogos] go online by themselves.
  bool get checkUpdates => _v['checkUpdates'] != 'false';

  /// Downloads exchange rates and metal prices when the app opens.
  bool get onlinePrices => _v['onlinePrices'] == null || _v['onlinePrices'] == 'true';

  /// See [MintDatabase.askAboutPrices].
  bool get askPrices => _v['onlinePrices'] == 'ask';

  /// The last downloaded prices. Null while [onlinePrices] is off.
  late final Prices? prices = onlinePrices ? Prices.parse(_v['prices']) : null;
  DateTime? get pricesAt => DateTime.tryParse(_v['pricesAt'] ?? '');

  /// Whether the user typed the price of [what] by hand, so the internet leaves
  /// it alone: a currency code, 'gold' for 24 karat, or the id of an asset.
  bool typed(String what) => _v['typed.$what'] == 'true';

  bool get flipToHide => _v['flipToHide'] == 'true';

  /// When reminders arrive, in minutes after midnight.
  int get reminderMinutes => (int.tryParse(_v['reminderMinutes'] ?? '') ?? 9 * 60).clamp(0, 24 * 60 - 1);

  /// How many days before the due date the first reminder comes. 0 is only on the day.
  int get reminderDays => (int.tryParse(_v['reminderDays'] ?? '') ?? 1).clamp(0, 14);

  /// The day of "Your week is ready", from 1 for Monday. Null when it is off.
  int? get weeklyDay => switch (int.tryParse(_v['weeklyDay'] ?? '')) {
        final d? when d >= 1 && d <= 7 => d,
        _ => null,
      };
  bool get budgetAlerts => _v['budgetAlerts'] == 'true';
  bool get runOutAlerts => _v['runOutAlerts'] == 'true';
  bool get cardAlerts => _v['cardAlerts'] == 'true';
  bool get postedAlerts => _v['postedAlerts'] == 'true';

  /// Alerts already given, so each comes once.
  Set<String> get alertsSent => {...?_v['alertsSent']?.split(',')};

  bool get autoBackup => _v['autoBackup'] == 'true';

  /// The user asked for a passphrase. The passphrase itself is in secure storage.
  bool get autoBackupSealed => _v['autoBackupSealed'] == 'true';

  /// Set while a backup runs and after one failed.
  DateTime? get autoBackupTriedAt => DateTime.tryParse(_v['autoBackupTriedAt'] ?? '');
  DateTime? get autoBackupAt => DateTime.tryParse(_v['autoBackupAt'] ?? '');

  /// The day of each automatic backup file that is kept, oldest first.
  String? get autoBackupDays => _v['autoBackupDays'];

  /// Why the last automatic backup failed. Null after one that worked.
  String? get autoBackupError => switch (_v['autoBackupError']) { null || '' => null, final e => e };

  /// Adds what InstaPay takes to transfers, until the user says theirs are free.
  bool get instapayFees => _v['instapayFees'] != 'false';

  /// Tell the user when a bank SMS arrives or is recorded. Needs [smsImport]. On with [autoSms]
  /// until the user says no, here or to Android.
  bool get liveSms => alertsUnasked ? autoSms : _v['liveSms'] == 'true';
  bool get alertsUnasked => _v['liveSms'] == null;
  bool get amountsHidden => _v['hideAmounts'] == 'true';
  bool get notificationImport => _v['notificationImport'] == 'true';

  /// Names by package of the apps whose notifications are never read.
  Map<String, String> get blockedApps {
    try {
      return (jsonDecode(_v['blockedApps'] ?? '{}') as Map).cast<String, String>().map(MapEntry.new);
    } catch (_) {
      return const {}; // From a damaged backup.
    }
  }

  /// When a full backup was last saved. After a restore, when that backup was made.
  DateTime? get lastBackupAt => DateTime.tryParse(_v['lastBackupAt'] ?? '');

  /// Parts left out of the net worth total.
  Set<WorthPart> get worthSkip {
    final names = (_v['worthSkip'] ?? '').split(',');
    return {for (final p in WorthPart.values) if (names.contains(p.name)) p};
  }

  /// What Home shows, in order.
  List<HomeCard> get homeCards => switch (_v['homeCards']) {
        null => HomeCard.usual,
        final s => [for (final n in {...s.split(',')}) for (final c in HomeCard.values) if (c.name == n) c],
      };

  /// The payments of zakat for the year that is not closed yet.
  /// Transactions that may be one end of a transfer between the user's accounts: see TransferQuestion.
  Set<int> get askTransfers => {for (final id in (_v['askTransfers'] ?? '').split(',')) ?int.tryParse(id)};

  /// Those of them that stayed in one bank: see [staysInBank].
  Set<int> get oneBank => {for (final id in (_v['oneBank'] ?? '').split(',')) ?int.tryParse(id)};

  /// Transactions from bank messages that were put in the likeliest account, by id, with that
  /// account and what tells the right one: see accountKey.
  Map<int, ({int account, String key})> get askAccounts => {
        for (final MapEntry(:key, :value) in (jsonDecode(_v['askAccounts'] ?? '{}') as Map).entries)
          int.parse(key as String): (account: (value as List)[0] as int, key: value[1] as String),
      };

  /// Repeats the user does not want to be asked about: see [repeatKey].
  Set<String> get notRepeats => {...?(jsonDecode(_v['notRepeats'] ?? 'null') as List?)?.cast<String>()};

  /// Repeats the user linked to a bill they follow: [repeatKey] and the bill's id.
  Map<String, int> get repeatLinks => {...?(jsonDecode(_v['repeatLinks'] ?? 'null') as Map?)?.cast<String, int>()};

  /// The accounts of Home in the user's order, by id. Those not in it come after.
  List<int> get accountOrder => [for (final id in (_v['accountOrder'] ?? '').split(',')) ?int.tryParse(id)];
  Set<int> get zakatPaid => {for (final id in (_v['zakatPaid'] ?? '').split(',')) ?int.tryParse(id)};
  DateTime? get zakatDue => DateTime.tryParse(_v['zakatDue'] ?? '');

  /// One gram of 24 karat gold in the base currency.
  int? get goldPrice => int.tryParse(_v['goldPrice'] ?? '');

  /// What the user can pay each month on top of what debts ask for, in the base currency.
  int get payoffExtra => max(0, int.tryParse(_v['payoffExtra'] ?? '') ?? 0);
  PayoffOrder get payoffOrder => PayoffOrder.values.asNameMap()[_v['payoffOrder']] ?? PayoffOrder.smallest;

  /// The karat of a gold asset, if it was chosen.
  int? karat(int asset) => int.tryParse(_v['karat.$asset'] ?? '');

  /// The account that last paid a credit card.
  int? payFrom(int card) => int.tryParse(_v['payFrom.$card'] ?? '');

  /// When the price of an asset was last typed in.
  DateTime? pricedAt(int asset) => DateTime.tryParse(_v['priced.$asset'] ?? '');

  /// Debts are left out unless asked for: whether they lower zakat is disputed.
  Set<ZakatPart> get zakatSkip => switch (_v['zakatSkip']) {
        null => {ZakatPart.owedByMe},
        final s => {for (final p in ZakatPart.values) if (s.split(',').contains(p.name)) p},
      };
  DateTime? get smsScannedTo => switch (int.tryParse(_v['smsScannedTo'] ?? '')) {
        final ms? when ms.abs() <= 8640000000000000 => DateTime.fromMillisecondsSinceEpoch(ms),
        _ => null, // Never scanned, or outside what DateTime can hold.
      };
}

/// What became of an SMS that just came. [late] is one that the inbox does not have yet.
enum Arrived { added, waiting, nothing, late }

/// A button of that notification. [id] goes to [SettingsRepository.answerTracked].
typedef TrackedAction = ({String id, String label, String? icon});

/// With the notification about what was added: [txn] and its category in [about].
typedef Arrival = ({Arrived outcome, String title, String text, int? txn, String about, List<TrackedAction> actions});

Arrival _only(Arrived outcome, {String title = '', String text = ''}) =>
    (outcome: outcome, title: title, text: text, txn: null, about: '', actions: const []);

class SettingsRepository {
  SettingsRepository(this.db);
  final MintDatabase db;

  /// Re-expresses exchange rates, budgets and the gold price in the new base currency.
  Future<void> changeBaseCurrency(Rates old, String base) async {
    if (base == old.base) return;
    final unit = old.rateOf(base) ?? (throw RuleException('Set the {currency} exchange rate first.'.tr({'currency': base})));
    await db.transaction(() async {
      for (final b in await db.select(db.budgets).get()) {
        await (db.update(db.budgets)..where((x) => x.id.equals(b.id)))
            .write(BudgetsCompanion(
                amount: Value(old.convert(b.amount, old.base, base)!), carried: Value(old.convert(b.carried, old.base, base)!)));
      }
      final settings = AppSettings(await db.settingsDao.readSettings());
      if (settings.goldPrice case final price?) {
        await db.settingsDao.put('goldPrice', '${old.convert(price, old.base, base)}');
      }
      if (settings.payoffExtra > 0) {
        await db.settingsDao.put('payoffExtra', '${old.convert(settings.payoffExtra, old.base, base)}');
      }
      // What was spent keeps its value of the time, in the new currency.
      final minor = minorUnits(base) / minorUnits(old.base) / unit;
      await db.customStatement('UPDATE transactions SET base_rate = base_rate * ?', [minor]);
      for (final d in await (db.select(db.debts)..where((d) => d.replaced.equals('').not())).get()) {
        await (db.update(db.debts)..where((x) => x.id.equals(d.id))).write(DebtsCompanion(replaced: Value(jsonEncode([
          for (final Map t in jsonDecode(d.replaced) as List) {...t, 'baseRate': switch (t['baseRate']) { final num r => r * minor, _ => null }},
        ]))));
      }
      await db.delete(db.exchangeRates).go();
      for (final e in {...old.perUnit, old.base: 1.0}.entries) {
        if (e.key != base) await db.settingsDao.setRate(e.key, e.value / unit);
      }
      // The same rate, seen from the other side.
      await db.settingsDao.put('typed.${old.base}', '${settings.typed(base)}');
      await db.settingsDao.put('typed.$base', '');
      await db.settingsDao.put('baseCurrency', base);
    });
  }

  static String _key(SmsMessage m) =>
      sha256.convert(utf8.encode('${m.sender}|${m.date.millisecondsSinceEpoch}|${m.body}')).toString();

  /// Reads new inbox messages and queues bank SMS for review. The rest are
  /// dropped without being stored.
  Future<int> scanSms(AppSettings s, DateTime now) async {
    await db.settingsDao.dropOldPending(now);
    // Overlap by a day in case a message arrived late; keys prevent repeats.
    // A last scan in the future means the clock was wrong then.
    final last = s.smsScannedTo;
    final since = last == null
        ? now.subtract(const Duration(days: 60))
        : (last.isAfter(now) ? now : last).subtract(const Duration(days: 1));
    final messages = await Native.readSms(since);
    final rules = await db.select(db.captureRules).get();
    final accounts = await db.select(db.accounts).get();
    final rows = [
      for (final m in messages)
        if (readMessage(rules, m.sender, m.body, accounts: accounts, senders: s.smsSenders) != null)
          SmsItemsCompanion.insert(
            key: _key(m),
            sender: m.sender,
            body: m.body,
            date: m.date,
            status: SmsStatus.pending,
          ),
    ];
    await db.settingsDao.addSms(rows);
    await db.settingsDao.put('smsScannedTo', '${now.millisecondsSinceEpoch}');
    return rows.length;
  }

  /// Records each new message that leaves no doubt, and money sent or received,
  /// for which Home asks about the other end. One whose account is not known goes to the
  /// likeliest, and Home asks that too. The rest wait for the user. Returns how many.
  Future<int> addClear(AppSettings s, int ws, Rates rates) async {
    if (!s.smsImport || !s.autoSms) return 0;
    final since = s.autoSmsSince;
    if (since == null) {
      // The user may have entered the earlier ones by hand, so those are left to look at.
      await db.settingsDao.put('autoSmsSince', '${DateTime.now().millisecondsSinceEpoch}');
      return 0;
    }
    final accounts = await db.ledgerDao.watchAccounts(ws).first;
    Future<List<Capture>> read() async => readCaptures(
      items: await db.settingsDao.watchPendingSms().first,
      accounts: accounts,
      rules: await db.select(db.captureRules).get(),
      txns: await db.ledgerDao.watchTransactions(ws, TxFilter(from: since.subtract(const Duration(days: 7)))).first,
      senders: s.smsSenders,
      recorded: await db.settingsDao.recordedSms(since.subtract(const Duration(days: 7))),
      guess: true,
    );
    final captures = await read();
    final categories = await db.ledgerDao.watchCategories(ws).first;
    final oneAccount = accounts.where((a) => !a.archived && a.type != AccountType.cash).length == 1;
    var added = 0;
    final clear = [
      for (final c in captures)
        if (!c.sms.date.isBefore(since))
          if (c.isPlain(oneAccount: oneAccount)) (c, false) else ...[
            if (c.mayBeOwn) (c, true),
            if (c.other case final o? when o.mayBeOwn) (o, true),
          ],
    ];
    if (clear.isEmpty) return 0;
    final told = <int, ToldBalance>{};
    await db.transaction(() async {
      for (final (c, ask) in clear) {
        try {
          if (ask
              ? await importSms(c.sms, c.parsed, c.side!, categories, rates,
                  type: c.outOf == null ? TxType.income : TxType.expense, categoryId: c.categoryId, ask: true, askAccount: c.guessed ? accountKey(c) ?? '' : null)
              : await importSms(c.sms, c.parsed, c.account!, categories, rates,
                  type: c.type, to: c.to, categoryId: c.categoryId, other: c.other?.sms, askAccount: c.guessed ? accountKey(c) ?? '' : null)) {
            added++;
            for (final x in [c, if (!ask) ?c.other]) {
              if (!x.guessed) noteBalance(told, x.sms, x.parsed, x.matched ?? x.side);
            }
          }
        } on Exception {
          // Such as a missing exchange rate: it waits, and does not hold up the others.
        }
      }
    });
    if (told.isNotEmpty) await CaptureRepository(db).followLimits(told, accountsOf(await read()), rates);
    return added;
  }

  /// Handles the SMS with this [body], which arrived in the last [minutes]. Says what became of it.
  Future<Arrival> recordArrived(String body, {int minutes = 1, Duration wait = const Duration(milliseconds: 700)}) async {
    final s = AppSettings(await db.settingsDao.readSettings());
    if (!s.smsImport || !s.autoSms) return _only(Arrived.waiting);
    if (parseBankSms(body, keyword: CaptureKind.expense) == null) return _only(Arrived.nothing);
    String plain(String t) => t.replaceAll(RegExp(r'\s+'), ' ').trim();
    // The phone's SMS app may still be saving it. An older one with the same words is another message.
    for (var i = 0; i < 8; i++) {
      if (i > 0) await Future<void>.delayed(wait);
      final now = DateTime.now();
      final found = (await Native.readSms(now.subtract(Duration(minutes: minutes)))).where((m) => plain(m.body) == plain(body)).lastOrNull;
      if (found == null) continue;
      await scanSms(s, now);
      final ws = await db.ledgerDao.watchWorkspace().first;
      await addClear(s, ws.id, Rates(s.baseCurrency, await db.settingsDao.watchRates().first));
      final row = await (db.select(db.smsItems)..where((x) => x.key.equals(_key(found)))).getSingleOrNull();
      return switch (row?.status) {
        SmsStatus.imported => await _told(found.date, parseBankSms(body, keyword: CaptureKind.expense)!.amount),
        SmsStatus.pending => _only(Arrived.waiting),
        _ => _only(Arrived.nothing),
      };
    }
    return _only(Arrived.late);
  }

  /// What to say about the transaction of [amount] recorded from the SMS of [date].
  Future<Arrival> _told(DateTime date, int amount) async {
    final t = await (db.select(db.transactions)
          ..where((x) => x.date.equals(date) & x.amount.equals(amount) & x.title.equals(adjustmentTitle).not())
          ..orderBy([(x) => OrderingTerm.desc(x.id)])
          ..limit(1))
        .getSingleOrNull();
    // The other message of the same transfer may have been recorded in its place.
    if (t == null) return _only(Arrived.added, title: 'Mint recorded a bank message'.tr(), text: 'Tap to open Mint.'.tr());
    return _describe(t);
  }

  /// The answer to a button of the notification about [txn]: another category, or whether it counts.
  Future<Arrival> answerTracked(int txn, String answer) => db.transaction(() async {
        Future<Txn?> find() => (db.select(db.transactions)..where((x) => x.id.equals(txn))).getSingleOrNull();
        final t = await find();
        if (t == null || !(t.type.isExpense || t.type.isIncome)) return _only(Arrived.nothing);
        final change = switch (answer) {
          'skip' => const TransactionsCompanion(uncounted: Value(true)),
          'count' => const TransactionsCompanion(uncounted: Value(false)),
          _ => TransactionsCompanion(categoryId: Value(int.parse(answer))),
        };
        final category = change.categoryId.present ? await _category(change.categoryId.value) : null;
        // Deleted since.
        if (change.categoryId.present && category?.isIncome != t.type.isIncome) return _describe(t);
        await (db.update(db.transactions)..where((x) => x.id.equals(txn))).write(change);
        await LedgerRepository(db).learnCategory(t.title, category?.id);
        return _describe((await find())!, moved: category);
      });

  Future<Category?> _category(int? id) async =>
      id == null ? null : await (db.select(db.categories)..where((c) => c.id.equals(id))).getSingleOrNull();

  /// The two categories most likely meant when [t] got the wrong one: those used most.
  Future<List<Category>> _others(Txn t) async {
    final all = [
      for (final c in await db.ledgerDao.watchCategories(t.workspaceId).first)
        if (c.isIncome == t.type.isIncome && c.id != t.categoryId) c,
    ];
    final recent = await (db.select(db.transactions)
          ..where((x) => x.workspaceId.equals(t.workspaceId) & x.categoryId.isNotNull())
          ..orderBy([(x) => OrderingTerm.desc(x.date)])
          ..limit(200))
        .get();
    final uses = <int, int>{};
    for (final x in recent) {
      uses[x.categoryId!] = (uses[x.categoryId!] ?? 0) + 1;
    }
    const usual = ['shopping', 'food', 'groceries', 'bills', 'salary', 'other'];
    int rank(Category c) => usual.contains(c.icon) ? usual.indexOf(c.icon) : usual.length;
    all.sort((a, b) {
      final byUse = (uses[b.id] ?? 0).compareTo(uses[a.id] ?? 0);
      return byUse != 0 ? byUse : rank(a).compareTo(rank(b));
    });
    return all.take(2).toList();
  }

  Future<Arrival> _describe(Txn t, {Category? moved}) async {
    final account = t.accountId == null ? null : await db.ledgerDao.account(t.accountId!);
    final category = await _category(t.categoryId), spent = t.type.isExpense, may = spent || t.type.isIncome;
    final s = AppSettings(await db.settingsDao.readSettings());
    final fee = await LedgerRepository(db).instapayFeeWith(t);
    return (
      outcome: Arrived.added,
      title: [
        formatMoney(t.type.isOut ? -t.amount : t.amount, t.currency, sign: true),
        if (t.title.isNotEmpty) t.title else t.type.label.tr(),
      ].join(' · '),
      text: t.uncounted
          ? (spent ? 'Not counted as spending. The balance still changed.' : 'Not counted as income. The balance still changed.').tr()
          : moved != null
              ? (t.title.isEmpty ? 'Moved to {category}.' : 'Moved to {category}. Next time {name} goes there by itself.')
                  .tr({'category': moved.name.tr(), 'name': t.title})
              : s.askAccounts[t.id]?.account == t.accountId && t.accountId != null
                  ? 'Which account is it? Tap to choose.'.tr()
                  : [
                      'Recorded in {account}.'.tr({'account': account?.name.tr() ?? ''}),
                      if (fee != null) '${'InstaPay fee'.tr()}: ${formatMoney(fee.amount, fee.currency)}',
                    ].join(' '),
      // Home asks about its account, so a tap goes there.
      txn: t.id,
      about: t.uncounted ? '' : category?.name.tr() ?? '',
      actions: [
        if (may && t.uncounted)
          (id: 'count', label: (spent ? 'Count it as spending' : 'Count it as income').tr(), icon: null)
        else if (may) ...[
          for (final c in await _others(t)) (id: '${c.id}', label: c.name.tr(), icon: c.icon),
          (id: 'skip', label: (spent ? 'Not an expense' : 'Not income').tr(), icon: null),
        ],
      ],
    );
  }

  /// Adds the transaction in a bank message, unless the message was already
  /// imported or ignored. Without a [type] the message decides. [other] is the
  /// message about the receiving end of a transfer. With [ask], Home asks whether
  /// its other end is another account of the user, and with [askAccount] whether [account]
  /// is the right one. False if nothing was added.
  Future<bool> importSms(SmsItem s, BankSms p, Account account, List<Category> categories, Rates rates,
      {TxType? type, Account? to, int? categoryId, SmsItem? other, bool ask = false, String? askAccount}) {
    final kind = type ?? (p.isIncome ? TxType.income : TxType.expense);
    final ledger = LedgerRepository(db);
    return db.transaction(() async {
      if (!await db.settingsDao.setSmsStatus(s.key, SmsStatus.imported)) return false;
      if (other != null && !await db.settingsDao.setSmsStatus(other.key, SmsStatus.imported)) {
        throw RuleException('This message was already added or ignored.'.tr());
      }
      final chosen = categories.where((c) => c.id == categoryId && c.isIncome == kind.isIncome).firstOrNull;
      final id = await ledger.saveTxn(
        workspaceId: account.workspaceId,
        type: kind,
        amount: p.amount,
        currency: p.currency,
        account: account,
        toAccount: to,
        categoryId: chosen?.id ??
            await ledger.suggestCategory(account.workspaceId, p.merchant, categories, isIncome: kind.isIncome),
        date: s.date,
        title: p.merchant,
        rates: rates,
      );
      await PlanningRepository(db, ledger).settleBill(id);
      final fee = kind.isIncome ? 0 : instapayFeeOf(s, p, account, to);
      if (fee > 0 && AppSettings(await db.settingsDao.readSettings()).instapayFees) {
        await ledger.addInstapayFee(account, fee, s.date, rates);
      }
      if (askAccount != null) await db.settingsDao.changeAskAccounts((asked) => asked['$id'] = [account.id, askAccount]);
      if (ask) {
        await db.settingsDao.changeAskTransfers((ids) => ids..add(id));
        if (staysInBank(s, p, account)) await db.settingsDao.changeAskTransfers((ids) => ids..add(id), key: 'oneBank');
      }
      return true;
    });
  }
}
