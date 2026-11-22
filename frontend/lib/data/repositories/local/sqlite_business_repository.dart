import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../domain/models/business_profile.dart';
import '../../../domain/repositories/i_business_repository.dart';

class SqliteBusinessRepository implements IBusinessRepository {
  final Database? _db;

  SqliteBusinessRepository([this._db]);

  Future<Database> get _database async {
    if (_db != null) return _db!;
    return await DatabaseHelper.instance.database;
  }

  @override
  Future<BusinessProfile?> getProfile() async {
    final db = await _database;
    final results = await db.query('business_profile', limit: 1);
    if (results.isEmpty) return null;
    return BusinessProfile.fromMap(results.first);
  }

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    final db = await _database;
    final results = await db.query('business_profile', limit: 1);
    if (results.isEmpty) {
      await db.insert('business_profile', profile.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    } else {
      await db.update(
        'business_profile',
        profile.toMap(),
        where: 'id = ?',
        whereArgs: [profile.id],
      );
    }
  }

  @override
  Future<bool> hasCompletedSetup() async {
    final profile = await getProfile();
    return profile != null && profile.name.trim().isNotEmpty;
  }

  @override
  Future<String?> getSystemMetadata(String key) async {
    final db = await _database;
    final results = await db.query(
      'system_metadata',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (results.isEmpty) return null;
    return results.first['value'] as String?;
  }

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    final db = await _database;
    await db.insert(
      'system_metadata',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
