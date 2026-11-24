import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_billing/core/constants.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/models/product.dart';
import 'package:universal_billing/domain/repositories/i_backup_repository.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/domain/repositories/i_catalog_repository.dart';
import 'package:universal_billing/domain/repositories/i_invoice_repository.dart';
import 'package:universal_billing/main.dart';
import 'package:universal_billing/presentation/providers/app_state_provider.dart';
import 'package:universal_billing/presentation/providers/billing_provider.dart';
import 'package:universal_billing/presentation/providers/catalog_provider.dart';
import 'package:universal_billing/presentation/providers/sales_provider.dart';
import 'package:universal_billing/presentation/providers/saas_auth_provider.dart';
import 'package:universal_billing/presentation/screens/billing_screen.dart';
import 'package:universal_billing/presentation/screens/mode_select_screen.dart';
import 'package:universal_billing/services/offline_license_service.dart';
import 'package:universal_billing/services/saas_auth_service.dart';
import '../helpers/license_test_kit.dart';
import '../mocks/in_memory_repositories.dart';

void main() {
  late InMemoryBusinessRepository businessRepo;
  late InMemoryCatalogRepository catalogRepo;
  late InMemoryInvoiceRepository invoiceRepo;
  late InMemoryBackupRepository backupRepo;
  late LicenseTestKit licenseKit;
  late String licenseToken;
  const testMachine = 'MCH-TEST-MCH1-2026';

  setUp(() async {
    licenseKit = await LicenseTestKit.create();
    licenseToken = await licenseKit.issue(testMachine);
    businessRepo = InMemoryBusinessRepository();
    catalogRepo = InMemoryCatalogRepository();
    invoiceRepo = InMemoryInvoiceRepository(catalogRepo);
    backupRepo = InMemoryBackupRepository(
      businessRepo: businessRepo,
      catalogRepo: catalogRepo,
      invoiceRepo: invoiceRepo,
    );
  });

  Widget buildTestApp({AppMode mode = AppMode.offlineStandalone, BusinessProfile? profile}) {
    final licenseService = licenseKit.service(businessRepo);
    final saasAuthService = SaasAuthService(businessRepo);

    if (profile != null) {
      businessRepo.saveProfile(profile);
      businessRepo.setSystemMetadata('cached_machine_fingerprint', testMachine);
      businessRepo.setSystemMetadata('license_token', licenseToken); // signed by the test key pair
    }
    if (mode == AppMode.offlineStandalone) {
      businessRepo.setSystemMetadata('app_mode', 'offlineStandalone');
    }

    final appState = AppStateProvider(businessRepo)..initialize();
    final catalog = CatalogProvider(catalogRepo)..loadCatalog();
    final billing = BillingProvider();
    final sales = SalesProvider(invoiceRepo)..loadSales();

    return MultiProvider(
      providers: [
        Provider<IBusinessRepository>.value(value: businessRepo),
        Provider<ICatalogRepository>.value(value: catalogRepo),
        Provider<IInvoiceRepository>.value(value: invoiceRepo),
        Provider<IBackupRepository>.value(value: backupRepo),
        Provider<SaasAuthService>.value(value: saasAuthService),
        Provider<OfflineLicenseService>.value(value: licenseService),
        ChangeNotifierProvider(create: (_) => SaasAuthProvider(saasAuthService)),
        ChangeNotifierProvider.value(value: appState),
        ChangeNotifierProvider.value(value: catalog),
        ChangeNotifierProvider.value(value: billing),
        ChangeNotifierProvider.value(value: sales),
      ],
      child: const UniversalBillingApp(),
    );
  }

  testWidgets('Fresh App starts at ModeSelectScreen', (WidgetTester tester) async {
    final app = buildTestApp(mode: AppMode.notConfigured);
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(ModeSelectScreen), findsOneWidget);
    expect(find.text('UNIVERSAL BILLING PLATFORM'), findsOneWidget);
    expect(find.text('Offline Standalone Mode'), findsOneWidget);
    expect(find.text('Download Windows Standalone (.exe)'), findsOneWidget);
  });

  testWidgets('BillingScreen: Cart Operations & Real-time Calculation', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final testProfile = BusinessProfile(
      id: 'biz-01',
      name: 'QuickMart POS',
      currencySymbol: '₹',
    );

    final testProduct = Product(
      id: 'prod-wheat',
      nameEn: 'Aashirvaad Atta 5kg',
      nameSecondary: 'கோதுமை மாவு',
      unitPriceCents: 25000, // ₹250.00
      taxRateBasisPoints: 500, // 5%
      taxInclusive: true,
      stockQuantity: 40,
    );
    await catalogRepo.saveProduct(testProduct);

    // Launch BillingScreen
    final appState = AppStateProvider(businessRepo)..initialize();
    final billing = BillingProvider();
    final catalog = CatalogProvider(catalogRepo);
    await catalog.loadCatalog();

    final app = MaterialApp(
      home: MultiProvider(
        providers: [
          Provider<IBusinessRepository>.value(value: businessRepo),
          Provider<ICatalogRepository>.value(value: catalogRepo),
          Provider<IInvoiceRepository>.value(value: invoiceRepo),
          Provider<IBackupRepository>.value(value: backupRepo),
          ChangeNotifierProvider.value(value: appState),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: billing),
        ],
        child: const Scaffold(body: BillingScreen()),
      ),
    );
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();

    expect(find.byType(BillingScreen), findsOneWidget);
    expect(find.text('Aashirvaad Atta 5kg'), findsOneWidget);
    expect(find.text('Cart is empty.\nClick products to add.'), findsOneWidget);

    // Tap product card to add to cart
    await tester.tap(find.text('Aashirvaad Atta 5kg').first);
    await tester.pump();

    // Verify item in cart with ₹250.00
    expect(find.text('Aashirvaad Atta 5kg'), findsNWidgets(2)); // in grid and in cart
    expect(find.text('₹250.00'), findsWidgets);

    // Increment quantity to 2
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pump();

    // 2 x 250.00 = 500.00
    expect(find.text('₹500.00'), findsWidgets);
  });
}
