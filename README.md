# Mint

Offline personal finance and staff ledger for Android (`com.local.mint`). No account, AI, ads, analytics or network access.

## Build

Flutter 3.50 or later, Android SDK 37.

```sh
flutter pub get
dart run build_runner build      # only after changing lib/data/db
flutter test
flutter build apk --release
tool/verify_offline.sh           # needs ANDROID_HOME
```

Building downloads packages. The app itself never goes online.

**Before you give the APK to others**, create your own signing key and set it in `android/app/build.gradle.kts`. It currently uses the debug key of the machine that builds it, and Android refuses an update signed with a different key. Export a backup before you reinstall.

## Structure

| Folder | Holds |
| --- | --- |
| `lib/data/db` | Drift tables, DAOs, migrations |
| `lib/models` | Money, dates, enums, report calculations. No I/O |
| `lib/repositories` | Rules that change data: ledger, planning, HR, settings |
| `lib/providers` | Riverpod state |
| `lib/services` | PIN and biometrics, reminders, SMS and note parsing, Kotlin channel |
| `lib/services/backup` | JSON snapshot, CSV import and export |
| `lib/screens`, `lib/widgets` | UI. Colours, type and icons are in `widgets/theme.dart` |
| `assets/fonts` | Readex Pro (Latin and Arabic), bundled so nothing is fetched. SIL Open Font License |

To change the schema, edit `tables.dart`, raise `schemaVersion`, run `dart run drift_dev make-migrations`, and add the step in `database.dart`. `drift_schemas/` keeps each released version.

## How money is counted

- Amounts are whole numbers of the smallest unit (piastres), never decimals.
- Each account has its own currency. Exchange rates are typed in by hand. A currency without a rate is left out of totals, and the app says so.
- Transfers, loans and staff advances move balances but are not income or spending.
- Installment payments are spending. Loan repayments are not.
- A staff advance or custody becomes spending when it is cleared by payroll, receipts or a waiver.

## Say features

| Say | Mint |
| --- | --- |
| Bank SMS import | Yes. Read from the inbox when the app opens. You approve each one, or all matched ones |
| Voice entry | No voice engine. Type "coffee 85" or "قهوة ٨٥", or dictate with your keyboard's microphone |
| Bills, subscriptions, recurring detection, reminders | Yes |
| Installments, loans, credit card due dates | Yes |
| Budgets, payday month, alerts | Yes |
| Multi-currency accounts, transfers, balance fixes | Yes, with rates typed in by hand |
| Net worth, gold, silver, certificates, owned items | Yes, with prices typed in by hand |
| Goals, backed by gold | Yes |
| Insights | Yes |
| Spreadsheet import, Excel export | Yes, as CSV |
| Widget, app lock | Yes. The widget opens the entry sheet |
| AI assistant, shopping agent, offers, household sharing, referrals | No. They need AI or a server |

Beyond Say, Home shows what is safe to spend today: the monthly budget, less what is spent and the bills still due this month, over the days left. Staff advances, custody and payroll have their own workspace.

## Offline verification

`tool/verify_offline.sh` checks the first four on the built APK.

- [ ] The APK has no `INTERNET`, `ACCESS_NETWORK_STATE` or `ACCESS_WIFI_STATE` permission. Android then blocks every socket the app or a library opens.
- [ ] `allowBackup` is false, so Android does not copy the database to Google Drive.
- [ ] `lib/` has no HTTP, socket or URL code.
- [ ] No network, ads or analytics package is a dependency.
- [ ] By hand: turn on airplane mode, install, and use every screen.
- [ ] By hand: in Android Settings, Apps, Mint, "Mobile data" shows no usage.

`INTERNET` is in the debug and profile manifests only, for Flutter hot reload. Install the release build.

| Permission | Why |
| --- | --- |
| `USE_BIOMETRIC` | Fingerprint or face unlock |
| `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `VIBRATE` | Due date reminders. Off until you turn them on |
| `READ_SMS` | Bank SMS import. Off until you turn it on |

## Limits

- The database is protected by the lock screen and Android's storage encryption. It has no encryption of its own.
- Backups are plain text. Anyone with the file can read it.
- Google Play restricts `READ_SMS`. Remove it from the manifest if you publish there.
