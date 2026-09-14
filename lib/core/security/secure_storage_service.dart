import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';

class SecureStorageService {
  static final SecureStorageService _instance = SecureStorageService._internal();
  factory SecureStorageService() => _instance;
  SecureStorageService._internal();

  SharedPreferences? _prefs;

  Future<SharedPreferences> get _storage async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  Future<void> saveToken(String token) async {
    final s = await _storage;
    await s.setString(AppConstants.keyAuthToken, token);
  }

  Future<String?> getToken() async {
    final s = await _storage;
    return s.getString(AppConstants.keyAuthToken);
  }

  Future<void> saveCompanyId(String companyId) async {
    final s = await _storage;
    await s.setString(AppConstants.keyCompanyId, companyId);
  }

  Future<String?> getCompanyId() async {
    final s = await _storage;
    return s.getString(AppConstants.keyCompanyId);
  }

  Future<void> saveServerUrl(String url) async {
    final s = await _storage;
    await s.setString(AppConstants.keyCustomServerUrl, url);
  }

  Future<String?> getServerUrl() async {
    final s = await _storage;
    return s.getString(AppConstants.keyCustomServerUrl);
  }

  Future<void> clearSession() async {
    final s = await _storage;
    await s.remove(AppConstants.keyAuthToken);
    await s.remove(AppConstants.keyRefreshToken);
    await s.remove(AppConstants.keyCompanyId);
    await s.remove(AppConstants.keyUserContext);
  }
}
