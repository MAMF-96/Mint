# Developing Mint

For people who change the code. The page for people who use the app is [README.md](../README.md), and in Arabic [README.ar.md](../README.ar.md).

## With every change people can see

1. Read both README files against the app. Add what is new, correct what changed and remove what is gone.
2. Draw the pictures again, from made-up data, in English and Arabic: `DOC_SHOTS=docs/images flutter test test/docs_test.dart`. They need the Noto Color Emoji font.
3. When you raise the version, raise it in both README files too. `test/docs_test.dart` fails until you do, or if a picture is missing.

The README files are about Mint only. They do not name or compare other finance apps.

## Build

Flutter 3.50 or later, Android SDK 37.

```sh
flutter pub get
dart run build_runner build      # only after changing lib/data/db
flutter test
flutter build apk --release --target-platform android-arm,android-arm64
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

To publish, raise `version` in `pubspec.yaml` and in `lib/services/update_service.dart`, and in both README files, then push to `main`. `.github/workflows/check.yml` tests every push. `.github/workflows/release.yml` tests, builds, and publishes `v<version>` under Releases. It needs two repository secrets (Settings, Secrets and variables, Actions): `KEYSTORE_BASE64`, from `base64 -w0 mint-release.jks`, and `KEYSTORE_PASSWORD`. Until they are set it does nothing.

Mint looks for a newer release each time it opens, and Android asks before it installs.

## Structure

| Folder | Holds |
| --- | --- |
| `lib/data/db` | Drift tables, DAOs, migrations |
| `lib/models` | Money, dates, enums, report calculations. No I/O |
| `lib/repositories` | Rules that change data: ledger, planning, settings |
| `lib/providers` | Riverpod state |
| `lib/services` | PIN and biometrics, reminders, prices from the internet (`price_service.dart`), SMS and note parsing, bank message proposals (`capture.dart`), Kotlin channels |
| `lib/services/backup` | JSON snapshot, CSV import and export |
| `lib/l10n` | Arabic for each English text, by feature. The English text is the key |
| `lib/screens`, `lib/widgets` | UI. Colours, type and icons are in `widgets/theme.dart`. `models/category_pictures.dart` chooses a category's picture from its name and keeps every category's picture different, unless only an unrelated one is left |
| `assets/logos` | Company logos, shown by name. `lib/models/brands.dart` lists the names. They are trademarks of their owners |
| `assets/fonts` | Readex Pro (Latin and Arabic), bundled so nothing is fetched. SIL Open Font License |

To change the schema, edit `tables.dart`, raise `schemaVersion`, run `dart run drift_dev make-migrations`, and add the step in `database.dart`. `drift_schemas/` keeps each released version.

## How money is counted

- Amounts are whole numbers of the smallest unit (piastres), never decimals.
- Each account has its own currency. Exchange rates come from the internet, unless the user typed one or turned that off. A currency without a rate is left out of totals, and the app says so.
- Transfers, loans and gam'eyas move balances but are not income or spending.
- Installment payments are spending. Loan repayments are not. A plan with `cardId` posts each due installment on that card, and what is left lowers its available limit.
- Reports, budgets and safe-to-spend read `countedProvider` (`countedTxns`), never the raw list: a row in `Refunds` takes its amount off both the expense and the income, and `Transactions.uncounted` drops the transaction. Balances use the raw list.
- A plan's payments come from `DebtStatus.plan`. An empty `Debts.schedule` means equal payments by `frequency`; otherwise it lists `date:amount`, and must add up to the principal.
- A card's last bill is worked out from its transactions, unless `billAmount` was typed for the bill that closed on `billClosed`. When a plan is already part of what a card owes, `inBalance` takes it out of the opening balance so it is not counted twice.
- An account with `excluded` stays out of `moneyIn` and net worth. Its spending and zakat still count.
- A gam'eya that counts toward a goal is worth what was paid in until its money is received.
- `AssetPoints` gets a row whenever an asset's price or quantity changes. Nothing is made up for the time before the first row.
- `PriceService.apply` puts the downloaded prices in `ExchangeRates`, in `goldPrice` (24k gram) and in gold of a known karat and pure silver. It skips what the settings mark as `typed.<currency>`, `typed.gold` or `typed.<asset id>`. Past transactions keep the account amounts they were saved with. An asset gets one automatic point a day at most.
- Money you can use (`moneyIn`) is open accounts only. What credit cards owe, assets, debts and archived accounts are never in it. Net worth adds the parts in `WorthPart` that are not turned off. `has` less `owes` of `netWorthProvider` is that same total.
- A keyword with `onlyAccountId` is only looked for in messages that can be about that account (`ruleFor`). One without is for every message.
- `repeatLinks` in the settings ties a repeat's `repeatKey` to a bill with another name.
- Buying or selling an asset is a transfer with one side empty. Certificate interest is income, and its money coming back is not. `postDue` records both, once.

## What goes online

Two things, and both only download:

- The update check in `Updater.kt`: it reads this repository's newest release from GitHub and, if you agree, downloads its APK. GitHub sees your IP address, as with any visit. None of your data is sent. Turn it off in Settings, About & updates.
- Exchange rates and gold and silver prices in `Prices.kt`: when Mint opens, at most every 12 hours, it reads one public file (`usd.min.json` of the free [currency-api](https://github.com/fawazahmed0/exchange-api), from jsDelivr or else Cloudflare Pages). Turn it off in Settings, Money & categories, Exchange rates.
- Logos in `Logos.kt`: it sends the words of a name to Wikimedia Commons and the iTunes Search API (`country=eg`), and draws the pictures again at 128 pixels. `LogoField` searches by itself when typing stops, where a company may be named (`offer`: not in the Transfer category or for debts), not for a plain word (`isPlainName`), never with a long number in it (`logoWords`), and not when **Find logos by itself** is off. Elsewhere it waits for Search in `LogoSheet`. `LogoService` keeps the logos in the `logos` setting, so they are in the backup too, and `Mark` shows them. One that Mint chose itself has a key that starts with `=` and is for that exact name only.

**Transactions, accounts, balances, assets and investments never go online.** The price request is the same for every user. Keep it so: the file has every currency, and `PriceService` picks what is needed on the phone. Never put a currency, an amount or an id in the request.

`tool/verify_offline.sh` checks the built APK and the code:

- [ ] `INTERNET` is the only network permission, and only `Updater.kt` (GitHub), `Prices.kt` (the two price files) and `Logos.kt` (the words of a logo search) have network code.
- [ ] `allowBackup` is false, so Android does not copy the database to Google Drive.
- [ ] `lib/` has no HTTP, socket or URL code.
- [ ] No network, ads or analytics package is a dependency.
- [ ] By hand: turn on airplane mode, and use every screen. The last prices stay, and the refresh button under Exchange rates says why it failed.

| Permission | Why |
| --- | --- |
| `INTERNET`, `REQUEST_INSTALL_PACKAGES` | New versions from GitHub, and public prices |
| `USE_BIOMETRIC` | Fingerprint or face unlock |
| `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `VIBRATE` | Due date reminders. Off until you turn them on |
| `READ_SMS` | Bank SMS import. Off until you turn it on |
| `RECEIVE_SMS` | Recording clear bank messages as they arrive, and a notification that says what was recorded, whose lock screen version has no amount or name. Off until you turn on reading bank SMS |
| Notification access (`BIND_NOTIFICATION_LISTENER_SERVICE`) | Payments that bank and wallet apps tell you about in a notification. Off until you turn it on in Mint and in Android |

What each optional part keeps:

- **SMS alert**: nothing of its own. When a bank message arrives, `Arrivals` in `Capture.kt` starts `smsArrived` in `main.dart` without a screen, which reads it from the inbox and records it if it is clear. When the inbox does not have it yet or the phone is slow, `RecordJob` tries once more seconds later. The buttons of the notification go the same way, through `TrackedReceiver`, to `answerTracked` in `settings_repository.dart`. `suggestCategory` then finds the corrected category for the next payment at that shop. A payment whose account is not known goes to the likeliest one (`_likely` in `capture.dart`) and `AccountQuestionCard` asks on Home. The rest wait until you open Mint.
- **Notification access**: Android lets Mint see every notification. Mint drops at once all that have no amount and no word such as "paid", and all that mention a code or password. Known SMS, chat and mail apps are never read. The rest (200 at most, 30 days at most) waits in Mint's private storage until you open the app. Turning it off deletes what is waiting. "Never read this app" blocks one app.

Android 13 and later may block SMS or notification access for an app installed from an APK. Open App info for Mint, tap the menu, and choose "Allow restricted settings".

## Limits

- The database is protected by the lock screen and Android's storage encryption. It has no encryption of its own.
- Receipt photos are shrunk, kept in the database and included in backups, so many photos make the file large. Taking a photo opens the phone's own camera app, so Mint has no camera permission.
- A backup without a passphrase is plain text. Anyone with the file can read it. One with a passphrase (AES-256-GCM, PBKDF2) cannot be opened if you forget the passphrase.
- Alerts and the weekly backup are worked out when you open Mint. Reminders reach 45 days ahead and survive a restart of the phone. `WidgetJob` in `Capture.kt` has `glanceNow` work out the widgets again after a bank message and when their day is over. If Android holds that up, a widget keeps its numbers and says from which day they are. With a PIN, `GlanceWidget.allow` turns their receivers off, so Android takes them off the home screen, all but `AddWidget`. `GardenPlan.kt` decides what stands where for a widget's size, `Garden.kt` draws it, and `Look.kt` keeps what was chosen for it in `GlanceSettings`. After a change to them run `tool/widgets/draw.sh` and look at the pictures in `build/widgets`. With `previews` it also replaces those in the phone's list of widgets and in the README files. The debug app draws the same in `WidgetPreview.kt`.
- `AddWidget` and `AddTile` open `AddActivity`, which runs `quickAdd` from `main.dart` in a second Flutter engine, so it takes a moment to appear. With a PIN it only writes a `Draft`, and `DraftsNotice` on Home asks about it.
- Google Play restricts `READ_SMS`, `RECEIVE_SMS` and notification access. Remove them from the manifest if you publish there.
