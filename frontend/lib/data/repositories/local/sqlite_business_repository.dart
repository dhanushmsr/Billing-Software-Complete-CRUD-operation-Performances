import '../../../services/web_kv_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../domain/models/business_profile.dart';
import '../../../domain/repositories/i_business_repository.dart';

class SqliteBusinessRepository implements IBusinessRepository {
  final Database? _db;
  static final Map<String, String> _memoryMetadata = {};
  static BusinessProfile? _memoryProfile;

  SqliteBusinessRepository([this._db]);

  Future<Database?> get _database async {
    if (kIsWeb) return null;
    if (_db != null) return _db!;
    try {
      return await DatabaseHelper.instance.database;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<BusinessProfile?> getProfile() async {
    final db = await _database;
    if (db == null) return _memoryProfile;
    try {
      final results = await db.query('business_profile', limit: 1);
      if (results.isEmpty) return null;
      return BusinessProfile.fromMap(results.first);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    _memoryProfile = profile;
    final db = await _database;
    if (db == null) return;
    try {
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
    } catch (_) {}
  }

  @override
  Future<bool> hasCompletedSetup() async {
    final profile = await getProfile();
    return profile != null && profile.name.trim().isNotEmpty;
  }

  @override
  Future<String?> getSystemMetadata(String key) async {
    final db = await _database;
    if (db == null) {
      return _memoryMetadata[key] ?? readWebKv('ub_meta_$key');
    }
    try {
      final results = await db.query(
        'system_metadata',
        where: 'key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (results.isEmpty) return null;
      return results.first['value'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    _memoryMetadata[key] = value;
    final db = await _database;
    if (db == null) {
      writeWebKv('ub_meta_$key', value);
      return;
    }
    try {
      await db.insert(
        'system_metadata',
        {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }
}
