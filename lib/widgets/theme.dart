import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/enums.dart';

/// Page headers. White text on them passes 4.5:1, including at [heroSoft].
const evergreen = Color(0xFF0E5A45);
const harbour = Color(0xFF27406B);
const heroSoft = Color(0xFFD3E8DF);

/// Fresh mint: progress on dark headers and the add button.
const mintAccent = Color(0xFF8FE3BE);
const marigold = Color(0xFFFFC65C);

/// The house shape: a leaf, with two soft and two tight corners.
BorderRadius leaf(double size) => BorderRadius.only(
    topLeft: Radius.circular(size * 0.5),
    bottomRight: Radius.circular(size * 0.5),
    topRight: Radius.circular(size * 0.14),
    bottomLeft: Radius.circular(size * 0.14));

ThemeData mintTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xFFEAF1ED) : const Color(0xFF14211B);
  final muted = dark ? const Color(0xFF9DB0A7) : const Color(0xFF5A6A62);
  final surface = dark ? const Color(0xFF0C1310) : const Color(0xFFF7F5EE);
  final card = dark ? const Color(0xFF16201B) : Colors.white;
  final track = dark ? const Color(0xFF25322B) : const Color(0xFFE9E7DD);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF0F8A66), brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF6FDBB0) : const Color(0xFF0B6B50),
    onPrimary: dark ? const Color(0xFF06281D) : Colors.white,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: card,
    surfaceContainerLow: surface,
    surfaceContainerHigh: card,
    surfaceContainerHighest: track,
    secondaryContainer: dark ? const Color(0xFF1B4435) : const Color(0xFFDCEFE3),
    onSecondaryContainer: dark ? const Color(0xFFC9F0DD) : const Color(0xFF0A4A37),
    error: dark ? const Color(0xFFFF7B7B) : null,
    errorContainer: dark ? const Color(0xFF4A1F22) : null,
    onErrorContainer: dark ? const Color(0xFFFFD9D6) : null,
    outlineVariant: track,
    surfaceTint: Colors.transparent,
  );
  final plain = ThemeData(colorScheme: scheme, fontFamily: 'Readex Pro').textTheme;
  TextStyle? heavy(TextStyle? s, [double spacing = -0.4]) =>
      s?.copyWith(fontWeight: FontWeight.w700, letterSpacing: spacing, color: ink);
  TextStyle? strong(TextStyle? s) => s?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.1, color: ink);
  final text = plain.copyWith(
    displaySmall: heavy(plain.displaySmall?.copyWith(fontSize: 40), -1.2),
    headlineLarge: heavy(plain.headlineLarge, -0.8),
    headlineMedium: heavy(plain.headlineMedium, -0.8),
    headlineSmall: heavy(plain.headlineSmall),
    titleLarge: heavy(plain.titleLarge),
    titleMedium: heavy(plain.titleMedium?.copyWith(fontSize: 17), -0.3),
    titleSmall: heavy(plain.titleSmall?.copyWith(fontSize: 15), -0.2),
    bodyLarge: strong(plain.bodyLarge?.copyWith(fontSize: 15)),
    bodySmall: plain.bodySmall?.copyWith(color: muted, letterSpacing: 0),
    labelLarge: strong(plain.labelLarge),
    labelMedium: strong(plain.labelMedium)?.copyWith(color: muted, letterSpacing: 0.6),
  );
  const pill = StadiumBorder();
  final action = dark ? mintAccent : evergreen;
  final onAction = dark ? const Color(0xFF06281D) : Colors.white;
  final button = WidgetStatePropertyAll(text.labelLarge?.copyWith(fontSize: 15));
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Readex Pro',
    textTheme: text,
    scaffoldBackgroundColor: surface,
    cardTheme: CardThemeData(
      color: card,
      elevation: dark ? 0 : 3,
      shadowColor: const Color(0x1A3C4A33),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    appBarTheme: AppBarTheme(
        backgroundColor: surface, scrolledUnderElevation: 0, centerTitle: true, titleTextStyle: text.titleMedium),
    dividerTheme: DividerThemeData(color: track, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall?.copyWith(fontSize: 13),
      leadingAndTrailingTextStyle: text.bodyMedium?.copyWith(color: muted),
      iconColor: muted,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1D2923) : const Color(0xFFEFEDE4),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.primary, width: 1.5)),
    ),
    chipTheme: ChipThemeData(
      shape: pill,
      side: BorderSide.none,
      backgroundColor: track,
      selectedColor: scheme.secondaryContainer,
      labelStyle: text.labelLarge?.copyWith(color: ink),
      secondaryLabelStyle: text.labelLarge?.copyWith(color: scheme.onSecondaryContainer),
    ),
      filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
              backgroundColor: action, foregroundColor: onAction, shape: pill, minimumSize: const Size(64, 48))
          .copyWith(textStyle: button),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
              backgroundColor: card,
              foregroundColor: ink,
              shape: pill,
              side: BorderSide(color: track),
              minimumSize: const Size(64, 48))
          .copyWith(textStyle: button),
    ),
    floatingActionButtonTheme:
        FloatingActionButtonThemeData(
            backgroundColor: action, foregroundColor: onAction, shape: RoundedRectangleBorder(borderRadius: leaf(56))),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      modalBackgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
  );
}

SystemUiOverlayStyle barsOn(Brightness background) =>
    (background == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
        .copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent);

extension MintColors on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// Slots in fixed order. Neighbours were checked for colour-blind separation
  /// on the card surface; keep the order.
  List<Color> get series => isDark
      ? const [Color(0xFF23A37C), Color(0xFFC98A17), Color(0xFFB865A5), Color(0xFF4D8DE0), Color(0xFFE0694B)]
      : const [Color(0xFF0F8A66), Color(0xFFE59A1C), Color(0xFFA34D8F), Color(0xFF3B7DD8), Color(0xFFE4603F)];
  Color get otherSeries => isDark ? const Color(0xFF66737B) : const Color(0xFFB4BEC5);

  /// Money in, as text.
  Color get gain => isDark ? const Color(0xFF3DD6A0) : const Color(0xFF0A7D56);
}

({Color income, Color expense}) chartColors(BuildContext context) =>
    (income: context.series[0], expense: context.series[1]);

/// Category icons by the key stored in the database.
const categoryEmoji = <String, (String, Color)>{
  'groceries': ('🛒', Color(0xFF10B981)),
  'food': ('🍔', Color(0xFFF97316)),
  'coffee': ('☕', Color(0xFFA16207)),
  'transport': ('🚗', Color(0xFF3B82F6)),
  'home': ('🏠', Color(0xFF0A7EA4)),
  'bills': ('💡', Color(0xFFF59E0B)),
  'phone': ('📶', Color(0xFF3B82F6)),
  'shopping': ('🛍️', Color(0xFFEC4899)),
  'health': ('💊', Color(0xFFEF4444)),
  'education': ('🎓', Color(0xFF6366F1)),
  'fun': ('🎬', Color(0xFF8B5CF6)),
  'subscription': ('🔁', Color(0xFF06B6D4)),
  'installment': ('📅', Color(0xFF6366F1)),
  'family': ('❤️', Color(0xFFEF4444)),
  'travel': ('✈️', Color(0xFF06B6D4)),
  'salary': ('💰', Color(0xFF10B981)),
  'business': ('💼', Color(0xFFA16207)),
  'gift': ('🎁', Color(0xFFEC4899)),
  'staff': ('👥', Color(0xFF6366F1)),
  'office': ('🏢', Color(0xFF0A7EA4)),
  'other': ('🧾', Color(0xFF64748B)),
};

const accountEmoji = <AccountType, (String, Color)>{
  AccountType.cash: ('💵', Color(0xFF10B981)),
  AccountType.card: ('💳', Color(0xFF6366F1)),
  AccountType.wallet: ('📱', Color(0xFFEF4444)),
  AccountType.bank: ('🏦', Color(0xFF0A7EA4)),
};

const assetEmoji = <AssetKind, (String, Color)>{
  AssetKind.gold: ('🪙', Color(0xFFF59E0B)),
  AssetKind.silver: ('🥈', Color(0xFF64748B)),
  AssetKind.certificate: ('📜', Color(0xFF6366F1)),
  AssetKind.investment: ('📈', Color(0xFF10B981)),
  AssetKind.item: ('🔑', Color(0xFFEC4899)),
};

/// The tinted leaf at the start of a row. Decoration: the row's text says
/// what it is, so screen readers skip it.
class Mark extends StatelessWidget {
  const Mark(this.look, {super.key, this.size = 44});
  Mark.category(String? icon, {super.key, this.size = 44}) : look = categoryEmoji[icon] ?? categoryEmoji['other']!;
  final (String, Color) look;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: look.$2.withValues(alpha: context.isDark ? 0.24 : 0.12),
              borderRadius: leaf(size)),
          child: Text(look.$1, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.48, height: 1.2)),
        ),
      );
}
