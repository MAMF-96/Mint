import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;

/// Companies Mint has a logo for, in `assets/logos/<key>.webp`, with the names people
/// write for them. A name that is also an everyday word is in [_wholeOnly] instead.
const _names = <String, List<String>>{
  // Banks
  'nbe': ['nbe', 'bank alahly', 'alahly bank', 'alahlybank', 'bankalahly', 'national bank of egypt', 'ahly bank', 'ahly savings', 'ahly current', 'ahly account', 'ahly credit', 'ahly debit', 'ahly card', 'ahly visa', 'حساب الاهلي', 'بطاقه الاهلي', 'البنك الاهلي', 'الاهلي المصري', 'بنك الاهلي'],
  'misr': ['banque misr', 'banquemisr', 'bank misr', 'bm online', 'بنك مصر'],
  'cib': ['cib', 'commercial international bank', 'التجاري الدولي', 'سي اي بي'],
  'qnb': ['qnb', 'قطر الوطني', 'كيو ان بي'],
  'cairo': ['banque du caire', 'bank of cairo', 'cairo bank', 'bdc', 'بنك القاهره'],
  'aaib': ['aaib', 'arab african', 'العربي الافريقي', 'البنك العربي الافريقي'],
  'alex': ['alexbank', 'alex bank', 'bank of alexandria', 'بنك الاسكندريه', 'بنك اسكندريه'],
  'adib': ['adib', 'abu dhabi islamic', 'ابوظبي الاسلامي', 'ابو ظبي الاسلامي'],
  'fab': ['fab', 'fabmisr', 'fab misr', 'first abu dhabi', 'ابوظبي الاول', 'ابو ظبي الاول'],
  'faisal': ['faisal bank', 'faisal islamic', 'بنك فيصل', 'فيصل الاسلامي'],
  'hdb': ['hdb', 'housing and development bank', 'housing development bank', 'التعمير والاسكان'],
  'scb': ['suez canal bank', 'scbank', 'بنك قناه السويس'],
  'egbank': ['egbank', 'eg bank', 'egyptian gulf bank', 'المصري الخليجي'],
  'saib': ['saib', 'بنك سايب'],
  'baraka': ['al baraka', 'albaraka', 'بنك البركه'],
  'abk': ['abk', 'ahli bank of kuwait', 'الاهلي الكويتي', 'البنك الاهلي الكويتي', 'بنك الاهلي الكويتي'],
  'kfh': ['kfh', 'kuwait finance house', 'بيت التمويل الكويتي'],
  'nbk': ['nbk', 'national bank of kuwait', 'الكويت الوطني'],
  'united': ['united bank', 'المصرف المتحد'],
  'hsbc': ['hsbc'],
  'ca': ['credit agricole', 'كريدي اجريكول'],
  'enbd': ['emirates nbd', 'enbd', 'الامارات دبي الوطني'],
  'mashreq': ['mashreq', 'بنك المشرق'],
  'arab': ['arab bank', 'البنك العربي'],
  'attijari': ['attijariwafa', 'التجاري وفا'],
  'adcb': ['adcb', 'abu dhabi commercial', 'ابوظبي التجاري', 'ابو ظبي التجاري'],
  'aib': ['arab investment bank', 'aiib', 'بنك الاستثمار العربي'],
  'post': ['egypt post', 'post office', 'البريد المصري'],
  // Telecoms, wallets and paying later
  'vodafone': ['vodafone', 'vodafonecash', 'vf cash', 'فودافون'],
  'orange': ['orange cash', 'orange egypt', 'orange bill', 'orange dsl', 'orange money', 'اورنج'],
  'etisalat': ['etisalat', 'e&', 'اتصالات'],
  'we': ['we pay', 'we bill', 'we mobile', 'we home', 'فاتوره وي', 'نت وي', 'باقه وي', 'we internet', 'we dsl', 'wepay', 'telecom egypt', 'te data', 'المصريه للاتصالات', 'وي باي'],
  'instapay': ['instapay', 'insta pay', 'انستاباي', 'انستا باي'],
  'fawry': ['fawry', 'myfawry', 'فوري باي', 'ماي فوري'],
  'telda': ['telda', 'تيلدا'],
  'klivvr': ['klivvr', 'كليفر'],
  'halan': ['halan', 'mnt halan'],
  'aman': ['aman store', 'aman pay', 'aman installment'],
  'khazna': ['khazna'],
  'thndr': ['thndr', 'ثاندر'],
  'moneyfellows': ['moneyfellows', 'money fellows', 'ماني فيلوز'],
  'sympl': ['sympl'],
  'souhoola': ['souhoola', 'suhoola'],
  'valu': ['valu', 'فاليو'],
  'forsa': ['forsa app'],
  'paypal': ['paypal', 'باي بال', 'بايبال'],
  'wise': ['wise transfer', 'transferwise'],
  'revolut': ['revolut'],
  'binance': ['binance', 'بينانس'],
  // AI and work
  'chatgpt': ['chatgpt', 'chat gpt', 'openai', 'شات جي بي تي'],
  'claude': ['claude', 'anthropic', 'كلود'],
  'gemini': ['google gemini', 'gemini'],
  'copilot': ['copilot'],
  'perplexity': ['perplexity'],
  'deepseek': ['deepseek'],
  'grok': ['grok', 'supergrok'],
  'midjourney': ['midjourney'],
  'canva': ['canva', 'كانفا'],
  'adobe': ['adobe', 'photoshop', 'ادوبي'],
  'notion': ['notion plus', 'notion ai', 'notion subscription'],
  'github': ['github'],
  'cursor': ['cursor pro', 'cursor ai'],
  'microsoft365': ['microsoft 365', 'office 365', 'microsoft'],
  'dropbox': ['dropbox'],
  'linkedin': ['linkedin', 'لينكد ان'],
  'googleone': ['google one', 'جوجل وان'],
  'icloud': ['icloud', 'اي كلاود'],
  'nordvpn': ['nordvpn', 'nord vpn'],
  'expressvpn': ['expressvpn', 'express vpn'],
  'surfshark': ['surfshark'],
  'onepassword': ['1password'],
  'grammarly': ['grammarly'],
  'figma': ['figma'],
  'todoist': ['todoist'],
  'evernote': ['evernote'],
  'apple': ['apple one', 'apple developer', 'apple com bill', 'app store', 'اب ستور'],
  'godaddy': ['godaddy', 'go daddy'],
  'camscanner': ['camscanner', 'cam scanner'],
  'capcut': ['capcut', 'كاب كات'],
  'freepik': ['freepik'],
  'notability': ['notability app'],
  'slack': ['slack pro', 'slack technologies'],
  'zoom': ['zoom pro', 'zoom us', 'zoom meetings'],
  'truecaller': ['truecaller', 'تروكولر'],
  'whatsapp': ['whatsapp', 'واتساب'],
  'getcontact': ['getcontact', 'get contact'],
  // Watching, listening and playing
  'netflix': ['netflix', 'نتفلكس', 'نتفليكس'],
  'spotify': ['spotify', 'سبوتيفاي'],
  'anghami': ['anghami', 'انغامي'],
  'shahid': ['shahid vip', 'mbc shahid', 'شاهد vip'],
  'watchit': ['watch it', 'watchit', 'واتش ات'],
  'osn': ['osn', 'osn+'],
  'disney': ['disney', 'disney+', 'ديزني'],
  'prime': ['prime video', 'amazon prime', 'برايم فيديو', 'امازون برايم'],
  'youtube': ['youtubepremium', 'youtube', 'يوتيوب'],
  'appletv': ['apple tv', 'apple tv+'],
  'tod': ['tod tv'],
  'yango': ['yango', 'يانجو'],
  'starz': ['starzplay', 'starz play'],
  'crunchyroll': ['crunchyroll'],
  'applemusic': ['apple music', 'ابل ميوزك'],
  'deezer': ['deezer', 'ديزر'],
  'jawwy': ['jawwy'],
  'viu': ['viu'],
  'weyyak': ['weyyak', 'وياك'],
  'max': ['hbo max', 'hbo'],
  'audible': ['audible subscription', 'audible com'],
  'kindle': ['kindle unlimited', 'amazon kindle'],
  'hulu': ['hulu'],
  'paramount': ['paramount+', 'paramount plus'],
  'peacock': ['peacock tv'],
  'tidal': ['tidal music'],
  'soundcloud': ['soundcloud', 'ساوند كلاود'],
  'mubi': ['mubi'],
  'letterboxd': ['letterboxd'],
  'bein': ['bein sports', 'bein', 'بي ان سبورت'],
  'rumble': ['rumble premium'],
  'nytimes': ['new york times', 'nytimes'],
  'medium': ['medium com', 'medium membership'],
  'substack': ['substack'],
  'economist': ['the economist'],
  'telegram': ['telegram', 'تليجرام'],
  'snapchat': ['snapchat', 'سناب شات'],
  'tiktok': ['tiktok', 'tik tok', 'تيك توك'],
  'x': ['twitter', 'x premium', 'تويتر'],
  'facebook': ['facebook', 'فيسبوك'],
  'instagram': ['instagram', 'انستجرام'],
  'discord': ['discord', 'ديسكورد'],
  'twitch': ['twitch'],
  'playstation': ['playstation', 'ps plus', 'psn', 'بلايستيشن'],
  'xbox': ['xbox', 'game pass'],
  'steam': ['steam wallet', 'steam game', 'steam games'],
  'nintendo': ['nintendo'],
  'roblox': ['roblox', 'روبلوكس'],
  'pubg': ['pubg', 'ببجي'],
  // Getting around and travel
  'uber': ['uber', 'اوبر'],
  'careem': ['careem', 'كريم كار'],
  'didi': ['didi', 'ديدي'],
  'indrive': ['indrive', 'in drive', 'indriver', 'ان درايف', 'اندرايف'],
  'swvl': ['swvl', 'سويفل'],
  'bolt': ['bolt ride'],
  'gobus': ['go bus', 'gobus', 'جو باص'],
  'booking': ['booking com', 'بوكينج'],
  'airbnb': ['airbnb'],
  'egyptair': ['egyptair', 'egypt air', 'مصر للطيران'],
  'shell': ['shell station', 'shell fuel', 'بنزينه شل'],
  // Food and shopping
  'talabat': ['talabat', 'اوردر طلبات'],
  'elmenus': ['elmenus', 'المنيوز'],
  'breadfast': ['breadfast', 'بريدفاست'],
  'rabbit': ['rabbit mart', 'rabbit app'],
  'instashop': ['instashop', 'انستاشوب'],
  'amazon': ['amazon', 'امازون'],
  'noon': ['noon com', 'noon order', 'نون دوت كوم'],
  'jumia': ['jumia', 'جوميا'],
  'btech': ['b tech', 'btech', 'بي تك', 'بي تيك'],
  'carrefour': ['carrefour', 'كارفور'],
  'shein': ['shein', 'شي ان'],
  'temu': ['temu', 'تيمو'],
  'aliexpress': ['aliexpress', 'ali express', 'علي اكسبريس'],
  'olx': ['dubizzle', 'olx', 'دوبيزل'],
  'ikea': ['ikea', 'ايكيا'],
  'hm': ['h&m'],
  'zara': ['zara', 'زارا'],
  'adidas': ['adidas', 'اديداس'],
  'nike': ['nike', 'نايك'],
  'seoudi': ['seoudi', 'سعودي ماركت'],
  'gourmet': ['gourmet egypt'],
  'metro': ['metro market', 'metro markets', 'مترو ماركت'],
  'kazyon': ['kazyon', 'كازيون'],
  'raneen': ['raneen', 'رنين'],
  'twob': ['2b computer', '2b egypt'],
  'starbucks': ['starbucks', 'ستاربكس'],
  'mcdonalds': ['mcdonalds', 'ماكدونالدز'],
  'kfc': ['kfc', 'كنتاكي'],
  'pizzahut': ['pizza hut', 'بيتزا هت'],
  'dominos': ['dominos', 'دومينوز'],
  'burgerking': ['burger king', 'برجر كينج'],
  'papajohns': ['papa johns', 'بابا جونز'],
  'costa': ['costa coffee', 'كوستا'],
  'cilantro': ['cilantro cafe', 'سيلانترو'],
  'buffaloburger': ['buffalo burger', 'بافلو برجر'],
  'dunkin': ['dunkin', 'dunkin donuts', 'دانكن'],
  // Health and learning
  'vezeeta': ['vezeeta', 'فيزيتا'],
  'chefaa': ['chefaa'],
  'yodawy': ['yodawy', 'يوداوي'],
  'elezaby': ['el ezaby', 'elezaby', 'ezaby', 'العزبي'],
  'duolingo': ['duolingo', 'دولينجو'],
  'coursera': ['coursera', 'كورسيرا'],
  'udemy': ['udemy', 'يوديمي'],
  'goldsgym': ['golds gym', 'جولدز جيم'],
  'skillshare': ['skillshare'],
  'masterclass': ['masterclass com'],
  'blinkist': ['blinkist'],
  'headspace': ['headspace'],
  'calm': ['calm premium', 'calm app'],
  'strava': ['strava', 'سترافا'],
  'peloton': ['peloton'],
  'myfitnesspal': ['myfitnesspal', 'my fitness pal'],
  // More that is paid every month
  'tinder': ['tinder', 'تندر'],
  'bumble': ['bumble premium'],
  'costco': ['costco'],
  'radarbot': ['radarbot'],
};

/// Everyday words that name the company only when nothing else is written:
/// "Orange" is a phone bill, "orange juice" is not.
const _wholeOnly = <String, String>{
  'orange': 'orange', 'we': 'we', 'e&': 'etisalat', 'وي': 'we', 'فوري': 'fawry', 'حالا': 'halan', 'halla': 'halan', //
  'امان': 'aman', 'aman': 'aman', 'طلبات': 'talabat', 'ماك': 'mcdonalds', 'سهوله': 'souhoola', 'forsa': 'forsa', 'فرصه': 'forsa', 'wise': 'wise',
  'notion': 'notion', 'cursor': 'cursor', 'shahid': 'shahid', 'شاهد': 'shahid', 'x': 'x', 'tod': 'tod', 'steam': 'steam',
  'bolt': 'bolt', 'booking': 'booking', 'shell': 'shell', 'شل': 'shell', 'rabbit': 'rabbit', 'رابيت': 'rabbit',
  'noon': 'noon', 'نون': 'noon', '2b': 'twob', 'metro': 'metro', 'gourmet': 'gourmet', 'costa': 'costa', 'cilantro': 'cilantro',
  'شفاء': 'chefaa', 'prime': 'prime', 'البريد': 'post', 'المشرق': 'mashreq', 'البركه': 'baraka', 'misr': 'misr',
  'audible': 'audible', 'notability': 'notability', 'slack': 'slack', 'zoom': 'zoom', 'زوم': 'zoom', 'peacock': 'peacock', 'tidal': 'tidal',
  'rumble': 'rumble', 'medium': 'medium', 'masterclass': 'masterclass', 'calm': 'calm', 'bumble': 'bumble', 'kindle': 'kindle',
};

/// Letters people write in more than one way become one, and anything else is a space.
/// Logos the user found, by folded name. Every picture of a row looks here first.
final ownLogos = ValueNotifier<Map<String, Uint8List>>(const {});

/// Which of [logos] is for [name]: the longest one whose words are all in it, side by side.
/// One that Mint chose by itself starts with "=" and is for that exact name only: a wrong
/// guess for "Salary" must not reach every row with that word.
String? ownLogoKey(String name, Map<String, Object> logos) {
  if (logos.isEmpty) return null;
  final s = ' ${foldName(name)} ', exact = '=${foldName(name)}';
  if (logos.containsKey(exact)) return exact;
  String? best;
  for (final k in logos.keys) {
    if (k.length > (best?.length ?? 0) && s.contains(' $k ')) best = k;
  }
  return best;
}

String foldName(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[\u064B-\u0652\u0640]'), '')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp("['’]"), '')
    .replaceAll('é', 'e')
    .replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A&+]+'), ' ')
    .trim();

final _keys = {
  for (final MapEntry(:key, :value) in _names.entries)
    for (final n in value) foldName(n): key,
};

/// Longest first, so "Amazon Prime" is not taken for Amazon. Whole words only.
final _pattern = RegExp(
    '(?<![^ ])(?:${((_keys.keys.toList()..sort((a, b) => b.length - a.length)).map(RegExp.escape)).join('|')})(?![^ ])');

/// Lists ask for the same names on every frame.
final _seen = <String, String?>{};

/// The company [name] mentions, as the name of its logo. Null when it is none Mint knows.
String? brandOf(String name) {
  if (_seen.length > 2000) _seen.clear();
  return _seen.putIfAbsent(name, () {
    final s = foldName(name);
    return _wholeOnly[s] ?? _keys[_pattern.stringMatch(s)];
  });
}

/// Companies that sell little but what is paid every month, so one payment is enough to
/// ask about. Shops, rides, games and courses are not here.
const _billed = {
  'vodafone', 'orange', 'etisalat', 'we', 'netflix', 'youtube', 'spotify', 'anghami', 'shahid', 'watchit', 'osn', 'disney', //
  'prime', 'chatgpt', 'claude', 'icloud', 'appletv', 'applemusic', 'tod', 'bein', 'starz', 'jawwy', 'viu', 'weyyak', 'deezer',
  'max', 'crunchyroll', 'audible', 'kindle', 'hulu', 'paramount', 'peacock', 'tidal', 'soundcloud', 'mubi', 'letterboxd',
  'gemini', 'copilot', 'perplexity', 'grok', 'midjourney', 'cursor', 'github', 'grammarly', 'googleone', 'microsoft365',
  'dropbox', 'canva', 'adobe', 'notion', 'figma', 'todoist', 'evernote', 'camscanner', 'capcut', 'freepik', 'linkedin',
  'discord', 'truecaller', 'getcontact', 'slack', 'zoom', 'tinder', 'bumble', 'nordvpn', 'expressvpn', 'surfshark',
  'onepassword', 'goldsgym', 'headspace', 'calm', 'strava', 'peloton', 'myfitnesspal', 'duolingo', 'skillshare', 'blinkist',
  'nytimes', 'medium', 'substack', 'economist',
};

/// The company in [title] when it bills every month. Their wallets, such as Vodafone Cash, do not.
String? billerOf(String title) {
  if (RegExp('cash|money|pay\\b|كاش', caseSensitive: false).hasMatch(title)) return null;
  final brand = brandOf(title);
  return _billed.contains(brand) ? brand : null;
}

/// Companies that keep money for people. Phone companies do too, but write about bills as well.
final _holders = {..._names.keys.takeWhile((k) => k != 'vodafone'), 'telda', 'klivvr', 'khazna', 'halan', 'paypal', 'wise', 'revolut'};

const _telecoms = {'vodafone', 'orange', 'etisalat', 'we'};

/// Whether a phone company writes about its own service, such as credit used up or a bill.
bool isPhoneService(String sender, String body) => _telecoms.contains(brandOf(sender)) && holderOf(sender, body) == null;

/// The bank or wallet that [sender] is, judged also by what it wrote. Null for anyone else.
String? holderOf(String sender, String body) {
  final brand = brandOf(sender);
  if (_holders.contains(brand)) return brand;
  final wallet = RegExp(r'\b(?:cash|wallet)\b|محفظ|كاش', caseSensitive: false).hasMatch('$sender $body');
  return wallet && _telecoms.contains(brand) ? brand : null;
}

/// Every logo the app must carry.
final brandKeys = {..._names.keys, ..._wholeOnly.values};
