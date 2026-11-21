import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/constants.dart';
import 'core/database/database_helper.dart';
import 'data/repositories/local/sqlite_backup_repository.dart';
import 'data/repositories/local/sqlite_business_repository.dart';
import 'data/repositories/local/sqlite_catalog_repository.dart';
import 'data/repositories/local/sqlite_invoice_repository.dart';
import 'domain/repositories/i_backup_repository.dart';
import 'domain/repositories/i_business_repository.dart';
import 'domain/repositories/i_catalog_repository.dart';
import 'domain/repositories/i_invoice_repository.dart';
import 'presentation/providers/app_state_provider.dart';
import 'presentation/providers/billing_provider.dart';
import 'presentation/providers/catalog_provider.dart';
import 'presentation/providers/sales_provider.dart';
import 'presentation/providers/saas_auth_provider.dart';
import 'services/saas_auth_service.dart';
import 'services/offline_license_service.dart';
import 'presentation/screens/mode_select_screen.dart';
import 'presentation/screens/offline_activation_screen.dart';
import 'presentation/screens/offline_setup_screen.dart';
import 'presentation/screens/standalone_main_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DatabaseHelper.initializeFfiIfDesktop();

  final businessRepo = SqliteBusinessRepository();
  final catalogRepo = SqliteCatalogRepository();
  final invoiceRepo = SqliteInvoiceRepository();
  final backupRepo = SqliteBackupRepository();
  final saasAuthService = SaasAuthService(businessRepo);
  final licenseService = OfflineLicenseService(businessRepo);

  runApp(
    MultiProvider(
      providers: [
        Provider<IBusinessRepository>.value(value: businessRepo),
        Provider<ICatalogRepository>.value(value: catalogRepo),
        Provider<IInvoiceRepository>.value(value: invoiceRepo),
        Provider<IBackupRepository>.value(value: backupRepo),
        Provider<SaasAuthService>.value(value: saasAuthService),
        Provider<OfflineLicenseService>.value(value: licenseService),
        ChangeNotifierProvider(create: (_) => AppStateProvider(businessRepo)..initialize()),
        ChangeNotifierProvider(create: (_) => SaasAuthProvider(saasAuthService)..checkExistingSession()),
        ChangeNotifierProvider(create: (_) => CatalogProvider(catalogRepo)..loadCatalog()),
        ChangeNotifierProvider(create: (_) => BillingProvider()),
        ChangeNotifierProvider(create: (_) => SalesProvider(invoiceRepo)),
      ],
      child: const UniversalBillingApp(),
    ),
  );
}

class UniversalBillingApp extends StatelessWidget {
  const UniversalBillingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SmartBill Pro - Universal Billing',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F46E5),
          primary: const Color(0xFF0F172A),
          secondary: const Color(0xFF4F46E5),
        ),
        fontFamily: 'Segoe UI',
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF8FAFC),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
          ),
        ),
      ),
      home: const RootGatekeeper(),
    );
  }
}

class RootGatekeeper extends StatelessWidget {
  const RootGatekeeper({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();

    if (appState.isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFFF8FAFC),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Initializing Local Engine...', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            ],
          ),
        ),
      );
    }

    if (appState.appMode == AppMode.notConfigured) {
      return const ModeSelectScreen();
    }

    if (appState.appMode == AppMode.offlineStandalone) {
      return FutureBuilder<bool>(
        future: context.read<OfflineLicenseService>().isActivated(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Scaffold(
              backgroundColor: Color(0xFFF8FAFC),
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final isActivated = snapshot.data == true;
          if (!isActivated) {
            return const OfflineActivationScreen();
          }
          if (!appState.isSetupComplete) {
            return const OfflineSetupScreen();
          }
          return const StandaloneMainShell();
        },
      );
    }

    // Default fallback
    return const ModeSelectScreen();
  }
}
