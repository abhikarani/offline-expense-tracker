import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/permission_service.dart';

class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen>
    with WidgetsBindingObserver {
  bool _btGranted = false;
  bool _locationGranted = false;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkAll();
    }
  }

  Future<void> _checkAll() async {
    setState(() => _checking = true);
    final bt = await PermissionService.bluetoothStatus;
    final loc = await PermissionService.locationStatus;
    setState(() {
      _btGranted = bt.isGranted;
      _locationGranted = loc.isGranted;
      _checking = false;
    });
  }

  bool get _allGranted => _btGranted && _locationGranted;

  Future<void> _requestPermissions() async {
    await PermissionService.requestAll();
    await _checkAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              const Icon(Icons.security, size: 48, color: Colors.blue),
              const SizedBox(height: 16),
              const Text(
                'Permissions needed',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                'This app needs the following permissions to detect nearby contacts and auto-split payments.',
                style: TextStyle(fontSize: 14, color: Colors.grey[600]),
              ),
              const SizedBox(height: 32),
              if (_checking)
                const Center(child: CircularProgressIndicator())
              else
                Expanded(
                  child: ListView(
                    children: [
                      _PermissionTile(
                        icon: Icons.bluetooth_searching,
                        title: 'Bluetooth',
                        description:
                            'Scans for nearby Bluetooth devices to identify who you were with when a payment happened, enabling automatic split payment detection.',
                        granted: _btGranted,
                        onGrant: _requestPermissions,
                      ),
                      const SizedBox(height: 12),
                      _PermissionTile(
                        icon: Icons.location_on,
                        title: 'Location (When in Use)',
                        description:
                            'Required by iOS for Bluetooth scanning on older devices. No GPS data is collected or stored.',
                        granted: _locationGranted,
                        onGrant: _requestPermissions,
                      ),
                      const SizedBox(height: 20),
                      const _InfoCard(
                        text:
                            'On iOS, bank transaction auto-detection works by parsing SMS or notification text you paste into the app. '
                            'Use the "Parse SMS" button on the home screen after copying a bank message.',
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _allGranted ? () => Navigator.of(context).pop() : null,
                  child: const Text('Continue'),
                ),
              ),
              if (!_allGranted) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      'Skip for now (some features will not work)',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final bool granted;
  final VoidCallback onGrant;

  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.granted,
    required this.onGrant,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(
          color: granted ? Colors.green : Colors.grey[300]!,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(12),
        color: granted
            ? Colors.green.withValues(alpha: 0.05)
            : Colors.grey.withValues(alpha: 0.03),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (granted ? Colors.green : Colors.blue).withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 22,
              color: granted ? Colors.green : Colors.blue,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (granted)
                      const Icon(Icons.check_circle, color: Colors.green, size: 18)
                    else
                      TextButton(
                        onPressed: onGrant,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Grant'),
                      ),
                  ],
                ),
                Text(
                  description,
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String text;
  const _InfoCard({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blue.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: Colors.blue, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
