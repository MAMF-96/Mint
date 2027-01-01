import 'package:drift/drift.dart' show Value;

import '../data/db/database.dart';
import '../models/brands.dart';
import '../models/dates.dart';
import '../models/money.dart';
import '../models/reports.dart' show SentAmount, isAdjustment;
import 'text_parser.dart';

/// What Mint proposes to add for a bank message, or for two messages that are
/// the two ends of one transfer.
class Capture {
  Capture({
    required this.sms,
    required this.parsed,
    required this.kind,
    this.kindSure = true,
    this.accountsSure = true,
    this.sideSure = true,
    this.guessed = false,
    this.account,
    this.to,
    this.matched,
    this.categoryId,
    this.kindFromRule = false,
    this.other,
  });
  final SmsItem sms;
  final BankSms parsed;

  /// Never [CaptureKind.ignore].
  final CaptureKind kind;
  final bool kindSure, accountsSure, kindFromRule;

  /// Whether [side] is known, though the other end of a transfer may not be.
  final bool sideSure;

  /// Whether [side] is only the likeliest account, for Home to ask about.
  final bool guessed;

  /// Where the money moved or, for a transfer, where it came from.
  final Account? account;
  final Account? to;

  /// The account whose card digits are in the message.
  final Account? matched;

  /// From a rule the user made.
  final int? categoryId;

  /// The message that tells the receiving end of the same transfer.
  final Capture? other;

  /// A transaction or a waiting message that may be the same payment.
  Txn? sameAs;
  SmsItem? sameAsMessage;

  /// [sameAs] left or reached another account, and this may be the other end of it.
  bool isOtherEnd = false;

  bool get isTransfer => kind == CaptureKind.transfer;
  bool get isDuplicate => sameAs != null || sameAsMessage != null;

  /// Safe to add without a look.
  bool get isCertain => kindSure && accountsSure && account != null && (!isTransfer || to != null);

  /// Clear enough to be recorded without the user. Beyond [isCertain], it must not be
  /// half of a transfer between the user's accounts, whose other message is still to
  /// come: with one account at a bank there is none ([oneAccount]).
  bool isPlain({required bool oneAccount}) {
    if (!isCertain || isDuplicate || !_trusted(sms) || !(other == null || _trusted(other!.sms))) return false;
    // An offer can have the keyword and a price too, but not the number of the user's card.
    if (saysNotYet(sms.body) || !parsed.known && matched == null) return false;
    if (isTransfer || kindFromRule || parsed.shape == SmsShape.purchase || oneAccount) return true;
    return !saysTransfer(sms.body) && (kind == CaptureKind.expense ? parsed.merchant.isNotEmpty : saysEarned(sms.body));
  }

  /// Money clearly left or reached one account, but what it was for or where its other end
  /// is stays open. It is recorded as spent or income, and Home asks.
  bool get mayBeOwn =>
      parsed.known && sideSure && side != null && !isDuplicate && !(kindFromRule && !isTransfer) &&
      parsed.shape != SmsShape.purchase &&
      _trusted(sms) && !saysNotYet(sms.body);

  /// Any app can post a notification, and anyone can write from a phone number or an
  /// email address. Banks have a name or a short code.
  static bool _trusted(SmsItem s) => s.app == null && !RegExp(r'^\+?[\d ]{7,}$|@').hasMatch(s.sender.trim());

  TxType get type => switch (kind) {
        CaptureKind.income => TxType.income,
        CaptureKind.transfer => TxType.transfer,
        _ => TxType.expense,
      };

  /// The merchant, else who sent it: what a rule is remembered by.
  String get phrase => parsed.merchant.isEmpty ? sms.sender.trim() : parsed.merchant;

  Account? get outOf => kind == CaptureKind.income ? null : account;
  Account? get into => isTransfer ? to : kind == CaptureKind.income ? account : null;

  /// The account the message is about, when it tells one end only.
  Account? get side => outOf ?? into;
}

final _instant = RegExp(r'تحويل\S* (?:ال)?لحظ|\bIPN[ -]+outward', caseSensitive: false);
final _ipnPurchase = RegExp(r'\bIPN[ -]+purchase', caseSensitive: false);
final _namesFee = RegExp(r'\b(?:fees?|charges?|commission)\b|رسوم|عمول[ةه]|مصاريف', caseSensitive: false);

/// Whether InstaPay can charge for money sent from [from], to [to] or to someone else when that
/// is null. Between two accounts at one bank it is free, and it sends no cash, no other currency and nothing to cards.
bool instapayCharges(Account from, Account? to) =>
    from.currency == 'EGP' && from.type != AccountType.cash && from.type != AccountType.card &&
    (to == null || to.currency == 'EGP' && to.type != AccountType.cash && to.type != AccountType.card) &&
    (to == null || brandOf(from.name) == null || brandOf(from.name) != brandOf(to.name));

final _named = RegExp(r'instapay|[إا]نستا ?باي|\bIPN\b', caseSensitive: false);

/// Whether [s] tells of a transfer that stayed in the bank of [account]: the banks write
/// "تحويل لحظي" or IPN for those to or from another one.
bool staysInBank(SmsItem s, BankSms p, Account account) =>
    account.type == AccountType.bank && brandOf(account.name) != null && p.shape == SmsShape.other &&
    saysTransfer(s.body) && !_instant.hasMatch(s.body) && !_named.hasMatch(s.body);

/// Whether [other] can be at the bank of [account]. Its name may not tell.
bool mayShareBank(Account account, Account other) =>
    other.id != account.id && !other.archived && other.type == AccountType.bank && (brandOf(other.name) ?? brandOf(account.name)) == brandOf(account.name);

/// What InstaPay took for the money out of [from] that [s] tells of, 0 when it took none:
/// only for those that say "تحويل لحظي", "IPN outward" or "IPN purchase", as the user asked, and not any that name InstaPay.
int instapayFeeOf(SmsItem s, BankSms p, Account from, Account? to) =>
    p.currency == 'EGP' && instapayCharges(from, to) &&
            (p.shape == SmsShape.other && _instant.hasMatch(s.body) || _ipnPurchase.hasMatch(s.body)) &&
            // Its amount may have the fee in it already, or be the fee.
            !_namesFee.hasMatch(s.body)
        ? instapayFee(p.amount)
        : 0;

/// The last 4 digits of each card or account number in what the user typed, whole numbers
/// too. Null if one of them is too short.
List<String>? lastFours(String typed) {
  final result = <String>{};
  for (final part in asciiDigits(typed).split(RegExp('[,،;/\n]'))) {
    final groups = [for (final m in RegExp(r'\d+').allMatches(part)) m[0]!];
    if (groups.isEmpty) continue;
    // "1234 5678" is two cards, "1234 5678 1234 5678" is one.
    final apart = groups.length < 4 && groups.every((g) => g.length == 4);
    for (final n in apart ? groups : [groups.join()]) {
      if (n.length < 4) return null;
      result.add(n.substring(n.length - 4));
    }
  }
  return [...result];
}

/// Whether [digits] can be the end of a long number that Mint 1.9.8 and before cut into
/// fours from its start, losing the last ones: 1000123457382 was kept as 1000,1234,5738.
bool _wasCut(Account a, String? digits) {
  final kept = a.cardDigits.split(',');
  return digits != null && kept.length > 1 && kept.last.length == 4 &&
      (digits.startsWith(kept.last.substring(1)) || digits.startsWith(kept.last.substring(2)));
}

/// The account whose card digits include [digits].
Account? matchAccount(List<Account> accounts, String? digits) => _matches(accounts, digits).firstOrNull;

List<Account> _matches(List<Account> accounts, String? digits) => digits == null
    ? const []
    : [
        for (final a in accounts)
          if (!a.archived && a.cardDigits.split(',').any((d) => d.trim() == digits)) a,
      ];

/// The rule for a message: the one with the longest phrase found in it. A word of one of
/// the [accounts] is only looked for in messages that can be about that account, and there
/// it goes before the same word for every message.
CaptureRule? ruleFor(List<CaptureRule> rules, String sender, String body,
    {List<Account> accounts = const [], Map<String, int> senders = const {}}) {
  final text = asciiDigits('$sender\n$body').toLowerCase();
  late final about = _aboutWhich(sender, body, accounts, senders);
  var found = <CaptureRule>[];
  for (final r in rules) {
    final phrase = asciiDigits(r.phrase).trim().toLowerCase();
    if (phrase.isEmpty || found.isNotEmpty && phrase.length < found.first.phrase.trim().length) continue;
    // Short ones only as whole words: "we" is a phone company, "were" is not.
    final there = phrase.length > 3
        ? text.contains(phrase)
        : RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(phrase)}(?![\\p{L}\\p{N}])', unicode: true).hasMatch(text);
    if (!there || r.onlyAccountId != null && !about.any((a) => a.id == r.onlyAccountId)) continue;
    // It may be another account's, and an ignored message is not seen again.
    if (r.onlyAccountId != null && r.kind == CaptureKind.ignore && about.length > 1) continue;
    if (found.isNotEmpty && phrase.length > found.first.phrase.trim().length) found = [];
    found.add(r);
  }
  if (found.isEmpty) return null;
  final own = found.where((r) => r.onlyAccountId != null);
  if (own.isEmpty) return found.last;
  if (own.every((r) => r.onlyAccountId == own.first.onlyAccountId)) return own.last;
  // A word of two accounts, and the message does not tell which: it is kept, and the user says.
  final r = own.where((r) => r.kind != CaptureKind.ignore).firstOrNull ?? own.first;
  return r.copyWith(onlyAccountId: const Value(null), accountId: const Value(null), toAccountId: const Value(null), categoryId: const Value(null));
}

/// Those of [accounts] that a message can be about: the ones it names, else the ones at the
/// bank that sent it, else any whose own number is not another.
List<Account> _aboutWhich(String sender, String body, List<Account> accounts, Map<String, int> senders) {
  final open = [for (final a in accounts) if (!a.archived) a];
  // Any keyword does: only the numbers in it are read.
  final p = parseBankSms(body, keyword: CaptureKind.expense);
  final named = [..._matches(open, p?.cardDigits), ..._matches(open, p?.otherDigits)];
  if (named.isNotEmpty) return named;
  if (isPhoneService(sender, body)) return const [];
  if (p != null) {
    if (_guess(sender, body, p, open, senders) case final a?) return [a];
  }
  final holder = holderOf(sender, body);
  return [
    for (final a in open)
      if (p?.cardDigits == null || a.cardDigits.trim().isEmpty)
        if (holder == null || (brandOf(a.name) ?? holder) == holder) a,
  ];
}

/// Reads a message with the user's keywords. Null when there is nothing to add or they say to ignore it.
BankSms? readMessage(List<CaptureRule> rules, String sender, String body,
    {List<Account> accounts = const [], Map<String, int> senders = const {}}) {
  final kind = ruleFor(rules, sender, body, accounts: accounts, senders: senders)?.kind;
  return kind == CaptureKind.ignore ? null : parseBankSms(body, keyword: kind);
}

/// What to propose for each waiting message, newest first. Messages under an
/// "always ignore" rule are left out. [apart] holds the keys of messages the
/// user said are not one transfer, [asked] the transactions Home asks about.
/// [senders] tells whose account a sender writes about, as the user chose before, and
/// [recorded] when the messages already added came. With [guess], a payment whose account
/// is not known gets the likeliest one.
List<Capture> readCaptures({
  required List<SmsItem> items,
  required List<Account> accounts,
  required List<CaptureRule> rules,
  required List<Txn> txns,
  Set<String> apart = const {},
  Set<int> asked = const {},
  Map<String, int> senders = const {},
  Set<DateTime> recorded = const {},
  bool guess = false,
}) {
  final open = [for (final a in accounts) if (!a.archived) a];
  final all = [
    for (final s in items)
      if (readMessage(rules, s.sender, s.body, accounts: open, senders: senders) case final p?)
        _propose(s, p, open, ruleFor(rules, s.sender, s.body, accounts: open, senders: senders), senders, guess),
  ];
  // The same payment told by SMS and by the bank's app: the SMS stays.
  for (final c in all) {
    if (c.sms.app == null) continue;
    c.sameAsMessage = all
        .where((o) => o.sms.app != c.sms.app && o.sameAsMessage == null && !identical(o, c) && _samePayment(c, o))
        .firstOrNull
        ?.sms;
  }
  // One transfer told by both banks, each naming both accounts: the first stays.
  final told = <Capture>[];
  for (final c in all.reversed) {
    if (c.isDuplicate || !_namesBoth(c, open)) continue;
    final same = told.where((o) => _sameTransfer(c, o)).firstOrNull;
    same == null ? told.add(c) : c.sameAsMessage = same.sms;
  }
  final result = _pair(all, apart);
  txns = [for (final t in txns) if (!isAdjustment(t)) t];
  final paid = _withShares(txns);
  for (final c in result) {
    c.sameAs = paid.where((t) => _isSame(c, t) && !_isAnother(c, t, recorded)).firstOrNull;
    if (c.isDuplicate) continue;
    c.sameAs = txns.where((t) => asked.contains(t.id) && _isOtherEnd(c, t)).firstOrNull;
    c.isOtherEnd = c.sameAs != null;
  }
  return result;
}

/// The account a message without known digits is about: the one the user chose for this
/// sender before, else the only one at the bank that sent it.
Account? _guess(String sender, String body, BankSms p, List<Account> open, Map<String, int> senders) {
  // Digits Mint does not know may be of another card, unless the account has none written.
  final fits = [
    for (final a in open)
      if (a.type != AccountType.cash && (p.cardDigits == null || a.cardDigits.trim().isEmpty)) a,
  ];
  if (isPhoneService(sender, body)) return null;
  if (senders[_senderKey(sender)] case final id?) return fits.where((a) => a.id == id).firstOrNull;
  final holder = holderOf(sender, body);
  if (holder == null) return null;
  final all = [for (final a in open) if (a.type != AccountType.cash) a];
  var own = [for (final a in all) if (brandOf(a.name) == holder) a];
  if (own.isEmpty && all.length == 1) own = [for (final a in all) if (brandOf(a.name) == null) a];
  final credit = _creditCard.hasMatch(body);
  if (credit || own.length > 1) own = [for (final a in own) if ((a.type == AccountType.card) == credit) a];
  // With two at the bank, the number may be one that the user did not write in the other.
  return own.length == 1 && fits.contains(own.single) ? own.single : null;
}

/// The likeliest account for a payment when nothing tells it for sure: one at the bank that
/// wrote, of the right kind, the main one first.
Account? _likely(String sender, String body, BankSms p, List<Account> open) {
  final holder = holderOf(sender, body);
  if (!p.known || _offer.hasMatch(body) || isPhoneService(sender, body)) return null;
  if (p.cardDigits == null && p.balance == null && (holder == null || !_proof.hasMatch(asciiDigits(body)))) return null;
  var fits = [for (final a in open) if (a.type != AccountType.cash) a];
  final credit = _creditCard.hasMatch(body);
  for (final better in <bool Function(Account)>[
    (a) => _wasCut(a, p.cardDigits) && (brandOf(a.name) ?? holder) == (holder ?? brandOf(a.name)),
    (a) => holder == null || (brandOf(a.name) ?? holder) == holder,
    if (credit) (a) => a.type == AccountType.card,
    (a) => brandOf(a.name) == holder,
    (a) => (a.type == AccountType.card) == credit,
    (a) => a.cardDigits.trim().isEmpty,
    (a) => a.isDefault,
  ]) {
    final some = [for (final a in fits) if (better(a)) a];
    if (some.isNotEmpty) fits = some;
  }
  return fits.firstOrNull;
}

/// What tells the account of messages like [c]: "#" and the card number in it, else "@" and its
/// sender. Null when neither does.
String? accountKey(Capture c) {
  if (c.sms.app != null || isPhoneService(c.sms.sender, c.sms.body)) return null;
  final digits = c.parsed.cardDigits;
  if (digits == null) return '@${senderKey(c.sms)}';
  // A transfer can name the account of who got the money, so there it has to say "your account".
  final mine = !saysTransfer(c.sms.body) ||
      RegExp('(?:your|حساب(?:ك|كم)|بطاقت(?:ك|كم)|محفظت(?:ك|كم))(?:(?!\\bto\\b|إلى|الى)[^.\n]){0,40}$digits', caseSensitive: false)
          .hasMatch(asciiDigits(c.sms.body));
  return mine ? '#$digits' : null;
}

final _creditCard = RegExp(r'credit card|[إا]?ئتمان', caseSensitive: false);

/// What [Capture] is remembered by when only its sender says which account it is about.
String senderKey(SmsItem s) => _senderKey(s.sender);
String _senderKey(String sender) => sender.trim().toLowerCase();

/// Something only a real payment has. Banks and phone companies send offers with a price too.
final _proof = RegExp(
    r'\b(?:ref|reference|transaction|trx|txn)\b\W*(?:no|number|id)?\W*[a-z]*\d{3}|(?:مرجع\S*|رقم (?:ال)?(?:عملية|معاملة))\D{0,5}\d'
    r'|\b(?:was|were|has been|is) (?:successfully )?(?:debited|charged|credited|deducted|withdrawn)\b|(?<![\u0621-\u064A])تم (?:خصم|سحب|[إا]يداع|[إا]ضافة|شراء)', caseSensitive: false);
final _offer = RegExp(r'%|٪|\boffer|\bdiscount|\bwin\b|\bup to\b|(?<![\u0621-\u064A])(?:عرض|عروض|العرض|اكسب|اشترك|حتى)(?![\u0621-\u064A])', caseSensitive: false);

Capture _propose(SmsItem s, BankSms p, List<Account> open, CaptureRule? rule, Map<String, int> senders, bool guessing) {
  final firsts = _matches(open, p.cardDigits), seconds = _matches(open, p.otherDigits);
  Account? byId(int? id) => open.where((a) => a.id == id).firstOrNull;
  // The account that the user's word is for tells it as well as the sender does.
  final told = firsts.isEmpty && seconds.isEmpty ? _guess(s.sender, s.body, p, open, senders) : null;
  final guess = told ?? (firsts.isEmpty && seconds.isEmpty ? byId(rule?.onlyAccountId) : null);
  final likely = guessing && guess == null && firsts.isEmpty && seconds.isEmpty && byId(rule?.accountId) == null
      ? _likely(s.sender, s.body, p, open)
      : null;
  // Another account at the same bank may just not have the word.
  final alone = guess == null || told != null || _aboutWhich(s.sender, s.body, open, senders).length == 1;
  final guessed = likely != null || guessing && !alone;
  final first = firsts.firstOrNull ?? guess ?? likely, second = seconds.where((a) => a.id != first?.id).firstOrNull;
  // Two of the user's own accounts: whatever it is called, the money stayed.
  final bothMine = first != null && second != null && p.shape != SmsShape.purchase;
  final kind = rule?.kind ??
      switch (p.shape) {
        SmsShape.withdrawal || SmsShape.cardPayment || SmsShape.ownTransfer => CaptureKind.transfer,
        _ when bothMine => CaptureKind.transfer,
        _ => p.isIncome ? CaptureKind.income : CaptureKind.expense,
      };
  final matched = first ?? second;
  var sure = (alone || guessed) && firsts.length < 2 && seconds.length < 2 &&
      (guess == null || !_offer.hasMatch(s.body) && (p.cardDigits != null || p.balance != null || _proof.hasMatch(asciiDigits(s.body))));
  final matchedSure = sure;
  Account? from = matched, to;
  if (kind == CaptureKind.transfer) {
    if (p.shape == SmsShape.withdrawal) {
      final cash = open.where((a) => a.type == AccountType.cash && a.id != from?.id);
      final same = cash.where((a) => a.currency == p.currency).toList();
      to = same.firstOrNull ?? cash.firstOrNull;
      if (rule?.toAccountId == null) sure = sure && same.length == 1;
    } else {
      final incoming = p.shape == SmsShape.cardPayment
          ? matched?.type == AccountType.card && !(bothMine && second.type == AccountType.card)
          : p.intoCard || (p.isIncome && !bothMine);
      final rest = bothMine ? second : null;
      (from, to) = incoming ? (rest, matched) : (matched, rest);
      if (p.shape == SmsShape.cardPayment && to == null) {
        final cards = open.where((a) => a.type == AccountType.card).toList();
        // The only card is a fair guess, but the message does not name it.
        if (cards.length == 1) (to, sure) = (cards.single, rule?.toAccountId != null);
      }
    }
    final ruleFrom = byId(rule?.accountId), ruleTo = byId(rule?.toAccountId);
    from = ruleFrom ?? (from?.id == ruleTo?.id ? null : from);
    to = ruleTo ?? (to?.id == ruleFrom?.id ? null : to);
    if (from?.id == to?.id) from = null;
  } else if (byId(rule?.accountId) case final a?) {
    (from, sure) = (a, true);
  }
  return Capture(
    sms: s,
    parsed: p,
    kind: kind,
    kindSure: rule?.kind != null || bothMine || p.sure,
    kindFromRule: rule?.kind != null,
    accountsSure: sure,
    sideSure: sure || matchedSure && matched != null && (from ?? to)?.id == matched.id,
    account: from,
    to: to,
    matched: guess == null && likely == null ? matched : null,
    guessed: guessed,
    categoryId: rule?.categoryId,
  );
}

/// Joins a message about money leaving one of the user's accounts with the one
/// about it reaching another, at most a day apart.
List<Capture> _pair(List<Capture> all, Set<String> apart) {
  bool fits(Capture c) =>
      c.sameAsMessage == null && !c.guessed && !apart.contains(c.sms.key) && !(c.kindFromRule && !c.isTransfer) && c.parsed.shape != SmsShape.purchase;
  final outs = [for (final c in all) if (fits(c) && c.outOf != null && c.into == null) c];
  final ins = [for (final c in all) if (fits(c) && c.into != null && c.outOf == null) c];
  Duration apartBy(Capture a, Capture b) => a.sms.date.difference(b.sms.date).abs();
  final joined = <Capture, Capture>{};
  for (final o in outs) {
    final matches = ins.where((i) =>
        !joined.containsValue(i) &&
        i.into!.id != o.outOf!.id &&
        i.parsed.amount == o.parsed.amount &&
        i.parsed.currency == o.parsed.currency &&
        apartBy(i, o) <= const Duration(days: 1));
    if (matches.isEmpty) continue;
    joined[o] = matches.reduce((a, b) => apartBy(a, o) <= apartBy(b, o) ? a : b);
  }
  return [
    for (final c in all)
      if (joined[c] case final other?)
        Capture(
          sms: c.sms,
          parsed: c.parsed,
          kind: CaptureKind.transfer,
          // Equal amounts alone can be chance, so the wording has to say transfer too.
          kindSure: (c.isTransfer && c.kindSure) || (other.isTransfer && other.kindSure),
          accountsSure: c.accountsSure && other.accountsSure,
          account: c.outOf,
          to: other.into,
          matched: c.matched,
          other: other,
        )
      else if (!joined.containsValue(c))
        c,
  ];
}

/// The waiting message that may tell the other end of [t], a transfer recorded as spent or income.
Capture? otherEnd(Txn t, List<Capture> waiting, {Account? account}) {
  Duration apart(Capture c) => c.sms.date.difference(t.date).abs();
  final ends = [for (final c in waiting) if (_isOtherEnd(c, t) && (account == null || c.side!.id == account.id)) c];
  return ends.isEmpty ? null : ends.reduce((a, b) => apart(a) <= apart(b) ? a : b);
}

/// Whether [x] and [t] can be the two ends of one transfer, recorded apart.
bool isOtherEndOf(Txn x, Txn t) =>
    x.accountId != null && x.accountId != t.accountId &&
    (x.type == TxType.expense && t.type == TxType.income || x.type == TxType.income && t.type == TxType.expense) &&
    x.sent == t.sent && x.currency == t.currency &&
    x.date.difference(t.date).abs() <= const Duration(days: 1);

bool _isOtherEnd(Capture c, Txn t) =>
    (t.type == TxType.expense ? c.into != null && c.outOf == null : t.type == TxType.income && c.outOf != null && c.into == null) &&
    c.side!.id != t.accountId &&
    c.parsed.amount == t.sent && c.parsed.currency == t.currency &&
    c.sms.date.difference(t.date).abs() <= const Duration(days: 1);

const _duplicateDays = 2;

/// Whether the message itself says from where to where. Cash withdrawals do
/// not, and two equal ones in a day are common.
bool _namesBoth(Capture c, List<Account> open) =>
    c.isTransfer && c.account != null && c.to != null &&
    matchAccount(open, c.parsed.cardDigits) != null && matchAccount(open, c.parsed.otherDigits) != null;

bool _sameTransfer(Capture a, Capture b) =>
    a.account!.id == b.account!.id &&
    a.to!.id == b.to!.id &&
    a.parsed.amount == b.parsed.amount &&
    a.parsed.currency == b.parsed.currency &&
    a.sms.date.difference(b.sms.date).abs() <= const Duration(days: 1);

bool _samePayment(Capture a, Capture b) {
  bool agree(Account? x, Account? y) => x == null || y == null || x.id == y.id;
  return a.parsed.amount == b.parsed.amount &&
      a.parsed.currency == b.parsed.currency &&
      daysBetween(a.sms.date, b.sms.date).abs() <= _duplicateDays &&
      (a.outOf == null) == (b.outOf == null) &&
      agree(a.matched, b.matched);
}

/// [txns] with a cost shared with others as the one payment it was. What they
/// owe is a loan from the same account at the same moment.
Iterable<Txn> _withShares(List<Txn> txns) sync* {
  final lent = <(int?, DateTime), int>{};
  for (final t in txns) {
    if (t.type == TxType.debtOut) lent.update((t.accountId, t.date), (n) => n + t.amount, ifAbsent: () => t.amount);
  }
  for (final t in txns) {
    final more = t.type.isExpense ? lent[(t.accountId, t.date)] ?? 0 : 0;
    yield t;
    if (more > 0) yield t.copyWith(amount: t.amount + more, accountAmount: t.accountAmount * (t.amount + more) ~/ t.amount);
  }
}

/// Whether [t] was [recorded] from an earlier message, so the same amount again is a second
/// payment. Not within minutes: the bank and a wallet can both tell of one.
bool _isAnother(Capture c, Txn t, Set<DateTime> recorded) =>
    c.sms.app == null && (t.type == TxType.expense || t.type == TxType.income) && recorded.contains(t.date) &&
    c.parsed.merchant.isNotEmpty && t.title.isNotEmpty &&
    c.sms.date.difference(t.date).abs() > const Duration(minutes: 10);

bool _isSame(Capture c, Txn t) {
  if (daysBetween(c.sms.date, t.date).abs() > _duplicateDays) return false;
  // The bank tells of the fee by itself.
  if (t.fee > 0 && t.fee == c.parsed.amount && t.accountId == c.outOf?.id && _namesFee.hasMatch(c.sms.body)) return true;
  bool amount(Account? a, int? moved) =>
      (t.sent == c.parsed.amount && t.currency == c.parsed.currency) ||
      (a?.currency == c.parsed.currency && moved == c.parsed.amount);
  final out = c.outOf, into = c.into;
  if (c.guessed || out == null && into == null) {
    // The account is not known, so any will do.
    return amount(null, null) && t.type != TxType.transfer && t.type.isOut == !c.parsed.isIncome;
  }
  return (out != null && t.type.isOut && t.accountId == out.id && amount(out, t.fee > 0 ? null : t.accountAmount)) ||
      (into != null && t.toAccountId == into.id && amount(into, t.toAmount)) ||
      (into != null && !t.type.isOut && t.accountId == into.id && amount(into, t.accountAmount));
}
