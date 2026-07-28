import 'package:sqflite/sqflite.dart';

import '../models/models.dart';
import 'app_database.dart';

/// Read/write access to conversations and messages in SQLite.
class MessageRepository {
  MessageRepository(this._db);

  final AppDatabase _db;

  Database get _sql => _db.db;

  // -------------------------------------------------------------- loading

  Future<List<Conversation>> loadConversations() async {
    final convoRows = await _sql.query('conversations');
    final messageRows =
        await _sql.query('messages', orderBy: 'timestamp ASC');

    final byConvo = <String, List<MeshMessage>>{};
    for (final row in messageRows) {
      byConvo
          .putIfAbsent(row['conversation_id'] as String, () => [])
          .add(_messageFromRow(row));
    }

    return convoRows.map((row) {
      final id = row['id'] as String;
      return Conversation(
        id: id,
        peerName: row['peer_name'] as String,
        peerRole: DeviceRole.values[row['peer_role'] as int],
        unreadCount: row['unread'] as int,
        messages: byConvo[id] ?? [],
      );
    }).toList();
  }

  /// Outbound messages still waiting in the DTN queue (not delivered),
  /// with their conversation id so they can be re-sent after a restart.
  Future<List<(String, MeshMessage)>> pendingMessages() async {
    final rows = await _sql.query(
      'messages',
      where: 'is_me = 1 AND status != ?',
      whereArgs: [DeliveryStatus.delivered.index],
      orderBy: 'priority ASC, timestamp ASC', // urgent first
    );
    return rows
        .map((r) => (r['conversation_id'] as String, _messageFromRow(r)))
        .toList();
  }

  // -------------------------------------------------------------- writing

  Future<void> upsertConversation(Conversation convo) async {
    await _sql.insert(
      'conversations',
      {
        'id': convo.id,
        'peer_name': convo.peerName,
        'peer_role': convo.peerRole.index,
        'unread': convo.unreadCount,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> insertMessage(String conversationId, MeshMessage m) async {
    await _sql.insert(
      'messages',
      {
        'id': m.id,
        'conversation_id': conversationId,
        'text': m.text,
        'is_me': m.isMe ? 1 : 0,
        'sender_name': m.senderName,
        'priority': m.priority.index,
        'status': m.status.index,
        'timestamp': m.timestamp.millisecondsSinceEpoch,
        'is_sos': m.isSos ? 1 : 0,
        'hops': m.hops,
        'attachment_name': m.attachmentName,
        'attachment_size': m.attachmentSize,
        'attachment_path': m.attachmentPath,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateAttachmentPath(String messageId, String path) async {
    await _sql.update(
      'messages',
      {'attachment_path': path},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> updateMessageStatus(
    String messageId,
    DeliveryStatus status, {
    int? hops,
  }) async {
    await _sql.update(
      'messages',
      {
        'status': status.index,
        'hops': ?hops,
      },
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  /// Removes conversations and all their messages (demo-data purge).
  Future<void> deleteConversations(List<String> ids) async {
    if (ids.isEmpty) return;
    final marks = List.filled(ids.length, '?').join(',');
    await _sql.delete('messages',
        where: 'conversation_id IN ($marks)', whereArgs: ids);
    await _sql.delete('conversations',
        where: 'id IN ($marks)', whereArgs: ids);
  }

  Future<void> setUnread(String conversationId, int count) async {
    await _sql.update(
      'conversations',
      {'unread': count},
      where: 'id = ?',
      whereArgs: [conversationId],
    );
  }

  // -------------------------------------------------------------- mapping

  MeshMessage _messageFromRow(Map<String, Object?> row) => MeshMessage(
        id: row['id'] as String,
        text: row['text'] as String,
        isMe: (row['is_me'] as int) == 1,
        senderName: row['sender_name'] as String?,
        priority: MessagePriority.values[row['priority'] as int],
        status: DeliveryStatus.values[row['status'] as int],
        timestamp:
            DateTime.fromMillisecondsSinceEpoch(row['timestamp'] as int),
        isSos: (row['is_sos'] as int) == 1,
        hops: row['hops'] as int,
        attachmentName: row['attachment_name'] as String?,
        attachmentSize: row['attachment_size'] as int?,
        attachmentPath: row['attachment_path'] as String?,
      );
}
