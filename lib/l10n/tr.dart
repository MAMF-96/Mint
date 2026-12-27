import 'ar.dart';

/// The app's language. Set in main.dart; every string is looked up when a
/// widget builds.
bool useArabic = false;

extension Tr on String {
  /// This English text in the app's language, with each `{name}` filled from
  /// [args]. Text without a translation, such as a name the user typed, stays.
  String tr([Map<String, Object> args = const {}]) {
    var text = useArabic ? ar[this] ?? this : this;
    for (final e in args.entries) {
      text = text.replaceAll('{${e.key}}', '${e.value}');
    }
    return text;
  }
}

/// "1 item" or "5 items". The Arabic entry is under [other] and holds the forms
/// for one, two, 3-10 and the rest: "عنصر واحد|عنصران|{n} عناصر|{n} عنصرًا".
String trCount(int n, String one, String other, [Map<String, Object> args = const {}]) {
  var text = n == 1 ? one : other;
  if (useArabic) {
    final forms = (ar[other] ?? other).split('|');
    final last = n % 100;
    final i = n == 1 ? 0 : n == 2 ? 1 : last >= 3 && last <= 10 ? 2 : 3;
    text = forms.length == 4 ? forms[i] : forms.first;
  }
  return text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => '${m[1] == 'n' ? n : args[m[1]] ?? m[0]}');
}
