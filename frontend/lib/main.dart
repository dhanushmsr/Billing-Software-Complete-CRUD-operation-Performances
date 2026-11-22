import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/constants.dart';
import 'core/database/database_helper.dart';
import 'data/repositories/coordinator/repository_coordinator.dart';
import 'data/repositories/local/sqlite_backup_repository.dart';
import 'data/repositories/local/sqlite_business_repository.dart';
import 'data/repositories/local/sqlite_catalog_repository.dart';
import 'data/repositories/local/sqlite_invoice_repository.dart';
import 'data/repositories/saas/saas_business_repository.dart';
import 'data/repositories/saas/saas_catalog_repository.dart';
import 'data/repositories/saas/saas_invoice_repository.dart';
import 'domain/repositories/i_backup_repository.dart';
import 'domain/repositories/i_business_repository.dart';
import 'domain/repositories/i_catalog_repository.dart';
import 'domain/repositories/i_invoice_repository.dart';
import 'presentation/providers/app_state_provider.dart';
import 'presentation/providers/billing_provider.dart';
import 'presentation/providers/catalog_provider.dart';
import 'presentation/providers/sales_provider.dart';
import 'presentation/providers/saas_auth_provider.dart';
import 'services/api_client.dart';
import 'services/saas_auth_service.dart';
import 'services/offline_license_service.dart';
import 'presentation/screens/mode_select_screen.dart';
import 'presentation/screens/offline_activation_screen.dart';
import 'presentation/screens/offline_setup_screen.dart';
import 'presentation/screens/saas_login_screen.dart';
import 'presentation/screens/standalone_main_shell.dart';
import 'presentation/screens/super_admin_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DatabaseHelper.initializeFfi();

  final localBusinessRepo = SqliteBusinessRepository();
  final localCatalogRepo = SqliteCatalogRepository();
  final localInvoiceRepo = SqliteInvoiceRepository();
  final backupRepo = SqliteBackupRepository();

  final apiClient = ApiClient();
  final saasAuthService = SaasAuthService(localBusinessRepo, client: apiClient);
  final licenseService = OfflineLicenseService(localBusinessRepo);

  final saasCatalogRepo = SaasCatalogRepository(apiClient);
  final saasInvoiceRepo = SaasInvoiceRepository(apiClient);
  final saasBusinessRepo = SaasBusinessRepository(apiClient, localBusinessRepo);

  late final AppStateProvider appStateProvider;

  final dynamicCatalogRepo = DynamicCatalogRepository(
    localRepo: localCatalogRepo,
    saasRepo: saasCatalogRepo,
    getAppMode: () => appStateProvider.appMode,
    getToken: () => apiClient.authToken,
  );
  final dynamicInvoiceRepo = DynamicInvoiceRepository(
    localRepo: localInvoiceRepo,
    saasRepo: saasInvoiceRepo,
    getAppMode: () => appStateProvider.appMode,
    getToken: () => apiClient.authToken,
  );
  final dynamicBusinessRepo = DynamicBusinessRepository(
    localRepo: localBusinessRepo,
    saasRepo: saasBusinessRepo,
    getAppMode: () => appStateProvider.appMode,
    getToken: () => apiClient.authToken,
  );

  appStateProvider = AppStateProvider(dynamicBusinessRepo);

  runApp(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: apiClient),
        Provider<IBusinessRepository>.value(value: dynamicBusinessRepo),
        Provider<ICatalogRepository>.value(value: dynamicCatalogRepo),
        Provider<IInvoiceRepository>.value(value: dynamicInvoiceRepo),
        Provider<IBackupRepository>.value(value: backupRepo),
        Provider<SaasAuthService>.value(value: saasAuthService),
        Provider<OfflineLicenseService>.value(value: licenseService),
        ChangeNotifierProvider.value(value: appStateProvider..initialize()),
        ChangeNotifierProvider(create: (_) => SaasAuthProvider(saasAuthService)..checkExistingSession()),
        ChangeNotifierProvider(create: (_) => CatalogProvider(dynamicCatalogRepo)..loadCatalog()),
        ChangeNotifierProvider(create: (_) => BillingProvider()),
        ChangeNotifierProvider(create: (_) => SalesProvider(dynamicInvoiceRepo)),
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
              Text(
                'Initializing Engine...',
                style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
      );
    }

    if (appState.appMode == AppMode.notConfigured) {
      return const ModeSelectScreen();
    }

    if (appState.appMode == AppMode.onlineSaas) {
      final authProvider = context.watch<SaasAuthProvider>();
      if (authProvider.isLoading) {
        return const Scaffold(
          backgroundColor: Color(0xFFF8FAFC),
          body: Center(child: CircularProgressIndicator()),
        );
      }
      if (!authProvider.isAuthenticated) {
        return const SaasLoginScreen();
      }
      if (authProvider.currentUser?.role == 'SUPER_ADMIN') {
        return const SuperAdminScreen();
      }
      return const StandaloneMainShell();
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

    return const ModeSelectScreen();
  }
}
