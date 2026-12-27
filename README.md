# Mint

Offline personal finance app for Android (`com.mamf.mint`). No account, AI, ads or analytics. It goes online only to look for a new version on GitHub, and you can turn that off.

In Arabic or English: the phone's language at first, then the one chosen in Settings.

## Build

Flutter 3.50 or later, Android SDK 37.

```sh
flutter pub get
dart run build_runner build      # only after changing lib/data/db
flutter test
flutter build apk --release
tool/verify_offline.sh           # needs ANDROID_HOME
```

Building downloads packages.

## Release

Android installs an update only if it is signed with the same key as the version on the phone. Keep `mint-release.jks` and its password in a safe place with a second copy, and never commit them. Without them nobody can update an installed Mint again.

To build with the key, create `android/key.properties` (ignored by git):

```
storeFile=/path/to/mint-release.jks
storePassword=...
keyAlias=mint
```

To publish, raise `version` in `pubspec.yaml` and in `lib/services/update_service.dart`, then push to `main`. `.github/workflows/release.yml` tests, builds, and publishes `v<version>` under Releases. It needs two repository secrets (Settings, Secrets and variables, Actions): `KEYSTORE_BASE64`, from `base64 -w0 mint-release.jks`, and `KEYSTORE_PASSWORD`. Until they are set it does nothing.

Mint looks for a newer release each time it opens, and Android asks before it installs.

## Structure

| Folder | Holds |
| --- | --- |
| `lib/data/db` | Drift tables, DAOs, migrations |
| `lib/models` | Money, dates, enums, report calculations. No I/O |
| `lib/repositories` | Rules that change data: ledger, planning, settings |
| `lib/providers` | Riverpod state |
| `lib/services` | PIN and biometrics, reminders, SMS and note parsing, bank message proposals (`capture.dart`), Kotlin channels |
| `lib/services/backup` | JSON snapshot, CSV import and export |
| `lib/l10n` | Arabic for each English text, by feature. The English text is the key |
| `lib/screens`, `lib/widgets` | UI. Colours, type and icons are in `widgets/theme.dart` |
| `assets/fonts` | Readex Pro (Latin and Arabic), bundled so nothing is fetched. SIL Open Font License |

To change the schema, edit `tables.dart`, raise `schemaVersion`, run `dart run drift_dev make-migrations`, and add the step in `database.dart`. `drift_schemas/` keeps each released version.

## How money is counted

- Amounts are whole numbers of the smallest unit (piastres), never decimals.
- Each account has its own currency. Exchange rates are typed in by hand. A currency without a rate is left out of totals, and the app says so.
- Transfers, loans and gam'eyas move balances but are not income or spending.
- Installment payments are spending. Loan repayments are not.

## Say features

| Say | Mint |
| --- | --- |
| Bank SMS import | Yes. Read from the inbox when the app opens, with an optional alert when one arrives. You approve each one, or all clear ones. Cash withdrawals, card payments and transfers between your accounts are not counted as spending. Likely duplicates are pointed out |
| Bank and wallet app notifications | Yes, if you turn it on. Reviewed like bank SMS, but always one by one |
| Voice entry | No voice engine. Type "coffee 85" or "قهوة ٨٥", or dictate with your keyboard's microphone |
| Bills, subscriptions, recurring detection, reminders | Yes, with a calendar and every-two-weeks, quarterly and half-yearly bills |
| Installments, loans, credit card due dates | Yes. Card statement and minimum payment, installment interest and what paying off early saves |
| Budgets, payday month, alerts | Yes. One budget can cover several categories |
| Multi-currency accounts, transfers, balance fixes | Yes, with rates typed in by hand |
| Net worth, gold, silver, certificates, owned items | Yes, with prices typed in by hand, by karat, and what you bought and sold |
| Goals, backed by gold | Yes |
| Gam'eya (rotating savings) | Yes. Shares, your turn, the pot and reminders |
| Insights | Yes. A weekly review, a year in review and a report for any dates |
| Spreadsheet import, Excel export | Yes, as CSV from any bank or app, and a report to print |
| Moving here | Settings, "Move from Say" reads the CSV that Say exports: accounts with their balances, categories, transactions, transfers and card payments. Say leaves budgets, bills, goals, gam'eyas and gold out of that file |
| Widgets, app lock | Yes. An add button, safe to spend, next bills, balance, accounts and a goal |
| AI assistant, shopping agent, offers, household sharing, referrals | No. They need AI or a server |

## More than Say

- **Safe to spend today** (Home): the monthly budget, less what is spent and the bills still due this month, over the days left.
- **Next 45 days** (Insights): the expected balance at month end and the first day below zero. It adds bills and income in your plan to your usual spending over the last 60 days. Home warns you when money runs out.
- **Private at a glance**: the eye on Home hides every amount, and so can laying the phone face down. Widgets show nothing while a PIN is set, unless you allow it.
- **Automatic backup** (Settings): one file a week in a folder you choose, the last 4 kept, encrypted if you want.
- **Zakat** (Wealth): 2.5% of what you choose to count, once it reaches 85 grams of gold at the price you type in. It reminds you one lunar year later. Scholars differ on some items, so each can be switched off.
- **Prices** (Insights): what the same item cost before and now, and your own inflation.
- **Seasons** (Plan, Goals): save each month for Ramadan, the two Eids or school. Islamic dates are calculated and can be a day or two off.
- **Warranties** (Plan): expiry date, a reminder two weeks before, and a photo of the receipt.

## What goes online

Only the update check in `Updater.kt`: it reads this repository's newest release from GitHub and, if you agree, downloads its APK. GitHub sees your IP address, as with any visit. None of your data is sent. Turn it off in Settings, About.

`tool/verify_offline.sh` checks the built APK and the code:

- [ ] `INTERNET` is the only network permission, and only `Updater.kt` has network code, with GitHub addresses only.
- [ ] `allowBackup` is false, so Android does not copy the database to Google Drive.
- [ ] `lib/` has no HTTP, socket or URL code.
- [ ] No network, ads or analytics package is a dependency.
- [ ] By hand: turn on airplane mode, and use every screen.

| Permission | Why |
| --- | --- |
| `INTERNET`, `REQUEST_INSTALL_PACKAGES` | New versions from GitHub |
| `USE_BIOMETRIC` | Fingerprint or face unlock |
| `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `VIBRATE` | Due date reminders. Off until you turn them on |
| `READ_SMS` | Bank SMS import. Off until you turn it on |
| `RECEIVE_SMS` | "New bank message" alert, without the amount or any name. Off until you turn it on |
| Notification access (`BIND_NOTIFICATION_LISTENER_SERVICE`) | Payments that bank and wallet apps tell you about in a notification. Off until you turn it on in Mint and in Android |

What each optional part keeps:

- **SMS alert**: nothing. The message is read from the inbox when you open Mint.
- **Notification access**: Android lets Mint see every notification. Mint drops at once all that have no amount and no word such as "paid", and all that mention a code or password. Known SMS, chat and mail apps are never read. The rest (200 at most, 30 days at most) waits in Mint's private storage until you open the app. Turning it off deletes what is waiting. "Never read this app" blocks one app.

Android 13 and later may block SMS or notification access for an app installed from an APK. Open App info for Mint, tap the menu, and choose "Allow restricted settings".

## Limits

- The database is protected by the lock screen and Android's storage encryption. It has no encryption of its own.
- Receipt photos are shrunk, kept in the database and included in backups, so many photos make the file large. Taking a photo opens the phone's own camera app, so Mint has no camera permission.
- A backup without a passphrase is plain text. Anyone with the file can read it. One with a passphrase (AES-256-GCM, PBKDF2) cannot be opened if you forget the passphrase.
- Alerts, widgets and the weekly backup are worked out when you open Mint. Reminders reach 45 days ahead and survive a restart of the phone. A widget says "Open Mint to update" once its numbers are out of date.
- Google Play restricts `READ_SMS`, `RECEIVE_SMS` and notification access. Remove them from the manifest if you publish there.
