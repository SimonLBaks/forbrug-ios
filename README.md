# Forbrug

An iPhone spending tracker for Danish kroner. Browse a month of spending by category, open a category to see individual payments and correct merchant matches on the device. Transfers and incoming payments stay separate from spending totals.

## Getting started

Choose **Example** for fictional transactions or **Data → Import statement** to import a single-account DKK CSV. The sample in `Examples/Spending.csv` is fictional. When importing a statement, check the date range and totals against your own records.

A change to an individual payment takes priority over a saved merchant rule. Recognized merchants use their matched name across branches. Unknown merchants use the normalized description. Clear records and rules separately for each data source.

## Betalingsservice bills in version 0.3

1. In version 0.3.1 or later, open a monthly **Betalingsoversigt** in e-Boks. Tap **••• → Del** and choose **Forbrug** in the row of apps. Look under **Mere** if needed. If Forbrug is locked, unlock it. If you have another data source selected, choose **Switch to Bank and review**.
2. If the sending app does not offer a PDF to Forbrug, choose **Gem i Arkiver → På min iPhone**. In Forbrug, select **Bank** under **Data**, then open **Recurring → Betalingsservice → Import Betalingsoversigt PDF**. Both routes require one monthly PDF with selectable Danish text. Scans, password-protected files and unsupported layouts can fail to import.
3. Check every payee, date and amount against the statement before saving. Forbrug verifies the printed account totals and lets you correct payee names. Replacing a month replaces its entire schedule, including any edits. Other months and bank transactions stay unchanged.
4. Open an imported bill to review its category or bank match. Forbrug looks for a unique debit with a matching payee and amount within three days of the due date. A missing or ambiguous match stays pending. Check the bank for final payment status. Increases are shown when a single prior-month payment can be compared.

Only booked transactions count as spending. Upcoming and payday estimates include scheduled bills in the selected date range. A nearby estimate for the same payee gives way to the statement. A difference in merchant names can prevent a match, so check the names if a bill appears twice. The estimated monthly and annual plan totals still describe recurring patterns in booked history.

The PDF is read on the phone and the app saves only the confirmed schedule in the protected Bank ledger. Sharing directly requires no manual save to Files. The app removes temporary PDF copies delivered to its own inbox. The original in the sending app or Files stays unchanged. Forbrug has no e-Boks login or access to other messages. Import a new PDF each month. Importing, editing or removing bills never initiates, changes or cancels bank payments.

## Version 0.2

- **Review** explains unclear names, weak matches, conflicting signals and possible duplicates. Check the original text, set a personal name or label, and choose the scope of a correction.
- **Recurring** shows estimated subscriptions, bills, amount changes and a calendar of expected payments. Confirm or hide patterns. These choices do not affect real subscriptions.
- **Spending** includes monthly comparisons, merchant history, daily activity and a pay period estimate from saved transactions. Check the original statement when data is incomplete.
- **Activity** lets you link refunds and shared expenses to earlier purchases. Your share accounts for repayments. The main spending totals stay gross.
- **Data** has controls for automatic sync, device authentication and a shake gesture to hide spending. The app can catch up on opening. Background scheduling depends on iOS, network availability and bank consent.

## Privacy

The app can run offline. An optional bank connection needs a compatible private HTTPS connector. This repository contains only the client. No bank, server address or account is configured in the distributed app. Pair using your connector address and token in **Data**. Use only a server you trust. Never enter a bank password in the app.

Transactions and corrections stay in protected app storage on the phone. When paired, automatic sync is on by default and requests updates at most once per eight hours. Manual sync is available separately. The pairing token uses the device Keychain. With automatic sync enabled, the device can access it while locked after the first unlock following a restart. New downloads are protected while waiting for an unlocked merge. Turn off automatic sync to limit the token to unlocked use. Deleting the app can remove local history. Revoke bank consent separately when retiring a device.

## Build

Open `Forbrug.xcodeproj` on a Mac with Xcode and choose the Forbrug scheme. The app targets iOS 17 or later. Run `swift test` to check the categorization and statement parser. Use `bash build-ios.sh` for the simulator or `bash build-ios.sh --unsigned-ipa` for a device package.

GitHub Actions runs the tests and builds an unsigned device IPA on changes to the main app files. The artifact includes its source revision and SHA-256 checksum. Signing and installation happen separately.
