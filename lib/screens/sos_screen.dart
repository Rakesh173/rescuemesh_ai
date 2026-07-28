import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Emergency SOS broadcast.
///
/// Hold the button for 3 seconds to activate — prevents accidental
/// triggers. While active, the alert (with location) is rebroadcast
/// across the mesh and the reach counter updates.
class SosScreen extends StatefulWidget {
  const SosScreen({super.key});

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _holdController;

  @override
  void initState() {
    super.initState();
    _holdController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          HapticFeedback.heavyImpact();
          context.read<MeshService>().activateSos();
          _holdController.reset();
        }
      });
  }

  @override
  void dispose() {
    _holdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final textTheme = Theme.of(context).textTheme;
    final active = mesh.sosActive;

    return Scaffold(
      backgroundColor: active ? AppColors.emergencySoft : AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Emergency SOS'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Text(
                active
                    ? 'SOS is broadcasting'
                    : 'Hold the button for 3 seconds to broadcast an '
                        'emergency alert to every device on the mesh.',
                textAlign: TextAlign.center,
                style: textTheme.bodyLarge?.copyWith(
                  color: active ? AppColors.emergencyDark : AppColors.textSecondary,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                  height: 1.5,
                ),
              ),
              const Spacer(),
              // Hold-to-activate button with progress ring
              GestureDetector(
                onTapDown: active ? null : (_) => _holdController.forward(),
                onTapUp: active ? null : (_) => _holdController.reverse(),
                onTapCancel: active ? null : () => _holdController.reverse(),
                child: SizedBox(
                  width: 210,
                  height: 210,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedBuilder(
                        animation: _holdController,
                        builder: (_, _) => SizedBox(
                          width: 210,
                          height: 210,
                          child: CircularProgressIndicator(
                            value: active ? 1 : _holdController.value,
                            strokeWidth: 6,
                            color: AppColors.emergency,
                            backgroundColor:
                                AppColors.emergency.withValues(alpha: 0.15),
                          ),
                        ),
                      ),
                      Container(
                        width: 176,
                        height: 176,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.emergency,
                          shape: BoxShape.circle,
                          boxShadow: softShadowLg,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              active
                                  ? Icons.campaign_rounded
                                  : Icons.sos_rounded,
                              color: Colors.white,
                              size: 52,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              active ? 'ACTIVE' : 'HOLD',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                                letterSpacing: 2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              // Broadcast details
              if (active) ...[
                AppCard(
                  child: Column(
                    children: [
                      _InfoRow(
                        icon: Icons.devices_other_rounded,
                        label: 'Devices reached',
                        value: '${mesh.sosReachedDevices}',
                      ),
                      const Divider(height: 20),
                      _InfoRow(
                        icon: Icons.schedule_rounded,
                        label: 'Broadcasting since',
                        value: timeAgo(mesh.sosStartedAt!),
                      ),
                      if (mesh.shareLocationInSos) ...[
                        const Divider(height: 20),
                        _InfoRow(
                          icon: Icons.location_on_outlined,
                          label: 'GPS location',
                          value: mesh.sosLocation ?? 'Not available',
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => mesh.cancelSos(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    foregroundColor: AppColors.emergencyDark,
                    side: const BorderSide(color: AppColors.emergencyDark),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: const Text(
                    'I am safe — stop broadcast',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 15, color: AppColors.textTertiary),
                      const SizedBox(width: 5),
                      Text(
                        'GPS location is attached automatically — '
                        'works without internet',
                        style: textTheme.bodySmall
                            ?.copyWith(color: AppColors.textTertiary),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style:
                textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
          ),
        ),
        Text(
          value,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
