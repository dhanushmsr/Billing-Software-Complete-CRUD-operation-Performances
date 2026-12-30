import 'package:flutter/foundation.dart';
import '../../core/constants.dart';
import '../../domain/models/business_profile.dart';
import '../../domain/repositories/i_business_repository.dart';

class AppStateProvider extends ChangeNotifier {
  final IBusinessRepository _businessRepo;

  AppMode _appMode = AppMode.notConfigured;
  BusinessProfile? _businessProfile;
  bool _isLoading = true;

  AppStateProvider(this._businessRepo);

  AppMode get appMode => _appMode;
  BusinessProfile? get businessProfile => _businessProfile;
  BusinessProfile? get business => _businessProfile;
  bool get isLoading => _isLoading;
  bool get isSetupComplete => _businessProfile != null && _businessProfile!.name.isNotEmpty;

  Future<void> initialize() async {
    _isLoading = true;
    notifyListeners();

    try {
      final savedMode = await _businessRepo.getSystemMetadata('app_mode');
      if (savedMode == 'offlineStandalone') {
        _appMode = AppMode.offlineStandalone;
      } else if (savedMode == 'onlineSaas') {
        _appMode = AppMode.onlineSaas;
      } else {
        _appMode = AppMode.notConfigured;
      }

      _businessProfile = await _businessRepo.getProfile();
    } catch (e) {
      debugPrint('Error initializing AppStateProvider: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> selectMode(AppMode mode) async {
    _appMode = mode;
    final modeStr = switch (mode) {
      AppMode.offlineStandalone => 'offlineStandalone',
      AppMode.onlineSaas => 'onlineSaas',
      AppMode.notConfigured => '',
    };
    await _businessRepo.setSystemMetadata('app_mode', modeStr);
    notifyListeners();
  }

  Future<void> saveBusinessProfile(BusinessProfile profile) async {
    await _businessRepo.saveProfile(profile);
    _businessProfile = profile;
    notifyListeners();
  }
}
