import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:universal_billing/services/api_client.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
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
  group('SaasAuthService Local Storage & Session Tests', () {
    late MockBusinessRepo repo;
    late SaasAuthService authService;

    setUp(() {
      repo = MockBusinessRepo();
      authService = SaasAuthService(repo);
    });

    test('Initial session is empty', () async {
      final token = await authService.getStoredToken();
      final user = await authService.getStoredUser();

      expect(token, isNull);
      expect(user, isNull);
    });

    test('Tokens from older app versions are not trusted and clearLocalSession removes them', () async {
      await repo.setSystemMetadata('saas_access_token', 'jwt-test-token-12345');
      await repo.setSystemMetadata('saas_tenant_id', 'tnt-test-999');
      await repo.setSystemMetadata('saas_user_profile', '{"user_id":"u1","email":"a@b.com","full_name":"Test","role":"VENDOR_OWNER"}');

      // Stored (legacy) values are never read back as a session.
      expect(await authService.getStoredToken(), isNull);
      expect(await authService.getStoredUser(), isNull);

      await authService.clearLocalSession();
      expect(await repo.getSystemMetadata('saas_access_token'), isEmpty);
      expect(await repo.getSystemMetadata('saas_tenant_id'), isEmpty);
      expect(await repo.getSystemMetadata('saas_user_profile'), isEmpty);
    });

    test('SaasAuthUser serializes and deserializes properly', () {
      final user = SaasAuthUser(
        userId: 'u-100',
        email: 'owner@store.com',
        fullName: 'Store Owner',
        role: 'VENDOR_OWNER',
        tenantId: 'tnt-xyz',
        permissions: ['billing:create', 'catalog:write'],
      );

      final map = user.toMap();
      final reconstructed = SaasAuthUser.fromMap(map);

      expect(reconstructed.userId, 'u-100');
      expect(reconstructed.email, 'owner@store.com');
      expect(reconstructed.role, 'VENDOR_OWNER');
      expect(reconstructed.tenantId, 'tnt-xyz');
      expect(reconstructed.permissions, contains('billing:create'));
    });
  });

  group('Session handling: memory-only tokens, MFA step, refresh rotation', () {
    late MockBusinessRepo repo;
    late List<http.Request> calls;

    Map<String, dynamic> session(String access, String refresh) => {
          'access_token': access,
          'refresh_token': refresh,
          'user_id': 'u1',
          'email': 'a@b.com',
          'full_name': 'T',
          'role': 'VENDOR_OWNER',
        };

    SaasAuthService build(Future<http.Response> Function(http.Request) handler) {
      calls = [];
      final client = MockClient((req) async {
        calls.add(req);
        return handler(req);
      });
      return SaasAuthService(repo, client: ApiClient(baseUrl: 'http://api.test/api/v1', httpClient: client));
    }

    http.Response json(int code, Object body) =>
        http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

    setUp(() => repo = MockBusinessRepo());

    test('login keeps tokens out of local storage', () async {
      final svc = build((r) async => json(200, session('acc1', 'ref1')));
      await svc.login(email: 'a@b.com', password: 'x');
      expect(await svc.getStoredToken(), 'acc1');
      expect(await repo.getSystemMetadata('saas_access_token'), isNull);
      expect(await repo.getSystemMetadata('saas_refresh_token'), isNull);
    });

    test('MFA challenge surfaces as MfaRequiredException, then completes', () async {
      final svc = build((r) async {
        if (r.url.path.endsWith('/auth/login')) return json(200, {'mfa_required': true, 'mfa_token': 'chal'});
        final body = jsonDecode(r.body);
        expect(body['mfa_token'], 'chal');
        expect(body['code'], '123456');
        return json(200, session('acc2', 'ref2'));
      });
      await expectLater(svc.login(email: 'a@b.com', password: 'x'), throwsA(isA<MfaRequiredException>()));
      expect(await svc.getStoredToken(), isNull); // nothing granted before the second factor
      final user = await svc.completeMfaLogin(mfaToken: 'chal', code: '123456');
      expect(user.userId, 'u1');
      expect(await svc.getStoredToken(), 'acc2');
    });

    test('vendor registration requiring approval throws PendingRegistrationException with no token', () async {
      final svc = build((r) async {
        if (r.url.path.endsWith('/auth/register-vendor')) {
          return json(201, {
            'status': 'PENDING_APPROVAL',
            'requires_approval': true,
            'message': 'Pending Super Admin approval',
            'tenant_id': 'tnt-123',
            'user_id': 'usr-123',
            'email': 'new@shop.com',
            'business_name': 'New Shop',
            'plan_id': 'basic',
          });
        }
        if (r.url.path.endsWith('/super-admin/vendors/tnt-123/approve')) {
          return json(200, {'tenant_id': 'tnt-123', 'status': 'ACTIVE'});
        }
        if (r.url.path.endsWith('/super-admin/vendors/tnt-123/reject')) {
          expect(jsonDecode(r.body)['reason'], 'Incomplete details');
          return json(200, {'tenant_id': 'tnt-123', 'status': 'REJECTED'});
        }
        return json(404, {'detail': 'unexpected'});
      });

      await expectLater(
        svc.registerVendor(
          businessName: 'New Shop',
          email: 'new@shop.com',
          password: 'StrongPassword#2027!',
          ownerName: 'Owner',
        ),
        throwsA(isA<PendingRegistrationException>()),
      );
      expect(await svc.getStoredToken(), isNull);
      expect((await svc.approveVendor('tnt-123'))['status'], 'ACTIVE');
      expect((await svc.rejectVendor('tnt-123', reason: 'Incomplete details'))['status'], 'REJECTED');
    });

    test('a 401 triggers one refresh rotation and a single retry', () async {
      var profileCalls = 0;
      final svc = build((r) async {
        if (r.url.path.endsWith('/auth/login')) return json(200, session('old', 'r1'));
        if (r.url.path.endsWith('/auth/refresh')) {
          expect(jsonDecode(r.body)['refresh_token'], 'r1');
          return json(200, session('new', 'r2'));
        }
        profileCalls++;
        return r.headers['Authorization'] == 'Bearer new' ? json(200, {'ok': true}) : json(401, {'detail': 'expired'});
      });
      await svc.login(email: 'a@b.com', password: 'x');
      final res = await svc.apiClient.get('/tenants/profile');
      expect(res['ok'], true);
      expect(profileCalls, 2);
      expect(calls.where((c) => c.url.path.endsWith('/auth/refresh')).length, 1);
      expect(await svc.getStoredToken(), 'new');
    });

    test('concurrent 401s share one refresh (rotation would otherwise trip reuse detection)', () async {
      final svc = build((r) async {
        if (r.url.path.endsWith('/auth/login')) return json(200, session('old', 'r1'));
        if (r.url.path.endsWith('/auth/refresh')) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return json(200, session('new', 'r2'));
        }
        return r.headers['Authorization'] == 'Bearer new' ? json(200, {'ok': true}) : json(401, {'detail': 'expired'});
      });
      await svc.login(email: 'a@b.com', password: 'x');
      await Future.wait([svc.apiClient.get('/a'), svc.apiClient.get('/b'), svc.apiClient.get('/c')]);
      expect(calls.where((c) => c.url.path.endsWith('/auth/refresh')).length, 1);
    });

    test('failed refresh signs the session out instead of looping', () async {
      final svc = build((r) async {
        if (r.url.path.endsWith('/auth/login')) return json(200, session('old', 'r1'));
        if (r.url.path.endsWith('/auth/refresh')) return json(401, {'detail': 'Session expired'});
        return json(401, {'detail': 'expired'});
      });
      await svc.login(email: 'a@b.com', password: 'x');
      await expectLater(svc.apiClient.get('/x'), throwsA(isA<ApiException>()));
      expect(await svc.getStoredToken(), isNull);
      expect(calls.where((c) => c.url.path.endsWith('/auth/refresh')).length, 1);
    });

    test('password reset sends code request and applies the new password', () async {
      final svc = build((r) async {
        final body = jsonDecode(r.body);
        if (r.url.path.endsWith('/auth/forgot-password')) {
          expect(body['email'], 'a@b.com');
          return json(200, {'success': true});
        }
        expect(body['token'], 'CODE123');
        expect(body['new_password'], 'Fresh#Passw0rd-77');
        return json(200, {'success': true});
      });
      await svc.requestPasswordReset(' a@b.com ');
      await svc.resetPassword(code: ' CODE123 ', newPassword: 'Fresh#Passw0rd-77');
      expect(calls.length, 2);
      expect(await svc.getStoredToken(), isNull); // reset never creates a session
    });

    test('invalid reset code surfaces the server message', () async {
      final svc = build((r) async => json(400, {'detail': 'Invalid or expired reset code'}));
      await expectLater(
        svc.resetPassword(code: 'x', newPassword: 'y'),
        throwsA(predicate((e) => e is ApiException && e.message.contains('Invalid or expired'))),
      );
    });

    test('logout revokes server-side and clears memory', () async {
      final svc = build((r) async => r.url.path.endsWith('/auth/login') ? json(200, session('a', 'r')) : json(200, {'success': true}));
      await svc.login(email: 'a@b.com', password: 'x');
      await svc.logout();
      expect(calls.any((c) => c.url.path.endsWith('/auth/logout')), isTrue);
      expect(await svc.getStoredToken(), isNull);
    });
  });
}
