import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../l10n/tr.dart';
import '../models/draft.dart';
import '../models/money.dart';
import 'ledger_repository.dart';
import 'planning_repository.dart';

class DraftRepository {
  DraftRepository(this.db, this.ledger, this.planning);
  final MintDatabase db;
  final LedgerRepository ledger;
  final PlanningRepository planning;

  Future<void> add(Draft d) => db.settingsDao.put('${Draft.prefix}${DateTime.now().microsecondsSinceEpoch}', d.toJson());

  /// False when it was confirmed or removed already.
  Future<bool> remove(Draft d) async => await (db.delete(db.settings)..where((s) => s.key.equals(d.key))).go() > 0;

  /// Records all of [drafts], or none.
  Future<void> confirm(List<Draft> drafts, int ws, Rates rates) => db.transaction(() async {
        final accounts = {for (final a in await (db.select(db.accounts)..where((a) => a.archived.equals(false))).get()) a.id: a};
        final categories = await (db.select(db.categories)..where((c) => c.workspaceId.equals(ws))).get();
        for (final d in drafts) {
          if (!await remove(d)) continue;
          final account = accounts[d.account];
          // Closed or deleted since.
          if (account == null) throw RuleException('Tap {name} and choose its account.'.tr({'name': nameOf(d, categories)}));
          final category = categories.where((c) => c.id == d.category && c.isIncome == d.type.isIncome).firstOrNull?.id ??
              await ledger.suggestCategory(ws, d.title, categories, isIncome: d.type.isIncome);
          if (d.repeat case final every?) {
            LedgerRepository.inCurrencyOf(account, d.amount, d.currency, rates);
            await planning.saveRule(RecurringRulesCompanion.insert(
                workspaceId: ws, title: nameOf(d, categories), type: d.type, amount: d.amount, currency: d.currency, accountId: account.id,
                categoryId: Value(category), note: Value(d.note), frequency: every, startDate: d.date, isSubscription: Value(d.subscription)));
          } else {
            await ledger.saveTxn(
                workspaceId: ws, type: d.type, amount: d.amount, currency: d.currency, account: account, categoryId: category,
                date: d.date, title: d.title, note: d.note, rates: rates);
          }
        }
        // A rule posts its own first transaction if the date has come.
        if (drafts.any((d) => d.repeat != null)) await planning.postDue(DateTime.now(), rates);
      });

  static String nameOf(Draft d, List<Category> categories) => d.title.isNotEmpty
      ? d.title
      : categories.where((c) => c.id == d.category).firstOrNull?.name.tr() ?? d.type.label;
}
