import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/user_model.dart';

class AuthProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();
  
  UserModel? _user;
  String? _token;
  bool _isLoading = false;
  String? _errorMessage;

  UserModel? get user => _user;
  String? get token => _token;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;

  // Role checks for client screens
  bool get isClientAdmin => _user?.role == 'client_admin' || _user?.role == 'admin' || _user?.role == 'super_admin';
  bool get isSecurityGuard => _user?.role == 'security_guard' || _user?.role == 'guard' || _user?.role == 'kiosk';
  bool get isEmployee => _user?.role == 'employee' || _user?.role == 'host';

  AuthProvider() {
    _loadSavedSession();
  }

  Future<void> _loadSavedSession() async {
    _isLoading = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      _token = prefs.getString('auth_token');
      final savedServerUrl = prefs.getString('custom_server_url');
      if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
        AppConfig.baseUrl = savedServerUrl;
      }

      if (_token != null && _token!.isNotEmpty) {
        await fetchProfile();
      }
    } catch (e) {
      debugPrint('Error restoring session: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> login({
    required String email,
    required String password,
    String? companyCode,
    String? serverUrl,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    if (serverUrl != null && serverUrl.isNotEmpty) {
      AppConfig.baseUrl = serverUrl;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('custom_server_url', serverUrl);
    }

    try {
      final res = await _apiClient.post(
        AppConfig.loginEndpoint,
        data: {
          'email': email.trim(),
          'password': password,
          if (companyCode != null && companyCode.isNotEmpty) 'companyCode': companyCode.trim(),
        },
      );

      final data = res.data;
      if (data['success'] == true && data['token'] != null) {
        _token = data['token'];
        
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('auth_token', _token!);
        
        if (data['user'] != null) {
          _user = UserModel.fromJson(data['user']);
          if (_user?.companyId != null) {
            await prefs.setString('company_id', _user!.companyId!);
          }
        } else {
          await fetchProfile();
        }

        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        _errorMessage = data['message'] ?? data['error'] ?? 'Invalid credentials';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _errorMessage = 'Connection failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> fetchProfile() async {
    try {
      final res = await _apiClient.get(AppConfig.userProfileEndpoint);
      if (res.data['user'] != null) {
        _user = UserModel.fromJson(res.data['user']);
        final prefs = await SharedPreferences.getInstance();
        if (_user?.companyId != null) {
          await prefs.setString('company_id', _user!.companyId!);
        }
      }
    } catch (e) {
      debugPrint('Failed to fetch profile: $e');
    }
  }

  Future<void> logout() async {
    _token = null;
    _user = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('company_id');
    notifyListeners();
  }
}
