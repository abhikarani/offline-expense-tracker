# Features

## First-launch setup (`setup_screen.dart`)

Shown once, the first time the app is opened (detected by whether the `accounts` table is empty).

The user enters starting balances for three fixed accounts:
- **Bank** — primary bank account
- **Cash** — physical cash
- **Wallet** — UPI wallet (Paytm, PhonePe, GPay, etc.)

These three accounts are the only ones that can hold balance. They cannot be deleted — only renamed via Account Management.

After submitting, `DatabaseHelper.initializeAccounts()` writes the three rows and the app navigates to the home screen.

---

## Permissions screen (`permissions_screen.dart`)

Shown on every launch where any required permission is missing. Displayed before routing to home or setup. The user can skip (features will be degraded).

### Permissions shown

| Permission | Type | How granted |
|---|---|---|
| Notification Access | Special (system settings) | "Open Settings" → system Notification Access page |
| Nearby Devices — Bluetooth Scan | Runtime | "Grant" → system permission dialog |
| Nearby Devices — Bluetooth Connect | Runtime | "Grant" → same dialog |
| Location | Runtime | "Grant" → same dialog |

The screen uses `WidgetsBindingObserver` to re-check all statuses automatically when the user returns from the system Settings page — so the status chips update without the user needing to tap anything.

The "Continue" button is only active when all four are granted. A "Skip for now" text button is always available.

---

## Dashboard / Home (`home_screen.dart`)

The default tab. Displays a real-time snapshot of financial state.

### Net Amount card
Large gradient card showing the sum of all account balances (Bank + Cash + Wallet). This is the user's total net worth tracked by the app.

### Account Balances card
Lists each account with its current balance and an icon. Icons: Bank → `account_balance`, Cash → `money`, Wallet → `wallet`.

### Today card
Shows the sum of all transaction `delta` values for the current calendar day. Green when positive (net income), red when negative (net spending).

### To Get Back card
Shows `SUM(moneyback)` across all transactions — the total amount owed to the user from split payments. **Tappable** — navigates to the To Get Back screen. Refreshes the value when popped back from that screen.

### Recent Transactions
The five most recent transactions. Each tile shows tag, account, date, amount (colour-coded), and delta. Tapping opens a bottom sheet with full transaction details including moneyback and remarks. "View All" switches to the History tab.

### App bar actions (top right)
- **People icon** — Contact Management
- **Settings icon** — Notification Settings
- **Sun/moon icon** — Toggle dark/light mode

### FAB
"+ Add" opens the Add Transaction screen.

### Pull-to-refresh
Calls `provider.initialize()` to reload all data from SQLite.

---

## Transaction History (`history_screen.dart`)

Full scrollable list of all transactions, with filters.

### Filter chips
Three filter dimensions, combinable:
- **Account** — dropdown: Bank, Cash, Wallet (or any custom account name)
- **Tag** — dropdown: all active tags
- **Date range** — date range picker

Filters are applied with `AND` logic when combined. A "Clear" button resets all.

### Transaction tile
Shows: tag, account, date, amount, delta, colour (red = debit, green = credit).

### Edit transaction
Tapping a tile opens a bottom sheet with details plus an **Edit** button that navigates to `AddTransactionScreen` in edit mode.

### Delete transaction
Available from the edit bottom sheet. Reverts the account balance change before deleting.

---

## Add / Edit Transaction (`add_transaction_screen.dart`)

Used for both adding new transactions manually and editing existing ones. The mode is determined by whether a `Transaction` object is passed as a constructor argument.

### Fields

| Field | Type | Notes |
|---|---|---|
| Date | Date picker | Defaults to today |
| Type | Segmented button | Debit / Credit |
| Amount | Number field | Required, > 0 |
| Account | Dropdown | Bank / Cash / Wallet (or custom) |
| Tag | Dropdown | Active tags only |
| Essential | Switch | Marks spending as essential vs non-essential |
| Moneyback | Number field | Only visible when Split is off; manually set expected amount to get back |
| Remarks | Multi-line text | Optional free text (notification text is auto-populated here for auto-recorded transactions) |

### Split Payment section

Toggle switch enables the split panel. When enabled, the Moneyback field is hidden (moneyback is derived from split amounts instead).

**Scan Nearby** — triggers a BLE scan with a progress dialog (see [split-payments.md](split-payments.md) for scan detail).

**Add Contact** — opens a bottom sheet listing all contacts not already in the split. Tapping one adds them.

**Manage** — navigates to Contact Management without leaving the form; reloads contacts on return.

**Per-contact amount rows** — each selected contact shows:
- Avatar (first letter of name)
- Name
- ₹ amount TextField (editable)
- × button to remove from split

**Split equally button** — recalculates all contact amounts as `total / (contacts + 1)` and updates the fields.

**Summary box** — live display of:
- Your share: `total − sum(contact amounts)`
- To get back: `sum(contact amounts)`

### Edit mode — loading existing splits

When opened in edit mode, `_loadExistingSplitPayments()` runs in `initState`. It reads `split_payments` rows from SQLite, loads the associated contacts, and pre-fills the per-contact amount fields with the values that were saved. The split toggle is turned on automatically if splits exist.

### Saving

**Add**: creates the transaction, then inserts `split_payments` rows.

**Edit**: updates the transaction row (reversing the old balance delta and applying the new one), then deletes all existing `split_payments` for that transaction and re-inserts the current configuration. This means the user can freely change which contacts are in the split and at what amounts.

**Moneyback calculation**: when split is active, `moneyback = sum of all per-contact amounts`. When split is off, the manual Moneyback field value is used.

---

## Insights (`insights_screen.dart`)

Analytics tab. Pull-to-refresh reloads all data.

### Summary cards
Net Worth and To Get Back shown as a pair of cards at the top.

### Spending by Tag (pie chart)
`fl_chart` pie chart showing the proportion of debit spending per tag. "Self" tag is excluded (represents transfers). Tapping a segment shows the tag name and total.

### Net Worth Over Time (line chart)
Line chart of the `net` field from each transaction in chronological order. Shows how total net worth has changed over time.

### Account Distribution (bar or proportional display)
Breakdown of current balance across Bank, Cash, Wallet.

### Essential vs Non-Essential
Proportion of essential vs non-essential spending.

### Monthly Spending (last 12 months)
Bar chart of monthly debit totals.

---

## To Get Back (`to_get_back_screen.dart`)

Dedicated screen accessible by tapping the "To Get Back" card on the dashboard.

### Total header
Orange gradient card showing the aggregate amount owed across all contacts.

### Per-contact expansion tiles

Each contact with outstanding splits appears as an `ExpansionTile`:
- **Collapsed**: contact name + total owed (orange)
- **Expanded**: list of individual transactions that contributed to this contact's debt, each showing:
  - Transaction tag
  - Date
  - Split amount owed by this contact
  - Total transaction amount (for context)

Tapping a tile loads the transaction list lazily (only when expanded, to avoid N+1 on open).

### Mark as settled

Button inside each expanded contact section. On confirmation:
1. Deletes all `split_payments` rows for that contact
2. Recalculates and updates the `moneyback` field on every affected transaction
3. Removes the contact from the on-screen list
4. Calls `provider.loadDashboardData()` so the home screen total is correct when the user pops back

### Empty state

When all contacts are settled, shows a green checkmark and "All settled up!" message.

---

## Contact Management (`contact_management_screen.dart`)

Manages the contacts used for split payment detection.

### Contact list
Shows all saved contacts with their name and optional Bluetooth MAC address.

### Adding a contact
FAB opens an "Add Contact" dialog with:
- Name field (required)
- Bluetooth MAC field (optional) — can be filled manually or selected from paired devices

### Paired devices
The screen loads the list of paired (bonded) Bluetooth devices from the system. If a paired device matches a contact by MAC or name, this is displayed. The user can associate a paired device with a new contact.

### Editing a contact
Tapping a contact opens an edit dialog to change the name or MAC address.

### Deleting a contact
Long-press or delete icon removes the contact. The `split_payments` table has `ON DELETE CASCADE` on `contactId`, so existing split records for that contact are removed automatically.

---

## Account Management (`account_management_screen.dart`)

- **Rename** an account — updates both the `accounts` table and all `transactions` referencing that account name
- **View balance** — shows current balance
- The three accounts (Bank, Cash, Wallet) cannot be deleted; the rename option is always available

---

## Tag Management (`tag_management_screen.dart`)

- **Default tags**: Self, Food Vendor, Split Received, Playo, Blinkit, Uber, Swiggy
- **Add tag** — creates a new active tag
- **Rename tag** — updates `tags` table and all transactions using that tag
- **Deactivate tag** — soft-delete; tag is hidden from dropdowns but data integrity is preserved
- Active tags are shown in Add Transaction and History filter dropdowns

---

## Notification Settings (`settings_screen.dart`)

Configures how auto-recorded transactions (from bank notifications) are categorised.

### Auto-detect Account
- **ON (default)**: uses keyword detection to assign Bank, Cash, or Wallet
- **OFF**: all notifications use a user-chosen default account

### Auto-detect Tag
- **ON (default)**: uses merchant name detection (Swiggy, Uber, Blinkit, etc.)
- **OFF**: all notifications use a user-chosen default tag

### Default Essential
Switch controlling whether auto-recorded transactions are marked as essential by default.

Settings are persisted in `SharedPreferences` under `notif_*` keys.

---

## Dark Mode

Toggled by the sun/moon icon in the home screen app bar. State is persisted via `ThemeProvider` → `shared_preferences`. The app uses Material 3 with `ColorScheme.fromSeed(seedColor: Colors.blue)` in both light and dark variants.
