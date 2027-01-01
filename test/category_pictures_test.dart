import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mint/data/db/database.dart';
import 'package:mint/models/category_pictures.dart';
import 'package:mint/widgets/theme.dart';

void main() {
  test('no two pictures look the same, and every word has one', () {
    final drawn = [for (final e in categoryEmoji.values) e.$1];
    expect(drawn.toSet(), hasLength(drawn.length));
    for (final p in sparePictures) {
      expect(categoryEmoji, contains(p));
    }
  });

  test('a name finds its picture, in English and Arabic', () {
    String? of(String name, {bool income = false}) => picturesFor(name, isIncome: income).firstOrNull;
    expect({
      for (final n in ['Barber', 'حلاقة', 'Electricity', 'كهرباء', 'أصحاب', 'صحة', 'Car insurance', 'Zakat', 'شوكولاتة', 'Bus', 'مدرسة الأولاد', 'جامعة', 'جواز سفر', 'Student loan', 'Petrol station', 'Food & drinks']) n: of(n),
    }, {
      'Barber': 'hair', 'حلاقة': 'hair', 'Electricity': 'electricity', 'كهرباء': 'electricity', 'أصحاب': 'friends', 'صحة': 'health', //
      'Car insurance': 'insurance', 'Zakat': 'zakat', 'شوكولاتة': 'sweets', 'Bus': 'bus', 'مدرسة الأولاد': 'school',
      'جامعة': 'education', 'جواز سفر': 'paper', 'Student loan': 'loan', 'Petrol station': 'fuel', 'Food & drinks': 'food', //
    });
    expect((of('Gifts'), of('Gifts', income: true), of('Qwerty')), ('gift', 'present', null));
  });

  test('a plain word says what was paid for, a name says to whom', () {
    bool plain(String name) => isPlainName(name, isIncome: false);
    expect([for (final n in ['Coffee', 'Water bill', 'قهوة', 'فاتورة مياه']) plain(n)], everyElement(isTrue));
    expect([for (final n in ['Acme', 'Acme Coffee', 'مطعم أكمي', '']) plain(n)], everyElement(isFalse));
  });

  test('a new app has a picture for each category, and shared ones are separated', () async {
    final db = MintDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final fresh = await db.select(db.categories).get();
    expect({for (final c in fresh) c.icon}, hasLength(fresh.length));
    for (final c in fresh) {
      expect(categoryEmoji, contains(c.icon), reason: c.name);
    }

    final ws = fresh.first.workspaceId;
    Future<int> add(String name, String icon, {bool income = false}) => db.into(db.categories).insert(
        CategoriesCompanion.insert(workspaceId: ws, name: name, icon: Value(icon), isIncome: Value(income)));
    final barber = await add('Barber', 'other'), qwerty = await add('Qwerty', 'other'), taxi = await add('Taxi home', 'shopping');
    final line = await add('My second line', 'phone');
    // As before this version.
    await db.customStatement("UPDATE categories SET icon = 'business' WHERE name IN ('Freelance', 'Business')");
    await db.separatePictures();
    final now = {for (final c in await db.select(db.categories).get()) c.id: c};
    String icon(String name) => now.values.singleWhere((c) => c.name == name).icon;
    expect((now[barber]!.icon, now[qwerty]!.icon, now[taxi]!.icon), ('hair', 'star', 'taxi'));
    expect((icon('Other'), icon('Shopping'), icon('Work'), icon('Freelance'), icon('Business')), ('other', 'shopping', 'business', 'freelance', 'store'));
    expect((now[taxi]!.groupName, now[barber]!.groupName), ('Shopping & fun', null), reason: 'it stays where it was shown');
    expect(now[line]!.icon, 'phone', reason: 'reports count bills by it');
    final before = now.values.map((c) => (c.id, c.icon)).toSet();
    await db.separatePictures();
    expect({for (final c in await db.select(db.categories).get()) (c.id, c.icon)}, before);
  });
}
