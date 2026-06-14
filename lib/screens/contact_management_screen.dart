import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../models/contact.dart';
import '../database/database_helper.dart';
import '../services/bluetooth_service.dart';

/// Screen for managing contacts for split payments
class ContactManagementScreen extends StatefulWidget {
  const ContactManagementScreen({super.key});

  @override
  State<ContactManagementScreen> createState() => _ContactManagementScreenState();
}

class _ContactManagementScreenState extends State<ContactManagementScreen> {
  final DatabaseHelper _db = DatabaseHelper.instance;
  final AppBluetoothService _bluetoothService = AppBluetoothService.instance;
  
  List<Contact> _contacts = [];
  List<BluetoothDevice> _pairedDevices = [];
  bool _isLoading = true;
  bool _isScanning = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    
    try {
      final contacts = await _db.getAllContacts();
      final pairedDevices = await _bluetoothService.getPairedDevices();
      
      setState(() {
        _contacts = contacts;
        _pairedDevices = pairedDevices;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading data: $e')),
        );
      }
    }
  }

  Future<void> _showAddContactDialog({Contact? contact}) async {
    final nameController = TextEditingController(text: contact?.name ?? '');
    BluetoothDevice? selectedDevice;

    if (contact?.bluetoothMac != null) {
      selectedDevice = _pairedDevices.firstWhere(
        (d) => d.remoteId.toString() == contact!.bluetoothMac,
        orElse: () => _pairedDevices.isNotEmpty ? _pairedDevices.first : BluetoothDevice(
          remoteId: DeviceIdentifier(contact!.bluetoothMac!),
        ),
      );
    }

    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(contact == null ? 'Add Contact' : 'Edit Contact'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Name *',
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Bluetooth Device (Optional)'),
              const SizedBox(height: 8),
              if (_pairedDevices.isEmpty)
                const Text(
                  'No paired devices found. Pair devices in Bluetooth settings first.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                )
              else
                DropdownButtonFormField<BluetoothDevice>(
                  value: selectedDevice,
                  hint: const Text('Select paired device'),
                  items: _pairedDevices
                      .map((device) => DropdownMenuItem(
                            value: device,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(device.platformName ?? 'Unknown Device'),
                                Text(
                                  device.remoteId.toString(),
                                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                  onChanged: (device) => setDialogState(() => selectedDevice = device),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.bluetooth),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                if (nameController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Please enter a name')),
                  );
                  return;
                }

                try {
                  if (contact == null) {
                    await _db.addContact(
                      name: nameController.text.trim(),
                      bluetoothMac: selectedDevice?.remoteId.toString(),
                    );
                  } else {
                    await _db.updateContact(
                      contact.copyWith(
                        name: nameController.text.trim(),
                        bluetoothMac: selectedDevice?.remoteId.toString(),
                      ),
                    );
                  }
                  if (mounted) {
                    Navigator.pop(context);
                    await _loadData();
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Error: $e')),
                    );
                  }
                }
              },
              child: Text(contact == null ? 'Add' : 'Update'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteContact(Contact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Contact'),
        content: Text('Are you sure you want to delete ${contact.name}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await _db.deleteContact(contact.id!);
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${contact.name} deleted')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e')),
          );
        }
      }
    }
  }

  Future<void> _startBluetoothScan() async {
    final isAvailable = await _bluetoothService.isBluetoothAvailable();
    if (!isAvailable) {
      final shouldEnable = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Bluetooth Not Enabled'),
          content: const Text('Bluetooth is required to scan for nearby contacts. Enable Bluetooth?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable'),
            ),
          ],
        ),
      );

      if (shouldEnable == true) {
        final enabled = await _bluetoothService.requestEnableBluetooth();
        if (!enabled) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Failed to enable Bluetooth')),
            );
          }
          return;
        }
      } else {
        return;
      }
    }

    setState(() => _isScanning = true);
    
    try {
      await _bluetoothService.startScan();
      
      // Show nearby contacts dialog
      if (mounted) {
        await showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Nearby Contacts'),
            content: const Text('Scanning for nearby contacts...'),
            actions: [
              TextButton(
                onPressed: () {
                  _bluetoothService.stopScan();
                  Navigator.pop(context);
                },
                child: const Text('Stop'),
              ),
            ],
          ),
        );
      }
      
      await _bluetoothService.stopScan();
      final nearbyContacts = _bluetoothService.getNearbyContacts();
      
      if (mounted) {
        if (nearbyContacts.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No nearby contacts found')),
          );
        } else {
          final names = nearbyContacts.map((c) => c.name).join(', ');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Found: $names')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error scanning: $e')),
        );
      }
    } finally {
      setState(() => _isScanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Contacts'),
        actions: [
          IconButton(
            icon: const Icon(Icons.bluetooth_searching),
            onPressed: _isScanning ? null : _startBluetoothScan,
            tooltip: 'Scan for nearby contacts',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _contacts.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.person_outline, size: 64, color: Colors.grey),
                      const SizedBox(height: 16),
                      const Text(
                        'No contacts yet',
                        style: TextStyle(fontSize: 18, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Add contacts to split payments with',
                        style: TextStyle(color: Colors.grey),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _contacts.length,
                  padding: const EdgeInsets.all(16),
                  itemBuilder: (context, index) {
                    final contact = _contacts[index];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Text(contact.name[0].toUpperCase()),
                        ),
                        title: Text(contact.name),
                        subtitle: contact.bluetoothMac != null
                            ? Text('Bluetooth: ${contact.bluetoothMac}')
                            : const Text('No Bluetooth device'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit),
                              onPressed: () => _showAddContactDialog(contact: contact),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete),
                              color: Colors.red,
                              onPressed: () => _deleteContact(contact),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddContactDialog(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
