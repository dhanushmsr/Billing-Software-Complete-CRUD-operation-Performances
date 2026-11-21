import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../../core/database/database_helper.dart';
import '../../../domain/models/invoice.dart';
import '../../../domain/models/invoice_item.dart';
import '../../../domain/models/stock_movement.dart';
import '../../../domain/repositories/i_invoice_repository.dart';

class SqliteInvoiceRepository implements IInvoiceRepository {
  final Database? _db;
  final _uuid = const Uuid();

  SqliteInvoiceRepository([this._db]);

  Future<Database> get _database async => _db ?? await DatabaseHelper.instance.database;

  @override
  Future<String> generateNextInvoiceNumber() async {
    final db = await _database;
    final now = DateTime.now();
    final prefix = 'INV-${DateFormat('yyyyMM').format(now)}-';

    final res = await db.rawQuery(
      "SELECT invoice_number FROM invoices WHERE invoice_number LIKE ? ORDER BY invoice_number DESC LIMIT 1",
      ['$prefix%'],
    );

    if (res.isEmpty) {
      return '${prefix}0001';
    }

    final lastNum = res.first['invoice_number'] as String;
    final suffixStr = lastNum.substring(prefix.length);
    final lastSeq = int.tryParse(suffixStr) ?? 0;
    final nextSeq = (lastSeq + 1).toString().padLeft(4, '0');
    return '$prefix$nextSeq';
  }

  @override
  Future<Invoice> createInvoice({
    required Invoice invoice,
    required List<InvoiceItem> items,
  }) async {
    final db = await _database;

    return await db.transaction<Invoice>((txn) async {
      // 1. Insert Invoice
      await txn.insert('invoices', invoice.toMap(), conflictAlgorithm: ConflictAlgorithm.fail);

      // 2. Insert items and decrement stock
      for (final item in items) {
        await txn.insert('invoice_items', item.toMap());

        if (item.productId.isNotEmpty) {
          final pRes = await txn.query('products', where: 'id = ?', whereArgs: [item.productId], limit: 1);
          if (pRes.isNotEmpty) {
            final currentStock = (pRes.first['stock_quantity'] as num).toInt();
            final newStock = currentStock - item.quantity;

            await txn.update(
              'products',
              {'stock_quantity': newStock, 'updated_at': DateTime.now().toIso8601String()},
              where: 'id = ?',
              whereArgs: [item.productId],
            );

            final movement = StockMovement(
              id: _uuid.v4(),
              productId: item.productId,
              movementType: 'SALE',
              quantityChange: -item.quantity,
              quantityAfter: newStock,
              referenceId: invoice.id,
              notes: 'Sold on ${invoice.invoiceNumber}',
            );
            await txn.insert('stock_movements', movement.toMap());
          }
        }
      }

      return invoice.copyWith(items: items);
    });
  }

  @override
  Future<List<Invoice>> getInvoices({
    String? query,
    DateTime? startDate,
    DateTime? endDate,
    int limit = 100,
    int offset = 0,
  }) async {
    final db = await _database;
    String whereClause = '1 = 1';
    final List<dynamic> whereArgs = [];

    if (query != null && query.trim().isNotEmpty) {
      final q = '%${query.trim().toLowerCase()}%';
      whereClause += ' AND (LOWER(invoice_number) LIKE ? OR customer_phone LIKE ? OR LOWER(customer_name) LIKE ?)';
      whereArgs.addAll([q, q, q]);
    }

    if (startDate != null) {
      whereClause += ' AND invoice_date >= ?';
      whereArgs.add(startDate.toIso8601String());
    }

    if (endDate != null) {
      whereClause += ' AND invoice_date <= ?';
      whereArgs.add(endDate.toIso8601String());
    }

    final invoiceRows = await db.query(
      'invoices',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'invoice_date DESC',
      limit: limit,
      offset: offset,
    );

    final List<Invoice> result = [];
    for (final row in invoiceRows) {
      final invId = row['id'] as String;
      final itemRows = await db.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invId]);
      final items = itemRows.map((it) => InvoiceItem.fromMap(it)).toList();
      result.add(Invoice.fromMap(row, items: items));
    }

    return result;
  }

  @override
  Future<Invoice?> getInvoiceById(String id) async {
    final db = await _database;
    final res = await db.query('invoices', where: 'id = ?', whereArgs: [id], limit: 1);
    if (res.isEmpty) return null;

    final itemRows = await db.query('invoice_items', where: 'invoice_id = ?', whereArgs: [id]);
    final items = itemRows.map((it) => InvoiceItem.fromMap(it)).toList();
    return Invoice.fromMap(res.first, items: items);
  }

  @override
  Future<Invoice?> getInvoiceByNumber(String invoiceNumber) async {
    final db = await _database;
    final res = await db.query('invoices', where: 'invoice_number = ?', whereArgs: [invoiceNumber], limit: 1);
    if (res.isEmpty) return null;

    final id = res.first['id'] as String;
    final itemRows = await db.query('invoice_items', where: 'invoice_id = ?', whereArgs: [id]);
    final items = itemRows.map((it) => InvoiceItem.fromMap(it)).toList();
    return Invoice.fromMap(res.first, items: items);
  }

  @override
  Future<void> processReturn({
    required String invoiceId,
    required List<InvoiceItem> returnedItems,
    String notes = '',
  }) async {
    final db = await _database;
    await db.transaction((txn) async {
      for (final item in returnedItems) {
        if (item.productId.isNotEmpty && item.quantity > 0) {
          final pRes = await txn.query('products', where: 'id = ?', whereArgs: [item.productId], limit: 1);
          if (pRes.isNotEmpty) {
            final currentStock = (pRes.first['stock_quantity'] as num).toInt();
            final newStock = currentStock + item.quantity;

            await txn.update(
              'products',
              {'stock_quantity': newStock, 'updated_at': DateTime.now().toIso8601String()},
              where: 'id = ?',
              whereArgs: [item.productId],
            );

            final movement = StockMovement(
              id: _uuid.v4(),
              productId: item.productId,
              movementType: 'RETURN',
              quantityChange: item.quantity,
              quantityAfter: newStock,
              referenceId: invoiceId,
              notes: notes.isNotEmpty ? notes : 'Item return on bill',
            );
            await txn.insert('stock_movements', movement.toMap());
          }
        }
      }

      await txn.update(
        'invoices',
        {
          'status': 'RETURNED',
          'notes': notes,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [invoiceId],
      );
    });
  }

  @override
  Future<void> cancelInvoice({
    required String invoiceId,
    String reason = '',
  }) async {
    final db = await _database;
    await db.transaction((txn) async {
      final invRes = await txn.query('invoices', where: 'id = ?', whereArgs: [invoiceId], limit: 1);
      if (invRes.isEmpty) return;

      final itemRows = await txn.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invoiceId]);
      for (final itemRow in itemRows) {
        final pId = itemRow['product_id'] as String?;
        final qty = (itemRow['quantity'] as num).toInt();

        if (pId != null && pId.isNotEmpty) {
          final pRes = await txn.query('products', where: 'id = ?', whereArgs: [pId], limit: 1);
          if (pRes.isNotEmpty) {
            final currentStock = (pRes.first['stock_quantity'] as num).toInt();
            final newStock = currentStock + qty;

            await txn.update(
              'products',
              {'stock_quantity': newStock, 'updated_at': DateTime.now().toIso8601String()},
              where: 'id = ?',
              whereArgs: [pId],
            );

            final movement = StockMovement(
              id: _uuid.v4(),
              productId: pId,
              movementType: 'ADJUSTMENT',
              quantityChange: qty,
              quantityAfter: newStock,
              referenceId: invoiceId,
              notes: 'Stock restored due to cancelled invoice. Reason: $reason',
            );
            await txn.insert('stock_movements', movement.toMap());
          }
        }
      }

      await txn.update(
        'invoices',
        {
          'status': 'CANCELLED',
          'notes': reason,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [invoiceId],
      );
    });
  }

  @override
  Future<DailySalesStats> getDailySalesStats({DateTime? date}) async {
    final db = await _database;
    final target = date ?? DateTime.now();
    final dayStart = DateTime(target.year, target.month, target.day).toIso8601String();
    final dayEnd = DateTime(target.year, target.month, target.day, 23, 59, 59).toIso8601String();

    final res = await db.rawQuery('''
      SELECT 
        COUNT(*) as invoice_count,
        COALESCE(SUM(total_cents), 0) as total_revenue,
        COALESCE(SUM(tax_cents), 0) as total_tax
      FROM invoices
      WHERE status != 'CANCELLED' 
        AND invoice_date >= ? 
        AND invoice_date <= ?
    ''', [dayStart, dayEnd]);

    if (res.isEmpty) {
      return const DailySalesStats(
        totalRevenueCents: 0,
        totalTaxCents: 0,
        netIncomeCents: 0,
        invoiceCount: 0,
      );
    }

    final count = (res.first['invoice_count'] as num?)?.toInt() ?? 0;
    final rev = (res.first['total_revenue'] as num?)?.toInt() ?? 0;
    final tax = (res.first['total_tax'] as num?)?.toInt() ?? 0;
    final net = rev - tax;

    return DailySalesStats(
      totalRevenueCents: rev,
      totalTaxCents: tax,
      netIncomeCents: net,
      invoiceCount: count,
    );
  }
}
