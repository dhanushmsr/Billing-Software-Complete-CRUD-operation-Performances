import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../../core/database/database_helper.dart';
import '../../../domain/models/category.dart';
import '../../../domain/models/product.dart';
import '../../../domain/models/stock_movement.dart';
import '../../../domain/repositories/i_catalog_repository.dart';

class SqliteCatalogRepository implements ICatalogRepository {
  final Database? _db;
  final _uuid = const Uuid();

  static final List<Category> _memCategories = [];
  static final List<Product> _memProducts = [];
  static final List<StockMovement> _memMovements = [];

  SqliteCatalogRepository([this._db]);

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
  Future<List<Category>> getCategories() async {
    final db = await _database;
    if (db == null) {
      return List.from(_memCategories)..sort((a, b) => a.name.compareTo(b.name));
    }
    try {
      final results = await db.query('categories', orderBy: 'name ASC');
      return results.map((m) => Category.fromMap(m)).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> saveCategory(Category category) async {
    _memCategories.removeWhere((c) => c.id == category.id);
    _memCategories.add(category);
    final db = await _database;
    if (db == null) return;
    try {
      await db.insert('categories', category.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  @override
  Future<void> deleteCategory(String id) async {
    _memCategories.removeWhere((c) => c.id == id);
    final db = await _database;
    if (db == null) return;
    try {
      await db.delete('categories', where: 'id = ?', whereArgs: [id]);
    } catch (_) {}
  }

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async {
    final db = await _database;
    if (db == null) {
      return _memProducts.where((p) {
        if (!p.isActive) return false;
        if (categoryId != null && categoryId.isNotEmpty && p.categoryId != categoryId) return false;
        if (query != null && query.trim().isNotEmpty) {
          final q = query.trim().toLowerCase();
          final matches = p.nameEn.toLowerCase().contains(q) ||
              p.nameSecondary.toLowerCase().contains(q) ||
              p.barcode == query.trim() ||
              p.sku.toLowerCase().contains(q);
          if (!matches) return false;
        }
        if (lowStockOnly == true && p.stockQuantity > p.minStockAlert) return false;
        return true;
      }).toList();
    }
    try {
      String whereClause = 'is_active = 1';
      final List<dynamic> whereArgs = [];

      if (categoryId != null && categoryId.isNotEmpty) {
        whereClause += ' AND category_id = ?';
        whereArgs.add(categoryId);
      }

      if (query != null && query.trim().isNotEmpty) {
        final q = '%${query.trim().toLowerCase()}%';
        whereClause += ' AND (LOWER(name_en) LIKE ? OR LOWER(name_secondary) LIKE ? OR barcode = ? OR sku LIKE ?)';
        whereArgs.addAll([q, q, query.trim(), q]);
      }

      if (lowStockOnly == true) {
        whereClause += ' AND stock_quantity <= min_stock_alert';
      }

      final results = await db.query(
        'products',
        where: whereClause,
        whereArgs: whereArgs,
        orderBy: 'name_en ASC',
      );

      return results.map((m) => Product.fromMap(m)).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<Product?> getProductById(String id) async {
    final db = await _database;
    if (db == null) {
      final matches = _memProducts.where((p) => p.id == id);
      return matches.isEmpty ? null : matches.first;
    }
    try {
      final results = await db.query('products', where: 'id = ?', whereArgs: [id], limit: 1);
      if (results.isEmpty) return null;
      return Product.fromMap(results.first);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Product?> getProductByBarcode(String barcode) async {
    final db = await _database;
    if (db == null) {
      final matches = _memProducts.where((p) => p.barcode == barcode && p.isActive);
      return matches.isEmpty ? null : matches.first;
    }
    try {
      final results = await db.query('products', where: 'barcode = ? AND is_active = 1', whereArgs: [barcode], limit: 1);
      if (results.isEmpty) return null;
      return Product.fromMap(results.first);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveProduct(Product product) async {
    _memProducts.removeWhere((p) => p.id == product.id);
    _memProducts.add(product);
    final db = await _database;
    if (db == null) return;
    try {
      final existing = await getProductById(product.id);
      await db.transaction((txn) async {
        await txn.insert('products', product.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);

        if (existing == null && product.stockQuantity != 0) {
          final movement = StockMovement(
            id: _uuid.v4(),
            productId: product.id,
            movementType: 'INITIAL',
            quantityChange: product.stockQuantity,
            quantityAfter: product.stockQuantity,
            notes: 'Initial stock on creation',
          );
          await txn.insert('stock_movements', movement.toMap());
        } else if (existing != null && existing.stockQuantity != product.stockQuantity) {
          final diff = product.stockQuantity - existing.stockQuantity;
          final movement = StockMovement(
            id: _uuid.v4(),
            productId: product.id,
            movementType: diff > 0 ? 'RESTOCK' : 'ADJUSTMENT',
            quantityChange: diff,
            quantityAfter: product.stockQuantity,
            notes: 'Product edit stock update',
          );
          await txn.insert('stock_movements', movement.toMap());
        }
      });
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  }) async {
    final existing = await getProducts();
    final bySku = {for (final p in existing) p.sku.toLowerCase(): p};
    int imported = 0;
    int updated = 0;
    int skipped = 0;

    for (final p in products) {
      final skuKey = p.sku.trim().toLowerCase();
      final match = skuKey.isNotEmpty ? bySku[skuKey] : null;
      if (match != null) {
        if (duplicateStrategy == 'skip') {
          skipped++;
          continue;
        } else if (duplicateStrategy == 'reject') {
          return {
            'success': false,
            'total_rows': products.length,
            'imported_count': 0,
            'updated_count': 0,
            'skipped_count': 0,
            'errors': [
              {'row': 0, 'field': 'sku', 'error': "SKU '${p.sku}' already exists"}
            ],
          };
        } else {
          if (!dryRun) {
            await saveProduct(p.copyWith(
              nameEn: p.nameEn,
              unitPriceCents: p.unitPriceCents,
              purchasePriceCents: p.purchasePriceCents,
              taxRateBasisPoints: p.taxRateBasisPoints,
              stockQuantity: p.stockQuantity,
              imageUrl: p.imageUrl.isNotEmpty ? p.imageUrl : match.imageUrl,
            ));
          }
          updated++;
        }
      } else {
        if (!dryRun) {
          final withId = p.id.isEmpty ? Product(
            id: _uuid.v4(),
            categoryId: p.categoryId,
            sku: p.sku,
            barcode: p.barcode,
            nameEn: p.nameEn,
            nameSecondary: p.nameSecondary,
            unit: p.unit,
            unitPriceCents: p.unitPriceCents,
            purchasePriceCents: p.purchasePriceCents,
            taxRateBasisPoints: p.taxRateBasisPoints,
            taxInclusive: p.taxInclusive,
            stockQuantity: p.stockQuantity,
            minStockAlert: p.minStockAlert,
            imageUrl: p.imageUrl,
          ) : p;
          await saveProduct(withId);
        }
        imported++;
      }
    }

    return {
      'success': true,
      'dry_run': dryRun,
      'total_rows': products.length,
      'imported_count': imported,
      'updated_count': updated,
      'skipped_count': skipped,
      'errors': [],
    };
  }

  @override
  Future<void> deleteProduct(String id) async {
    final idx = _memProducts.indexWhere((p) => p.id == id);
    if (idx != -1) {
      _memProducts[idx] = _memProducts[idx].copyWith(isActive: false);
    }
    final db = await _database;
    if (db == null) return;
    try {
      await db.update('products', {'is_active': 0, 'updated_at': DateTime.now().toIso8601String()},
          where: 'id = ?', whereArgs: [id]);
    } catch (_) {}
  }

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {
    final pIdx = _memProducts.indexWhere((p) => p.id == productId);
    if (pIdx != -1) {
      final newQty = _memProducts[pIdx].stockQuantity + quantityChange;
      _memProducts[pIdx] = _memProducts[pIdx].copyWith(stockQuantity: newQty);
      _memMovements.add(StockMovement(
        id: _uuid.v4(),
        productId: productId,
        movementType: movementType,
        quantityChange: quantityChange,
        quantityAfter: newQty,
        referenceId: referenceId,
        notes: notes,
      ));
    }
    final db = await _database;
    if (db == null) return;
    try {
      await db.transaction((txn) async {
        final res = await txn.query('products', where: 'id = ?', whereArgs: [productId], limit: 1);
        if (res.isEmpty) return;

        final currentStock = (res.first['stock_quantity'] as num).toInt();
        final newStock = currentStock + quantityChange;

        await txn.update(
          'products',
          {'stock_quantity': newStock, 'updated_at': DateTime.now().toIso8601String()},
          where: 'id = ?',
          whereArgs: [productId],
        );

        final movement = StockMovement(
          id: _uuid.v4(),
          productId: productId,
          movementType: movementType,
          quantityChange: quantityChange,
          quantityAfter: newStock,
          referenceId: referenceId,
          notes: notes,
        );

        await txn.insert('stock_movements', movement.toMap());
      });
    } catch (_) {}
  }

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async {
    final db = await _database;
    if (db == null) {
      return _memMovements.where((m) => m.productId == productId).toList();
    }
    try {
      final results = await db.query(
        'stock_movements',
        where: 'product_id = ?',
        whereArgs: [productId],
        orderBy: 'created_at DESC',
      );
      return results.map((m) => StockMovement.fromMap(m)).toList();
    } catch (_) {
      return _memMovements.where((m) => m.productId == productId).toList();
    }
  }

  @override
  Future<int> getLowStockCount() async {
    final db = await _database;
    if (db == null) {
      return _memProducts.where((p) => p.isActive && p.stockQuantity <= p.minStockAlert).length;
    }
    try {
      final res = await db.rawQuery(
        'SELECT COUNT(*) as count FROM products WHERE is_active = 1 AND stock_quantity <= min_stock_alert',
      );
      return Sqflite.firstIntValue(res) ?? 0;
    } catch (_) {
      return _memProducts.where((p) => p.isActive && p.stockQuantity <= p.minStockAlert).length;
    }
  }
}
