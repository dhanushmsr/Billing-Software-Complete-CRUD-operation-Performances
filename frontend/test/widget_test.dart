import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_billing/domain/repositories/i_backup_repository.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/domain/repositories/i_catalog_repository.dart';
import 'package:universal_billing/domain/repositories/i_invoice_repository.dart';
import 'package:universal_billing/main.dart';
import 'package:universal_billing/presentation/providers/app_state_provider.dart';
import 'package:universal_billing/presentation/providers/billing_provider.dart';
import 'package:universal_billing/presentation/providers/catalog_provider.dart';
import 'package:universal_billing/presentation/providers/sales_provider.dart';
import 'package:universal_billing/presentation/screens/mode_select_screen.dart';
import 'package:universal_billing/presentation/providers/saas_auth_provider.dart';
import 'package:universal_billing/services/offline_license_service.dart';
import 'package:universal_billing/services/saas_auth_service.dart';
import 'mocks/in_memory_repositories.dart';

void main() {
  testWidgets('Smoke test: App launches and shows ModeSelectScreen', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final businessRepo = InMemoryBusinessRepository();
    final catalogRepo = InMemoryCatalogRepository();
    final invoiceRepo = InMemoryInvoiceRepository(catalogRepo);
    final backupRepo = InMemoryBackupRepository(
      businessRepo: businessRepo,
      catalogRepo: catalogRepo,
      invoiceRepo: invoiceRepo,
    );

    final appState = AppStateProvider(businessRepo)..initialize();
    final licenseService = OfflineLicenseService(businessRepo);
    final saasAuthService = SaasAuthService(businessRepo);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<IBusinessRepository>.value(value: businessRepo),
          Provider<ICatalogRepository>.value(value: catalogRepo),
          Provider<IInvoiceRepository>.value(value: invoiceRepo),
          Provider<IBackupRepository>.value(value: backupRepo),
          Provider<OfflineLicenseService>.value(value: licenseService),
          Provider<SaasAuthService>.value(value: saasAuthService),
          ChangeNotifierProvider.value(value: appState),
          ChangeNotifierProvider(create: (_) => SaasAuthProvider(saasAuthService)),
          ChangeNotifierProvider(create: (_) => CatalogProvider(catalogRepo)),
          ChangeNotifierProvider(create: (_) => BillingProvider()),
          ChangeNotifierProvider(create: (_) => SalesProvider(invoiceRepo)),
        ],
        child: const UniversalBillingApp(),
      ),
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ModeSelectScreen), findsOneWidget);
  });
}
