import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:universal_billing/core/database/database_helper.dart';
import 'package:universal_billing/data/repositories/local/sqlite_business_repository.dart';
import 'package:universal_billing/data/repositories/local/sqlite_catalog_repository.dart';
import 'package:universal_billing/data/repositories/local/sqlite_invoice_repository.dart';
import 'package:universal_billing/data/repositories/local/sqlite_backup_repository.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/models/category.dart';
import 'package:universal_billing/domain/models/invoice.dart';
import 'package:universal_billing/domain/models/invoice_item.dart';
import 'package:universal_billing/domain/models/local_backup.dart';
import 'package:universal_billing/domain/models/product.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late SqliteBusinessRepository businessRepo;
  late SqliteCatalogRepository catalogRepo;
  late SqliteInvoiceRepository invoiceRepo;
  late SqliteBackupRepository backupRepo;

  setUp(() async {
    db = await DatabaseHelper.instance.initInMemoryDatabase();
    businessRepo = SqliteBusinessRepository(db);
    catalogRepo = SqliteCatalogRepository(db);
    invoiceRepo = SqliteInvoiceRepository(db);
    backupRepo = SqliteBackupRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('Complete End-to-End Offline Standalone Milestone 1 Journey', () async {
    // -------------------------------------------------------------
    // 1. Fresh installation check
    // -------------------------------------------------------------
    expect(await businessRepo.hasCompletedSetup(), isFalse);
    expect(await businessRepo.getProfile(), isNull);
    expect(await catalogRepo.getProducts(), isEmpty);
    expect(await invoiceRepo.getInvoices(), isEmpty);

    // -------------------------------------------------------------
    // 2. Offline business profile setup
    // -------------------------------------------------------------
    final profile = BusinessProfile(
      id: 'biz-001',
      name: 'Super City Retail',
      legalName: 'Super City Retail Pvt Ltd',
      address: '77 Anna Salai, Chennai',
      phone: '9876543210',
      email: 'owner@supercity.com',
      taxId: '33AABCS1429B1Z8',
      currencyCode: 'INR',
      currencySymbol: '₹',
      invoiceFooter: 'Thank you for shopping with Super City!',
      adminPinHash: 'hashed-secure-pin-4321',
    );
    await businessRepo.saveProfile(profile);

    expect(await businessRepo.hasCompletedSetup(), isTrue);
    final savedProfile = await businessRepo.getProfile();
    expect(savedProfile!.name, 'Super City Retail');
    expect(savedProfile.taxId, '33AABCS1429B1Z8');

    // -------------------------------------------------------------
    // 3. Category & Product creation
    // -------------------------------------------------------------
    final category = Category(id: 'cat-provisions', name: 'Provisions');
    await catalogRepo.saveCategory(category);

    final prod1 = Product(
      id: 'prod-001',
      categoryId: 'cat-provisions',
      sku: 'SKU-RICE-01',
      barcode: '8901234567890',
      nameEn: 'Basmati Rice 1kg',
      nameSecondary: 'பாசுமதி அரிசி 1கிலோ',
      unit: 'KG',
      unitPriceCents: 12000, // ₹120.00
      taxRateBasisPoints: 500, // 5% GST
      taxInclusive: true,
      stockQuantity: 50,
      minStockAlert: 10,
    );

    final prod2 = Product(
      id: 'prod-002',
      categoryId: 'cat-provisions',
      sku: 'SKU-OIL-01',
      barcode: '8901234567891',
      nameEn: 'Sunflower Oil 1L',
      nameSecondary: 'சூரியகாந்தி எண்ணெய்',
      unit: 'LTR',
      unitPriceCents: 18000, // ₹180.00
      taxRateBasisPoints: 1200, // 12% GST
      taxInclusive: true,
      stockQuantity: 20,
      minStockAlert: 5,
    );

    await catalogRepo.saveProduct(prod1);
    await catalogRepo.saveProduct(prod2);

    final products = await catalogRepo.getProducts();
    expect(products.length, 2);
    expect(products.any((p) => p.nameEn == 'Basmati Rice 1kg'), isTrue);

    // Initial stock movements check
    final riceMovs = await catalogRepo.getStockMovements('prod-001');
    expect(riceMovs.length, 1);
    expect(riceMovs.first.movementType, 'INITIAL');
    expect(riceMovs.first.quantityChange, 50);

    // -------------------------------------------------------------
    // 4. Create Invoice -> Atomic stock deduction & stock movement log
    // -------------------------------------------------------------
    final invNumber = await invoiceRepo.generateNextInvoiceNumber();
    expect(invNumber.startsWith('INV-'), isTrue);

    // Customer buys 2kg Rice and 1L Oil
    final item1 = InvoiceItem(
      id: 'inv-item-1',
      invoiceId: 'inv-001',
      productId: 'prod-001',
      productName: 'Basmati Rice 1kg',
      productNameSecondary: 'பாசுமதி அரிசி 1கிலோ',
      quantity: 2,
      unitPriceCents: 12000,
      taxRateBasisPoints: 500,
      taxCents: 1143, // 5% of inclusive amount
      lineTotalCents: 24000,
    );

    final item2 = InvoiceItem(
      id: 'inv-item-2',
      invoiceId: 'inv-001',
      productId: 'prod-002',
      productName: 'Sunflower Oil 1L',
      productNameSecondary: 'சூரியகாந்தி எண்ணெய்',
      quantity: 1,
      unitPriceCents: 18000,
      taxRateBasisPoints: 1200,
      taxCents: 1929,
      lineTotalCents: 18000,
    );

    final invoice = Invoice(
      id: 'inv-001',
      invoiceNumber: invNumber,
      invoiceDate: DateTime.now(),
      customerName: 'Suresh Kumar',
      customerPhone: '9876501234',
      subtotalCents: 38928,
      discountCents: 2000, // ₹20.00 cash discount
      taxCents: 3072,
      totalCents: 40000, // ₹400.00
      paidCents: 40000,
      paymentMethod: 'CASH',
      items: [item1, item2],
    );

    final createdInvoice = await invoiceRepo.createInvoice(invoice: invoice, items: [item1, item2]);
    expect(createdInvoice.invoiceNumber, invNumber);

    // Verify stock is atomically updated:
    // Rice: 50 - 2 = 48
    final updatedRice = await catalogRepo.getProductById('prod-001');
    expect(updatedRice!.stockQuantity, 48);

    // Oil: 20 - 1 = 19
    final updatedOil = await catalogRepo.getProductById('prod-002');
    expect(updatedOil!.stockQuantity, 19);

    // Verify stock movement logs
    final riceMovsAfterSale = await catalogRepo.getStockMovements('prod-001');
    expect(riceMovsAfterSale.length, 2);
    final saleMov = riceMovsAfterSale.firstWhere((m) => m.movementType == 'SALE');
    expect(saleMov.quantityChange, -2);
    expect(saleMov.quantityAfter, 48);
    expect(saleMov.referenceId, 'inv-001');

    // -------------------------------------------------------------
    // 5. Sales ledger and daily reporting
    // -------------------------------------------------------------
    final querySales = await invoiceRepo.getInvoices(query: 'Suresh');
    expect(querySales.length, 1);
    expect(querySales.first.customerName, 'Suresh Kumar');
    expect(querySales.first.items.length, 2);

    final dailyStats = await invoiceRepo.getDailySalesStats(date: DateTime.now());
    expect(dailyStats.invoiceCount, 1);
    expect(dailyStats.totalRevenueCents, 40000);
    expect(dailyStats.totalTaxCents, 3072);
    expect(dailyStats.netIncomeCents, 40000 - 3072);

    // -------------------------------------------------------------
    // 6. Non-destructive return/exchange processing
    // -------------------------------------------------------------
    // Customer returns 1kg Rice
    final returnItem = InvoiceItem(
      id: 'ret-item-1',
      invoiceId: 'inv-001',
      productId: 'prod-001',
      productName: 'Basmati Rice 1kg',
      quantity: 1,
      unitPriceCents: 12000,
      taxRateBasisPoints: 500,
      taxCents: 571,
      lineTotalCents: 12000,
    );

    await invoiceRepo.processReturn(
      invoiceId: 'inv-001',
      returnedItems: [returnItem],
      notes: 'Customer returned 1kg Rice',
    );

    // Rice stock restored: 48 + 1 = 49
    final riceAfterReturn = await catalogRepo.getProductById('prod-001');
    expect(riceAfterReturn!.stockQuantity, 49);

    // Invoice status marked as RETURNED (not silently deleted)
    final checkedInv = await invoiceRepo.getInvoiceById('inv-001');
    expect(checkedInv, isNotNull);
    expect(checkedInv!.status, 'RETURNED');
    expect(checkedInv.notes, 'Customer returned 1kg Rice');

    // Stock movements now has RETURN
    final riceMovsAfterReturn = await catalogRepo.getStockMovements('prod-001');
    expect(riceMovsAfterReturn.length, 3);
    final retMov = riceMovsAfterReturn.firstWhere((m) => m.movementType == 'RETURN');
    expect(retMov.quantityChange, 1);
    expect(retMov.quantityAfter, 49);

    // -------------------------------------------------------------
    // 7. Backup Export & Full Restore with Integrity Verification
    // -------------------------------------------------------------
    final backup = await backupRepo.exportBackup();
    expect(backup.businessProfile, isNotNull);
    expect(backup.businessProfile!.name, 'Super City Retail');
    expect(backup.categories.length, 1);
    expect(backup.products.length, 2);
    expect(backup.invoices.length, 1);
    expect(backup.invoiceItems.length, 2);
    expect(backup.stockMovements.length, 5);

    final serializedMap = backup.toMap();
    expect(serializedMap['checksum_sha256'], isNotEmpty);

    // Close the original database to ensure a clean slate
    await db.close();

    // Create a fresh clean database to restore into
    final freshDb = await DatabaseHelper.instance.initInMemoryDatabase();
    final freshBackupRepo = SqliteBackupRepository(freshDb);
    final freshBusinessRepo = SqliteBusinessRepository(freshDb);
    final freshCatalogRepo = SqliteCatalogRepository(freshDb);
    final freshInvoiceRepo = SqliteInvoiceRepository(freshDb);

    // Ensure fresh DB is completely empty before restore
    expect(await freshBusinessRepo.hasCompletedSetup(), isFalse);
    expect(await freshCatalogRepo.getProducts(), isEmpty);
    expect(await freshInvoiceRepo.getInvoices(), isEmpty);

    // Restore from parsed backup
    final parsedBackup = LocalBackup.fromMap(serializedMap);
    await freshBackupRepo.restoreBackup(parsedBackup);

    // Verify full state restoration
    expect(await freshBusinessRepo.hasCompletedSetup(), isTrue);
    final restoredProfile = await freshBusinessRepo.getProfile();
    expect(restoredProfile!.name, 'Super City Retail');
    expect(restoredProfile.taxId, '33AABCS1429B1Z8');

    final restoredProducts = await freshCatalogRepo.getProducts();
    expect(restoredProducts.length, 2);
    final restoredRice = await freshCatalogRepo.getProductById('prod-001');
    expect(restoredRice!.stockQuantity, 49);

    final restoredInvoices = await freshInvoiceRepo.getInvoices();
    expect(restoredInvoices.length, 1);
    expect(restoredInvoices.first.customerName, 'Suresh Kumar');
    expect(restoredInvoices.first.items.length, 2);
    expect(restoredInvoices.first.status, 'RETURNED');

    final restoredMovs = await freshCatalogRepo.getStockMovements('prod-001');
    expect(restoredMovs.length, 3);

    await freshDb.close();
  });
}
