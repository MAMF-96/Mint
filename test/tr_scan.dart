/// Every literal in Dart [source] that is looked up in the Arabic map:
/// 'text'.tr(), (a ? 'text' : 'text').tr() and trCount(n, 'one', 'other').
List<({String text, bool isCount})> translatedLiterals(String source) {
  // Literals become \u0001index\u0002, so quotes and brackets inside them cannot mislead the search below.
  final literals = <String>[];
  final code = StringBuffer();
  var i = 0;

  void readString() {
    final raw = i > 0 && source[i - 1] == 'r' && (i < 2 || !RegExp(r'\w').hasMatch(source[i - 2]));
    final quote = source.startsWith(source[i] * 3, i) ? source[i] * 3 : source[i];
    final text = StringBuffer();
    i += quote.length;
    while (!source.startsWith(quote, i)) {
      if (!raw && source[i] == r'\') {
        text.write(switch (source[i + 1]) { 'n' => '\n', final c => c });
        i += 2;
      } else if (!raw && source.startsWith(r'${', i)) {
        var depth = 0;
        text.write(r'$');
        i++;
        do {
          if (source[i] == '{') depth++;
          if (source[i] == '}') depth--;
          if (source[i] == "'" || source[i] == '"') {
            code.write(' ');
            readString(); // Its own calls are found too.
          } else {
            code.write(source[i++]);
          }
        } while (depth > 0);
        code.write(';');
      } else {
        text.write(source[i++]);
      }
    }
    i += quote.length;
    literals.add('$text');
    code.write('\u0001${literals.length - 1}\u0002');
  }

  while (i < source.length) {
    if (source.startsWith('//', i)) {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
    } else if (source[i] == "'" || source[i] == '"') {
      readString();
    } else {
      code.write(source[i++]);
    }
  }

  final text = '$code';
  final literal = RegExp('\u0001\\d+\u0002(\\s*\u0001\\d+\u0002)*'); // Neighbours are one string.
  String valueOf(RegExpMatch m) =>
      RegExp('\u0001(\\d+)').allMatches(m[0]!).map((n) => literals[int.parse(n[1]!)]).join();
  final out = <({String text, bool isCount})>[];

  for (final m in literal.allMatches(text)) {
    if (RegExp(r'\s*\.tr\(').matchAsPrefix(text, m.end) != null) out.add((text: valueOf(m), isCount: false));
  }
  // (a ? 'x' : 'y').tr(), but not call('x').tr().
  for (final m in RegExp(r'\)\s*\.tr\(').allMatches(text)) {
    var start = m.start, depth = 0;
    do {
      if (text[start] == ')') depth++;
      if (text[start] == '(') depth--;
      start--;
    } while (depth > 0);
    if (start >= 0 && RegExp(r'\w').hasMatch(text[start])) continue;
    for (final l in literal.allMatches(text.substring(start + 1, m.start))) {
      out.add((text: valueOf(l), isCount: false));
    }
  }
  for (final m in RegExp(r'\btrCount\(').allMatches(text)) {
    var end = m.end, depth = 1;
    while (depth > 0) {
      if (text[end] == '(') depth++;
      if (text[end] == ')') depth--;
      end++;
    }
    final args = literal.allMatches(text.substring(m.end, end)).map(valueOf).toList();
    if (args.length > 1) out.add((text: args[1], isCount: true));
  }
  return out;
}
