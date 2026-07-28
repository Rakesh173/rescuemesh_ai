import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// AI-assigned message priority (Intelligent Communication Module).
enum MessagePriority {
  critical('P1', 'Critical', AppColors.p1Critical),
  high('P2', 'High', AppColors.p2High),
  medium('P3', 'Medium', AppColors.p3Medium),
  low('P4', 'Low', AppColors.p4Low);

  const MessagePriority(this.code, this.label, this.color);

  final String code;
  final String label;
  final Color color;
}

/// Delivery lifecycle of a message travelling through the mesh,
/// including Delay Tolerant Networking (store-carry-forward) states.
enum DeliveryStatus {
  pending('Pending', Icons.schedule_rounded, AppColors.textTertiary),
  stored('Stored (DTN)', Icons.inventory_2_outlined, AppColors.p2High),
  relaying('Relaying', Icons.swap_calls_rounded, AppColors.info),
  delivered('Delivered', Icons.done_all_rounded, AppColors.success);

  const DeliveryStatus(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

/// Role a device plays inside the mesh.
///
/// Users choose Victim or Rescuer. There is no selectable "relay" role:
/// EVERY device running the app relays messages automatically (that's
/// what makes the mesh grow with each install). [relay] is kept only as
/// an internal wire-format role for protocol acknowledgements.
enum DeviceRole {
  victim('Victim', Icons.person_rounded, AppColors.emergency),
  rescuer('Rescuer', Icons.health_and_safety_rounded, AppColors.mesh),
  relay('Relay Node', Icons.cell_tower_rounded, AppColors.info);

  /// Roles a user can pick during registration.
  static const List<DeviceRole> selectable = [victim, rescuer];

  const DeviceRole(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;
}

/// Transport used for a mesh link.
enum MeshTransport {
  bluetooth('Bluetooth Mesh', Icons.bluetooth_rounded),
  wifiDirect('Wi-Fi Direct', Icons.wifi_tethering_rounded);

  const MeshTransport(this.label, this.icon);

  final String label;
  final IconData icon;
}

class MeshDevice {
  MeshDevice({
    required this.id,
    required this.name,
    required this.role,
    required this.transport,
    required this.signalStrength, // 0.0 – 1.0
    required this.hops,
    this.isOnline = true,
  }) : discoveredAt = DateTime.now();

  final String id;
  final String name;
  final DeviceRole role;
  final MeshTransport transport;
  final double signalStrength;
  final int hops;
  final bool isOnline;
  final DateTime discoveredAt;
}

class MeshMessage {
  MeshMessage({
    required this.id,
    required this.text,
    required this.isMe,
    required this.priority,
    required this.status,
    required this.timestamp,
    this.senderName,
    this.isSos = false,
    this.hops = 0,
    this.attachmentName,
    this.attachmentSize,
    this.attachmentPath,
  });

  final String id;
  final String text;
  final bool isMe;
  final MessagePriority priority;
  final DeliveryStatus status;
  final DateTime timestamp;
  final String? senderName;
  final bool isSos;
  final int hops;

  /// File attachment (image, PDF, …). [attachmentPath] is the local file:
  /// set immediately for the sender, filled in on the receiving side once
  /// the file payload finishes streaming in.
  final String? attachmentName;
  final int? attachmentSize;
  final String? attachmentPath;

  bool get hasAttachment => attachmentName != null;

  bool get attachmentIsImage {
    final name = attachmentName;
    if (name == null) return false;
    final ext = name.split('.').last.toLowerCase();
    return const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp'}
        .contains(ext);
  }

  MeshMessage copyWith({
    DeliveryStatus? status,
    int? hops,
    String? attachmentPath,
  }) =>
      MeshMessage(
        id: id,
        text: text,
        isMe: isMe,
        priority: priority,
        status: status ?? this.status,
        timestamp: timestamp,
        senderName: senderName,
        isSos: isSos,
        hops: hops ?? this.hops,
        attachmentName: attachmentName,
        attachmentSize: attachmentSize,
        attachmentPath: attachmentPath ?? this.attachmentPath,
      );
}

class Conversation {
  Conversation({
    required this.id,
    required this.peerName,
    required this.peerRole,
    required this.messages,
    this.unreadCount = 0,
  });

  final String id;
  final String peerName;
  final DeviceRole peerRole;
  final List<MeshMessage> messages;
  int unreadCount;

  MeshMessage? get lastMessage =>
      messages.isEmpty ? null : messages.last;

  /// Highest (most urgent) priority among unread incoming messages.
  MessagePriority get topPriority {
    var top = MessagePriority.low;
    for (final m in messages) {
      if (m.priority.index < top.index) top = m.priority;
    }
    return top;
  }
}

class UserProfile {
  UserProfile({
    required this.name,
    required this.role,
    this.emergencyContact = '',
    this.bloodGroup = 'O+',
  });

  String name;
  DeviceRole role;
  String emergencyContact;
  String bloodGroup;
}
