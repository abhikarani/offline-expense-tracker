# Architecture

## Directory layout

```
lib/
├── main.dart                        # App entry point, notification listener setup, parsing logic
├── models/
│   ├── account.dart                 # Account data class
│   ├── contact.dart                 # Contact data class (for split payments)
│   ├── notification_preferences.dart# User preferences for auto-recording
│   ├── tag.dart                     # Tag model
│   └── transaction.dart             # Transaction data class + TransactionType enum
├── providers/
│   ├── app_provider.dart            # Main state: accounts, transactions, dashboard totals
│   └── theme_provider.dart          # Dark/light mode state
├── database/
│   └── database_helper.dart         # All SQLite operations — singleton
├── services/
│   ├── bluetooth_service.dart       # BLE scanning + contact matching (AppBluetoothService)
│   └── permission_service.dart      # Runtime permission checks and requests
└── screens/
    ├── setup_screen.dart            # First-launch account balance setup
    ├── home_screen.dart             # Dashboard (net worth, accounts, recent transactions)
    ├── history_screen.dart          # Filterable transaction list
    ├── insights_screen.dart         # Charts: spending by tag, net worth over time
    ├── add_transaction_screen.dart  # Add / edit transaction form
    ├── settings_screen.dart         # Notification auto-record preferences
    ├── contact_management_screen.dart# Create / edit / delete contacts
    ├── account_management_screen.dart# Rename accounts, view balances
    ├── tag_management_screen.dart   # Add / rename / deactivate tags
    ├── to_get_back_screen.dart      # Per-contact split payment summary
    └── permissions_screen.dart      # Runtime permission request UI

android/app/src/main/kotlin/com/example/expense_tracker/
├── MainActivity.kt                  # Flutter engine setup + MethodChannel handler
├── NotificationListener.kt          # NotificationListenerService — routes to Flutter or native
└── NativeTransactionProcessor.kt   # Native SQLite write when Flutter engine is not running
```

---

## State management

The app uses Flutter's `Provider` package with two `ChangeNotifier` classes.

### AppProvider (`lib/providers/app_provider.dart`)

Holds the entire app's runtime state:

| Field | Type | Description |
|---|---|---|
| `_accounts` | `List<Account>` | All account objects |
| `_transactions` | `List<Transaction>` | All transactions, newest first |
| `_netAmount` | `double` | Sum of all account balances |
| `_todayDelta` | `double` | Sum of deltas for today |
| `_totalToGetBack` | `double` | Sum of all `moneyback` values |
| `_isLoading` | `bool` | Loading indicator flag |

Key methods:
- `initialize()` — loads accounts, transactions, and dashboard totals; called at startup and after any mutation
- `addTransaction(...)` → `Transaction` — inserts and refreshes
- `updateTransaction(...)` — reverses the old balance impact, applies the new one
- `deleteTransaction(id)` — reverts balance then deletes
- `loadDashboardData()` — lightweight refresh of the three summary numbers only

### ThemeProvider (`lib/providers/theme_provider.dart`)

Single field: `ThemeMode` persisted via `shared_preferences`. Toggled by the sun/moon icon in the app bar.

---

## Data flow

```
Bank notification arrives
        │
        ▼
NotificationListener.kt (Android system service)
        │
        ├─── channel != null (app is running) ──▶ MethodChannel.invokeMethod("onNotification", text)
        │                                                   │
        │                                                   ▼
        │                                          main.dart: _parseAndInsert()
        │                                                   │
        │                                          BLE scan (AppBluetoothService)
        │                                                   │
        │                                          AppProvider.addTransaction()
        │                                                   │
        │                                          DatabaseHelper.addSplitPayment() × N
        │
        └─── channel == null (app is closed) ──▶ NativeTransactionProcessor.process()
                                                            │
                                                   Android SQLiteDatabase (direct write)
```

When the user opens the app after a background-recorded transaction, `AppProvider.initialize()` reads from SQLite and the transaction appears normally. No sync step is needed.

---

## Android–Flutter bridge

A single `MethodChannel` named `expense_tracker/notifications` carries all cross-language calls.

| Direction | Method | Purpose |
|---|---|---|
| Android → Flutter | `onNotification(text: String)` | Delivers notification text to `_parseAndInsert()` in `main.dart` |
| Flutter → Android | `isNotificationListenerEnabled()` → `bool` | Checks if the `NotificationListenerService` has been granted access |
| Flutter → Android | `openNotificationListenerSettings()` | Opens `Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS` |

`MainActivity.configureFlutterEngine` sets up the channel and stores it in `NotificationListener.channel`. The native service checks whether `channel` is non-null to decide which processing path to use.

---

## Database layer

`DatabaseHelper` is a singleton (`DatabaseHelper.instance`). It holds a single `Database` instance and opens it lazily on first access. Database version is currently `3` — upgrade scripts handle the migration path from v1 (base schema) → v2 (tags + isEssential) → v3 (contacts + split_payments).

All queries are executed asynchronously (`async/await`). The helper owns all SQL — no raw queries are scattered in UI code.

---

## Notification listener lifecycle

`NotificationListenerService` is a system-bound service. Android manages its lifecycle independently of the app:

- **App running**: service is alive in the same process; `channel` is set
- **App in background (not killed)**: service still alive; `channel` still set; Flutter engine still active
- **App killed by system (GC)**: Android restarts the service because it is registered as a notification listener; the Flutter engine is NOT started; `channel` is null → native path used
- **User force-quits**: Android may or may not restart the service depending on Android version and OEM policy; behavior is the same as above when it restarts

The `companion object` field `channel: MethodChannel?` is re-initialised to `null` each time the process starts, so there is no stale reference across restarts.
