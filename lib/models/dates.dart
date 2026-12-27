import '../models/enums.dart';

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole calendar days from [a] to [b], unaffected by daylight saving.
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Adds months, clamping to the last day: 31 Jan + 1 month = 28/29 Feb.
DateTime addMonths(DateTime d, int months) {
  final lastDay = DateTime(d.year, d.month + months + 1, 0).day;
  return DateTime(d.year, d.month + months, d.day > lastDay ? lastDay : d.day, d.hour, d.minute);
}

DateTime occurrenceDate(DateTime start, Frequency f, int n) => switch (f) {
      Frequency.weekly => DateTime(start.year, start.month, start.day + 7 * n, start.hour, start.minute),
      Frequency.biweekly => DateTime(start.year, start.month, start.day + 14 * n, start.hour, start.minute),
      Frequency.monthly => addMonths(start, n),
      Frequency.bimonthly => addMonths(start, 2 * n),
      Frequency.quarterly => addMonths(start, 3 * n),
      Frequency.halfYearly => addMonths(start, 6 * n),
      Frequency.yearly => addMonths(start, 12 * n),
    };

/// What [amount] paid at frequency [f] costs a month on average.
int perMonth(int amount, Frequency f) => (amount *
        switch (f) {
          Frequency.weekly => 52,
          Frequency.biweekly => 26,
          Frequency.monthly => 12,
          Frequency.bimonthly => 6,
          Frequency.quarterly => 4,
          Frequency.halfYearly => 2,
          Frequency.yearly => 1,
        } /
        12)
    .round();

/// A budget month: [start] inclusive, [end] exclusive.
class Period {
  const Period(this.start, this.end);

  /// The month containing [date] when months begin on [startDay] (1-28).
  factory Period.containing(DateTime date, int startDay) {
    final start = DateTime(date.year, date.day >= startDay ? date.month : date.month - 1, startDay);
    return Period(start, addMonths(start, 1));
  }

  final DateTime start, end;

  Period shift(int months) => Period(addMonths(start, months), addMonths(end, months));
  bool contains(DateTime d) => !d.isBefore(start) && d.isBefore(end);

  @override
  bool operator ==(Object other) => other is Period && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
}

/// This day of a month, or the month's last day if it is shorter.
DateTime dayInMonth(int year, int month, int day) {
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day > last ? last : day);
}

/// The next date with this day of month, today included.
DateTime nextDayOfMonth(int day, DateTime from) {
  final date = dayInMonth(from.year, from.month, day);
  return date.isBefore(dayOf(from)) ? dayInMonth(from.year, from.month + 1, day) : date;
}

/// The tabular Islamic calendar. Moon sighting can move the real day by one or two.
DateTime hijriToDate(int year, int month, int day) {
  final julianDay = day + (29.5 * (month - 1)).ceil() + (year - 1) * 354 + (3 + 11 * year) ~/ 30 + 1948439;
  return DateTime(2000, 1, 1 + julianDay - 2451545);
}

/// The first start of [season] after [day].
DateTime nextSeason(Season season, DateTime day) {
  if (season == Season.school) {
    final date = DateTime(day.year, 9, 20);
    return date.isAfter(day) ? date : DateTime(day.year + 1, 9, 20);
  }
  final (month, monthDay) = switch (season) {
    Season.ramadan => (9, 1),
    Season.eidFitr => (10, 1),
    _ => (12, 10),
  };
  // Starts at least a year early: Islamic years are shorter.
  for (var year = ((day.year - 622) * 33 / 32).floor() - 1;; year++) {
    final date = hijriToDate(year, month, monthDay);
    if (date.isAfter(day)) return date;
  }
}

/// Days in an Islamic year, to the nearest day.
const hijriYearDays = 354;
