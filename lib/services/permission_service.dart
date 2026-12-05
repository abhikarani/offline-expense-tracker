import 'package:permission_handler/permission_handler.dart';

class PermissionService {
  static Future<PermissionStatus> get bluetoothStatus =>
      Permission.bluetooth.status;

  static Future<PermissionStatus> get locationStatus =>
      Permission.locationWhenInUse.status;

  /// Returns true only when both Bluetooth and Location are granted.
  static Future<bool> arePermissionsGranted() async {
    final results = await Future.wait([
      Permission.bluetooth.isGranted,
      Permission.locationWhenInUse.isGranted,
    ]);
    return results.every((granted) => granted);
  }

  /// Request Bluetooth and Location permissions.
  static Future<void> requestAll() async {
    await [
      Permission.bluetooth,
      Permission.locationWhenInUse,
    ].request();
  }
}
