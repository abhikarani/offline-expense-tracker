/// Represents a contact for split payments
class Contact {
  final int? id;
  final String name;
  final String? bluetoothMac; // Bluetooth MAC address for detection
  final DateTime createdAt;

  Contact({
    this.id,
    required this.name,
    this.bluetoothMac,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'bluetoothMac': bluetoothMac,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory Contact.fromMap(Map<String, dynamic> map) {
    return Contact(
      id: map['id'] as int?,
      name: map['name'] as String,
      bluetoothMac: map['bluetoothMac'] as String?,
      createdAt: DateTime.parse(map['createdAt'] as String),
    );
  }

  Contact copyWith({
    int? id,
    String? name,
    String? bluetoothMac,
    DateTime? createdAt,
  }) {
    return Contact(
      id: id ?? this.id,
      name: name ?? this.name,
      bluetoothMac: bluetoothMac ?? this.bluetoothMac,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
