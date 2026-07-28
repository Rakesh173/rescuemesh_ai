import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// SQLite database for RescueMesh AI.
///
/// Stores conversations and messages so chat history and the DTN
/// (store-carry-forward) queue survive app restarts — messages written
/// while disconnected are still here to forward after a reboot.
class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const _version = 2;

  /// Opens the database. Pass a [factory] (e.g. sqflite_common_ffi) and
  /// [path] in tests; defaults to the device database directory.
  static Future<AppDatabase> open({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath =
        path ?? p.join(await f.getDatabasesPath(), 'rescuemesh.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _version,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE conversations(
              id TEXT PRIMARY KEY,
              peer_name TEXT NOT NULL,
              peer_role INTEGER NOT NULL,
              unread INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await db.execute('''
            CREATE TABLE messages(
              id TEXT PRIMARY KEY,
              conversation_id TEXT NOT NULL,
              text TEXT NOT NULL,
              is_me INTEGER NOT NULL,
              sender_name TEXT,
              priority INTEGER NOT NULL,
              status INTEGER NOT NULL,
              timestamp INTEGER NOT NULL,
              is_sos INTEGER NOT NULL DEFAULT 0,
              hops INTEGER NOT NULL DEFAULT 0,
              attachment_name TEXT,
              attachment_size INTEGER,
              attachment_path TEXT
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_messages_convo '
            'ON messages(conversation_id, timestamp)',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            // v2: file attachments
            await db.execute(
                'ALTER TABLE messages ADD COLUMN attachment_name TEXT');
            await db.execute(
                'ALTER TABLE messages ADD COLUMN attachment_size INTEGER');
            await db.execute(
                'ALTER TABLE messages ADD COLUMN attachment_path TEXT');
          }
        },
      ),
    );
    return AppDatabase._(db);
  }

  Future<void> close() => db.close();
}
