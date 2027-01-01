import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../data/db/daos/ledger_dao.dart';
import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/money.dart';
import '../models/reports.dart';
import '../services/capture.dart';
import '../services/capture_native.dart';
import '../services/text_parser.dart';
import 'ledger_repository.dart';
import 'settings_repository.dart';

/// What a bank says is left in an account or, when [available], to spend on a credit card.
typedef ToldBalance = ({DateTime at, int amount, bool available});

/// Rules about bank messages, payment notifications and balances told by banks.
class CaptureRepository {
  CaptureRepository(this.db);
  final MintDatabase db;

  // Rules

  Stream<List<CaptureRule>> watchRules() =>
      (db.select(db.captureRules)..orderBy([(r) => OrderingTerm.asc(r.phrase.lower())])).watch();

  /// Inserts, or changes the rule with the same id or phrase. A rule that
  /// ignores also takes the messages it covers off the waiting list.
  /// [learnedFrom]: the account of the message that taught it. Its own word is changed, if it
  /// has that one, or it would go before what was learned.
  Future<void> saveRule(CaptureRulesCompanion row, {int? learnedFrom}) => db.transaction(() async {
        final phrase = row.phrase.value.trim();
        if (phrase.length < 2) throw RuleException('Enter at least two letters to look for.'.tr());
        final rules = await db.select(db.captureRules).get();
        if (learnedFrom != null && rules.any((r) => r.onlyAccountId == learnedFrom && r.phrase.toLowerCase() == phrase.toLowerCase())) {
          row = row.copyWith(onlyAccountId: Value(learnedFrom));
        }
        final same = rules.where((r) => 
            r.phrase.toLowerCase() == phrase.toLowerCase() && r.onlyAccountId == row.onlyAccountId.value).firstOrNull;
        final id = row.id.present ? row.id.value : same?.id;
        if (same != null && same.id != id) throw RuleException('“{phrase}” is already there.'.tr({'phrase': phrase}));
        final values = row.copyWith(id: const Value.absent(), phrase: Value(phrase));
        id == null
            ? await db.into(db.captureRules).insert(values)
            : await (db.update(db.captureRules)..where((r) => r.id.equals(id))).write(values);
        await _followRules();
      }).then((_) => applySettings());

  /// Puts the waiting messages in step with the keywords, and has the inbox read again for older ones.
  Future<void> _followRules() async {
    final now = await db.select(db.captureRules).get();
    final accounts = await db.select(db.accounts).get();
    final senders = AppSettings(await db.settingsDao.readSettings()).smsSenders;
    final waiting = await db.settingsDao.watchPendingSms().first;
    bool ignored(SmsItem s) => ruleFor(now, s.sender, s.body, accounts: accounts, senders: senders)?.kind == CaptureKind.ignore;
    await db.settingsDao.ignoreSms([
      for (final s in waiting)
        if (ignored(s)) s.key,
    ]);
    final lost = [
      for (final s in waiting)
        if (!ignored(s) && readMessage(now, s.sender, s.body, accounts: accounts, senders: senders) == null) s.key,
    ];
    if (lost.isNotEmpty) await (db.delete(db.smsItems)..where((s) => s.key.isIn(lost))).go();
    await db.settingsDao.put('smsScannedTo', '');
  }

  Future<void> deleteRule(CaptureRule r) async {
    await db.transaction(() async {
      await (db.delete(db.captureRules)..where((x) => x.id.equals(r.id))).go();
      await _followRules();
    });
    await applySettings();
  }

  /// Remembers that messages like [c] are about [account], which the user chose for it: by the
  /// card number in it, else by its sender. Returns what was learned, or null.
  Future<String?> learnAccount(Capture c, Account account) async {
    if (c.sms.app != null || c.matched != null || c.kindFromRule || account.type == AccountType.cash) return null;
    return switch (accountKey(c)) {
      null => null,
      final key => await _learn(key, account) ? (c.parsed.cardDigits ?? c.sms.sender.trim()) : null,
    };
  }

  /// Remembers that an [accountKey] is about [account]. False if that told nothing new.
  Future<bool> _learn(String key, Account account) async {
    final name = key.substring(1);
    if (key.startsWith('#')) {
      await LedgerRepository(db).addDigits(await db.ledgerDao.account(account.id), name);
      return true;
    }
    final row = await (db.select(db.settings)..where((s) => s.key.equals('smsSenders'))).getSingleOrNull();
    final senders = AppSettings({'smsSenders': ?row?.value}).smsSenders;
    if (senders[name] == account.id) return false;
    // One that writes about two accounts tells nothing: 0 is no account.
    await db.settingsDao.put('smsSenders', jsonEncode({...senders, name: senders.containsKey(name) ? 0 : account.id}));
    return !senders.containsKey(name);
  }

  /// Says that [txns], which Mint put in the likeliest account, are about [account].
  /// Returns whether messages like them go there from now on.
  Future<bool> answerAccount(Iterable<int> txns, String key, Account account, Rates rates) => db.transaction(() async {
        final ledger = LedgerRepository(db);
        for (final id in txns) {
          final t = await (db.select(db.transactions)..where((x) => x.id.equals(id))).getSingleOrNull();
          if (t == null || t.accountId == account.id) continue;
          await ledger.saveTxn(
              id: id, workspaceId: t.workspaceId, type: t.type, amount: t.amount, currency: t.currency, account: account,
              toAccount: t.toAccountId == null ? null : await db.ledgerDao.account(t.toAccountId!), toAmount: t.toAmount,
              categoryId: t.categoryId, date: t.date, title: t.title, note: t.note, rates: rates);
        }
        final learned = key.isNotEmpty && await _learn(key, account);
        await db.settingsDao.changeAskAccounts((asked) => asked.removeWhere((id, _) => txns.contains(int.parse(id))));
        return learned;
      });

  // Transfers

  /// Says what the other end of [t] was: the user's own account [other], or null when it was
  /// spent or earned. The other end's own record or waiting message is then done with.
  Future<void> answerTransfer(Txn t, Account? other, Rates rates) => db.transaction(() async {
        final asked = <int>{};
        await db.settingsDao.changeAskTransfers((ids) {
          ids.remove(t.id);
          asked.addAll(ids);
          return ids;
        });
        await db.settingsDao.changeAskTransfers((ids) => ids..remove(t.id), key: 'oneBank');
        if (other == null) return;
        // As it is now: it may have been changed since the question was shown.
        final now = await (db.select(db.transactions)..where((x) => x.id.equals(t.id))).getSingleOrNull();
        if (now == null || now.accountId == null || (now.type != TxType.expense && now.type != TxType.income)) return;
        final ledger = LedgerRepository(db), sent = now.type == TxType.expense;
        final same = [
          for (final x in await (db.select(db.transactions)..where((x) => x.accountId.equals(other.id))).get())
            if (!isAdjustment(x) && isOtherEndOf(x, now)) x,
        ];
        final end = same.where((x) => asked.contains(x.id)).firstOrNull;
        final fee = sent || end == null ? null : await ledger.instapayFeeWith(end);
        if (end != null) {
          await ledger.deleteTxn(end, withFee: false);
          await db.settingsDao.changeAskTransfers((ids) => ids..remove(end.id));
        } else if (same.isNotEmpty) {
          throw RuleException('The same amount is already recorded in {account}. Delete it there first, so it is not counted twice.'
              .tr({'account': other.name.tr()}));
        }
        final account = await db.ledgerDao.account(now.accountId!);
        await ledger.saveTxn(
            id: now.id, workspaceId: now.workspaceId, type: TxType.transfer, amount: now.amount, currency: now.currency,
            account: sent ? account : other, accountAmount: sent ? now.accountAmount : null,
            toAccount: sent ? other : account, toAmount: sent ? null : now.accountAmount,
            date: now.date, title: now.title.isEmpty ? end?.title ?? '' : now.title, note: now.note, rates: rates);
        if (fee != null) {
          instapayCharges(other, account)
              ? await ledger.moveInstapayFee(fee, fee.amount, other, now.date, rates)
              : await ledger.deleteTxn(fee);
        }
        if (end != null) return;
        final settings = AppSettings(await db.settingsDao.readSettings());
        final waiting = readCaptures(
            items: await db.settingsDao.pendingSms(),
            accounts: await db.select(db.accounts).get(),
            rules: await db.select(db.captureRules).get(),
            senders: settings.smsSenders,
            txns: const []);
        final message = otherEnd(now, waiting, account: other);
        if (message == null) return;
        await db.settingsDao.setSmsStatus(message.sms.key, SmsStatus.imported);
        final took = sent || !settings.instapayFees ? 0 : instapayFeeOf(message.sms, message.parsed, other, account);
        if (took > 0) await ledger.addInstapayFee(other, took, now.date, rates);
      });

  // Payment notifications

  /// Tells the Android side what is switched on. The settings in the database
  /// decide, so this also puts things right after a restore.
  Future<void> applySettings() async => CaptureNative.configure(AppSettings(await db.settingsDao.readSettings()), [
        for (final r in await db.select(db.captureRules).get())
          if (r.kind case final kind? when kind != CaptureKind.ignore) r.phrase,
      ]);

  /// Moves payment notifications kept by Android's side to the messages to review.
  Future<void> drainNotifications() async {
    await db.settingsDao.dropOldPending(DateTime.now());
    final lines = await CaptureNative.readNotifications();
    if (lines.isEmpty) return;
    final rules = await db.select(db.captureRules).get();
    final accounts = await db.select(db.accounts).get();
    final AppSettings(blockedApps: blocked, smsSenders: senders) = AppSettings(await db.settingsDao.readSettings());
    final rows = <SmsItemsCompanion>[];
    for (final line in lines) {
      final Map n;
      try {
        n = jsonDecode(line) as Map;
      } catch (_) {
        continue; // Cut off by a crash.
      }
      final app = '${n['app']}', sender = '${n['label']}', body = '${n['text']}', at = n['date'];
      if (at is! int || blocked.containsKey(app)) continue;
      if (readMessage(rules, sender, body, accounts: accounts, senders: senders) == null) continue;
      rows.add(SmsItemsCompanion.insert(
        key: sha256.convert(utf8.encode('$app|$at|$body')).toString(),
        sender: sender,
        body: body,
        date: DateTime.fromMillisecondsSinceEpoch(at),
        status: SmsStatus.pending,
        app: Value(app),
      ));
    }
    await db.settingsDao.addSms(rows);
    await CaptureNative.forgetNotifications(lines);
  }

  Expression<bool> _waitingFrom($SmsItemsTable s, String? app) =>
      s.status.equalsValue(SmsStatus.pending) & (app == null ? s.app.isNotNull() : s.app.equals(app));

  Future<int> waitingNotifications() async =>
      (await (db.select(db.smsItems)..where((s) => _waitingFrom(s, null))).get()).length;

  /// Off also deletes the messages not reviewed yet. The inbox still has them,
  /// so turning it on again looks for them as if for the first time.
  Future<void> setSmsImport(bool on) async {
    await db.transaction(() async {
      await db.settingsDao.put('smsImport', '$on');
      if (on) {
        // From now on, so nothing that comes before Mint is opened again is missed.
        final s = AppSettings(await db.settingsDao.readSettings());
        if (s.autoSms) await db.settingsDao.put('autoSmsSince', '${DateTime.now().millisecondsSinceEpoch}');
        return;
      }
      await (db.delete(db.smsItems)..where((s) => s.status.equalsValue(SmsStatus.pending) & s.app.isNull())).go();
      await db.settingsDao.put('smsScannedTo', '');
    });
    await applySettings();
  }

  /// Off also deletes what was kept and not reviewed.
  Future<void> setNotificationImport(bool on) async {
    await db.transaction(() async {
      await db.settingsDao.put('notificationImport', '$on');
      if (!on) await (db.delete(db.smsItems)..where((s) => _waitingFrom(s, null))).go();
    });
    await applySettings();
  }

  /// Never reads [app] again and drops its waiting messages.
  Future<void> blockApp(String app, String label) => _setBlocked(app, label);
  Future<void> unblockApp(String app) => _setBlocked(app, null);

  Future<void> _setBlocked(String app, String? label) async {
    await db.transaction(() async {
      final apps = {...AppSettings(await db.settingsDao.readSettings()).blockedApps}..remove(app);
      if (label != null) {
        apps[app] = label;
        await (db.delete(db.smsItems)..where((s) => _waitingFrom(s, app))).go();
      }
      await db.settingsDao.put('blockedApps', jsonEncode(apps));
    });
    await applySettings();
  }

  // Balances

  /// How far off Mint is from the [told] balance of [accountId]. Null when they
  /// agree, or when something newer was added, so the two cannot be compared.
  Future<({Account account, int current, int target})?> balanceGap(int accountId, ToldBalance told, Rates rates) async {
    final account = await db.ledgerDao.account(accountId);
    final since = await db.ledgerDao
        .watchTransactions(account.workspaceId, TxFilter(accountId: accountId, from: told.at))
        .first;
    if (since.any((t) => t.date.isAfter(told.at))) return null;
    final current = (await db.ledgerDao.watchBalances(account.workspaceId).first)[accountId]!;
    final target = told.available ? told.amount - (account.creditLimit ?? 0) + await _heldOn(account, rates) : told.amount;
    return current == target ? null : (account: account, current: current, target: target);
  }

  /// The part of the limit that installments not charged yet take.
  Future<int> _heldOn(Account card, Rates rates) async {
    final plans = await (db.select(db.debts)..where((d) => d.cardId.equals(card.id))).get();
    final payments = await (db.select(db.transactions)..where((t) => t.debtId.isIn(plans.map((d) => d.id)))).get();
    return heldOn(card, [for (final d in plans) DebtStatus(d, payments)], rates);
  }

  /// Brings each credit card in [told] to what its bank says is left to spend, and takes it
  /// out of [told]. Those in [busy] wait: a message about them is still to be added.
  Future<void> followLimits(Map<int, ToldBalance> told, Set<int?> busy, Rates rates) async {
    for (final id in [for (final e in told.entries) if (e.value.available && !busy.contains(e.key)) e.key]) {
      final at = told.remove(id)!;
      final gap = await balanceGap(id, at, rates);
      // More than the whole limit: the bank raised it, and Mint does not know to what.
      if (gap == null || at.amount > gap.account.creditLimit!) continue;
      await LedgerRepository(db).correctBalance(gap.account, current: gap.current, target: gap.target, at: at.at);
    }
  }
}

/// The balance in the bank's message, with the account it is about. For a credit card
/// it is what is left to spend.
(Account, ToldBalance)? toldBalance(SmsItem s, BankSms p, Account? account) {
  if (account == null) return null;
  if (account.type == AccountType.card) {
    final left = p.available;
    if (left == null || (account.creditLimit ?? 0) <= 0 || (left.currency ?? account.currency) != account.currency) return null;
    // Read as hundredths, which these are not.
    if (left.currency == null && minorUnits(account.currency) != 100) return null;
    return (account, (at: s.date, amount: left.amount, available: true));
  }
  final b = p.balance;
  return b == null || account.currency != b.currency ? null : (account, (at: s.date, amount: b.amount, available: false));
}

/// Keeps the newest balance of each account in [all].
void noteBalance(Map<int, ToldBalance> all, SmsItem s, BankSms p, Account? account) {
  if (toldBalance(s, p, account) case (final a, final told)?) {
    if (all[a.id]?.at.isAfter(told.at) != true) all[a.id] = told;
  }
}

/// The accounts that [waiting] messages are about.
Set<int?> accountsOf(Iterable<Capture> waiting) => {
      for (final c in waiting)
        for (final x in [c, ?c.other]) ...[x.matched?.id, x.account?.id, x.to?.id],
    };
