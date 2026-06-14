import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// MethodChannel for Android notification listener
const MethodChannel _notificationChannel =
    MethodChannel('expense_tracker/notifications');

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
            
            /// Set up listener immediately, but the logic inside will handle 
            /// the provider's current state.
            setupNotificationListener(provider);

            provider.initialize().then((_) {
              debugPrint("AppProvider initialized and listener active.");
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

/// Initial screen that checks if accounts are initialized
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
    // Check if any required permission is missing and show the permissions
    // screen before routing to home/setup. The user can skip if they choose.
    final notifGranted = await PermissionService.isNotificationListenerEnabled();
    final runtimeGranted = await PermissionService.areRuntimePermissionsGranted();
    final allGranted = notifGranted && runtimeGranted;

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

/// ------------------------------------------------------------
/// Notification Listener Setup
/// ------------------------------------------------------------
void setupNotificationListener(AppProvider provider) {
  _notificationChannel.setMethodCallHandler((call) async {
    try {
      if (call.method != 'onNotification') return;
      if (call.arguments == null || call.arguments is! String) {
        debugPrint("Notification received but arguments are invalid.");
        return;
      }

      final text = call.arguments as String;
      debugPrint("Received notification: $text");
      await _parseAndInsert(text, provider);
    } catch (e) {
      debugPrint("Error in Notification Handler: $e");
    }
  });
}

/// ------------------------------------------------------------
/// Notification Parsing Logic
/// ------------------------------------------------------------
Future<void> _parseAndInsert(String text, AppProvider provider) async {
  final lower = text.toLowerCase();

  /// Ignore OTPs, promos, and other non-transaction messages
  if (_shouldIgnoreNotification(lower)) {
    debugPrint("Notification ignored: Pattern match for OTP/Promo.");
    return;
  }

  /// Extract amount using multiple patterns
  final amount = _extractAmount(text);
  if (amount == null || amount <= 0) {
    debugPrint("Notification ignored: Could not extract valid amount.");
    return;
  }

  /// Detect debit / credit
  final isDebit = _isDebitTransaction(lower);
  final isCredit = _isCreditTransaction(lower);

  if (!isDebit && !isCredit) {
    debugPrint("Notification ignored: Neither Debit nor Credit detected.");
    return;
  }

  /// Load user preferences
  // Note: Added safe defaults in case NotificationPreferences is not yet initialized or returns null
  final prefs = await NotificationPreferences.load();
  final useAutoAccount = prefs.useAccountAutoDetection;
  final useAutoTag = prefs.useTagAutoDetection;

  final account = useAutoAccount ? _detectAccount(lower) : (prefs.defaultAccount ?? 'Bank');
  final tag = useAutoTag ? _detectTag(lower) : (prefs.defaultTag ?? 'Self');
  final isEssential = prefs.defaultIsEssential;

  debugPrint("Parsed Transaction: $amount via $account ($tag)");

  // For debit transactions, scan for nearby contacts BEFORE creating the record
  // so the transaction is saved with the correct moneyback value from the start.
  List<Contact> nearbyContacts = [];
  if (isDebit) {
    nearbyContacts = await _scanNearbyContacts();
    if (nearbyContacts.isNotEmpty) {
      debugPrint(
        "Auto-split: found ${nearbyContacts.length} contact(s) nearby: "
        "${nearbyContacts.map((c) => c.name).join(', ')}",
      );
    } else {
      debugPrint("Auto-split: no nearby contacts found, transaction saved without split.");
    }
  }

  final splitAmount = nearbyContacts.isEmpty
      ? 0.0
      : amount / (nearbyContacts.length + 1);
  final moneyback = splitAmount * nearbyContacts.length;

  /// Create transaction — already has the correct moneyback baked in.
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

  /// Persist split payment rows for each nearby contact.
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
}

// ---------------------------------------------------------------------------
// Bluetooth helpers
// ---------------------------------------------------------------------------

/// Scans for BLE devices and matches them against saved contacts.
/// Returns matched Contact objects. Returns [] if BT is unavailable or fails.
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

/// Check if notification should be ignored
bool _shouldIgnoreNotification(String lower) {
  final ignorePatterns = [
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

  for (final pattern in ignorePatterns) {
    if (lower.contains(pattern)) return true;
  }

  return false;
}

/// Extract amount from notification using multiple patterns
double? _extractAmount(String text) {
  final lower = text.toLowerCase();

  /// Multiple regex patterns for different bank formats
  final patterns = [
    // Pattern 1: Rs. 1000 or Rs.1000 or Rs 1000
    RegExp(r'rs\.?\s?([\d,]+\.?\d*)', caseSensitive: false),
    // Pattern 2: ₹ 1000 or ₹1000
    RegExp(r'₹\s?([\d,]+\.?\d*)'),
    // Pattern 3: INR 1000 or INR1000
    RegExp(r'inr\s?([\d,]+\.?\d*)', caseSensitive: false),
    // Pattern 4: Amount: 1000 or Amount 1000
    RegExp(r'(?:amount|amt):?\s?([\d,]+\.?\d*)', caseSensitive: false),
    // Pattern 5: Debited/Credited for 1000
    RegExp(r'(?:debited|credited)\s+(?:for|by|of|with)\s+(?:rs\.?|₹|inr)?\s?([\d,]+\.?\d*)', caseSensitive: false),
  ];

  for (final pattern in patterns) {
    final match = pattern.firstMatch(lower);
    if (match != null) {
      final amountStr = match.group(1)?.replaceAll(',', '');
      final amount = double.tryParse(amountStr ?? '');
      if (amount != null && amount > 0) {
        return amount;
      }
    }
  }

  return null;
}

/// Detect if transaction is a debit
bool _isDebitTransaction(String lower) {
  final debitKeywords = [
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

  for (final keyword in debitKeywords) {
    if (lower.contains(keyword)) return true;
  }

  return false;
}

/// Detect if transaction is a credit
bool _isCreditTransaction(String lower) {
  final creditKeywords = [
    'credited',
    'credit',
    'received',
    'deposited',
    'refund',
    'cashback',
    'received from',
  ];

  for (final keyword in creditKeywords) {
    if (lower.contains(keyword)) return true;
  }

  return false;
}

/// Detect account from notification
String _detectAccount(String lower) {
  // Check for UPI or wallet keywords
  if (lower.contains('upi') ||
      lower.contains('paytm') ||
      lower.contains('phonepe') ||
      lower.contains('gpay') ||
      lower.contains('google pay') ||
      lower.contains('bhim') ||
      lower.contains('wallet')) {
    return 'Wallet';
  }

  // Check for bank keywords
  if (lower.contains('a/c') ||
      lower.contains('account') ||
      lower.contains('card') ||
      lower.contains('bank')) {
    return 'Bank';
  }

  // Check for ATM withdrawal
  if (lower.contains('atm') || lower.contains('cash withdrawal')) {
    return 'Cash'; // Withdrawn to cash
  }

  // Default to Bank
  return 'Bank';
}

/// Detect tag from notification based on merchant/service
String _detectTag(String lower) {
  // Check for specific merchants/services
  if (lower.contains('swiggy')) return 'Swiggy';
  if (lower.contains('zomato')) return 'Swiggy'; // Use Swiggy tag for food delivery
  if (lower.contains('uber')) return 'Uber';
  if (lower.contains('ola')) return 'Uber'; // Use Uber tag for ride services
  if (lower.contains('blinkit') || lower.contains('grofers')) return 'Blinkit';
  if (lower.contains('bigbasket') || lower.contains('instamart')) return 'Blinkit';
  if (lower.contains('playo')) return 'Playo';
  if (lower.contains('dunzo')) return 'Blinkit';

  // Check for food-related keywords
  if (lower.contains('restaurant') ||
      lower.contains('cafe') ||
      lower.contains('food') ||
      lower.contains('dining') ||
      lower.contains('meal')) {
    return 'Food Vendor';
  }

  // Check for money received from others
  if (lower.contains('received from') ||
      lower.contains('credited by') ||
      lower.contains('sent by')) {
    return 'Split Received';
  }

  // Check if it's a self transfer
  if (lower.contains('self') ||
      lower.contains('own account') ||
      lower.contains('your account')) {
    return 'Self';
  }

  // Default to Self
  return 'Self';
}
