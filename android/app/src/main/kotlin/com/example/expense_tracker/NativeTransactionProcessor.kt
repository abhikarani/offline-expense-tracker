package com.example.expense_tracker

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Parses a bank notification text and writes a transaction directly to the
 * SQLite database — used when the Flutter engine is not running (app closed).
 *
 * Mirror of the parsing logic in main.dart / _parseAndInsert().
 * NOTE: background transactions are saved without a split because BLE scanning
 * is not feasible from a background service. The user can edit the split from
 * the app later.
 */
object NativeTransactionProcessor {

    private val dateFmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US)

    fun process(context: Context, text: String) {
        val lower = text.lowercase(Locale.US)

        if (shouldIgnore(lower)) return

        val amount = extractAmount(text) ?: return
        val isDebit = isDebitTransaction(lower)
        val isCredit = isCreditTransaction(lower)
        if (!isDebit && !isCredit) return

        val type = if (isDebit) "debit" else "credit"
        val delta = if (isDebit) -amount else amount
        val account = detectAccount(lower)
        val tag = detectTag(lower)
        val now = dateFmt.format(Date())

        try {
            val dbFile = context.getDatabasePath("expense_tracker.db")
            if (!dbFile.exists()) return   // App has never been opened; nothing to do.

            val db = SQLiteDatabase.openDatabase(
                dbFile.absolutePath, null, SQLiteDatabase.OPEN_READWRITE
            )
            db.use {
                // Accounts must exist (app set up) before we can insert.
                val cur = it.rawQuery(
                    "SELECT balance FROM accounts WHERE name = ?", arrayOf(account)
                )
                if (!cur.moveToFirst()) { cur.close(); return }
                val oldBalance = cur.getDouble(0)
                cur.close()

                val newBalance = oldBalance + delta
                it.execSQL(
                    "UPDATE accounts SET balance = ? WHERE name = ?",
                    arrayOf(newBalance, account)
                )

                val netCur = it.rawQuery("SELECT COALESCE(SUM(balance),0) FROM accounts", null)
                val net = if (netCur.moveToFirst()) netCur.getDouble(0) else 0.0
                netCur.close()

                it.execSQL(
                    """INSERT INTO transactions
                       (date, type, amount, account, tag, isEssential, moneyback, remarks, delta, net)
                       VALUES (?,?,?,?,?,1,0,?,?,?)""",
                    arrayOf(now, type, amount, account, tag, text, delta, net)
                )
            }
        } catch (_: SQLiteException) {
            // DB locked, missing, or corrupt — skip silently.
        }
    }

    // -----------------------------------------------------------------------
    // Parsing helpers (mirrors main.dart logic)
    // -----------------------------------------------------------------------

    private fun shouldIgnore(lower: String): Boolean {
        val patterns = listOf(
            "otp", "one time password", "verification code", "verify",
            "promo", "offer", "discount code", "promotional",
            "advertisement", "ad:", "balance enquiry",
            "mini statement", "statement generated"
        )
        return patterns.any { lower.contains(it) }
    }

    private fun extractAmount(text: String): Double? {
        val patterns = listOf(
            Regex("""rs\.?\s?([\d,]+\.?\d*)""", RegexOption.IGNORE_CASE),
            Regex("""₹\s?([\d,]+\.?\d*)"""),
            Regex("""inr\s?([\d,]+\.?\d*)""", RegexOption.IGNORE_CASE),
            Regex("""(?:amount|amt):?\s?([\d,]+\.?\d*)""", RegexOption.IGNORE_CASE),
            Regex("""(?:debited|credited)\s+(?:for|by|of|with)\s+(?:rs\.?|₹|inr)?\s?([\d,]+\.?\d*)""", RegexOption.IGNORE_CASE),
        )
        for (p in patterns) {
            val m = p.find(text) ?: continue
            val amount = m.groupValues[1].replace(",", "").toDoubleOrNull()
            if (amount != null && amount > 0) return amount
        }
        return null
    }

    private fun isDebitTransaction(lower: String) =
        listOf("debited", "debit", "paid", "spent", "withdrawn",
            "purchase", "sent to", "transferred to", "payment")
            .any { lower.contains(it) }

    private fun isCreditTransaction(lower: String) =
        listOf("credited", "credit", "received", "deposited",
            "refund", "cashback", "received from")
            .any { lower.contains(it) }

    private fun detectAccount(lower: String): String {
        if (listOf("upi", "paytm", "phonepe", "gpay", "google pay", "bhim", "wallet")
                .any { lower.contains(it) }) return "Wallet"
        if (lower.contains("atm") || lower.contains("cash withdrawal")) return "Cash"
        return "Bank"
    }

    private fun detectTag(lower: String): String {
        if (lower.contains("swiggy") || lower.contains("zomato")) return "Swiggy"
        if (lower.contains("uber") || lower.contains("ola")) return "Uber"
        if (lower.contains("blinkit") || lower.contains("grofers") ||
            lower.contains("bigbasket")) return "Blinkit"
        if (lower.contains("playo")) return "Playo"
        if (lower.contains("restaurant") || lower.contains("cafe") ||
            lower.contains("food")) return "Food Vendor"
        if (lower.contains("received from") || lower.contains("credited by")) return "Split Received"
        return "Self"
    }
}
