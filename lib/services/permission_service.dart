import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class PermissionService {
  static const _channel = MethodChannel('expense_tracker/notifications');

  /// Whether the NotificationListenerService is enabled in system settings.
  /// This is a special Android permission — cannot be granted programmatically.
  static Future<bool> isNotificationListenerEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isNotificationListenerEnabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system Notification Access settings page.
  static Future<void> openNotificationListenerSettings() async {
    try {
      await _channel.invokeMethod('openNotificationListenerSettings');
    } catch (_) {}
  }

  static Future<PermissionStatus> get bluetoothScanStatus =>
      Permission.bluetoothScan.status;

  static Future<PermissionStatus> get bluetoothConnectStatus =>
      Permission.bluetoothConnect.status;

  static Future<PermissionStatus> get locationStatus =>
      Permission.location.status;

  /// Returns true only when all three runtime permissions are granted.
  static Future<bool> areRuntimePermissionsGranted() async {
    final results = await Future.wait([
      Permission.bluetoothScan.isGranted,
      Permission.bluetoothConnect.isGranted,
      Permission.location.isGranted,
    ]);
    return results.every((granted) => granted);
  }

  /// Request all runtime permissions at once.
  static Future<void> requestAll() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();
  }
}
