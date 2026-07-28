import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'chat_detail_screen.dart';

/// Nearby devices discovered on the mesh. Search by name, tap to chat.
class MeshScreen extends StatefulWidget {
  const MeshScreen({super.key});

  @override
  State<MeshScreen> createState() => _MeshScreenState();
}

class _MeshScreenState extends State<MeshScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openChat(BuildContext context, MeshDevice device) {
    final mesh = context.read<MeshService>();
    final conversationId = mesh.openConversationWith(device);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatDetailScreen(conversationId: conversationId),
      ),
    );
  }

  Future<void> _startScan(BuildContext context) async {
    final ok = await context.read<MeshService>().startScan();
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enable Bluetooth or Wi-Fi Direct in Settings to scan',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final textTheme = Theme.of(context).textTheme;

    final devices = [...mesh.devices]
      ..sort((a, b) => b.signalStrength.compareTo(a.signalStrength));
    final filtered = _query.isEmpty
        ? devices
        : devices
            .where((d) =>
                d.name.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mesh Network'),
        actions: [
          TextButton.icon(
            onPressed: mesh.isScanning
                ? mesh.stopScan
                : () => _startScan(context),
            icon: mesh.isScanning
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mesh,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, size: 18),
            style: TextButton.styleFrom(foregroundColor: AppColors.mesh),
            label: Text(mesh.isScanning ? 'Scanning…' : 'Scan'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          // Search nearby devices by name.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v.trim()),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search nearby devices…',
                prefixIcon: const Icon(Icons.search_rounded,
                    color: AppColors.textTertiary),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded,
                            size: 18, color: AppColors.textTertiary),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
            ),
          ),
          Expanded(
            child: devices.isEmpty
                ? _EmptyState(
                    scanning: mesh.isScanning,
                    onScan: () => _startScan(context),
                  )
                : filtered.isEmpty
                    ? _NoMatch(query: _query)
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Text(
                              '${filtered.length} of ${devices.length} '
                              'devices in range · tap a device to chat',
                              style: textTheme.bodySmall
                                  ?.copyWith(color: AppColors.textSecondary),
                            ),
                          ),
                          ...filtered.map((d) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _DeviceTile(
                                  device: d,
                                  onTap: () => _openChat(context, d),
                                ),
                              )),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device, required this.onTap});

  final MeshDevice device;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AppCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Row(
        children: [
          RoleAvatar(role: device.role, radius: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.name,
                  style: textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Icon(device.transport.icon,
                        size: 13, color: AppColors.textSecondary),
                    const SizedBox(width: 4),
                    Text(
                      '${device.transport.label} · '
                      '${device.hops} ${device.hops == 1 ? 'hop' : 'hops'}',
                      style: textTheme.bodySmall
                          ?.copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SignalBars(strength: device.signalStrength),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    device.role.label,
                    style: textTheme.bodySmall?.copyWith(
                      color: device.role.color,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.chat_bubble_outline_rounded,
                      size: 13, color: AppColors.textTertiary),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NoMatch extends StatelessWidget {
  const _NoMatch({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.search_off_rounded,
                size: 40, color: AppColors.textTertiary),
            const SizedBox(height: 14),
            Text(
              'No device named "$query"',
              textAlign: TextAlign.center,
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'They may be out of range or not on the mesh yet.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.scanning, required this.onScan});

  final bool scanning;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: const BoxDecoration(
                color: AppColors.meshSoft,
                shape: BoxShape.circle,
              ),
              child: scanning
                  ? const Padding(
                      padding: EdgeInsets.all(30),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: AppColors.mesh,
                      ),
                    )
                  : const Icon(Icons.hub_outlined,
                      size: 38, color: AppColors.mesh),
            ),
            const SizedBox(height: 22),
            Text(
              scanning ? 'Scanning for devices…' : 'No devices found yet',
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              scanning
                  ? 'Looking for nearby phones over Bluetooth or '
                      'Wi-Fi Direct — no network needed.'
                  : 'Start a scan to discover nearby phones and build '
                      'the mesh network.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textSecondary, height: 1.5),
            ),
            if (!scanning) ...[
              const SizedBox(height: 24),
              SizedBox(
                width: 180,
                child: ElevatedButton(
                  onPressed: onScan,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.mesh,
                  ),
                  child: const Text('Start scanning'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
