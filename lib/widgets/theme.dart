import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/brands.dart';
import '../models/enums.dart';
import 'brand.dart';

ThemeData mintTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xFFECF1EF) : const Color(0xFF26332D);
  final muted = dark ? const Color(0xFFBAC5C1) : const Color(0xFF5A6861);
  final surface = dark ? const Color(0xFF232A28) : const Color(0xFFF5F6F0);
  final card = dark ? const Color(0xFF343C3A) : Colors.white;
  final track = dark ? const Color(0xFF55605D) : const Color(0xFFDDE0D6);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF3C7D67), brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF9AD6BE) : const Color(0xFF2F6F5A),
    onPrimary: dark ? const Color(0xFF16302A) : Colors.white,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: card,
    surfaceContainerLow: surface,
    surfaceContainerHigh: card,
    surfaceContainerHighest: track,
    secondaryContainer: dark ? const Color(0xFF3B6050) : const Color(0xFFE1EEE7),
    onSecondaryContainer: dark ? const Color(0xFFDDF1E8) : const Color(0xFF2A5A49),
    error: dark ? const Color(0xFFF5AEA4) : const Color(0xFFA8483F),
    errorContainer: dark ? const Color(0xFF5E3D38) : const Color(0xFFF8E6E2),
    onErrorContainer: dark ? const Color(0xFFFBE3DE) : const Color(0xFF7A322B),
    outlineVariant: track,
    surfaceTint: Colors.transparent,
  );
  final plain = ThemeData(colorScheme: scheme, fontFamily: 'Readex Pro').textTheme;
  // Spacing pulls joined Arabic letters apart. A negative one also makes Flutter measure an isolated
  // amount too narrow inside Arabic text, which breaks it onto a second line.
  double spaced(double v) => useArabic ? 0 : v;
  TextStyle? heavy(TextStyle? s, [double spacing = -0.4]) =>
      s?.copyWith(fontWeight: FontWeight.w700, letterSpacing: spaced(spacing), color: ink);
  TextStyle? strong(TextStyle? s) => s?.copyWith(fontWeight: FontWeight.w600, letterSpacing: spaced(-0.1), color: ink);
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
    labelMedium: strong(plain.labelMedium)?.copyWith(color: muted, letterSpacing: spaced(0.6)),
  );
  const pill = StadiumBorder();
  final action = dark ? scheme.primary : const Color(0xFF3C7D67);
  final onAction = scheme.onPrimary;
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
      fillColor: dark ? const Color(0xFF3F4946) : const Color(0xFFEEF0EA),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      // Or a field on the page looks turned off.
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: dark ? const Color(0xFF6E7B77) : const Color(0xFFBCC3B8))),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.primary, width: 1.5)),
    ),
    chipTheme: ChipThemeData(
      shape: pill,
      // The fills are close in tone, so the edge shows what is chosen.
      side: WidgetStateBorderSide.resolveWith((s) => BorderSide(
          color: s.contains(WidgetState.selected) ? scheme.primary : Colors.transparent, width: 1.5)),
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
            // A shadow around this many teeth is very slow to draw.
            elevation: 0,
            focusElevation: 0,
            hoverElevation: 0,
            highlightElevation: 0,
            backgroundColor: action, foregroundColor: onAction, shape: const CoinLeafBorder()),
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
      ? const [Color(0xFF3EAA87), Color(0xFFC4923A), Color(0xFF6B9BE2), Color(0xFFDA7862), Color(0xFFB574BE)]
      : const [Color(0xFF36A37F), Color(0xFFD9982F), Color(0xFF5F92DC), Color(0xFFDC7660), Color(0xFFA862B0)];
  Color get otherSeries => isDark ? const Color(0xFF82919A) : const Color(0xFF86939C);

  /// Page headers: a pale wash, not a block of strong colour.
  ({Color fill, Color ink, Color soft, Color button, Color accent, Color warm, Color warning, Color track}) get hero =>
      isDark
          ? const (
              fill: Color(0xFF2F5446),
              ink: Color(0xFFEDF5F1),
              soft: Color(0xFFBFD3CA),
              button: Color(0xFF426B5B),
              accent: Color(0xFF8FD6BA),
              warm: Color(0xFFE6BC6E),
              warning: Color(0xFFF0C67C),
              track: Color(0xFF55796A),
            )
          : const (
              fill: Color(0xFFDCEEE5),
              ink: Color(0xFF234E40),
              soft: Color(0xFF4B6459),
              button: Color(0xFFF3F9F6),
              accent: Color(0xFF3F8F74),
              warm: Color(0xFFB9791F),
              warning: Color(0xFF8A5A12),
              track: Color(0xFFC6DAD0),
            );

  /// A budget close to its limit.
  Color get near => isDark ? const Color(0xFFEBC173) : const Color(0xFF8F661A);

  /// Money in, as text.
  Color get gain => isDark ? const Color(0xFF8FD8BA) : const Color(0xFF2F7A60);
}

({Color income, Color expense}) chartColors(BuildContext context) =>
    (income: context.series[0], expense: context.series[1]);

/// Category icons by the key stored in the database.
const categoryEmoji = <String, (String, Color)>{
  'groceries': ('🛒', Color(0xFF10B981)),
  'food': ('🍔', Color(0xFFF97316)),
  'restaurant': ('🍽️', Color(0xFFEF4444)),
  'delivery': ('🛵', Color(0xFFF59E0B)),
  'coffee': ('☕', Color(0xFFA16207)),
  'drinks': ('🥤', Color(0xFFEC4899)),
  'transport': ('🚇', Color(0xFF3B82F6)),
  'fuel': ('⛽', Color(0xFFEF4444)),
  'car': ('🔧', Color(0xFF64748B)),
  'home': ('🏠', Color(0xFF0A7EA4)),
  'bills': ('💡', Color(0xFFF59E0B)),
  'phone': ('📶', Color(0xFF3B82F6)),
  'laundry': ('🧺', Color(0xFF06B6D4)),
  'shopping': ('🛍️', Color(0xFFEC4899)),
  'clothes': ('👕', Color(0xFF3B82F6)),
  'health': ('🩺', Color(0xFFEF4444)),
  'pharmacy': ('💊', Color(0xFF10B981)),
  'sport': ('🏋️', Color(0xFFF59E0B)),
  'care': ('🧴', Color(0xFF8B5CF6)),
  'education': ('🎓', Color(0xFF6366F1)),
  'fun': ('🎬', Color(0xFF8B5CF6)),
  'subscription': ('🔁', Color(0xFF06B6D4)),
  'installment': ('📅', Color(0xFF6366F1)),
  'family': ('👨‍👩‍👧', Color(0xFFEF4444)),
  'travel': ('✈️', Color(0xFF06B6D4)),
  'salary': ('💰', Color(0xFF10B981)),
  'business': ('💼', Color(0xFFA16207)),
  'gift': ('🎁', Color(0xFFEC4899)),
  'kids': ('🧸', Color(0xFFF97316)),
  'pet': ('🐾', Color(0xFFA16207)),
  'device': ('💻', Color(0xFF6366F1)),
  'donation': ('🤲', Color(0xFF10B981)),
  'transfer': ('📤', Color(0xFF3B82F6)),
  'refund': ('↩️', Color(0xFFA855F7)),
  'investment': ('📈', Color(0xFF10B981)),
  'office': ('🏢', Color(0xFF0A7EA4)),
  'other': ('🧾', Color(0xFF64748B)),
  'store': ('🏪', Color(0xFFA16207)),
  'freelance': ('✍️', Color(0xFF6366F1)),
  'bonus': ('🏆', Color(0xFFF59E0B)),
  'cashback': ('🤑', Color(0xFFF59E0B)),
  'present': ('🎀', Color(0xFFEC4899)),
  'income': ('📥', Color(0xFF10B981)),
  'taxi': ('🚕', Color(0xFFF59E0B)),
  'bus': ('🚌', Color(0xFF3B82F6)),
  'parking': ('🅿️', Color(0xFF3B82F6)),
  'bike': ('🚲', Color(0xFF10B981)),
  'hotel': ('🏨', Color(0xFF0A7EA4)),
  'beach': ('🏖️', Color(0xFF06B6D4)),
  'internet': ('🌐', Color(0xFF3B82F6)),
  'electricity': ('⚡', Color(0xFFF59E0B)),
  'water': ('🚿', Color(0xFF06B6D4)),
  'gas': ('🔥', Color(0xFFEF4444)),
  'rent': ('🔑', Color(0xFFA16207)),
  'furniture': ('🛋️', Color(0xFFA16207)),
  'cleaning': ('🧹', Color(0xFFF59E0B)),
  'repair': ('🛠️', Color(0xFF64748B)),
  'garden': ('🌱', Color(0xFF10B981)),
  'guard': ('🏘️', Color(0xFF0A7EA4)),
  'bakery': ('🍞', Color(0xFFA16207)),
  'fruit': ('🍎', Color(0xFFEF4444)),
  'meat': ('🥩', Color(0xFFEF4444)),
  'sweets': ('🍰', Color(0xFFEC4899)),
  'breakfast': ('🍳', Color(0xFFF59E0B)),
  'snacks': ('🍿', Color(0xFFF97316)),
  'smoking': ('🚬', Color(0xFF64748B)),
  'games': ('🎮', Color(0xFF8B5CF6)),
  'music': ('🎵', Color(0xFFEC4899)),
  'event': ('🎉', Color(0xFFF97316)),
  'hobby': ('🎨', Color(0xFF8B5CF6)),
  'photo': ('📷', Color(0xFF64748B)),
  'shoes': ('👟', Color(0xFF3B82F6)),
  'jewelry': ('💎', Color(0xFF06B6D4)),
  'app': ('📲', Color(0xFF6366F1)),
  'hair': ('💈', Color(0xFFEF4444)),
  'beauty': ('💄', Color(0xFFEC4899)),
  'dentist': ('🦷', Color(0xFF06B6D4)),
  'glasses': ('👓', Color(0xFF64748B)),
  'lab': ('🧪', Color(0xFF10B981)),
  'football': ('⚽', Color(0xFF10B981)),
  'books': ('📚', Color(0xFFA16207)),
  'school': ('🎒', Color(0xFFF97316)),
  'courses': ('🧠', Color(0xFFEC4899)),
  'baby': ('👶', Color(0xFFF59E0B)),
  'wedding': ('💍', Color(0xFFF59E0B)),
  'parents': ('👵', Color(0xFFA855F7)),
  'friends': ('👥', Color(0xFF3B82F6)),
  'zakat': ('🕌', Color(0xFF10B981)),
  'insurance': ('🛡️', Color(0xFF3B82F6)),
  'tax': ('🏛️', Color(0xFF64748B)),
  'fees': ('🏦', Color(0xFF0A7EA4)),
  'cash': ('🏧', Color(0xFF3B82F6)),
  'loan': ('🤝', Color(0xFF10B981)),
  'savings': ('🐷', Color(0xFFEC4899)),
  'paper': ('📄', Color(0xFF64748B)),
  'shipping': ('📦', Color(0xFFA16207)),
  'law': ('⚖️', Color(0xFF64748B)),
  'farm': ('🌾', Color(0xFFF59E0B)),
  'fine': ('🚨', Color(0xFFEF4444)),
  'lost': ('🕳️', Color(0xFF64748B)),
  'star': ('⭐', Color(0xFFF59E0B)),
  'moon': ('🌙', Color(0xFF6366F1)),
  'clover': ('🍀', Color(0xFF10B981)),
  'balloon': ('🎈', Color(0xFFEF4444)),
  'puzzle': ('🧩', Color(0xFF10B981)),
  'flag': ('🚩', Color(0xFFEF4444)),
  'rainbow': ('🌈', Color(0xFF8B5CF6)),
  'rocket': ('🚀', Color(0xFF3B82F6)),
  'sun': ('🌞', Color(0xFFF59E0B)),
  'anchor': ('⚓', Color(0xFF0A7EA4)),
  'bell': ('🔔', Color(0xFF06B6D4)),
  'pin': ('📌', Color(0xFFEF4444)),
  'transferin': ('📩', Color(0xFF10B981)),
  'money': ('💸', Color(0xFF10B981)),
  'wages': ('👷', Color(0xFFF59E0B)),
  'pension': ('👴', Color(0xFF64748B)),
  'carcare': ('🚘', Color(0xFFEF4444)),
  'chart': ('📊', Color(0xFF3B82F6)),
  'interest': ('💹', Color(0xFF10B981)),
  'certificate': ('📜', Color(0xFFA16207)),
  'card': ('💳', Color(0xFF6366F1)),
  'property': ('🏗️', Color(0xFFF59E0B)),
  'security': ('👮', Color(0xFF3B82F6)),
  'gameya': ('🔗', Color(0xFFF59E0B)),
};

/// Money that only moved between the user's own accounts. The category above is for what left them.
const betweenLook = ('↔️', Color(0xFF3B82F6));

/// What has no category yet.
const _noCategory = ('❔', Color(0xFF64748B));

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
  AssetKind.property: ('🏠', Color(0xFFF59E0B)),
  AssetKind.vehicle: ('🚗', Color(0xFF3B82F6)),
  AssetKind.business: ('💼', Color(0xFFA16207)),
  AssetKind.item: ('🔑', Color(0xFFEC4899)),
};

const moveLook = <MoneyMove, (String, Color)>{
  MoneyMove.withdrawal: ('🏧', Color(0xFF3B82F6)),
  MoneyMove.cardPayment: ('💳', Color(0xFF6366F1)),
  MoneyMove.refund: ('↩️', Color(0xFFA855F7)),
  MoneyMove.loan: ('🤝', Color(0xFF10B981)),
};

/// A transfer between the user's own accounts, by the kind of account it went to.
(String, Color) transferLook(AccountType? to) => to == AccountType.card ? moveLook[MoneyMove.cardPayment]! : betweenLook;

/// A balance counted again and put right.
const adjustmentLook = ('🧮', Color(0xFF0A7EA4));
const circleLook = ('🔗', Color(0xFFF59E0B));
const zakatLook = ('🕌', Color(0xFF10B981));
const warrantyLook = ('🧰', Color(0xFF3B82F6));

/// A logo from the internet, in the shape of the ones Mint has.
class LogoImage extends StatelessWidget {
  const LogoImage(this.image, {super.key, required this.size, this.otherwise});
  final Uint8List image;
  final double size;

  /// Stands in for a picture that cannot be read.
  final Widget? otherwise;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(size * 0.27);
    return Container(
      width: size,
      height: size,
      foregroundDecoration: BoxDecoration(borderRadius: shape, border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      child: ClipRRect(
          borderRadius: shape,
          child: Image.memory(image,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => otherwise ?? const SizedBox())),
    );
  }
}

/// The tinted coin leaf at the start of a row. Decoration: the row's text says
/// what it is, so screen readers skip it.
class Mark extends StatelessWidget {
  const Mark(this.look, {super.key, this.size = 44, this.name = ''});
  Mark.category(String? icon, {super.key, this.size = 44, this.name = ''}) : look = icon == null ? _noCategory : categoryEmoji[icon] ?? categoryEmoji['other']!;
  final (String, Color) look;
  final double size;

  /// What the row is called. A company Mint knows shows its logo in place of [look].
  final String name;

  @override
  Widget build(BuildContext context) => name.isEmpty
      ? _plain(context)
      : ValueListenableBuilder(
          valueListenable: ownLogos,
          builder: (context, own, _) => switch (ownLogoKey(name, own)) {
                final key? => LogoImage(own[key]!, size: size, otherwise: _plain(context)),
                null => _plain(context),
              });

  Widget _plain(BuildContext context) {
    if (brandOf(name) case final brand?) {
      // Logos keep their own shape: the leaf would cut their corners.
      final shape = BorderRadius.circular(size * 0.27);
      return Container(
        width: size,
        height: size,
        foregroundDecoration:
            BoxDecoration(borderRadius: shape, border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
        child: ClipRRect(
            borderRadius: shape,
            child: Image.asset('assets/logos/$brand.webp',
                fit: BoxFit.cover, filterQuality: FilterQuality.medium, excludeFromSemantics: true)),
      );
    }
    return ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
              color: context.isDark
                  ? Color.lerp(look.$2, Colors.white, 0.45)!.withValues(alpha: 0.32)
                  : look.$2.withValues(alpha: 0.12), shape: const CoinLeafBorder()),
          child: Text(look.$1, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.48, height: 1.2)),
        ),
      );
  }
}
