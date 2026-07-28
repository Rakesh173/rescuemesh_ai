import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../mesh/nearby_transport.dart';
import '../models/models.dart';
import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          // Profile card — tap to edit.
          AppCard(
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => const _EditProfileDialog(),
            ),
            child: Row(
              children: [
                RoleAvatar(role: mesh.profile.role, radius: 26),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mesh.profile.name,
                        style: textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        mesh.profile.emergencyContact.isEmpty
                            ? mesh.profile.role.label
                            : '${mesh.profile.role.label} · '
                                'ICE ${mesh.profile.emergencyContact}',
                        style: textTheme.bodySmall
                            ?.copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.edit_outlined,
                    size: 20, color: AppColors.textTertiary),
              ],
            ),
          ),
          const SizedBox(height: 24),

          const SectionHeader(title: 'Mesh communication'),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SettingSwitch(
                  icon: Icons.bluetooth_rounded,
                  title: 'Bluetooth',
                  subtitle: 'Discovers and links nearby phones, low power',
                  value: mesh.bluetoothMeshEnabled,
                  onChanged: (v) => mesh
                      .updateSetting(() => mesh.bluetoothMeshEnabled = v),
                ),
                const Divider(indent: 56),
                _SettingSwitch(
                  icon: Icons.wifi_tethering_rounded,
                  title: 'Wi-Fi Direct',
                  subtitle: 'Phone-to-phone Wi-Fi, no router — used '
                      'automatically when both sides support it',
                  value: mesh.wifiDirectEnabled,
                  onChanged: (v) =>
                      mesh.updateSetting(() => mesh.wifiDirectEnabled = v),
                ),
                const Divider(indent: 56),
                _SettingSwitch(
                  icon: Icons.science_outlined,
                  title: 'Demo mode',
                  subtitle: 'Simulated peers — turn off on real devices',
                  value: mesh.simulationMode,
                  onChanged: (v) async {
                    final outcome = await mesh.setSimulationMode(v);
                    if (outcome == PermissionOutcome.granted ||
                        !context.mounted) {
                      return;
                    }
                    final permanent =
                        outcome == PermissionOutcome.permanentlyDenied;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          permanent
                              ? 'Permissions were denied earlier — enable '
                                  'them in system settings'
                              : 'Nearby-device permissions are needed '
                                  'for the real mesh',
                        ),
                        action: permanent
                            ? SnackBarAction(
                                label: 'Open settings',
                                onPressed: openAppSettings,
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          const SectionHeader(title: 'Intelligent features'),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _SettingSwitch(
                  icon: Icons.psychology_alt_outlined,
                  title: 'AI message prioritization',
                  subtitle: 'Model: ${mesh.classifierName}',
                  value: mesh.aiPrioritizationEnabled,
                  onChanged: (v) => mesh
                      .updateSetting(() => mesh.aiPrioritizationEnabled = v),
                ),
                const Divider(indent: 56),
                _SettingSwitch(
                  icon: Icons.inventory_2_outlined,
                  title: 'Store-carry-forward (DTN)',
                  subtitle: 'Hold messages until a route appears',
                  value: mesh.dtnEnabled,
                  onChanged: (v) =>
                      mesh.updateSetting(() => mesh.dtnEnabled = v),
                ),
                const Divider(indent: 56),
                _SettingSwitch(
                  icon: Icons.location_on_outlined,
                  title: 'Attach location to SOS',
                  subtitle: 'GPS coordinates in emergency broadcasts — '
                      'GPS works without internet',
                  value: mesh.shareLocationInSos,
                  onChanged: (v) =>
                      mesh.updateSetting(() => mesh.shareLocationInSos = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          const SectionHeader(title: 'About'),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded,
                      color: AppColors.textSecondary),
                  title: Text('End-to-end encryption',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  trailing: Text(
                    'Enabled',
                    style: textTheme.bodySmall?.copyWith(
                        color: AppColors.success,
                        fontWeight: FontWeight.w700),
                  ),
                ),
                const Divider(indent: 56),
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded,
                      color: AppColors.textSecondary),
                  title: Text('Version',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  trailing: Text(
                    '0.1.0',
                    style: textTheme.bodySmall
                        ?.copyWith(color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pop-up card for editing the mesh profile (name, role, ICE contact).
class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog();

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _contactController;
  late DeviceRole _role;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    final profile = context.read<MeshService>().profile;
    _nameController = TextEditingController(text: profile.name);
    _contactController =
        TextEditingController(text: profile.emergencyContact);
    _role = profile.role == DeviceRole.rescuer
        ? DeviceRole.rescuer
        : DeviceRole.victim;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final mesh = context.read<MeshService>();
    final navigator = Navigator.of(context);
    await mesh.updateProfile(
      name: _nameController.text.trim(),
      role: _role,
      emergencyContact: _contactController.text.trim(),
    );
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        'Edit profile',
        style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                hintText: 'Full name',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Please enter your name'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _contactController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                hintText: 'Emergency contact (optional)',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'I am a',
              style:
                  textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Row(
              children: DeviceRole.selectable.map((role) {
                final selected = role == _role;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _role = role),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: selected
                            ? role.color.withValues(alpha: 0.10)
                            : AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? role.color : AppColors.divider,
                          width: selected ? 1.6 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(role.icon,
                              color: selected
                                  ? role.color
                                  : AppColors.textSecondary,
                              size: 20),
                          const SizedBox(height: 4),
                          Text(
                            role.label,
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? role.color
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.emergency,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SwitchListTile(
      secondary: Icon(icon, color: AppColors.textSecondary),
      title: Text(
        title,
        style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        subtitle,
        style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}
