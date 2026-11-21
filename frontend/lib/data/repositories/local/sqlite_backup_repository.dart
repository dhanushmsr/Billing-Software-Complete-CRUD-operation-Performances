import 'dart:convert';
import 'dart:io';
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../domain/models/business_profile.dart';
import '../../../domain/models/category.dart';
import '../../../domain/models/invoice.dart';
import '../../../domain/models/invoice_item.dart';
import '../../../domain/models/local_backup.dart';
import '../../../domain/models/product.dart';
import '../../../domain/models/stock_movement.dart';
import '../../../domain/repositories/i_backup_repository.dart';

class SqliteBackupRepository implements IBackupRepository {
  final Database? _db;

  SqliteBackupRepository([this._db]);

  Future<Database> get _database async => _db ?? await DatabaseHelper.instance.database;

  @override
  Future<LocalBackup> exportBackup() async {
    final db = await _database;

    // 1. Business Profile
    BusinessProfile? profile;
    final profRows = await db.query('business_profile', limit: 1);
    if (profRows.isNotEmpty) {
      profile = BusinessProfile.fromMap(profRows.first);
    }

    // 2. Categories
    final catRows = await db.query('categories');
    final categories = catRows.map((c) => Category.fromMap(c)).toList();

    // 3. Products
    final prodRows = await db.query('products');
    final products = prodRows.map((p) => Product.fromMap(p)).toList();

    // 4. Invoices
    final invRows = await db.query('invoices');
    final invoices = invRows.map((i) => Invoice.fromMap(i)).toList();

    // 5. Invoice Items
    final itemRows = await db.query('invoice_items');
    final items = itemRows.map((it) => InvoiceItem.fromMap(it)).toList();

    // 6. Stock Movements
    final movRows = await db.query('stock_movements');
    final movements = movRows.map((m) => StockMovement.fromMap(m)).toList();

    final backup = LocalBackup(
      exportVersion: '1.0.0',
      exportedAt: DateTime.now(),
      businessProfile: profile,
      categories: categories,
      products: products,
      invoices: invoices,
      invoiceItems: items,
      stockMovements: movements,
    );

    return backup;
  }

  @override
  Future<void> restoreBackup(LocalBackup backup) async {
    final db = await _database;

    await db.transaction((txn) async {
      // Clear current data in reverse dependency order
      await txn.delete('stock_movements');
      await txn.delete('invoice_items');
      await txn.delete('invoices');
      await txn.delete('products');
      await txn.delete('categories');
      await txn.delete('business_profile');

      // 1. Restore Business Profile
      if (backup.businessProfile != null) {
        await txn.insert('business_profile', backup.businessProfile!.toMap());
      }

      // 2. Restore Categories
      for (final cat in backup.categories) {
        await txn.insert('categories', cat.toMap());
      }

      // 3. Restore Products
      for (final prod in backup.products) {
        await txn.insert('products', prod.toMap());
      }

      // 4. Restore Invoices
      for (final inv in backup.invoices) {
        await txn.insert('invoices', inv.toMap());
      }

      // 5. Restore Invoice Items
      for (final item in backup.invoiceItems) {
        await txn.insert('invoice_items', item.toMap());
      }

      // 6. Restore Stock Movements
      for (final mov in backup.stockMovements) {
        await txn.insert('stock_movements', mov.toMap());
      }
    });
  }

  @override
  Future<String> exportToFile(String targetFilePath) async {
    final backup = await exportBackup();
    final jsonString = jsonEncode(backup.toMap());
    final file = File(targetFilePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonString, flush: true);
    return file.path;
  }

  @override
  Future<void> restoreFromFile(String sourceFilePath) async {
    final file = File(sourceFilePath);
    if (!await file.exists()) {
      throw FileNotFoundException('Backup file not found at $sourceFilePath');
    }

    final content = await file.readAsString();
    final Map<String, dynamic> data = jsonDecode(content);
    final backup = LocalBackup.fromMap(data);
    await restoreBackup(backup);
  }
}

class FileNotFoundException implements Exception {
  final String message;
  FileNotFoundException(this.message);

  @override
  String toString() => message;
}
