# Split Payments

The split payment system lets the app automatically divide a transaction among people who were physically nearby when the payment happened. "Nearby" is determined by Bluetooth Low Energy (BLE) proximity.

---

## Concepts

| Term | Meaning |
|---|---|
| **Contact** | A person saved in the app with a name and optional Bluetooth MAC address |
| **Split payment** | A record saying "contact X owes Y rupees from transaction Z" |
| **Moneyback** | The `moneyback` field on a transaction — the total amount the user expects to get back from all contacts in that transaction's split |
| **To Get Back** | The sum of all `moneyback` values across all transactions — shown on the dashboard and detailed on the To Get Back screen |

---

## Data model

```
transactions
    │  moneyback = SUM of all split amounts for this transaction
    │
    └──< split_payments >──── contacts
         id
         transactionId (FK → transactions.id, ON DELETE CASCADE)
         contactId     (FK → contacts.id, ON DELETE CASCADE)
         amount        ← what this specific contact owes
```

A transaction has zero or more `split_payments` rows. Each row links one contact to one amount.

---

## Contact registration

Contacts are managed on the Contact Management screen.

Each contact has:
- **Name** (required) — used for BLE name-matching
- **Bluetooth MAC** (optional) — used for exact BLE MAC-matching

A contact does not need a MAC address. Name-based matching covers the common case where the contact's phone advertises its hostname (e.g. "Rahul's Pixel") and the contact name is "Rahul".

---

## BLE scanning

**Service**: `lib/services/bluetooth_service.dart` — `AppBluetoothService` singleton

### Prerequisites

Before scanning:
1. `FlutterBluePlus.isSupported` must be `true`
2. `FlutterBluePlus.adapterState` must be `BluetoothAdapterState.on`

`isBluetoothReady()` wraps both checks.

### Scan execution

```dart
// 1. Subscribe to results BEFORE starting the scan — no advertisements missed
final subscription = FlutterBluePlus.scanResults.listen((results) {
  for (final result in results) {
    if (!_discoveredDevices.any((d) => d.remoteId == result.device.remoteId)) {
      _discoveredDevices.add(result.device);
    }
  }
});

// 2. Start scan with 10-second timeout
await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));
await Future.delayed(const Duration(seconds: 10));
await subscription.cancel();
await FlutterBluePlus.stopScan();
```

Total scan time: 10 seconds. This is intentionally long to catch devices that advertise infrequently.

### Contact matching — two-pass algorithm

After the scan completes, all `_discoveredDevices` are matched against the contacts table:

**Pass 1 — Exact MAC match**

```dart
matched = await db.getContactByBluetoothMac(device.remoteId.toString());
```

Works when the contact has a stored MAC and the device advertises with the same MAC. Reliable for classic Bluetooth but increasingly rare for BLE due to address randomisation.

**Pass 2 — Name-based fallback**

```dart
final devName = device.platformName.trim().toLowerCase();
for (final c in allContacts) {
  final cName = c.name.trim().toLowerCase();
  if (cName.isNotEmpty &&
      (devName.contains(cName) || cName.contains(devName))) {
    matched = c;
    break;
  }
}
```

Matches if the BLE advertisement name contains the contact's name or vice versa. Examples:
- Device "Rahul's Pixel 7" ↔ Contact "Rahul" → matches (`devName.contains(cName)`)
- Device "alice" ↔ Contact "Alice Kumar" → matches (`cName.contains(devName)`)

This pass handles modern Android and iOS devices that randomise their BLE MAC address on every advertising interval, making exact MAC matching unreliable.

### Why MAC randomisation matters

Modern phones (Android 8+ and iOS) rotate their BLE advertising MAC address periodically for privacy. The address seen during a scan may not match the address that was saved when the user registered the contact. The name-based fallback exists specifically to handle this.

---

## Auto-split on notification (foreground)

When a bank notification is received and the app is running:

```
Notification arrives
  → parse text → detect debit
  → BLE scan (10 s)
  → contacts matched → [Alice, Bob]
  → splitAmount = totalAmount / (2 + 1) = totalAmount / 3
  → moneyback = splitAmount × 2
  → INSERT transaction with moneyback already set
  → INSERT split_payments: (txId, Alice.id, splitAmount)
                            (txId, Bob.id, splitAmount)
```

The split is calculated **before** the transaction is inserted, so the transaction is created with the correct `moneyback` from the start. No patch or second write is needed.

---

## Auto-split on manual add (foreground)

When opening the Add Transaction screen:
- A background BLE scan starts silently (no dialog)
- If contacts are found, the split toggle turns on automatically and contact amount fields are pre-filled with equal amounts
- The user can modify amounts, remove contacts, or add more before saving

---

## Manual split (no BLE)

The user can:
1. Enable the split toggle manually
2. Tap "Add Contact" to select contacts from a bottom-sheet list
3. Edit individual amounts per contact
4. Tap "Split equally" to recalculate all amounts as `total / (contacts + 1)`

The "Scan Nearby" button in the split panel triggers a manual BLE scan with a progress dialog. The user can stop it early.

---

## Editing splits

When editing an existing transaction, `_loadExistingSplitPayments()` reads the current `split_payments` rows from the database and pre-fills the contact list and per-contact amount fields.

On save:
1. `DELETE FROM split_payments WHERE transactionId = ?` — removes old rows
2. `INSERT` new rows for each contact in the current form state
3. `moneyback` on the transaction is updated to reflect the new total

This means splits can be freely changed after the fact — e.g. adding a contact that wasn't detected by BLE, or adjusting amounts for an unequal split.

---

## To Get Back screen

Accessible from the dashboard's "To Get Back" card.

Shows a per-contact aggregate of all outstanding `split_payments`:

```sql
SELECT c.id, c.name, SUM(sp.amount) AS totalOwed
FROM split_payments sp
JOIN contacts c ON sp.contactId = c.id
GROUP BY c.id, c.name
ORDER BY totalOwed DESC
```

Each contact expands to show which specific transactions they owe from:

```sql
SELECT t.id, t.date, t.amount, t.tag, sp.amount AS splitAmount
FROM split_payments sp
JOIN transactions t ON sp.transactionId = t.id
WHERE sp.contactId = ?
ORDER BY t.date DESC
```

### Settling a contact

"Mark as settled" performs:

```sql
-- 1. Find affected transactions
SELECT DISTINCT transactionId FROM split_payments WHERE contactId = ?

-- 2. Remove all their splits
DELETE FROM split_payments WHERE contactId = ?

-- 3. Recalculate moneyback on each affected transaction
SELECT COALESCE(SUM(amount), 0) FROM split_payments WHERE transactionId = ?
UPDATE transactions SET moneyback = <result> WHERE id = ?
```

This correctly handles partial settlements: if a transaction was split among Alice and Bob, settling Alice removes only her row; Bob's split and the transaction's `moneyback` are updated to reflect only Bob's remaining debt.

---

## Split calculation formulas

| Scenario | Formula |
|---|---|
| Equal split, N contacts | `splitAmount = total / (N + 1)` (the +1 is the user themselves) |
| Moneyback | `moneyback = splitAmount × N` |
| User's effective cost | `total − moneyback` |
| Custom amounts | `moneyback = SUM(each contact's custom amount)` |

---

## Background transactions and splits

When a transaction is recorded in the background (app closed), there is **no BLE scan**. Background BLE scanning from a system service would require a persistent foreground service (with a permanent notification), which is intrusive and battery-draining.

Background transactions always have:
- `moneyback = 0`
- No `split_payments` rows

The user can open the transaction in History → Edit and add the split manually.
