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
      Frequency.monthly => addMonths(start, n),
      Frequency.yearly => addMonths(start, 12 * n),
    };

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

/// The next date with this day of month, today included.
DateTime nextDayOfMonth(int day, DateTime from) {
  DateTime inMonth(int month) {
    final last = DateTime(from.year, month + 1, 0).day;
    return DateTime(from.year, month, day > last ? last : day);
  }

  final date = inMonth(from.month);
  return date.isBefore(dayOf(from)) ? inMonth(from.month + 1) : date;
}
