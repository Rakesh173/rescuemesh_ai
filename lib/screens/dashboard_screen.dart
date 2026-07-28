import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'chat_detail_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final textTheme = Theme.of(context).textTheme;

    // Most urgent recent conversations first.
    final recent = [...mesh.conversations]
      ..sort((a, b) => a.topPriority.index.compareTo(b.topPriority.index));

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            // Header
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hello, ${mesh.profile.name.split(' ').first}',
                        style: textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        mesh.profile.role.label,
                        style: textTheme.bodyMedium
                            ?.copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                RoleAvatar(role: mesh.profile.role),
              ],
            ),
            const SizedBox(height: 20),

            // Mesh status card
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: mesh.meshActive
                              ? AppColors.success
                              : AppColors.textTertiary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        mesh.meshActive
                            ? 'Mesh network active'
                            : 'Mesh network idle',
                        style: textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      if (mesh.isScanning)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.mesh,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    mesh.meshActive
                        ? '${mesh.onlineDeviceCount} devices connected nearby'
                        : 'Scan to discover nearby devices',
                    style: textTheme.bodyMedium
                        ?.copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _TransportChip(
                        icon: Icons.bluetooth_rounded,
                        label: 'Bluetooth Mesh',
                        enabled: mesh.bluetoothMeshEnabled,
                      ),
                      const SizedBox(width: 8),
                      _TransportChip(
                        icon: Icons.wifi_tethering_rounded,
                        label: 'Wi-Fi Direct',
                        enabled: mesh.wifiDirectEnabled,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Stats — IntrinsicHeight + stretch keeps all three tiles
            // the same height even when a label wraps to two lines.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StatTile(
                    value: '${mesh.onlineDeviceCount}',
                    label: 'Nearby devices',
                    icon: Icons.devices_other_rounded,
                    color: AppColors.mesh,
                  ),
                  const SizedBox(width: 12),
                  StatTile(
                    value: '${mesh.deliveredTodayCount}',
                    label: 'Delivered',
                    icon: Icons.done_all_rounded,
                    color: AppColors.success,
                  ),
                  const SizedBox(width: 12),
                  StatTile(
                    value: '${mesh.pendingDtnCount}',
                    label: 'DTN queue',
                    icon: Icons.inventory_2_outlined,
                    color: AppColors.p2High,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Priority messages
            SectionHeader(
              title: 'Priority messages',
              action: Text(
                'AI sorted',
                style: textTheme.bodySmall?.copyWith(
                  color: AppColors.textTertiary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ...recent.map((convo) {
              final last = convo.lastMessage;
              if (last == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AppCard(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            ChatDetailScreen(conversationId: convo.id),
                      ),
                    );
                  },
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      RoleAvatar(role: convo.peerRole, radius: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    convo.peerName,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                                PriorityChip(
                                  priority: convo.topPriority,
                                  compact: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              last.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                  color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _TransportChip extends StatelessWidget {
  const _TransportChip({
    required this.icon,
    required this.label,
    required this.enabled,
  });

  final IconData icon;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? AppColors.mesh : AppColors.textTertiary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: enabled ? AppColors.meshSoft : AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
