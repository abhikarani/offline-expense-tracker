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
  bool _notificationGranted = false;
  bool _btScanGranted = false;
  bool _btConnectGranted = false;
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

  // Re-check when the user returns from the system settings page
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAll();
  }

  Future<void> _checkAll() async {
    setState(() => _checking = true);
    final notif = await PermissionService.isNotificationListenerEnabled();
    final btScan = await PermissionService.bluetoothScanStatus;
    final btConnect = await PermissionService.bluetoothConnectStatus;
    final loc = await PermissionService.locationStatus;
    setState(() {
      _notificationGranted = notif;
      _btScanGranted = btScan.isGranted;
      _btConnectGranted = btConnect.isGranted;
      _locationGranted = loc.isGranted;
      _checking = false;
    });
  }

  bool get _allGranted =>
      _notificationGranted && _btScanGranted && _btConnectGranted && _locationGranted;

  Future<void> _requestRuntimePermissions() async {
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
                'This app needs the following permissions to detect nearby contacts and parse bank notifications automatically.',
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
                        icon: Icons.notifications_active,
                        title: 'Notification Access',
                        description:
                            'Reads bank SMS/notification text to detect transactions automatically.',
                        granted: _notificationGranted,
                        isSpecial: true,
                        onGrant: () async {
                          await PermissionService.openNotificationListenerSettings();
                          // Status refreshes on app resume via didChangeAppLifecycleState
                        },
                      ),
                      const SizedBox(height: 12),
                      _PermissionTile(
                        icon: Icons.bluetooth_searching,
                        title: 'Nearby Devices (Bluetooth)',
                        description:
                            'Scans for nearby Bluetooth devices to identify who you were with when a payment happened.',
                        granted: _btScanGranted && _btConnectGranted,
                        onGrant: _requestRuntimePermissions,
                      ),
                      const SizedBox(height: 12),
                      _PermissionTile(
                        icon: Icons.location_on,
                        title: 'Location',
                        description:
                            'Required by Android for Bluetooth scanning (no GPS data is collected or stored).',
                        granted: _locationGranted,
                        onGrant: _requestRuntimePermissions,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _allGranted
                      ? () => Navigator.of(context).pop()
                      : null,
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
  final bool isSpecial;
  final VoidCallback onGrant;

  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.granted,
    required this.onGrant,
    this.isSpecial = false,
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
              color: (granted ? Colors.green : Colors.blue)
                  .withValues(alpha: 0.1),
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
                              horizontal: 12, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(isSpecial ? 'Open Settings' : 'Grant'),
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
