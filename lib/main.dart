import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/app_provider.dart';
import 'providers/theme_provider.dart';
import 'models/transaction.dart';
import 'models/notification_preferences.dart';
import 'database/database_helper.dart';
import 'models/contact.dart';
import 'services/bluetooth_service.dart';
import 'screens/setup_screen.dart';
import 'screens/home_screen.dart';
import 'screens/add_transaction_screen.dart';
import 'screens/permissions_screen.dart';
import 'services/permission_service.dart';

void main() {
  runApp(const ExpenseTrackerApp());
}

class ExpenseTrackerApp extends StatelessWidget {
  const ExpenseTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (context) {
            final provider = AppProvider();
            provider.initialize().then((_) {
              debugPrint("AppProvider initialized.");
            });
            return provider;
          },
        ),
        ChangeNotifierProvider(
          create: (context) => ThemeProvider(),
        ),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, _) {
          return MaterialApp(
            title: 'Expense Tracker',
            debugShowCheckedModeBanner: false,
            themeMode: themeProvider.themeMode,
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: Colors.blue,
                brightness: Brightness.light,
              ),
              useMaterial3: true,
              cardTheme: CardThemeData(
                elevation: 2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            darkTheme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: Colors.blue,
                brightness: Brightness.dark,
              ),
              useMaterial3: true,
              cardTheme: CardThemeData(
                elevation: 2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            home: const InitialScreen(),
            routes: {
              '/setup': (context) => const SetupScreen(),
              '/home': (context) => const HomeScreen(),
              '/add-transaction': (context) => const AddTransactionScreen(),
            },
          );
        },
      ),
    );
  }
}

/// Initial screen that checks permissions and routes to setup or home.
class InitialScreen extends StatefulWidget {
  const InitialScreen({super.key});

  @override
  State<InitialScreen> createState() => _InitialScreenState();
}

class _InitialScreenState extends State<InitialScreen> {
  @override
  void initState() {
    super.initState();
    _checkInitialization();
  }

  Future<void> _checkInitialization() async {
    final allGranted = await PermissionService.arePermissionsGranted();

    if (!mounted) return;

    if (!allGranted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const PermissionsScreen()),
      );
    }

    if (!mounted) return;

    final provider = context.read<AppProvider>();
    final isInitialized = await provider.areAccountsInitialized();

    if (!mounted) return;

    if (isInitialized) {
      Navigator.of(context).pushReplacementNamed('/home');
    } else {
      Navigator.of(context).pushReplacementNamed('/setup');
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

// ---------------------------------------------------------------------------
// SMS / Notification text parsing — used by the Parse SMS UI in home_screen
// ---------------------------------------------------------------------------

/// Parses bank SMS / notification text and inserts a transaction if valid.
/// Returns true if a transaction was created, false otherwise.
Future<bool> parseAndInsertFromText(String text, AppProvider provider) async {
  final lower = text.toLowerCase();

  if (shouldIgnoreNotification(lower)) {
    debugPrint("Text ignored: matches OTP/promo pattern.");
    return false;
  }

  final amount = extractAmount(text);
  if (amount == null || amount <= 0) {
    debugPrint("Text ignored: could not extract valid amount.");
    return false;
  }

  final isDebit = isDebitTransaction(lower);
  final isCredit = isCreditTransaction(lower);

  if (!isDebit && !isCredit) {
    debugPrint("Text ignored: neither debit nor credit detected.");
    return false;
  }

  final prefs = await NotificationPreferences.load();
  final account = prefs.useAccountAutoDetection
      ? detectAccount(lower)
      : (prefs.defaultAccount ?? 'Bank');
  final tag = prefs.useTagAutoDetection
      ? detectTag(lower)
      : (prefs.defaultTag ?? 'Self');
  final isEssential = prefs.defaultIsEssential;

  debugPrint("Parsed: $amount via $account ($tag)");

  List<Contact> nearbyContacts = [];
  if (isDebit) {
    nearbyContacts = await _scanNearbyContacts();
    if (nearbyContacts.isNotEmpty) {
      debugPrint(
        "Auto-split: found ${nearbyContacts.length} nearby contact(s): "
        "${nearbyContacts.map((c) => c.name).join(', ')}",
      );
    }
  }

  final splitAmount =
      nearbyContacts.isEmpty ? 0.0 : amount / (nearbyContacts.length + 1);
  final moneyback = splitAmount * nearbyContacts.length;

  final transaction = await provider.addTransaction(
    date: DateTime.now(),
    type: isDebit ? TransactionType.debit : TransactionType.credit,
    amount: amount,
    account: account,
    tag: tag,
    isEssential: isEssential,
    moneyback: moneyback,
    remarks: text,
  );

  if (nearbyContacts.isNotEmpty) {
    final db = DatabaseHelper.instance;
    for (final contact in nearbyContacts) {
      await db.addSplitPayment(
        transactionId: transaction.id!,
        contactId: contact.id!,
        amount: splitAmount,
      );
    }
  }

  return true;
}

// ---------------------------------------------------------------------------
// Bluetooth helpers
// ---------------------------------------------------------------------------

Future<List<Contact>> _scanNearbyContacts() async {
  try {
    final bluetooth = AppBluetoothService.instance;
    if (!await bluetooth.isBluetoothReady()) {
      debugPrint("BT scan skipped: Bluetooth not ready.");
      return [];
    }
    bluetooth.clearScanResults();
    await bluetooth.startScan();
    return bluetooth.getNearbyContacts();
  } catch (e) {
    debugPrint("BT scan error: $e");
    return [];
  }
}

// ---------------------------------------------------------------------------
// Parsing helpers — all public so home_screen can reference them for preview
// ---------------------------------------------------------------------------

bool shouldIgnoreNotification(String lower) {
  const ignorePatterns = [
    'otp',
    'one time password',
    'verification code',
    'verify',
    'promo',
    'offer',
    'discount code',
    'promotional',
    'advertisement',
    'ad:',
    'balance enquiry',
    'mini statement',
    'statement generated',
  ];
  return ignorePatterns.any((p) => lower.contains(p));
}

double? extractAmount(String text) {
  final lower = text.toLowerCase();
  final patterns = [
    RegExp(r'rs\.?\s?([\d,]+\.?\d*)', caseSensitive: false),
    RegExp(r'₹\s?([\d,]+\.?\d*)'),
    RegExp(r'inr\s?([\d,]+\.?\d*)', caseSensitive: false),
    RegExp(r'(?:amount|amt):?\s?([\d,]+\.?\d*)', caseSensitive: false),
    RegExp(
      r'(?:debited|credited)\s+(?:for|by|of|with)\s+(?:rs\.?|₹|inr)?\s?([\d,]+\.?\d*)',
      caseSensitive: false,
    ),
  ];

  for (final pattern in patterns) {
    final match = pattern.firstMatch(lower);
    if (match != null) {
      final amountStr = match.group(1)?.replaceAll(',', '');
      final amount = double.tryParse(amountStr ?? '');
      if (amount != null && amount > 0) return amount;
    }
  }
  return null;
}

bool isDebitTransaction(String lower) {
  const debitKeywords = [
    'debited',
    'debit',
    'paid',
    'spent',
    'withdrawn',
    'purchase',
    'sent to',
    'transferred to',
    'payment',
  ];
  return debitKeywords.any((k) => lower.contains(k));
}

bool isCreditTransaction(String lower) {
  const creditKeywords = [
    'credited',
    'credit',
    'received',
    'deposited',
    'refund',
    'cashback',
    'received from',
  ];
  return creditKeywords.any((k) => lower.contains(k));
}

String detectAccount(String lower) {
  if (lower.contains('upi') ||
      lower.contains('paytm') ||
      lower.contains('phonepe') ||
      lower.contains('gpay') ||
      lower.contains('google pay') ||
      lower.contains('bhim') ||
      lower.contains('wallet')) {
    return 'Wallet';
  }

  if (lower.contains('a/c') ||
      lower.contains('account') ||
      lower.contains('card') ||
      lower.contains('bank')) {
    return 'Bank';
  }

  if (lower.contains('atm') || lower.contains('cash withdrawal')) {
    return 'Cash';
  }

  return 'Bank';
}

String detectTag(String lower) {
  if (lower.contains('swiggy') || lower.contains('zomato')) {
    return 'Swiggy';
  }
  if (lower.contains('uber') || lower.contains('ola')) {
    return 'Uber';
  }
  if (lower.contains('blinkit') ||
      lower.contains('grofers') ||
      lower.contains('bigbasket') ||
      lower.contains('instamart') ||
      lower.contains('dunzo')) {
    return 'Blinkit';
  }
  if (lower.contains('playo')) {
    return 'Playo';
  }

  if (lower.contains('restaurant') ||
      lower.contains('cafe') ||
      lower.contains('food') ||
      lower.contains('dining') ||
      lower.contains('meal')) {
    return 'Food Vendor';
  }

  if (lower.contains('received from') ||
      lower.contains('credited by') ||
      lower.contains('sent by')) {
    return 'Split Received';
  }

  if (lower.contains('self') ||
      lower.contains('own account') ||
      lower.contains('your account')) {
    return 'Self';
  }

  return 'Self';
}
