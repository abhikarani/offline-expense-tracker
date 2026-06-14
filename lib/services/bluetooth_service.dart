import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../models/contact.dart';
import '../database/database_helper.dart';

/// Service for managing Bluetooth operations
/// 
/// Renamed to AppBluetoothService to avoid naming conflicts with flutter_blue_plus.BluetoothService
class AppBluetoothService {
  static final AppBluetoothService instance = AppBluetoothService._init();
  AppBluetoothService._init();

  bool _isScanning = false;
  List<BluetoothDevice> _discoveredDevices = [];
  final List<Contact> _nearbyContacts = [];

  bool get isScanning => _isScanning;
  List<BluetoothDevice> get discoveredDevices => _discoveredDevices;
  List<Contact> get nearbyContacts => _nearbyContacts;

  /// Check if Bluetooth is available and enabled
  Future<bool> isBluetoothAvailable() async {
    try {
      return await FlutterBluePlus.isAvailable == true;
    } catch (e) {
      return false;
    }
  }

  /// Request Bluetooth enable (opens system dialog)
  Future<bool> requestEnableBluetooth() async {
    try {
      if (await FlutterBluePlus.isSupported == false) {
        return false;
      }
      await FlutterBluePlus.turnOn();
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Start scanning for nearby Bluetooth devices
  Future<void> startScan() async {
    if (_isScanning) return;

    if (await FlutterBluePlus.isSupported == false) {
      throw Exception('Bluetooth is not supported');
    }

    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      throw Exception('Bluetooth is not enabled');
    }

    _isScanning = true;
    _discoveredDevices.clear();
    _nearbyContacts.clear();

    // Subscribe BEFORE startScan so no advertisements are missed
    final subscription = FlutterBluePlus.scanResults.listen((results) {
      for (final result in results) {
        if (!_discoveredDevices.any((d) => d.remoteId == result.device.remoteId)) {
          _discoveredDevices.add(result.device);
        }
      }
    });

    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));
    // Wait for the scan's timeout to elapse
    await Future.delayed(const Duration(seconds: 10));
    await subscription.cancel();
    if (_isScanning) {
      await FlutterBluePlus.stopScan();
      _isScanning = false;
    }

    // Resolve discovered devices → contacts AFTER the scan, fully awaited.
    // Two-pass matching:
    //  1. Exact MAC match (for contacts registered with a paired device).
    //  2. Device-name fallback: contact name appears in the BLE advertisement
    //     name or vice-versa. This handles modern phones that randomise their
    //     BLE MAC addresses, making exact MAC matching unreliable.
    final db = DatabaseHelper.instance;
    final allContacts = await db.getAllContacts();

    for (final device in List<BluetoothDevice>.from(_discoveredDevices)) {
      Contact? matched;

      // Pass 1 — exact MAC
      matched = await db.getContactByBluetoothMac(device.remoteId.toString());

      // Pass 2 — device name contains contact name (or vice-versa)
      if (matched == null) {
        final devName = device.platformName.trim().toLowerCase();
        if (devName.isNotEmpty) {
          for (final c in allContacts) {
            final cName = c.name.trim().toLowerCase();
            if (cName.isNotEmpty &&
                (devName.contains(cName) || cName.contains(devName))) {
              matched = c;
              break;
            }
          }
        }
      }

      if (matched != null && !_nearbyContacts.any((c) => c.id == matched!.id)) {
        _nearbyContacts.add(matched);
      }
    }
  }

  /// Stop scanning for Bluetooth devices
  Future<void> stopScan() async {
    if (!_isScanning) return;
    await FlutterBluePlus.stopScan();
    _isScanning = false;
  }

  /// Get paired Bluetooth devices
  Future<List<BluetoothDevice>> getPairedDevices() async {
    try {
      return await FlutterBluePlus.bondedDevices;
    } catch (e) {
      return [];
    }
  }

  /// Returns true if Bluetooth is both supported and currently on
  Future<bool> isBluetoothReady() async {
    try {
      if (await FlutterBluePlus.isSupported == false) return false;
      final state = await FlutterBluePlus.adapterState.first;
      return state == BluetoothAdapterState.on;
    } catch (e) {
      return false;
    }
  }

  /// Get nearby contacts (contacts whose Bluetooth devices are detected)
  List<Contact> getNearbyContacts() {
    return List.from(_nearbyContacts);
  }

  /// Clear discovered devices and nearby contacts
  void clearScanResults() {
    _discoveredDevices.clear();
    _nearbyContacts.clear();
  }
}
