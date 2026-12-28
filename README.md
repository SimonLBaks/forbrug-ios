# Forbrug

An iPhone spending tracker for Danish kroner. Browse a month of spending by category, open a category to see individual payments and correct merchant matches on the device. Transfers and incoming payments stay separate from spending totals.

## Getting started

Choose **Example** for fictional transactions or **Data → Import statement** to import a single-account DKK CSV. The sample in `Examples/Spending.csv` is fictional. When importing a statement, check the date range and totals against your own records.

A change to an individual payment takes priority over a saved merchant rule. Recognized merchants use their matched name across branches. Unknown merchants use the normalized description. Clear records and rules separately for each data source.

## Privacy

The app can run offline. An optional bank connection needs a compatible private HTTPS connector. This repository contains only the client. No bank, server address or account is configured in the distributed app. Pair using your connector address and token in **Data**. Use only a server you trust. Never enter a bank password in the app.

Transactions and corrections stay in protected app storage on the phone. The pairing token uses the device Keychain. Deleting the app can remove local history. Revoke bank consent separately when retiring a device.

## Build

Open `Forbrug.xcodeproj` on a Mac with Xcode and choose the Forbrug scheme. The app targets iOS 17 or later. Run `swift test` to check the categorization and statement parser. Use `bash build-ios.sh` for the simulator or `bash build-ios.sh --unsigned-ipa` for a device package.

GitHub Actions runs the tests and builds an unsigned device IPA on changes to the main app files. The artifact includes its source revision and SHA-256 checksum. Signing and installation happen separately.
