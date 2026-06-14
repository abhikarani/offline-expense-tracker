# Offline Expense Tracker — Documentation

A fully offline, privacy-first personal expense tracker for Android. Transactions are captured automatically from bank notifications and stored locally in SQLite. No data ever leaves the device.

---

## Documents in this folder

| File | Contents |
|---|---|
| [architecture.md](architecture.md) | Code structure, state management, Android–Flutter bridge |
| [features.md](features.md) | Every screen and user-facing feature explained |
| [database.md](database.md) | Full SQLite schema — tables, columns, relationships, indexes |
| [notification-pipeline.md](notification-pipeline.md) | How bank notifications become transactions (foreground + background) |
| [split-payments.md](split-payments.md) | Bluetooth contact detection and split payment system end-to-end |
| [permissions.md](permissions.md) | All permissions required, why each is needed, and how they are requested |

---

## Quick summary

- **Platform**: Android (Flutter + Kotlin)
- **Storage**: SQLite via sqflite — fully local, no network
- **Auto-capture**: `NotificationListenerService` reads bank notification text and parses transactions even when the app is closed
- **Auto-split**: BLE scan detects nearby registered contacts when a payment notification arrives; the transaction is automatically split among detected contacts
- **Background processing**: Works when the app is fully killed — the Android system restarts the notification service independently of the Flutter engine

## Tech stack

| Layer | Technology |
|---|---|
| UI | Flutter / Dart, Material 3 |
| State management | Provider (`ChangeNotifier`) |
| Local database | sqflite (SQLite) |
| Bluetooth | flutter\_blue\_plus ^1.32.0 |
| Permissions | permission\_handler ^11.3.1 |
| Charts | fl\_chart ^0.65.0 |
| Preferences | shared\_preferences ^2.2.2 |
| Android native | Kotlin — `NotificationListenerService`, `SQLiteDatabase` |
