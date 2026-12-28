/// Installments, gam'eyas, goals, subscriptions, income and the calendar.
const arPlans = <String, String>{
  'Put the payments in the order of their dates.': 'رتب الدفعات حسب تواريخها.',
  'You already recorded payments, so what you pay each month cannot change.': 'سجلت دفعات من قبل، لذلك لا يمكن تغيير ما تدفعه كل شهر.',
  'This does not fit what is already paid or received.': 'هذا لا يناسب ما تم دفعه أو استلامه بالفعل.',

  // Installments
  'Same every time': 'نفس المبلغ كل مرة',
  'Gets smaller': 'يقل كل مرة',
  'Different amounts': 'مبالغ مختلفة',
  'Paid in installments': 'يُسدد على أقساط',
  'How often you pay': 'موعد القسط',
  'Every {unit}': 'كل {unit}',
  'Last payment': 'آخر دفعة',
  'Payment {n}': 'الدفعة {n}',
  'Remove payment {n}': 'حذف الدفعة {n}',
  'Add payment': 'إضافة دفعة',
  'Choose a date': 'اختر التاريخ',
  'Choose a date for each payment.': 'اختر تاريخًا لكل دفعة.',
  'The last payment must be less than the first.': 'يجب أن تكون آخر دفعة أقل من أول دفعة.',
  'Total: {amount}': 'الإجمالي: {amount}',
  "What is left is already in the card's balance": 'المتبقي محسوب بالفعل في رصيد البطاقة',
  'Mint takes it out of the balance, and brings each installment back on its date, so it does not count twice.':
      'يخصمه Mint من رصيد البطاقة، ثم يعيد كل قسط في موعده، حتى لا يُحسب مرتين.',
  'All the payments': 'كل الدفعات',
  'Paid already': 'مدفوعة',
  'Late': 'متأخرة',
  'Next one': 'القادمة',
  'Not due yet': 'لم يحن موعدها',
  '{amount} left': 'باقي {amount}',
  'Show all {n}': 'عرض الكل ({n})',
  'Show fewer': 'عرض أقل',

  // Gam'eya
  'When do you take the pot?': 'متى تقبض؟',
  'Choose more than one month if you hold more shares.': 'اختر أكثر من شهر إذا كان لك أكثر من دور.',
  'Choose the month you take the pot.': 'اختر الشهر الذي تقبض فيه.',
  'Turn {n}, {month}': 'الدور {n}، {month}',

  // Goals
  'What counts toward it (optional)': 'ما يُحسب ضمن الهدف (اختياري)',
  "A gam'eya counts by what you have paid, until you take the pot.": 'الجمعية تُحسب بما دفعته فيها، حتى تقبضها.',

  // Subscriptions
  'Add subscription': 'إضافة اشتراك',
  'Search for a service': 'ابحث عن خدمة',
  'Something else': 'اشتراك آخر',
  'Type its name yourself': 'اكتب اسمه بنفسك',

  // Calendar
  'Bills & subscriptions': 'الفواتير والاشتراكات',
  'Installments & loans': 'الأقساط والديون',
  "Gam'eyas": 'الجمعيات',
  'Income & other': 'الدخل وغيره',
  'Left to pay in {month}': 'الباقي للدفع في {month}',
  'Nothing to pay in {month}.': 'لا شيء للدفع في {month}.',
  '{n} payments': 'دفعة واحدة|دفعتان|{n} دفعات|{n} دفعة',
  'How it adds up': 'تفاصيل المبلغ',
  'Next 7 days': 'خلال 7 أيام',
  'In {month}': 'في {month}',
  'Later in {month}': 'لاحقًا في {month}',
  'After {month}': 'بعد {month}',
  'Not counted in the total above.': 'غير محسوبة في المبلغ أعلى الصفحة.',
  'Paid and received': 'ما دُفع وما وصل',
  'Already paid': 'دُفع',
  '{n} of {m}': '{n} من {m}',
  'To come in': 'سيدخل لك',
  '{amount} from earlier months is not paid yet.': 'لم يُدفع بعد {amount} من شهور سابقة.',
  '{amount} will be charged to your cards. It counts once, in the card bill.':
      'سيُخصم {amount} من بطاقاتك، ويُحسب مرة واحدة ضمن فاتورة البطاقة.',
  'On {card}': 'على {card}',

  // Income
  'Your income': 'دخلك',
  '{amount} still to come this month': 'باقي {amount} سيدخل هذا الشهر',
  'Expected this month': 'المتوقع هذا الشهر',
  'Received so far': 'ما وصل حتى الآن',
  'Still to come': 'لم يصل بعد',
  'Next: {name}, {amount}, {date}': 'القادم: {name}، {amount}، {date}',
  'Left to spend this month': 'الباقي للصرف هذا الشهر',
  'You spent more than came in, by': 'صرفت أكثر مما دخل لك بمقدار',
  '{income} received, {spent} spent': 'دخل {income}، صُرف {spent}',
  "You also take {amount} from your gam'eya this month. It is your own money back, so it is not counted here.":
      'ستقبض أيضًا {amount} من الجمعية هذا الشهر. هذا مالك يعود إليك، لذلك لا يُحسب هنا.',
  'Where it comes from': 'مصادر الدخل',
  'Add your salary, rent you receive or any income that repeats, and see here what is still to come.':
      'أضف راتبك أو إيجارًا تحصّله أو أي دخل يتكرر، لترى هنا ما لم يصل بعد.',
  'Add income that repeats': 'إضافة دخل يتكرر',
  'You can take out {amount} at most.': 'يمكنك سحب {amount} على الأكثر.',
  "What you added goes back to zero. Assets and gam'eyas still count until you remove them from the goal.":
      'ما أضفته بنفسك يرجع إلى الصفر. الأملاك والجمعيات تظل محسوبة حتى تزيلها من الهدف.',
  'One of your turns is past the last share. Choose your turns again.': 'أحد أدوارك بعد آخر دور. اختر أدوارك من جديد.',
};
