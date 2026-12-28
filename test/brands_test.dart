import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mint/models/brands.dart';

void main() {
  test('companies are found in what people write', () {
    for (final (name, brand) in [
      ('CIB', 'cib'), ('حساب البنك الأهلي', 'nbe'), ('بنك القاهرة', 'cairo'), ('Vodafone Cash', 'vodafone'), //
      ('فاتورة فودافون', 'vodafone'), ('NETFLIX.COM', 'netflix'), ('UBER *TRIP', 'uber'), ('Orange', 'orange'),
      ('Amazon', 'amazon'), ('Amazon Prime', 'prime'), ('ChatGPT Plus', 'chatgpt'), ("McDonald’s", 'mcdonalds'),
      ('Laptop, B.TECH', 'btech'), ('طلبات', 'talabat'), ('أوبر', 'uber'), ('H&M', 'hm'), //
      ('البنك العربي الأفريقي الدولي', 'aaib'), ('البنك العربي', 'arab'), ('البنك الأهلي الكويتي', 'abk'), //
      ('حساب بنك الأهلي', 'nbe'), ('فاتورة وي', 'we'), ('Al-Ahly Savings Account', 'nbe'), ('بطاقة الأهلي', 'nbe'),
    ]) {
      expect(brandOf(name), brand, reason: name);
    }
  });

  test('everyday words are not companies', () {
    for (final name in ['', 'Orange juice', 'We went out', 'Afternoon', 'Claudette', 'Cibo', 'كريم', 'خزنة', 'طلبات البيت', 'قسط ماك بوك', 'Al Ahly club', 'Metro ticket', 'Rent', 'Medium pizza', 'Apple juice', 'Zoom lens', 'Calm tea', 'Max', 'جيم']) {
      expect(brandOf(name), isNull, reason: name);
    }
  });

  test('every company has its logo, and every logo its company', () {
    final files = {for (final f in Directory('assets/logos').listSync()) f.uri.pathSegments.last.replaceAll('.webp', '')};
    expect(files, brandKeys);
  });
}
