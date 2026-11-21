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

  SqliteCatalogRepository([this._db]);

  Future<Database> get _database async => _db ?? await DatabaseHelper.instance.database;

  @override
  Future<List<Category>> getCategories() async {
    final db = await _database;
    final results = await db.query('categories', orderBy: 'name ASC');
    return results.map((m) => Category.fromMap(m)).toList();
  }

  @override
  Future<void> saveCategory(Category category) async {
    final db = await _database;
    await db.insert('categories', category.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> deleteCategory(String id) async {
    final db = await _database;
    await db.delete('categories', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async {
    final db = await _database;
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
  }

  @override
  Future<Product?> getProductById(String id) async {
    final db = await _database;
    final results = await db.query('products', where: 'id = ?', whereArgs: [id], limit: 1);
    if (results.isEmpty) return null;
    return Product.fromMap(results.first);
  }

  @override
  Future<Product?> getProductByBarcode(String barcode) async {
    final db = await _database;
    final results = await db.query('products', where: 'barcode = ? AND is_active = 1', whereArgs: [barcode], limit: 1);
    if (results.isEmpty) return null;
    return Product.fromMap(results.first);
  }

  @override
  Future<void> saveProduct(Product product) async {
    final db = await _database;
    final existing = await getProductById(product.id);

    await db.transaction((txn) async {
      await txn.insert('products', product.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);

      // If new product with initial stock, log initial movement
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
  }

  @override
  Future<void> deleteProduct(String id) async {
    final db = await _database;
    // Soft delete to protect historical ledger integrity
    await db.update('products', {'is_active': 0, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {
    final db = await _database;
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
  }

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async {
    final db = await _database;
    final results = await db.query(
      'stock_movements',
      where: 'product_id = ?',
      whereArgs: [productId],
      orderBy: 'created_at DESC',
    );
    return results.map((m) => StockMovement.fromMap(m)).toList();
  }

  @override
  Future<int> getLowStockCount() async {
    final db = await _database;
    final res = await db.rawQuery(
      'SELECT COUNT(*) as count FROM products WHERE is_active = 1 AND stock_quantity <= min_stock_alert',
    );
    return Sqflite.firstIntValue(res) ?? 0;
  }
}
