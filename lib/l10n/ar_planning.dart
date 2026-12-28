const arPlanning = <String, String>{
  // Credit cards
  'Statement day': 'يوم كشف الحساب',
  'Minimum %': 'الحد الأدنى %',
  'The statement day is when the bank closes the bill. Spending after it goes on the next bill.':
      'يوم كشف الحساب هو اليوم الذي يغلق فيه البنك الفاتورة. أي صرف بعده يدخل في الفاتورة التالية.',
  'The statement day is between 1 and 31.': 'يوم كشف الحساب بين 1 و31.',
  'The minimum is between 1 and 100 percent.': 'الحد الأدنى بين 1 و100 بالمئة.',
  'Enter the due day too.': 'اكتب يوم السداد أيضًا.',
  'Add the statement day in Edit account to see what each bill is.':
      'أضف يوم كشف الحساب من تعديل الحساب لتعرف قيمة كل فاتورة.',
  'Left to pay on the {date} statement': 'المتبقي من كشف {date}',
  'Paid in full': 'مدفوع بالكامل',
  'Nothing to pay': 'لا يوجد مبلغ مطلوب',
  'Minimum left to pay': 'المتبقي من الحد الأدنى',
  'Spent since then': 'المصروفات بعد ذلك',
  'Due {date}': 'يستحق {date}',
  '{day}, {date}': '{day}، {date}',
  'Over the limit by {amount}': 'تجاوزت الحد بمبلغ {amount}',
  '{amount} available, {percent}% of the limit used': 'متاح {amount}، واستخدمت {percent}% من الحد',
  'Pay the bill': 'ادفع الفاتورة',
  'Pay {name}': 'دفع {name}',
  'Statement': 'الكشف',
  'Minimum': 'الحد الأدنى',
  'Everything': 'الكل',
  'Saved as a transfer, because the purchases already count as spending.':
      'يُسجل كتحويل، لأن المشتريات محسوبة في المصروفات بالفعل.',

  // Installments and debts
  'Each month': 'كل شهر',
  'Cash price (optional)': 'السعر النقدي (اختياري)',
  'Costs {amount} more than cash': 'أغلى من السعر النقدي بـ {amount}',
  'Costs {amount} more than cash ({percent}%)': 'أغلى من السعر النقدي بـ {amount} ({percent}%)',
  'The cash price must be between zero and the total.': 'يجب أن يكون السعر النقدي بين صفر والإجمالي.',
  'Edit': 'تعديل',
  'Payments you recorded stay as they are.': 'تبقى الدفعات التي سجلتها كما هي.',
  '{amount} is already paid, so the total cannot be less.': 'دُفع {amount} بالفعل، فلا يمكن أن يكون الإجمالي أقل.',
  'This amount moved money in an account. Delete the debt and add it again to change it.':
      'حرّك هذا المبلغ مالًا في حساب. لتغييره احذف الدين وأضفه من جديد.',
  'Pay it off early': 'سداد مبكر',
  'Enter the amount you agreed on. What is let off is not spending':
      'اكتب المبلغ الذي اتفقت عليه. الجزء المخصوم لا يُحسب مصروفًا',
  '{name}: let off for paying early': '{name}: خصم السداد المبكر',
  '{date} · Let off': '{date} · خصم',
  'Only {amount} is left.': 'المتبقي {amount} فقط.',

  // Linking
  'Use a transaction you already added': 'استخدم معاملة مسجلة من قبل',
  'Choose a transaction': 'اختر معاملة',
  'Search by title': 'ابحث بالاسم',
  'Nothing in {currency} fits here.': 'لا توجد معاملة مناسبة بعملة {currency}.',
  'This transaction cannot be used here.': 'لا يمكن استخدام هذه المعاملة هنا.',
  'Unlink payment': 'فك ربط الدفعة',
  'Unlink this payment?': 'فك ربط هذه الدفعة؟',
  'Unlink': 'فك الربط',
  'It stays in your transactions as normal spending or income.': 'تبقى في معاملاتك كمصروف أو دخل عادي.',
  'This payment did not use an account, so it can only be deleted.':
      'لم تستخدم هذه الدفعة حسابًا، لذلك يمكن حذفها فقط.',

  // Bills
  'Amount this time': 'المبلغ هذه المرة',
  'Calendar': 'التقويم',
  'Bills calendar': 'تقويم الالتزامات',
  'Previous month': 'الشهر السابق',
  'Next month': 'الشهر التالي',
  'To pay': 'مطلوب دفعه',
  'Money in': 'أموال واردة',
  'Nothing on this day.': 'لا يوجد شيء في هذا اليوم.',
  'Today': 'اليوم',

  // Gam'eya
  'Your other turns, if you hold more shares': 'أدوارك الأخرى، إن كان لك أكثر من دور',
  'The share above is for one. You pay it once for each turn.': 'القسط أعلاه لدور واحد. تدفعه مرة لكل دور.',
  'Months you already paid': 'الشهور التي دفعتها',
  'Pots you already took': 'عدد المرات التي قبضت فيها',
  'Your other turns must be different months between 1 and {n}.': 'يجب أن تكون أدوارك الأخرى شهورًا مختلفة بين 1 و{n}.',
  'Check how many pots you have taken.': 'راجع عدد المرات التي قبضت فيها.',
  'You hold {n} shares, turns {turns}: {amount} a month': 'لك {n} أدوار، وهي {turns}: {amount} في الشهر',
  '{amount} already paid toward the next month': 'مدفوع {amount} من الشهر التالي',
  '{got} of the pot received, {left} still to come': 'استلمت {got} من القبض، وباقي {left}',

  // Installments on a card
  'Installments are charged to': 'تُخصم الأقساط من',
  'No card, I pay them myself': 'بدون بطاقة، أدفعها بنفسي',
  'Each installment goes on the card on its date, by itself. Those before today count as already paid.':
      'يُضاف كل قسط على البطاقة في موعده تلقائيًا. ما قبل اليوم يُحسب مدفوعًا.',
  'Delete the purchase you recorded': 'حذف عملية الشراء التي سجلتها',
  '{name}, {amount}, {date}. The installments replace it. If both stay, it counts twice.':
      '{name}، {amount}، {date}. الأقساط تحل محلها. إذا بقي الاثنان حُسبت مرتين.',

  // Assets and prices
  '{amount} ({percent}%) since bought': '{amount} ({percent}%) منذ الشراء',
  'Price is {n} days old': 'السعر منذ يوم واحد|السعر منذ يومين|السعر منذ {n} أيام|السعر منذ {n} يومًا',
  'Update prices': 'تحديث الأسعار',
  'Gold, one gram, 24k': 'جرام الذهب عيار 24',
  'It fills 21k and 18k below, and is the price zakat uses.': 'يملأ سعر عيار 21 و18 بالأسفل، وهو السعر المستخدم في الزكاة.',
  'Set the {currency} exchange rate to fill this price.': 'حدد سعر صرف {currency} لملء هذا السعر.',
  'Karat': 'العيار',
  '{n}k': 'عيار {n}',
  'Record more bought or sold': 'سجّل شراء أو بيع',
  'You have {n} {unit}.': 'لديك {n} {unit}.',
  'They cost you {amount} each on average.': 'متوسط تكلفة الواحد {amount}.',
  'Bought': 'اشتريت',
  'Sold': 'بعت',
  'Bought: {name}': 'شراء: {name}',
  'Sold: {name}': 'بيع: {name}',
  'Total paid, with fees': 'إجمالي المدفوع بالمصاريف',
  'Total received, after fees': 'إجمالي المستلم بعد المصاريف',
  'This moves money like a transfer. It is not spending or income.': 'يحرّك المال مثل التحويل. لا يُحسب مصروفًا ولا دخلًا.',
  'Enter how many.': 'اكتب العدد.',
  'You do not own that many.': 'لا تملك هذا العدد.',
  'Delete "{name}"?': 'حذف "{name}"؟',
  'The account balance changes back. The asset does not, so correct it in Wealth.':
      'يعود رصيد الحساب كما كان. لا يتغير الأصل، فعدّله من صفحة الثروة.',
  'grams': 'جرام',
  'certificates': 'شهادة',
  'units': 'وحدة',
  'items': 'قطعة',
};
