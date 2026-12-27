import 'package:material_ui/material_ui.dart';

ThemeData mintTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0B7A5C),
    brightness: brightness,
    surface: dark ? const Color(0xFF0E1613) : const Color(0xFFF4F7F5),
  ).copyWith(
    primary: dark ? const Color(0xFF6FD9B0) : const Color(0xFF0B5D47),
    onPrimary: dark ? const Color(0xFF00382A) : Colors.white,
  );
  final card = dark ? const Color(0xFF15201C) : Colors.white;
  final base = ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    cardTheme: CardThemeData(
      color: card,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: card, height: 68),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    ),
  );
  return base.copyWith(
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leadingAndTrailingTextStyle: base.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    ),
  );
}

/// Checked for colour-blind separation and contrast on the card surface.
({Color income, Color expense}) chartColors(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? (income: const Color(0xFF1FA67E), expense: const Color(0xFFD9673F))
        : (income: const Color(0xFF0B7A5C), expense: const Color(0xFFDD7038));

const categoryIcons = <String, IconData>{
  'groceries': Icons.shopping_basket_outlined,
  'food': Icons.restaurant_outlined,
  'coffee': Icons.coffee_outlined,
  'transport': Icons.directions_car_outlined,
  'home': Icons.home_outlined,
  'bills': Icons.bolt_outlined,
  'phone': Icons.wifi_outlined,
  'shopping': Icons.shopping_bag_outlined,
  'health': Icons.medical_services_outlined,
  'education': Icons.school_outlined,
  'fun': Icons.movie_outlined,
  'subscription': Icons.autorenew,
  'installment': Icons.calendar_month_outlined,
  'family': Icons.favorite_outline,
  'travel': Icons.flight_outlined,
  'salary': Icons.payments_outlined,
  'business': Icons.work_outline,
  'gift': Icons.card_giftcard_outlined,
  'staff': Icons.groups_outlined,
  'office': Icons.apartment_outlined,
  'other': Icons.category_outlined,
};

IconData categoryIcon(String? key) => categoryIcons[key] ?? Icons.category_outlined;
