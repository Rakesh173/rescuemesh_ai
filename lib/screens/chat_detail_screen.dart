import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/location_service.dart';
import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class ChatDetailScreen extends StatefulWidget {
  const ChatDetailScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  int _lastMessageCount = -1;

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    context.read<MeshService>().sendMessage(widget.conversationId, text);
    _controller.clear();
    _scrollToBottom();
  }

  /// Pick a file (PDF, image, …) and send it over the mesh.
  Future<void> _pickAndSendFile() async {
    final result = await FilePicker.pickFiles();
    if (result == null || !mounted) return;
    final file = result.files.single;
    final path = file.path;
    if (path == null) return;
    if (file.size > 50 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('File too large — the limit is 50 MB')),
      );
      return;
    }
    context.read<MeshService>().sendFileMessage(
          widget.conversationId,
          path,
          file.name,
          file.size,
        );
    _scrollToBottom();
  }

  /// Share the current GPS position as a message (works offline).
  Future<void> _sendLocation() async {
    final coordinates = await LocationService.currentCoordinates();
    if (!mounted) return;
    if (coordinates == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Location unavailable — check GPS and permission'),
        ),
      );
      return;
    }
    context
        .read<MeshService>()
        .sendMessage(widget.conversationId, 'My location: $coordinates');
    _scrollToBottom();
  }

  // The list is reversed, so offset 0 is the newest message.
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Auto-scroll on new messages: always for our own sends; for incoming
  /// messages only when already near the bottom — never yank the user
  /// away while they are reading older history.
  void _handleNewMessages(MeshService mesh, Conversation convo) {
    final count = convo.messages.length;
    if (count == _lastMessageCount) return;
    final grew = _lastMessageCount != -1 && count > _lastMessageCount;
    _lastMessageCount = count;
    if (!grew) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      mesh.markRead(widget.conversationId); // read as it arrives
      if (!_scrollController.hasClients) return;
      final nearBottom = _scrollController.offset < 150;
      final newestIsMine =
          convo.messages.isNotEmpty && convo.messages.last.isMe;
      if (nearBottom || newestIsMine) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final convo = mesh.conversationById(widget.conversationId);
    final textTheme = Theme.of(context).textTheme;
    _handleNewMessages(mesh, convo);

    // Peer is reachable when a device with this chat's node id (or the
    // same advertised name, for demo peers) is currently connected.
    final peerOnline = mesh.devices.any(
        (d) => d.id == widget.conversationId || d.name == convo.peerName);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            RoleAvatar(role: convo.peerRole, radius: 18),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  convo.peerName,
                  style: textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: peerOnline
                            ? AppColors.success
                            : AppColors.textTertiary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      peerOnline
                          ? 'Connected via mesh'
                          : 'Out of range · messages will be stored',
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        actions: [
          // Reload: force a fresh radio cycle to re-link both phones.
          mesh.isScanning
              ? const Padding(
                  padding: EdgeInsets.only(right: 18),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mesh,
                    ),
                  ),
                )
              : IconButton(
                  tooltip: 'Reconnect',
                  icon: const Icon(Icons.sync_rounded),
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content:
                            Text('Reconnecting to nearby devices…'),
                      ),
                    );
                    mesh.reconnect();
                  },
                ),
        ],
      ),
      body: Column(
        children: [
          // Offline banner — reminds evaluators this works with no internet.
          Container(
            width: double.infinity,
            color: AppColors.meshSoft,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.wifi_off_rounded,
                    size: 13, color: AppColors.mesh),
                const SizedBox(width: 6),
                Text(
                  'Offline — messages travel over the mesh network',
                  style: textTheme.bodySmall?.copyWith(
                    color: AppColors.mesh,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              // Reversed: opens pinned to the newest message, and stays
              // pinned as messages stream in.
              reverse: true,
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              itemCount: convo.messages.length,
              itemBuilder: (context, i) => _MessageBubble(
                message: convo.messages[convo.messages.length - 1 - i],
                conversationId: widget.conversationId,
              ),
            ),
          ),
          _InputBar(
            controller: _controller,
            onSend: _send,
            onSendLocation: _sendLocation,
            onSendFile: _pickAndSendFile,
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.conversationId});

  final MeshMessage message;
  final String conversationId;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isMe = message.isMe;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.76,
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: BoxDecoration(
          color: isMe ? AppColors.emergency : AppColors.surface,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
          boxShadow: isMe ? null : softShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.hasAttachment)
              _AttachmentView(message: message, conversationId: conversationId)
            else
              Text(
                message.text,
                style: textTheme.bodyMedium?.copyWith(
                  color: isMe ? Colors.white : AppColors.textPrimary,
                  height: 1.4,
                ),
              ),
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PriorityChip(priority: message.priority, compact: true),
                const SizedBox(width: 8),
                Text(
                  timeAgo(message.timestamp),
                  style: TextStyle(
                    fontSize: 10,
                    color: isMe
                        ? Colors.white.withValues(alpha: 0.8)
                        : AppColors.textTertiary,
                  ),
                ),
                if (isMe) ...[
                  const SizedBox(width: 8),
                  Icon(
                    message.status.icon,
                    size: 13,
                    color: message.status == DeliveryStatus.delivered
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.7),
                  ),
                ],
              ],
            ),
            if (isMe && message.status != DeliveryStatus.delivered) ...[
              const SizedBox(height: 3),
              Text(
                message.status.label,
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ] else if (isMe && message.hops > 0) ...[
              const SizedBox(height: 3),
              Text(
                'Delivered via ${message.hops} hops',
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Attachment inside a message bubble: image thumbnail or a file card.
/// Tapping opens the file once it has fully arrived.
class _AttachmentView extends StatelessWidget {
  const _AttachmentView({required this.message, required this.conversationId});

  final MeshMessage message;
  final String conversationId;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isMe = message.isMe;
    final path = message.attachmentPath;
    final received = path != null && File(path).existsSync();
    final foreground = isMe ? Colors.white : AppColors.textPrimary;
    final secondary =
        isMe ? Colors.white.withValues(alpha: 0.8) : AppColors.textSecondary;

    Widget content;
    if (received && message.attachmentIsImage) {
      // Thumbnail decoded at reduced resolution to keep scrolling smooth.
      content = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(
          File(path),
          width: 220,
          fit: BoxFit.cover,
          cacheWidth: 500,
          errorBuilder: (_, _, _) =>
              Icon(Icons.broken_image_outlined, color: secondary, size: 40),
        ),
      );
    } else {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: (isMe ? Colors.white : AppColors.emergency)
                  .withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              received || isMe
                  ? (message.attachmentName!.toLowerCase().endsWith('.pdf')
                      ? Icons.picture_as_pdf_rounded
                      : Icons.insert_drive_file_rounded)
                  : Icons.downloading_rounded,
              size: 20,
              color: isMe ? Colors.white : AppColors.emergency,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message.attachmentName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  received || isMe
                      ? formatFileSize(message.attachmentSize ?? 0)
                      : 'Receiving… ${formatFileSize(message.attachmentSize ?? 0)}',
                  style: TextStyle(fontSize: 11, color: secondary),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return InkWell(
      onTap: () async {
        if (path != null && File(path).existsSync()) {
          await OpenFilex.open(path);
        } else if (!message.isMe) {
          // Actively ask the sender to re-offer the file.
          context
              .read<MeshService>()
              .requestFileAgain(conversationId, message.id);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Requested the file again from the sender')),
          );
        }
      },
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.onSend,
    required this.onSendLocation,
    required this.onSendFile,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final VoidCallback onSendLocation;
  final VoidCallback onSendFile;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: const Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: onSendFile,
              tooltip: 'Attach file',
              icon: const Icon(Icons.attach_file_rounded,
                  color: AppColors.textSecondary),
            ),
            IconButton(
              onPressed: onSendLocation,
              tooltip: 'Share location',
              icon: const Icon(Icons.location_on_outlined,
                  color: AppColors.textSecondary),
            ),
            Expanded(
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'Type a message…',
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  fillColor: AppColors.surfaceAlt,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: (_) => onSend(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: onSend,
              style: IconButton.styleFrom(
                backgroundColor: AppColors.emergency,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.send_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
