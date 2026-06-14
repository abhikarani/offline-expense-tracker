# Permissions

The app requires four permissions. Three are standard Android runtime permissions; one is a special system-level access grant.

---

## Permission summary

| Permission | Android name | Type | Required for |
|---|---|---|---|
| Notification Access | `BIND_NOTIFICATION_LISTENER_SERVICE` | Special / system settings | Reading bank notification text |
| Bluetooth Scan | `BLUETOOTH_SCAN` | Runtime (Android 12+) | BLE scanning for nearby contacts |
| Bluetooth Connect | `BLUETOOTH_CONNECT` | Runtime (Android 12+) | Accessing paired device names |
| Location | `ACCESS_FINE_LOCATION` | Runtime | BLE scanning (Android < 12 requirement) |

Legacy Bluetooth permissions (`BLUETOOTH`, `BLUETOOTH_ADMIN`) are also declared in the manifest for compatibility with Android < 12. These are granted automatically at install time on older versions.

---

## AndroidManifest.xml declarations

```xml
<!-- Notification listener (system-level special permission) -->
<uses-permission android:name="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE" />

<!-- Bluetooth (legacy — auto-granted on Android < 12) -->
<uses-permission android:name="android.permission.BLUETOOTH" />
<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" />

<!-- Bluetooth (runtime — must be requested on Android 12+) -->
<uses-permission android:name="android.permission.BLUETOOTH_SCAN" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />

<!-- Location (required for BLE scanning on Android < 12) -->
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
```

The `NotificationListenerService` is declared in the manifest with the system permission:

```xml
<service
    android:name=".NotificationListener"
    android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"
    android:exported="false">
    <intent-filter>
        <action android:name="android.service.notification.NotificationListenerService" />
    </intent-filter>
</service>
```

---

## Permissions screen (first-launch flow)

**File**: `lib/screens/permissions_screen.dart`

Shown at startup if any permission is not yet granted. The `InitialScreen` checks all four before routing to home or setup:

```dart
final notifGranted = await PermissionService.isNotificationListenerEnabled();
final runtimeGranted = await PermissionService.areRuntimePermissionsGranted();
if (!notifGranted || !runtimeGranted) {
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const PermissionsScreen()),
  );
}
```

The screen uses `WidgetsBindingObserver.didChangeAppLifecycleState` to automatically re-check all permissions when the user returns from the system Settings page (for Notification Access):

```dart
@override
void didChangeAppLifecycleState(AppLifecycleState state) {
  if (state == AppLifecycleState.resumed) _checkAll();
}
```

---

## Permission Service (`lib/services/permission_service.dart`)

Thin wrapper around `permission_handler` and the `MethodChannel`.

```dart
class PermissionService {
  static const _channel = MethodChannel('expense_tracker/notifications');

  static Future<bool> isNotificationListenerEnabled() async { ... }
  static Future<void> openNotificationListenerSettings() async { ... }
  static Future<bool> areRuntimePermissionsGranted() async { ... }
  static Future<void> requestAll() async { ... }
}
```

### `isNotificationListenerEnabled()`

Calls the Kotlin side via MethodChannel:

```kotlin
"isNotificationListenerEnabled" -> {
    val enabled = NotificationManagerCompat
        .getEnabledListenerPackages(this)
        .contains(packageName)
    result.success(enabled)
}
```

`NotificationManagerCompat.getEnabledListenerPackages()` returns the set of packages that have been granted notification listener access by the user in system settings.

### `openNotificationListenerSettings()`

```kotlin
"openNotificationListenerSettings" -> {
    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
    result.success(null)
}
```

Opens the system screen at `android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS`. The user must manually toggle the app's entry in that list. There is no programmatic way to grant this permission — it always requires a user action in system settings.

### `requestAll()`

Uses `permission_handler` to request the three runtime permissions in a single system dialog:

```dart
await [
  Permission.bluetoothScan,
  Permission.bluetoothConnect,
  Permission.location,
].request();
```

---

## Permission details

### Notification Access

- **What it enables**: The `NotificationListenerService` receives callbacks for every notification posted on the device.
- **Why the app needs it**: Bank apps post transaction alerts as notifications. The service reads `android.text` from the notification extras to extract transaction details.
- **How to grant**: Settings → Apps → Special app access → Notification access → enable "expense_tracker"
- **What happens without it**: The `NotificationListenerService` is not called; transactions must be entered manually.
- **Background behaviour**: Even when the app is killed, Android restarts the service. Notification access is granted to the service, not to the app — so transactions are recorded natively even when the Flutter engine is not running.

### Bluetooth Scan (`BLUETOOTH_SCAN`)

- **What it enables**: The app can perform BLE advertisement scans with `FlutterBluePlus.startScan()`.
- **Why the app needs it**: Detecting nearby registered contacts by their BLE advertisement.
- **Android version note**: Required as a runtime permission on Android 12 (API 31)+. On Android < 12, `ACCESS_FINE_LOCATION` covers this.
- **What happens without it**: BLE scanning throws an exception; auto-split is skipped silently. Transactions are recorded without split information.

### Bluetooth Connect (`BLUETOOTH_CONNECT`)

- **What it enables**: Reading paired device names and accessing bonded device information.
- **Why the app needs it**: The Contact Management screen lists paired devices to help the user associate contacts with their known devices.
- **Android version note**: Runtime permission on Android 12+.
- **What happens without it**: Paired device list in Contact Management is empty; BLE scan results may show devices without platform names.

### Location (`ACCESS_FINE_LOCATION`)

- **What it enables**: BLE scanning on Android versions below 12.
- **Why the app needs it**: Android treated BLE scanning as a location-revealing capability and required `ACCESS_FINE_LOCATION` for `startScan()` on Android 6–11. On Android 12+, `BLUETOOTH_SCAN` replaces this requirement.
- **Privacy note**: The app does not use GPS or any other location API. No location data is collected, stored, or transmitted. The location permission is purely a gating requirement imposed by the Android platform on BLE scanning.
- **What happens without it**: BLE scanning fails on Android < 12; auto-split is skipped.

---

## Graceful degradation

All permission-dependent features degrade silently:

| Permission missing | Behaviour |
|---|---|
| Notification Access | No auto-recording; manual entry still works |
| Bluetooth Scan | No auto-split detection; manual split still works |
| Bluetooth Connect | No paired device listing in Contact Management |
| Location | No BLE scan on Android < 12 |

The user can skip the permissions screen at launch and use the app in a reduced-capability mode. The permissions screen can be reached again by force-quitting and reopening the app (it appears on every launch where a permission is missing).
