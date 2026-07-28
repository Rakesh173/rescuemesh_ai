import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/mesh_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'chat_detail_screen.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(Conversation convo) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    if (convo.peerName.toLowerCase().contains(q)) return true;
    return convo.messages.any((m) => m.text.toLowerCase().contains(q));
  }

  @override
  Widget build(BuildContext context) {
    final mesh = context.watch<MeshService>();
    final textTheme = Theme.of(context).textTheme;

    final conversations = [...mesh.conversations]..sort((a, b) {
        final at = a.lastMessage?.timestamp ?? DateTime(2000);
        final bt = b.lastMessage?.timestamp ?? DateTime(2000);
        return bt.compareTo(at);
      });
    final filtered = conversations.where(_matches).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Chats')),
      body: conversations.isEmpty
          ? const _EmptyChats()
          : Column(
              children: [
                // Search chats by name or message text.
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _query = v.trim()),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search chats…',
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
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? _NoMatch(query: _query)
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, i) {
                            final convo = filtered[i];
                            final last = convo.lastMessage;
                            return AppCard(
                              padding: const EdgeInsets.all(14),
                              onTap: () {
                                mesh.markRead(convo.id);
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ChatDetailScreen(
                                        conversationId: convo.id),
                                  ),
                                );
                              },
                              child: Row(
                                children: [
                                  RoleAvatar(role: convo.peerRole),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                convo.peerName,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                                style: textTheme.titleSmall
                                                    ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w700),
                                              ),
                                            ),
                                            if (last != null)
                                              Text(
                                                timeAgo(last.timestamp),
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                  color:
                                                      AppColors.textTertiary,
                                                  fontSize: 11,
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            if (last != null) ...[
                                              PriorityChip(
                                                  priority: last.priority,
                                                  compact: true),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  '${last.isMe ? 'You: ' : ''}'
                                                  '${last.text}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: textTheme.bodySmall
                                                      ?.copyWith(
                                                    color: AppColors
                                                        .textSecondary,
                                                  ),
                                                ),
                                              ),
                                            ] else
                                              Expanded(
                                                child: Text(
                                                  'Say hello on the mesh',
                                                  style: textTheme.bodySmall
                                                      ?.copyWith(
                                                    color: AppColors
                                                        .textTertiary,
                                                  ),
                                                ),
                                              ),
                                            if (convo.unreadCount > 0) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets
                                                    .symmetric(
                                                    horizontal: 7,
                                                    vertical: 2),
                                                decoration:
                                                    const BoxDecoration(
                                                  color: AppColors.emergency,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Text(
                                                  '${convo.unreadCount}',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 11,
                                                    fontWeight:
                                                        FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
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
              'No chats match "$query"',
              textAlign: TextAlign.center,
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.forum_outlined,
                size: 40, color: AppColors.textTertiary),
            const SizedBox(height: 14),
            Text(
              'No chats yet',
              style: textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              'Open the Mesh tab, scan for nearby devices and '
              'tap a person to start chatting.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium
                  ?.copyWith(color: AppColors.textSecondary, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
