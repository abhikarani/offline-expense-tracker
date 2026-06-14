# Notification Pipeline

This document covers the complete journey from a bank notification appearing on the device to a transaction row existing in the database.

---

## Overview

```
Bank app posts notification
         │
         ▼
Android: NotificationListener.onNotificationPosted()
         │
         ├─── App is running (channel != null)
         │         │
         │         ▼
         │    MethodChannel → Dart: _parseAndInsert(text, provider)
         │         │
         │         ├── shouldIgnore? → return
         │         ├── extractAmount → null? → return
         │         ├── isDebit / isCredit → neither? → return
         │         ├── load NotificationPreferences
         │         ├── detect account + tag
         │         ├── BLE scan (10 s) → nearbyContacts
         │         ├── calculate splitAmount, moneyback
         │         ├── provider.addTransaction(...)
         │         └── db.addSplitPayment(×N)
         │
         └─── App is closed (channel == null)
                   │
                   ▼
              NativeTransactionProcessor.process(context, text)
                   │
                   ├── shouldIgnore? → return
                   ├── extractAmount → null? → return
                   ├── isDebit / isCredit → neither? → return
                   ├── detect account + tag
                   ├── open SQLiteDatabase natively
                   ├── read account balance
                   ├── update account balance
                   └── INSERT INTO transactions
```

---

## Stage 1 — Notification capture (Kotlin)

**File**: `android/app/src/main/kotlin/com/example/expense_tracker/NotificationListener.kt`

`NotificationListener` extends Android's `NotificationListenerService`. The Android OS calls `onNotificationPosted()` for every notification posted by any app on the device.

```kotlin
override fun onNotificationPosted(sbn: StatusBarNotification) {
    val text = sbn.notification.extras
        .getCharSequence("android.text")?.toString() ?: return

    if (text.length < 10 || text.contains("OTP", ignoreCase = true)) return

    val ch = channel
    if (ch != null) {
        ch.invokeMethod("onNotification", text)
    } else {
        NativeTransactionProcessor.process(applicationContext, text)
    }
}
```

The notification body text is extracted from `android.text` — this is the main body line of the notification. The `android.title` (the app name) is ignored.

Pre-filter applied before any routing:
- Text shorter than 10 characters → skip
- Text contains "OTP" (case-insensitive) → skip

---

## Stage 2a — Flutter path (app running)

**File**: `lib/main.dart`

The MethodChannel handler calls `_parseAndInsert(text, provider)`.

### Ignore filter

Notification text is matched against these patterns (case-insensitive):

| Pattern | Reason |
|---|---|
| `otp`, `one time password` | OTP messages |
| `verification code`, `verify` | Verification messages |
| `promo`, `offer`, `discount code` | Marketing |
| `promotional`, `advertisement`, `ad:` | Marketing |
| `balance enquiry`, `mini statement`, `statement generated` | Non-transaction bank messages |

### Amount extraction

Five regex patterns are tried in order. The first match with a parseable positive number wins.

| Pattern | Example match |
|---|---|
| `rs\.?\s?([\d,]+\.?\d*)` | `Rs. 1,500` → 1500 |
| `₹\s?([\d,]+\.?\d*)` | `₹500` → 500 |
| `inr\s?([\d,]+\.?\d*)` | `INR 2000` → 2000 |
| `(?:amount\|amt):?\s?([\d,]+\.?\d*)` | `Amount: 750.50` → 750.50 |
| `(?:debited\|credited)...rs/₹/inr` | `Debited for Rs. 300` → 300 |

Commas are stripped from matched groups before parsing (`1,500` → `1500`).

### Debit / Credit detection

**Debit keywords**: `debited`, `debit`, `paid`, `spent`, `withdrawn`, `purchase`, `sent to`, `transferred to`, `payment`

**Credit keywords**: `credited`, `credit`, `received`, `deposited`, `refund`, `cashback`, `received from`

If neither matches, the notification is skipped.

### Account detection (when auto-detect is on)

| Keyword in text | Account |
|---|---|
| `upi`, `paytm`, `phonepe`, `gpay`, `google pay`, `bhim`, `wallet` | Wallet |
| `atm`, `cash withdrawal` | Cash |
| anything else | Bank |

When auto-detect is off, the user's `defaultAccount` from `NotificationPreferences` is used.

### Tag detection (when auto-detect is on)

| Keyword in text | Tag |
|---|---|
| `swiggy`, `zomato` | Swiggy |
| `uber`, `ola` | Uber |
| `blinkit`, `grofers`, `bigbasket`, `instamart` | Blinkit |
| `playo` | Playo |
| `dunzo` | Blinkit |
| `restaurant`, `cafe`, `food`, `dining`, `meal` | Food Vendor |
| `received from`, `credited by`, `sent by` | Split Received |
| `self`, `own account`, `your account` | Self |
| (default) | Self |

When auto-detect is off, the user's `defaultTag` from `NotificationPreferences` is used.

### BLE scan (debit only)

For debit transactions only, a 10-second BLE scan is performed **before** creating the transaction. See [split-payments.md](split-payments.md) for the full scan and contact-matching logic.

Result: `List<Contact>` of nearby registered contacts.

### Transaction creation

```dart
final splitAmount = nearbyContacts.isEmpty ? 0.0 : amount / (nearbyContacts.length + 1);
final moneyback   = splitAmount * nearbyContacts.length;

final transaction = await provider.addTransaction(
  date: DateTime.now(),
  type: isDebit ? TransactionType.debit : TransactionType.credit,
  amount: amount,
  account: account,
  tag: tag,
  isEssential: prefs.defaultIsEssential,
  moneyback: moneyback,
  remarks: text,   // raw notification text stored as remarks
);
```

Split payment rows are then inserted:

```dart
for (final contact in nearbyContacts) {
  await db.addSplitPayment(
    transactionId: transaction.id!,
    contactId: contact.id!,
    amount: splitAmount,
  );
}
```

---

## Stage 2b — Native path (app closed)

**File**: `android/app/src/main/kotlin/com/example/expense_tracker/NativeTransactionProcessor.kt`

Implements the same filtering, amount extraction, and account/tag detection logic in Kotlin. Applies the same regex patterns and keyword lists.

When a transaction is detected:

```kotlin
val dbFile = context.getDatabasePath("expense_tracker.db")
if (!dbFile.exists()) return   // App never opened — nothing to do

val db = SQLiteDatabase.openDatabase(dbFile.absolutePath, null, SQLiteDatabase.OPEN_READWRITE)
db.use {
    // Read current balance
    val cur = it.rawQuery("SELECT balance FROM accounts WHERE name = ?", arrayOf(account))
    if (!cur.moveToFirst()) { cur.close(); return }   // Accounts not set up yet
    val oldBalance = cur.getDouble(0); cur.close()

    // Update balance
    it.execSQL("UPDATE accounts SET balance = ? WHERE name = ?", arrayOf(oldBalance + delta, account))

    // Calculate net
    val netCur = it.rawQuery("SELECT COALESCE(SUM(balance),0) FROM accounts", null)
    val net = if (netCur.moveToFirst()) netCur.getDouble(0) else 0.0; netCur.close()

    // Insert transaction
    it.execSQL("INSERT INTO transactions (...) VALUES (...)", arrayOf(now, type, amount, ...))
}
```

**Limitations of the native path**:
- No BLE scan — background BLE scanning from a system service is not feasible on modern Android (requires a running foreground service with a persistent notification, which would be intrusive). Transactions recorded in the background have `moneyback = 0` and no `split_payments` rows.
- No `NotificationPreferences` — SharedPreferences is accessible natively but the added complexity was not warranted for the background case. The native path always uses auto-detection for account and tag.

The user can open the app after a background-recorded transaction, find it in History, and edit it to add split contacts if needed.

---

## Notification Preferences

Stored in `SharedPreferences` under these keys:

| Key | Default | Description |
|---|---|---|
| `notif_default_account` | `null` | Fallback account when auto-detect is off |
| `notif_default_tag` | `null` | Fallback tag when auto-detect is off |
| `notif_default_is_essential` | `true` | Whether auto-recorded transactions are essential |
| `notif_use_account_auto` | `true` | Whether to auto-detect account |
| `notif_use_tag_auto` | `true` | Whether to auto-detect tag |

Preferences only apply to the **Flutter path**. The native path always uses auto-detection.

---

## Why no duplicate recording?

The `channel` variable in `NotificationListener.companion` is set when `MainActivity.configureFlutterEngine()` runs. This only happens when a Flutter activity starts. If the Flutter engine is running, `channel != null` → Flutter path is used, and the native path is not triggered. If the engine is not running, `channel == null` → native path. The two paths are mutually exclusive.

---

## Debugging

Enable Flutter debug logging: all parsing decisions are logged with `debugPrint`:

```
Received notification: Rs. 500 debited from account...
Parsed Transaction: 500.0 via Bank (Self)
Auto-split: found 2 contact(s) nearby: Alice, Bob
```

Native path writes are silent (no logging from Kotlin service). To verify background recording worked, check the transaction history after reopening the app.
