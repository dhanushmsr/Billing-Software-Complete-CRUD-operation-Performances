import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  static void initializeFfi() {
    if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
    } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  // Alias for backward compatibility
  static void initializeFfiIfDesktop() => initializeFfi();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('universal_billing_standalone.db');
    return _database!;
  }

  Future<Database> initInMemoryDatabase() async {
    initializeFfi();
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: 1,
      onCreate: _createDB,
      onConfigure: _onConfigure,
    );
    return db;
  }

  Future<Database> _initDB(String filePath) async {
    initializeFfi();

    String dbPath;
    if (kIsWeb) {
      dbPath = filePath;
    } else {
      final documentsDirectory = await getApplicationDocumentsDirectory();
      dbPath = p.join(documentsDirectory.path, 'SmartBillStandalone', filePath);
      final dir = Directory(p.dirname(dbPath));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    }

    return await openDatabase(
      dbPath,
      version: 1,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
      onConfigure: _onConfigure,
    );
  }

  static Future<void> _onConfigure(Database db) async {
    if (!kIsWeb) {
      await db.execute('PRAGMA foreign_keys = ON');
    }
  }

  static Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Migration hooks for future schema increments
    if (oldVersion < 2) {
      // Future version migrations
    }
  }

  static Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE business_profile (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        legal_name TEXT,
        address TEXT,
        phone TEXT,
        email TEXT,
        tax_id TEXT,
        currency_code TEXT NOT NULL DEFAULT 'INR',
        currency_symbol TEXT NOT NULL DEFAULT '₹',
        logo_path TEXT,
        invoice_footer TEXT,
        admin_pin_hash TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        category_id TEXT,
        sku TEXT,
        barcode TEXT,
        name_en TEXT NOT NULL,
        name_secondary TEXT,
        unit TEXT NOT NULL DEFAULT 'PCS',
        unit_price_cents INTEGER NOT NULL,
        purchase_price_cents INTEGER NOT NULL DEFAULT 0,
        tax_rate_basis_points INTEGER NOT NULL DEFAULT 0,
        tax_inclusive INTEGER NOT NULL DEFAULT 1,
        stock_quantity INTEGER NOT NULL DEFAULT 0,
        min_stock_alert INTEGER NOT NULL DEFAULT 10,
        is_active INTEGER NOT NULL DEFAULT 1,
        industry_attributes_json TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (category_id) REFERENCES categories (id) ON DELETE SET NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_products_barcode ON products (barcode)');
    await db.execute('CREATE INDEX idx_products_name_en ON products (name_en)');

    await db.execute('''
      CREATE TABLE invoices (
        id TEXT PRIMARY KEY,
        invoice_number TEXT UNIQUE NOT NULL,
        invoice_date TEXT NOT NULL,
        due_date TEXT,
        customer_name TEXT NOT NULL DEFAULT 'Walking Customer',
        customer_phone TEXT,
        customer_address TEXT,
        customer_tax_id TEXT,
        subtotal_cents INTEGER NOT NULL,
        discount_cents INTEGER NOT NULL DEFAULT 0,
        tax_cents INTEGER NOT NULL DEFAULT 0,
        total_cents INTEGER NOT NULL,
        paid_cents INTEGER NOT NULL,
        change_cents INTEGER NOT NULL DEFAULT 0,
        payment_method TEXT NOT NULL DEFAULT 'CASH',
        payment_status TEXT NOT NULL DEFAULT 'PAID',
        status TEXT NOT NULL DEFAULT 'COMPLETED',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_invoices_number ON invoices (invoice_number)');
    await db.execute('CREATE INDEX idx_invoices_date ON invoices (invoice_date)');
    await db.execute('CREATE INDEX idx_invoices_phone ON invoices (customer_phone)');

    await db.execute('''
      CREATE TABLE invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        product_id TEXT,
        product_name TEXT NOT NULL,
        product_name_secondary TEXT,
        quantity INTEGER NOT NULL,
        unit_price_cents INTEGER NOT NULL,
        tax_rate_basis_points INTEGER NOT NULL,
        tax_cents INTEGER NOT NULL,
        discount_cents INTEGER NOT NULL DEFAULT 0,
        line_total_cents INTEGER NOT NULL,
        item_metadata_json TEXT,
        FOREIGN KEY (invoice_id) REFERENCES invoices (id) ON DELETE CASCADE,
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE SET NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_invoice_items_invoice ON invoice_items (invoice_id)');

    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL,
        movement_type TEXT NOT NULL,
        quantity_change INTEGER NOT NULL,
        quantity_after INTEGER NOT NULL,
        reference_id TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('CREATE INDEX idx_stock_movements_prod ON stock_movements (product_id)');

    await db.execute('''
      CREATE TABLE system_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.insert('system_metadata', {'key': 'schema_version', 'value': '1.0.0'});
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
