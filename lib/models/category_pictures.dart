import 'brands.dart';
import 'enums.dart';

/// The pictures that fit the name of a category, the best first. Names are folded ([foldName]).
final _words = {
  'cashback': RegExp(r'cash ?back|كاش باك|استرداد نقدي'),
  'income': RegExp(r'other income|دخل'),
  'pension': RegExp(r'pension|retire|معاش|تقاعد'),
  'fine': RegExp(r'\bfines?\b|penalt|مخالف|غرام'),
  'breakfast': RegExp(r'breakfast|فطار|فطور'),
  'bakery': RegExp(r'bakery|bread|مخبز|فرن|عيش|مخبوز'),
  'fruit': RegExp(r'fruit|vegetab|فاكه|خضار|خضروات'),
  'meat': RegExp(r'\bmeat|butcher|chicken|\bfish|لحم|لحوم|جزار|فراخ|سمك'),
  'sweets': RegExp(r'sweet|dessert|\bcakes?\b|chocolat|ice cream|حلو|شوكولات|ايس كريم'),
  'internet': RegExp(r'internet|wi-?fi|\bdsl\b|انترنت|واي فاي'),
  'electricity': RegExp(r'electric|كهربا'),
  'insurance': RegExp(r'insur|تامين'),
  'school': RegExp(r'school|nursery|مدرس|حضان'),
  'courses': RegExp(r'course|training|tutor|كورس|دروس|درس|تدريب'),
  'books': RegExp(r'\bbooks?\b|stationer|كتب|كتاب|مكتبه|قرطاس'),
  'store': RegExp(r'\bstores?\b|\bbusiness\b|\bsales\b|متجر|محل|تجار|مشروع'),
  'freelance': RegExp(r'freelanc|side job|عمل حر|فريلانس'),
  'bonus': RegExp(r'\bbonus|reward|prize|مكاف|حوافز|بونص|جائز'),
  'taxi': RegExp(r'\btaxi|\buber|careem|\brides?\b|تاكسي|اوبر'),
  'bus': RegExp(r'\bbus\b|metro|\btrain|microbus|اتوبيس|مترو|قطار|ميكروباص'),
  'parking': RegExp(r'parking|garage|toll|جراج|ركن|كارته'),
  'hotel': RegExp(r'hotel|airbnb|فندق'),
  'beach': RegExp(r'beach|vacation|holiday|summer|مصيف|اجاز|شاطي|ساحل'),
  'rent': RegExp(r'\brent(?:al)?\b|ايجار'),
  'baby': RegExp(r'\bbab(?:y|ies)|diaper|بيبي|رضيع|حفاض|مولود'),
  'wedding': RegExp(r'wedding|marriage|engage|فرح|زواج|جواز(?! سفر)|خطوب|شبكه'),
  'zakat': RegExp(r'zakat|mosque|زكاه|مسجد|جامع(?!ه)'),
  'shipping': RegExp(r'shipping|parcel|courier|customs|شحن|طرد|جمارك'),
  'dentist': RegExp(r'\bdent|teeth|اسنان'),
  'lab': RegExp(r'\blabs?\b|analys|x-?ray|تحاليل|اشعه|معمل'),
  'cash': RegExp(r'\batm\b|withdraw|\bcash\b|سحب|كاش'),
  'groceries': RegExp(r'grocer|supermarket|market|بقال|سوبر|تموين'),
  'restaurant': RegExp(r'restaurant|مطعم|مطاعم'),
  'delivery': RegExp(r'deliver|talabat|توصيل|دليفري|طلبات'),
  'coffee': RegExp(r'coffee|cafe|قهو|كافيه|كوفي'),
  'food': RegExp(r'\bfood|eating|\bdining|\beat\b|lunch|dinner|\bmeal|اكل|طعام|غدا|عشا|وجب'),
  'drinks': RegExp(r'drink|juice|مشروب|عصير'),
  'fuel': RegExp(r'fuel|petrol|benzin|بنزين|سولار|وقود'),
  'carcare': RegExp(r'\bcar ?care|\bcar ?wash|detailing|(?:غسيل|عنايه|تلميع).*(?:سيار|عربي)'),
  'car': RegExp(r'car care|car service|car wash|\bcars?\b|سيار|عربي'),
  'transport': RegExp(r'transport|commut|مواصلات|نقل|تنقل'),
  'bills': RegExp(r'\bbills?\b|utilit|فواتير|فاتور'),
  'phone': RegExp(r'phone|mobile|\bsim\b|telecom|هاتف|موبايل|تليفون|رصيد'),
  'laundry': RegExp(r'laundr|iron|غسيل|مكوا|مكوج'),
  'home': RegExp(r'\bhome|\bhous|apartment|بيت|منزل|شقه'),
  'pharmacy': RegExp(r'pharm|medicin|صيدل|دوا|ادوي|علاج'),
  'health': RegExp(r'health|doctor|hospital|clinic|medical|صحه|دكتور|مستشف|طبيب|عياد'),
  'sport': RegExp(r'\bgym|\bsport|fitness|رياض|جيم'),
  'care': RegExp(r'personal care|\bcare\b|\bspa\b|عناي'),
  'education': RegExp(r'educat|university|college|\bstudy|تعليم|جامع|دراس'),
  'subscription': RegExp(r'subscri|اشتراك'),
  'installment': RegExp(r'instal?lment|قسط|اقساط'),
  'fun': RegExp(r'entertain|\bfun\b|cinema|movie|outing|ترفيه|سينما|خروج|فسح'),
  'clothes': RegExp(r'cloth|fashion|ملابس|هدوم|لبس'),
  'device': RegExp(r'electronic|device|computer|laptop|gadget|الكترون|اجهز|كمبيوتر|لابتوب'),
  'shopping': RegExp(r'shopping|\bshop\b|\bmall\b|تسوق|شوبنج|مشتريات'),
  'kids': RegExp(r'\bkids?\b|child|\bson\b|daughter|\btoys?\b|اطفال|ولاد|اولاد|لعب'),
  'pet': RegExp(r'\bpets?\b|\bcats?\b|\bdogs?\b|\bvet\b|حيوان|قطط|قطه|كلب'),
  'donation': RegExp(r'donat|charit|sadaqa|تبرع|صدق|خير'),
  'gift': RegExp(r'\bgifts?\b|present|هدي|هدايا'),
  'family': RegExp(r'family|عايل|عائل|اسر'),
  'travel': RegExp(r'travel|flight|\btrip|tour|(?<!جواز )سفر|طيران|رحل'),
  'salary': RegExp(r'salar(?:y|ies)|\bwages?\b|payroll|مرتب|راتب|رواتب'),
  'business': RegExp(r'\bwork\b|\bjob\b|عمل|شغل'),
  'office': RegExp(r'office|مكتب'),
  'certificate': RegExp(r'certificat|شهاد'),
  'interest': RegExp(r'\binterests?\b|dividend|profit|عائد|عوائد|فوائد|ارباح'),
  'investment': RegExp(r'invest|\bstocks?\b|\bfunds?\b|استثمار|اسهم'),
  'refund': RegExp(r'refund|مسترد|مرتجع'),
  'card': RegExp(r'\bcards?\b|بطاقه|فيزا'),
  'transfer': RegExp(r'transfer|instapay|تحويل|انستا'),
  'other': RegExp(r'^other$|^general$|misc|اخري|متفرق'),
  'bike': RegExp(r'\bbike|bicycle|scooter|دراج|عجل|سكوتر'),
  'water': RegExp(r'\bwater\b|مياه|مايه'),
  'gas': RegExp(r'\bgas\b|غاز'),
  'furniture': RegExp(r'furnitur|decor|اثاث|عفش|ديكور|مفروشات'),
  'cleaning': RegExp(r'clean|maid|نظاف|تنظيف'),
  'repair': RegExp(r'repair|maint|plumb|carpent|صيان|اصلاح|تصليح|سباك|نجار'),
  'garden': RegExp(r'garden|plants?\b|flower|زرع|نبات|حديق|ورد'),
  'property': RegExp(r'real estate|propert|عقار'),
  'security': RegExp(r'security|حراس|امن$'),
  'guard': RegExp(r'compound|elevator|اسانسير|\bdoorman|association|بواب|اتحاد الملاك|كومباوند'),
  'snacks': RegExp(r'snack|تسالي|سناك'),
  'smoking': RegExp(r'smok|cigar|tobacco|vape|shisha|سجاير|سجائر|دخان|شيش'),
  'games': RegExp(r'\bgam(?:e|es|ing)\b|playstation|العاب|بلايستيشن'),
  'music': RegExp(r'music|concert|موسيق|حفلات'),
  'event': RegExp(r'event|party|birthday|occasion|مناسب|عيد ميلاد|حفل'),
  'hobby': RegExp(r'hobb|\barts?\b|craft|هواي|رسم|فنون'),
  'photo': RegExp(r'photo|camera|تصوير|كاميرا'),
  'shoes': RegExp(r'shoe|sneaker|احذي|جزم|كوتش'),
  'jewelry': RegExp(r'jewel|\bgold\b|accessor|مجوهر|ذهب|دهب|اكسسوار'),
  'app': RegExp(r'\bapps?\b|software|تطبيق|برامج'),
  'hair': RegExp(r'barber|\bhair|salon|حلاق|كوافير|شعر'),
  'beauty': RegExp(r'beaut|makeup|cosmetic|تجميل|ميكاب|مكياج'),
  'glasses': RegExp(r'glasses|optic|\beyes?\b|نظار|عيون'),
  'football': RegExp(r'footbal|soccer|\bclub\b|كوره|كره|نادي'),
  'parents': RegExp(r'parent|mother|father|\bmom\b|\bdad\b|والد|ماما|بابا|الاهل'),
  'friends': RegExp(r'friend|اصدقا|اصحاب|صحاب'),
  'tax': RegExp(r'\btax(?!i)|govern|\bvisa fee|ضرايب|ضرائب|حكوم|مرور'),
  'fees': RegExp(r'\bfees?\b|\bbank|charges|رسوم|بنك'),
  'gameya': RegExp(r"gam'?eya|جمعيه"),
  'moon': RegExp(r'ramadan|\beid\b|رمضان|العيد'),
  'money': RegExp(r'\btips?\b|commission|allowance|بقشيش|اكراميه|عموله|مصروف'),
  'loan': RegExp(r'\bloan|\bdebt|lend|borrow|سلف|ديون|(?<!م)دين|قرض'),
  'savings': RegExp(r'saving|ادخار|تحويش|توفير'),
  'paper': RegExp(r'document|paper|passport|اوراق|مستند|جواز سفر'),
  'law': RegExp(r'legal|lawyer|court|محام|قضي|محكم'),
  'farm': RegExp(r'farm|crop|مزرع|زراع'),
  'lost': RegExp(r'\blost\b|stolen|ضاع|مفقود|مسروق'),
};

/// Others that still say the same, for when the one above is taken.
const _also = {
  'transfer': ['money'], 'transferin': ['money'], 'salary': ['wages', 'money'], 'car': ['carcare'], 'carcare': ['car'], //
  'investment': ['chart', 'interest'], 'interest': ['chart', 'investment'], 'certificate': ['interest', 'investment'],
  'food': ['restaurant'], 'restaurant': ['food'], 'groceries': ['store'], 'shopping': ['store'], 'store': ['business'],
  'business': ['office'], 'gift': ['present'], 'home': ['property'], 'bonus': ['money'],
};

/// For names no picture fits.
const sparePictures = ['star', 'moon', 'clover', 'balloon', 'puzzle', 'flag', 'rainbow', 'rocket', 'sun', 'anchor', 'bell', 'pin'];

/// Those Mint counts by: two categories may share them, as moving one would change reports.
const _counted = {'subscription', 'installment', 'phone', 'bills'};

List<String> picturesFor(String name, {required bool isIncome}) {
  final s = foldName(name);
  final fit = [
    if (isIncome && _words['gift']!.hasMatch(s)) 'present',
    for (final MapEntry(:key, :value) in _words.entries) if (value.hasMatch(s)) isIncome && key == 'transfer' ? 'transferin' : key,
  ];
  return {...fit, for (final p in fit) ...?_also[p]}.toList();
}

/// Whether [name] only says what was paid for, such as "Coffee" or "Water bill", and not to whom.
bool isPlainName(String name, {required bool isIncome}) =>
    name.trim().split(RegExp(r'\s+')).every((w) => picturesFor(w, isIncome: isIncome).isNotEmpty);

/// A picture for [name] that no other category has: [used] are theirs. When all that fit are
/// taken it shares one, as a picture that says something else is worse than one seen twice.
String freePicture(String name, Set<String> used, {required bool isIncome}) {
  final fit = picturesFor(name, isIncome: isIncome);
  return [...fit, if (fit.isEmpty) ...sparePictures].where((p) => !used.contains(p)).firstOrNull ?? fit.firstOrNull ?? 'other';
}

typedef Pictured = ({int id, String name, String icon, bool isIncome, String? group});
typedef NewPicture = ({int id, String icon, String? group});

NewPicture _changed(Pictured c, String icon) {
  final was = groupOf(c.group, c.icon);
  final hadNone = c.icon == 'other' || sparePictures.contains(c.icon);
  return (id: c.id, icon: icon, group: hadNone || groupOf(c.group, icon) == was ? c.group : was);
}

/// Puts right what 1.9.12 and before gave: a star or a balloon to names that a picture fits,
/// and one picture to what now has two.
List<NewPicture> fittingPictures(List<Pictured> all) {
  const split = {'car', 'transfer', 'investment'};
  final wrong = {
    for (final c in all)
      if (picturesFor(c.name, isIncome: c.isIncome) case [final best, ...] && final fit)
        if (split.contains(c.icon) ? c.icon != best : (c.icon == 'other' || sparePictures.contains(c.icon)) && !fit.contains(c.icon)) c: best,
  };
  final used = {for (final c in all) if (!wrong.containsKey(c)) c.icon}, out = <NewPicture>[];
  // First those whose best one is free, so that none is taken as a second choice.
  final rest = <Pictured>[];
  for (final MapEntry(key: c, value: best) in wrong.entries) {
    used.add(best) ? out.add(_changed(c, best)) : rest.add(c);
  }
  for (final c in rest) {
    final icon = freePicture(c.name, used, isIncome: c.isIncome);
    used.add(icon);
    out.add(_changed(c, icon));
  }
  return out;
}

/// What to change so that no two of [all], in the order of their ids, have one picture if it can be helped:
/// the id, its new picture and the group it keeps.
List<NewPicture> uniquePictures(List<Pictured> all) {
  final used = {for (final c in all) c.icon}, kept = <String, int>{};
  for (final c in all) {
    if (picturesFor(c.name, isIncome: c.isIncome).firstOrNull == c.icon) kept.putIfAbsent(c.icon, () => c.id);
  }
  for (final c in all) {
    kept.putIfAbsent(c.icon, () => c.id);
  }
  return [
    for (final c in all)
      if (kept[c.icon] != c.id && !_counted.contains(c.icon))
        () {
          final icon = freePicture(c.name, used, isIncome: c.isIncome);
          used.add(icon);
          return _changed(c, icon);
        }(),
  ];
}
