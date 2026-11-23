import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/presentation/providers/saas_auth_provider.dart';
import 'package:universal_billing/presentation/screens/super_admin_screen.dart';
import 'package:universal_billing/services/saas_auth_service.dart';

class MockBusinessRepo implements IBusinessRepository {
  final Map<String, String> _metadata = {};
  BusinessProfile? _profile;

  @override
  Future<BusinessProfile?> getProfile() async => _profile;

  @override
  Future<bool> hasCompletedSetup() async => _profile != null;

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    _profile = profile;
  }

  @override
  Future<String?> getSystemMetadata(String key) async => _metadata[key];

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    _metadata[key] = value;
  }
}

void main() {
  testWidgets('SuperAdminScreen renders all 4 administrative tabs and generator form', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final repo = MockBusinessRepo();
    final authService = SaasAuthService(repo);
    final authProvider = SaasAuthProvider(authService);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<IBusinessRepository>.value(value: repo),
          Provider<SaasAuthService>.value(value: authService),
          ChangeNotifierProvider<SaasAuthProvider>.value(value: authProvider),
        ],
        child: const MaterialApp(
          home: SuperAdminScreen(),
        ),
      ),
    );

    // Initial pump
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Verify Title & Tabs
    expect(find.text('SUPER ADMIN CONTROL'), findsOneWidget);
    expect(find.text('Offline Licenses'), findsOneWidget);
    expect(find.text('Vendors & Tenants'), findsOneWidget);
    expect(find.text('Plans & Pricing'), findsOneWidget);
    expect(find.text('Platform Analytics'), findsOneWidget);

    // Switch to Offline Licenses tab
    await tester.tap(find.text('Offline Licenses'));
    await tester.pump();

    // Verify License Generator Form
    expect(find.text('Generate Standalone License Key'), findsOneWidget);
    expect(find.text('Generate & Sign Key'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
  });
}
