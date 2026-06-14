import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';

import '../providers/app_provider.dart';
import '../models/transaction.dart';
import '../models/contact.dart';
import '../database/database_helper.dart';
import '../services/bluetooth_service.dart';
import 'tag_management_screen.dart';
import 'account_management_screen.dart';
import 'contact_management_screen.dart';

class AddTransactionScreen extends StatefulWidget {
  final Transaction? transaction; // null = add, non-null = edit

  const AddTransactionScreen({super.key, this.transaction});

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  final _formKey = GlobalKey<FormState>();

  late DateTime _selectedDate;
  late TransactionType _type;
  final _amountController = TextEditingController();
  late String _selectedAccount;
  String? _selectedTag;
  late bool _isEssential;
  final _moneybackController = TextEditingController();
  final _remarksController = TextEditingController();

  bool _isLoading = false;
  List<String> _availableTags = [];
  List<String> _availableAccounts = [];
  List<Contact> _contacts = [];

  // Split state
  bool _enableSplit = false;
  bool _isScanningBluetooth = false;
  List<Contact> _selectedContacts = [];
  // Per-contact amount controllers keyed by contact.id
  final Map<int, TextEditingController> _splitAmountControllers = {};

  bool get _isEdit => widget.transaction != null;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    _initForm();
    _loadRecentTags();
    _loadAccounts();
    _loadContacts();
    if (_isEdit) {
      _loadExistingSplitPayments();
    } else {
      _performBackgroundBluetoothScan();
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _moneybackController.dispose();
    _remarksController.dispose();
    for (final c in _splitAmountControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Initialisation helpers
  // ---------------------------------------------------------------------------

  void _initForm() {
    if (_isEdit) {
      final tx = widget.transaction!;
      _selectedDate = tx.date;
      _type = tx.type;
      _selectedAccount = tx.account;
      _amountController.text = tx.amount.toString();
      _selectedTag = tx.tag;
      _isEssential = tx.isEssential;
      _moneybackController.text = tx.moneyback.toString();
      _remarksController.text = tx.remarks;
    } else {
      _selectedDate = DateTime.now();
      _type = TransactionType.debit;
      _selectedAccount = '';
      _isEssential = true;
      _moneybackController.text = '0';
    }
  }

  Future<void> _loadAccounts() async {
    final provider = context.read<AppProvider>();
    final accounts = provider.accounts.map((a) => a.name).toList();
    setState(() {
      _availableAccounts = accounts;
      if (!_isEdit && accounts.isNotEmpty) _selectedAccount = accounts.first;
      if (_isEdit && !accounts.contains(_selectedAccount)) {
        _selectedAccount = accounts.isNotEmpty ? accounts.first : '';
      }
    });
  }

  Future<void> _loadRecentTags() async {
    final tags = await context.read<AppProvider>().getActiveTags();
    setState(() {
      _availableTags = tags;
      if (!_isEdit && _selectedTag == null && tags.isNotEmpty) {
        _selectedTag = tags.first;
      }
      if (_isEdit && _selectedTag != null && !tags.contains(_selectedTag)) {
        _selectedTag = tags.isNotEmpty ? tags.first : null;
      }
    });
  }

  Future<void> _loadContacts() async {
    final contacts = await DatabaseHelper.instance.getAllContacts();
    setState(() => _contacts = contacts);
  }

  /// Load existing split_payments rows when editing so the UI reflects what
  /// was auto-applied at transaction creation time.
  Future<void> _loadExistingSplitPayments() async {
    final id = widget.transaction?.id;
    if (id == null) return;
    final db = DatabaseHelper.instance;
    final rows = await db.getSplitPaymentsForTransaction(id);
    if (rows.isEmpty) return;

    final contacts = <Contact>[];
    for (final row in rows) {
      final contact = await db.getContact(row['contactId'] as int);
      if (contact != null && !contacts.any((c) => c.id == contact.id)) {
        contacts.add(contact);
        _splitAmountControllers[contact.id!] = TextEditingController(
          text: (row['amount'] as num).toDouble().toStringAsFixed(2),
        );
      }
    }
    if (contacts.isEmpty) return;
    setState(() {
      _selectedContacts = contacts;
      _enableSplit = true;
    });
  }

  // ---------------------------------------------------------------------------
  // Split helpers
  // ---------------------------------------------------------------------------

  /// Distributes the total amount equally across all selected contacts (+1 for
  /// self) and updates every amount controller.
  void _recalculateEqualSplit() {
    final amount = double.tryParse(_amountController.text) ?? 0;
    if (_selectedContacts.isEmpty || amount <= 0) return;
    final each = amount / (_selectedContacts.length + 1);
    for (final c in _selectedContacts) {
      _splitAmountControllers[c.id!]?.text = each.toStringAsFixed(2);
    }
    setState(() {});
  }

  void _addContactToSplit(Contact c) {
    if (_selectedContacts.any((x) => x.id == c.id)) return;
    _selectedContacts.add(c);
    _splitAmountControllers[c.id!] = TextEditingController();
    _recalculateEqualSplit();
  }

  void _removeContactFromSplit(Contact c) {
    _selectedContacts.removeWhere((x) => x.id == c.id);
    _splitAmountControllers.remove(c.id)?.dispose();
    if (_selectedContacts.isEmpty) _enableSplit = false;
    if (_selectedContacts.isNotEmpty) _recalculateEqualSplit();
    setState(() {});
  }

  Future<void> _showAddContactDialog() async {
    final unselected = _contacts
        .where((c) => !_selectedContacts.any((s) => s.id == c.id))
        .toList();
    if (unselected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All contacts are already in the split')),
      );
      return;
    }
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Add contact to split',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          ...unselected.map((c) => ListTile(
                leading: CircleAvatar(
                  child: Text(c.name[0].toUpperCase()),
                ),
                title: Text(c.name),
                onTap: () {
                  _addContactToSplit(c);
                  Navigator.pop(ctx);
                },
              )),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Bluetooth scanning
  // ---------------------------------------------------------------------------

  /// Silent background scan when opening a new transaction — no dialogs shown.
  Future<void> _performBackgroundBluetoothScan() async {
    final bt = AppBluetoothService.instance;
    if (!await bt.isBluetoothReady()) {
      debugPrint('BT scan skipped: not ready.');
      return;
    }
    bt.clearScanResults();
    try {
      await bt.startScan();
      final nearby = bt.getNearbyContacts();
      if (!mounted) return;
      // Dispose any stale controllers first
      for (final c in _splitAmountControllers.values) { c.dispose(); }
      _splitAmountControllers.clear();
      setState(() {
        _selectedContacts = nearby;
        _enableSplit = nearby.isNotEmpty;
      });
      if (nearby.isNotEmpty) _recalculateEqualSplit();
    } catch (e) {
      debugPrint('Background BT scan error: $e');
    }
  }

  /// User-triggered scan with a progress dialog.
  Future<void> _scanForNearbyContacts() async {
    final bt = AppBluetoothService.instance;

    if (!await bt.isBluetoothReady()) {
      final shouldEnable = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Bluetooth not enabled'),
          content: const Text(
              'Bluetooth is required to scan for nearby contacts. Enable it?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Enable')),
          ],
        ),
      );
      if (shouldEnable == true) {
        final ok = await bt.requestEnableBluetooth();
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to enable Bluetooth')),
          );
          return;
        }
      } else {
        return;
      }
    }

    setState(() => _isScanningBluetooth = true);

    try {
      bt.clearScanResults();
      var dialogOpen = true;
      final scanFuture = bt.startScan();
      scanFuture.whenComplete(() {
        if (mounted && dialogOpen) Navigator.of(context).pop();
      });

      if (mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: const Text('Scanning for nearby contacts'),
            content: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Looking for contacts nearby…'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  dialogOpen = false;
                  bt.stopScan();
                  Navigator.pop(ctx);
                },
                child: const Text('Stop'),
              ),
            ],
          ),
        );
        dialogOpen = false;
      }

      await scanFuture;
      final nearby = bt.getNearbyContacts();
      if (!mounted) return;

      for (final c in _splitAmountControllers.values) { c.dispose(); }
      _splitAmountControllers.clear();
      setState(() {
        _selectedContacts = nearby;
        _enableSplit = nearby.isNotEmpty;
      });
      if (nearby.isNotEmpty) {
        _recalculateEqualSplit();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Found: ${nearby.map((c) => c.name).join(', ')}'),
        ));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No nearby contacts found')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error scanning: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isScanningBluetooth = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Save
  // ---------------------------------------------------------------------------

  Future<void> _saveTransaction() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedTag == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a tag')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final provider = context.read<AppProvider>();
      final db = DatabaseHelper.instance;
      final amount = double.parse(_amountController.text);

      // Moneyback = sum of what each contact owes; falls back to the manual
      // field when split is off.
      final moneyback = (_enableSplit && _selectedContacts.isNotEmpty)
          ? _selectedContacts.fold(0.0, (sum, c) {
              return sum +
                  (double.tryParse(
                          _splitAmountControllers[c.id!]?.text ?? '') ??
                      0.0);
            })
          : (double.tryParse(_moneybackController.text) ?? 0.0);

      if (_isEdit) {
        await provider.updateTransaction(
          oldTransaction: widget.transaction!,
          date: _selectedDate,
          type: _type,
          amount: amount,
          account: _selectedAccount,
          tag: _selectedTag!,
          isEssential: _isEssential,
          moneyback: moneyback,
          remarks: _remarksController.text.trim(),
        );
        // Replace split_payments with whatever the user configured
        await db.deleteSplitPaymentsForTransaction(widget.transaction!.id!);
        if (_enableSplit) {
          for (final contact in _selectedContacts) {
            final splitAmt = double.tryParse(
                    _splitAmountControllers[contact.id!]?.text ?? '') ??
                0.0;
            if (splitAmt > 0) {
              await db.addSplitPayment(
                transactionId: widget.transaction!.id!,
                contactId: contact.id!,
                amount: splitAmt,
              );
            }
          }
        }
      } else {
        final transaction = await provider.addTransaction(
          date: _selectedDate,
          type: _type,
          amount: amount,
          account: _selectedAccount,
          tag: _selectedTag!,
          isEssential: _isEssential,
          moneyback: moneyback,
          remarks: _remarksController.text.trim(),
        );
        if (_enableSplit) {
          for (final contact in _selectedContacts) {
            final splitAmt = double.tryParse(
                    _splitAmountControllers[contact.id!]?.text ?? '') ??
                0.0;
            if (splitAmt > 0) {
              await db.addSplitPayment(
                transactionId: transaction.id!,
                contactId: contact.id!,
                amount: splitAmt,
              );
            }
          }
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_isEdit
            ? 'Transaction updated successfully'
            : 'Transaction added successfully'),
        backgroundColor: Colors.green,
      ));
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Date picker
  // ---------------------------------------------------------------------------

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Transaction' : 'Add Transaction'),
        actions: [
          TextButton(
            onPressed: _isLoading ? null : _saveTransaction,
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _isEdit ? 'Update' : 'Save',
                    style: const TextStyle(fontSize: 16),
                  ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Date
            Card(
              child: ListTile(
                leading: const Icon(Icons.calendar_today),
                title: const Text('Date'),
                subtitle:
                    Text(DateFormat('MMM dd, yyyy').format(_selectedDate)),
                trailing: const Icon(Icons.edit),
                onTap: _selectDate,
              ),
            ),
            const SizedBox(height: 16),

            // Type toggle
            SegmentedButton<TransactionType>(
              segments: const [
                ButtonSegment(
                  value: TransactionType.debit,
                  label: Text('Debit'),
                  icon: Icon(Icons.arrow_downward),
                ),
                ButtonSegment(
                  value: TransactionType.credit,
                  label: Text('Credit'),
                  icon: Icon(Icons.arrow_upward),
                ),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            const SizedBox(height: 16),

            // Amount
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              decoration: const InputDecoration(
                labelText: 'Amount *',
                prefixText: '₹ ',
              ),
              validator: (v) =>
                  v == null || double.tryParse(v) == null || double.parse(v) <= 0
                      ? 'Enter valid amount'
                      : null,
              onChanged: (_) {
                if (_enableSplit && _selectedContacts.isNotEmpty) {
                  _recalculateEqualSplit();
                }
              },
            ),
            const SizedBox(height: 16),

            // Account
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _selectedAccount.isEmpty ? null : _selectedAccount,
                    items: _availableAccounts
                        .map((a) =>
                            DropdownMenuItem(value: a, child: Text(a)))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _selectedAccount = v ?? ''),
                    decoration: const InputDecoration(
                      labelText: 'Account *',
                      prefixIcon: Icon(Icons.account_balance),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: 'Manage Accounts',
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AccountManagementScreen()),
                    );
                    await _loadAccounts();
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Tag
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _selectedTag,
                    items: _availableTags
                        .map((tag) =>
                            DropdownMenuItem(value: tag, child: Text(tag)))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedTag = v),
                    decoration: const InputDecoration(
                      labelText: 'Tag *',
                      prefixIcon: Icon(Icons.label),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: 'Manage Tags',
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const TagManagementScreen()),
                    );
                    await _loadRecentTags();
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Essential toggle
            SwitchListTile(
              title: const Text('Essential Expense'),
              subtitle: Text(_isEssential
                  ? 'This is an essential expense'
                  : 'This is a non-essential expense'),
              value: _isEssential,
              onChanged: (v) => setState(() => _isEssential = v),
              activeThumbColor: Colors.green,
              inactiveThumbColor: Colors.orange,
            ),
            const SizedBox(height: 16),

            // Moneyback (manual, hidden when split is active)
            if (!_enableSplit) ...[
              TextFormField(
                controller: _moneybackController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration:
                    const InputDecoration(labelText: 'Moneyback (Optional)'),
              ),
              const SizedBox(height: 16),
            ],

            // Remarks
            TextFormField(
              controller: _remarksController,
              maxLines: 3,
              decoration:
                  const InputDecoration(labelText: 'Remarks (Optional)'),
            ),
            const SizedBox(height: 16),

            // ----------------------------------------------------------------
            // Split Payment Section
            // ----------------------------------------------------------------
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header row with toggle
                    Row(
                      children: [
                        const Icon(Icons.people_outline),
                        const SizedBox(width: 8),
                        const Text(
                          'Split Payment',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        Switch(
                          value: _enableSplit,
                          onChanged: (v) {
                            setState(() {
                              _enableSplit = v;
                              if (!v) {
                                _selectedContacts.clear();
                                for (final c
                                    in _splitAmountControllers.values) {
                                  c.dispose();
                                }
                                _splitAmountControllers.clear();
                              }
                            });
                          },
                        ),
                      ],
                    ),

                    if (_enableSplit) ...[
                      const SizedBox(height: 12),

                      // Scan + Add buttons
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _isScanningBluetooth
                                ? null
                                : _scanForNearbyContacts,
                            icon: _isScanningBluetooth
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.bluetooth_searching),
                            label: Text(_isScanningBluetooth
                                ? 'Scanning…'
                                : 'Scan Nearby'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _showAddContactDialog,
                            icon: const Icon(Icons.person_add),
                            label: const Text('Add Contact'),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const ContactManagementScreen()),
                              );
                              await _loadContacts();
                            },
                            icon: const Icon(Icons.manage_accounts, size: 18),
                            label: const Text('Manage'),
                          ),
                        ],
                      ),

                      if (_selectedContacts.isEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          _contacts.isEmpty
                              ? 'No contacts yet — add some first.'
                              : 'Scan nearby or tap "Add Contact" to choose manually.',
                          style: TextStyle(
                              color: Colors.grey[600], fontSize: 13),
                        ),
                      ] else ...[
                        const SizedBox(height: 12),
                        // "Split equally" shortcut
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${_selectedContacts.length} contact${_selectedContacts.length > 1 ? 's' : ''}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w500),
                            ),
                            TextButton.icon(
                              onPressed: _recalculateEqualSplit,
                              icon: const Icon(Icons.auto_fix_high, size: 16),
                              label: const Text('Split equally'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),

                        // Per-contact rows with editable amounts
                        ..._selectedContacts.map((contact) {
                          final ctrl =
                              _splitAmountControllers[contact.id!];
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  child: Text(
                                    contact.name[0].toUpperCase(),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    contact.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextField(
                                    controller: ctrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    decoration: const InputDecoration(
                                      prefixText: '₹ ',
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 8),
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () =>
                                      _removeContactFromSplit(contact),
                                ),
                              ],
                            ),
                          );
                        }),

                        // Summary
                        const SizedBox(height: 8),
                        Builder(builder: (_) {
                          final total =
                              double.tryParse(_amountController.text) ?? 0;
                          final owed = _selectedContacts.fold(0.0, (s, c) =>
                              s +
                              (double.tryParse(
                                      _splitAmountControllers[c.id!]
                                              ?.text ??
                                          '') ??
                                  0.0));
                          final yourShare = total - owed;
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.blue.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              children: [
                                _SummaryRow(
                                    label: 'Your share',
                                    value: yourShare,
                                    color: Colors.blue),
                                const SizedBox(height: 4),
                                _SummaryRow(
                                    label: 'To get back',
                                    value: owed,
                                    color: Colors.green),
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _SummaryRow(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: Colors.grey[700], fontSize: 13)),
        Text(
          '₹${value.toStringAsFixed(2)}',
          style: TextStyle(
              fontWeight: FontWeight.bold, color: color, fontSize: 13),
        ),
      ],
    );
  }
}
