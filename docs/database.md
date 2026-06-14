# Database Schema

The app uses a single SQLite database file: `expense_tracker.db`

Located at: `/data/data/com.example.expense_tracker/databases/expense_tracker.db`

Accessed via `sqflite` in Dart and via Android's native `SQLiteDatabase` API in Kotlin (for background writes).

Current schema version: **3**

---

## Tables

### `accounts`

Holds the three money accounts. Rows are created once during first-launch setup and never deleted (only renamed).

```sql
CREATE TABLE accounts (
  name     TEXT PRIMARY KEY,
  balance  REAL NOT NULL
)
```

| Column | Type | Description |
|---|---|---|
| `name` | TEXT PK | Account identifier: `Bank`, `Cash`, `Wallet` (or renamed equivalent) |
| `balance` | REAL | Current balance. Updated atomically with each transaction insert/update/delete |

---

### `transactions`

One row per financial event.

```sql
CREATE TABLE transactions (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  date        TEXT    NOT NULL,
  type        TEXT    NOT NULL,
  amount      REAL    NOT NULL,
  account     TEXT    NOT NULL,
  tag         TEXT    NOT NULL,
  isEssential INTEGER NOT NULL DEFAULT 1,
  moneyback   REAL    NOT NULL DEFAULT 0,
  remarks     TEXT    NOT NULL DEFAULT '',
  delta       REAL    NOT NULL,
  net         REAL    NOT NULL,
  FOREIGN KEY (account) REFERENCES accounts (name)
)
```

| Column | Type | Description |
|---|---|---|
| `id` | INTEGER PK | Auto-incrementing row ID |
| `date` | TEXT | ISO 8601 timestamp: `2024-01-15T10:30:00.000` |
| `type` | TEXT | `'debit'` or `'credit'` |
| `amount` | REAL | Absolute transaction value (always positive) |
| `account` | TEXT FK | Which account was affected |
| `tag` | TEXT | Category label (e.g. `Swiggy`, `Uber`, `Self`) |
| `isEssential` | INTEGER | `1` = essential, `0` = non-essential |
| `moneyback` | REAL | Total amount expected back from split contacts. `0` when no split |
| `remarks` | TEXT | Free text; auto-recorded transactions store the raw notification text here |
| `delta` | REAL | `+amount` for credit, `-amount` for debit. Stored so historical net worth can be reconstructed |
| `net` | REAL | Sum of all account balances **after** this transaction was applied. Used for the net worth chart |

#### Indexes

```sql
CREATE INDEX idx_transactions_date    ON transactions(date);
CREATE INDEX idx_transactions_account ON transactions(account);
CREATE INDEX idx_transactions_tag     ON transactions(tag);
```

#### How `delta` and `net` are calculated

```
delta = type == 'credit' ? +amount : -amount
net   = SUM(balance) across all accounts  -- queried after the account balance is updated
```

Both values are written at insert time. `net` is a snapshot — it does not update retroactively when earlier transactions are deleted. For dashboard totals the app always queries `SUM(balance)` from `accounts` live rather than relying on `net`.

---

### `tags`

All transaction tags, including inactive ones (soft-delete pattern).

```sql
CREATE TABLE tags (
  name     TEXT    PRIMARY KEY,
  isActive INTEGER NOT NULL DEFAULT 1
)
```

| Column | Type | Description |
|---|---|---|
| `name` | TEXT PK | Tag name |
| `isActive` | INTEGER | `1` = visible in dropdowns, `0` = hidden (soft-deleted) |

#### Default tags (seeded at database creation)

`Self`, `Food Vendor`, `Split Received`, `Playo`, `Blinkit`, `Uber`, `Swiggy`

---

### `contacts`

People who can be added to split payments.

```sql
CREATE TABLE contacts (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  name         TEXT    NOT NULL,
  bluetoothMac TEXT,
  createdAt    TEXT    NOT NULL
)
```

| Column | Type | Description |
|---|---|---|
| `id` | INTEGER PK | Auto-incrementing row ID |
| `name` | TEXT | Display name (used for BLE name-matching) |
| `bluetoothMac` | TEXT | Optional MAC address for exact BLE matching. May be `NULL` |
| `createdAt` | TEXT | ISO 8601 creation timestamp |

---

### `split_payments`

Junction table linking transactions to the contacts who owe money from that transaction.

```sql
CREATE TABLE split_payments (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  transactionId INTEGER NOT NULL,
  contactId     INTEGER NOT NULL,
  amount        REAL    NOT NULL,
  FOREIGN KEY (transactionId) REFERENCES transactions(id) ON DELETE CASCADE,
  FOREIGN KEY (contactId)     REFERENCES contacts(id)     ON DELETE CASCADE
)
```

| Column | Type | Description |
|---|---|---|
| `id` | INTEGER PK | Auto-incrementing row ID |
| `transactionId` | INTEGER FK | The transaction being split |
| `contactId` | INTEGER FK | The contact who owes this portion |
| `amount` | REAL | The amount this contact owes from this transaction |

**Cascade behaviour**: deleting a transaction removes all its split rows; deleting a contact removes all their split rows across all transactions (and `moneyback` on those transactions will be stale until recalculated by `settleContactSplits()`).

#### Key query — To Get Back summary

```sql
SELECT c.id, c.name, SUM(sp.amount) AS totalOwed
FROM split_payments sp
JOIN contacts c ON sp.contactId = c.id
GROUP BY c.id, c.name
ORDER BY totalOwed DESC
```

#### Key query — Transaction splits for a contact

```sql
SELECT t.id, t.date, t.amount, t.tag, sp.amount AS splitAmount
FROM split_payments sp
JOIN transactions t ON sp.transactionId = t.id
WHERE sp.contactId = ?
ORDER BY t.date DESC
```

---

## Schema migration history

| Version | Changes |
|---|---|
| 1 | `accounts`, `transactions` (without `isEssential`), indexes |
| 2 | Added `isEssential` column to `transactions`; created `tags` table with defaults |
| 3 | Created `contacts` and `split_payments` tables |

Migration is handled in `DatabaseHelper._onUpgrade(db, oldVersion, newVersion)` with sequential `if (oldVersion < N)` guards to support upgrading from any prior version.

---

## Important database operations

### Adding a transaction

```
1. Read current account balance
2. Calculate delta (+amount or -amount)
3. Update accounts SET balance = balance + delta WHERE name = account
4. SELECT SUM(balance) → net
5. INSERT INTO transactions (...)
6. Return transaction with assigned id
```

### Updating a transaction

```
1. Reverse old transaction: UPDATE accounts SET balance = balance + reverseDelta WHERE name = oldAccount
2. Apply new transaction:   UPDATE accounts SET balance = balance + newDelta WHERE name = newAccount
3. SELECT SUM(balance) → net
4. UPDATE transactions SET ... WHERE id = oldTx.id
```

Note: `net` values for historical transactions are not retroactively corrected. Only the current transaction's `net` snapshot is updated.

### Deleting a transaction

```
1. Revert account balance: balance - delta (which undoes the original +delta or -delta)
2. DELETE FROM transactions WHERE id = ? (cascades to split_payments)
```

### Settling a contact's splits

```
1. SELECT DISTINCT transactionId FROM split_payments WHERE contactId = ?
2. DELETE FROM split_payments WHERE contactId = ?
3. For each affected transactionId:
   SELECT COALESCE(SUM(amount), 0) FROM split_payments WHERE transactionId = ?
   UPDATE transactions SET moneyback = <result> WHERE id = ?
```
