import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../database/database_helper.dart';
import '../providers/app_provider.dart';

class ToGetBackScreen extends StatefulWidget {
  const ToGetBackScreen({super.key});

  @override
  State<ToGetBackScreen> createState() => _ToGetBackScreenState();
}

class _ToGetBackScreenState extends State<ToGetBackScreen> {
  List<Map<String, dynamic>> _summary = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final rows = await DatabaseHelper.instance.getToGetBackByContact();
    setState(() {
      _summary = rows;
      _isLoading = false;
    });
  }

  double get _total => _summary.fold(
        0.0,
        (sum, row) => sum + ((row['totalOwed'] as num?)?.toDouble() ?? 0.0),
      );

  Future<void> _settle(Map<String, dynamic> row) async {
    final name = row['name'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Settle with $name?'),
        content: Text(
          'This removes all split records for $name and updates the affected transactions. '
          'Use this when $name has paid you back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Settle'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await DatabaseHelper.instance.settleContactSplits(row['id'] as int);
    // Also refresh the provider so home screen total updates on pop
    if (mounted) {
      context.read<AppProvider>().loadDashboardData();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(symbol: '₹');
    final dateFmt = DateFormat('MMM dd, yyyy');

    return Scaffold(
      appBar: AppBar(
        title: const Text('To Get Back'),
        centerTitle: false,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _summary.isEmpty
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle_outline,
                              size: 64, color: Colors.green),
                          SizedBox(height: 16),
                          Text(
                            'All settled up!',
                            style: TextStyle(fontSize: 18, color: Colors.grey),
                          ),
                        ],
                      ),
                    )
                  : CustomScrollView(
                      slivers: [
                        SliverToBoxAdapter(
                          child: _TotalHeader(total: _total, fmt: fmt),
                        ),
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, i) => _ContactTile(
                              row: _summary[i],
                              fmt: fmt,
                              dateFmt: dateFmt,
                              onSettle: () => _settle(_summary[i]),
                            ),
                            childCount: _summary.length,
                          ),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 24)),
                      ],
                    ),
            ),
    );
  }
}

class _TotalHeader extends StatelessWidget {
  final double total;
  final NumberFormat fmt;
  const _TotalHeader({required this.total, required this.fmt});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.orange[700]!, Colors.orange[400]!],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Total pending',
            style: TextStyle(color: Colors.white70, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            fmt.format(total),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

class _ContactTile extends StatefulWidget {
  final Map<String, dynamic> row;
  final NumberFormat fmt;
  final DateFormat dateFmt;
  final VoidCallback onSettle;

  const _ContactTile({
    required this.row,
    required this.fmt,
    required this.dateFmt,
    required this.onSettle,
  });

  @override
  State<_ContactTile> createState() => _ContactTileState();
}

class _ContactTileState extends State<_ContactTile> {
  List<Map<String, dynamic>> _txRows = [];
  bool _loaded = false;

  Future<void> _loadTransactions() async {
    if (_loaded) return;
    final rows = await DatabaseHelper.instance.getSplitTransactionsForContact(
      widget.row['id'] as int,
    );
    setState(() {
      _txRows = rows;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.row['name'] as String;
    final owed = (widget.row['totalOwed'] as num?)?.toDouble() ?? 0.0;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ExpansionTile(
        onExpansionChanged: (open) {
          if (open) _loadTransactions();
        },
        leading: CircleAvatar(
          backgroundColor: Colors.orange.withValues(alpha: 0.15),
          child: Text(
            name[0].toUpperCase(),
            style: const TextStyle(
                fontWeight: FontWeight.bold, color: Colors.orange),
          ),
        ),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
        trailing: Text(
          widget.fmt.format(owed),
          style: const TextStyle(
            color: Colors.orange,
            fontWeight: FontWeight.bold,
            fontSize: 15,
          ),
        ),
        children: [
          if (!_loaded)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            ..._txRows.map((tx) {
              final date = DateTime.parse(tx['date'] as String);
              final splitAmt = (tx['splitAmount'] as num?)?.toDouble() ?? 0.0;
              final totalAmt = (tx['amount'] as num?)?.toDouble() ?? 0.0;
              return ListTile(
                dense: true,
                leading: const Icon(Icons.receipt_long, size: 18),
                title: Text(tx['tag'] as String),
                subtitle: Text(widget.dateFmt.format(date)),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      widget.fmt.format(splitAmt),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    Text(
                      'of ${widget.fmt.format(totalAmt)}',
                      style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                    ),
                  ],
                ),
              );
            }),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FilledButton.tonal(
                    onPressed: widget.onSettle,
                    child: const Text('Mark as settled'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
