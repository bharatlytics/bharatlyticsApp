import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../network/api_client.dart';
import '../../models/employee_model.dart';

/// Offline Employee Service
/// Provides local offline persistence and edge facial recognition matching
/// when central server is unreachable or offline.
class OfflineEmployeeService {
  static const String _storageKey = 'bharatlytics_offline_employees_v2';
  static const String _syncTimestampKey = 'bharatlytics_offline_sync_timestamp';

  static final OfflineEmployeeService _instance = OfflineEmployeeService._internal();
  factory OfflineEmployeeService() => _instance;
  OfflineEmployeeService._internal();

  List<EmployeeModel> _memoryCache = [];
  DateTime? _lastSyncTime;

  List<EmployeeModel> get cachedEmployees => List.unmodifiable(_memoryCache);
  DateTime? get lastSyncTime => _lastSyncTime;
  int get cachedCount => _memoryCache.length;
  int get cachedWithMobileEmbeddingsCount =>
      _memoryCache.where((e) => e.mobileEmbedding != null && e.mobileEmbedding!.length == 512).length;

  /// Tenant of the live session. The company id lives in secure storage
  /// (loaded into ApiClient), not plaintext SharedPreferences.
  Future<String?> _sessionCompanyId(String? explicit) async {
    if (explicit != null && explicit.isNotEmpty) return explicit;
    await ApiClient.ensureSessionLoaded();
    return ApiClient.currentCompanyId;
  }

  String _getStorageKey(String? companyId) {
    if (companyId != null && companyId.isNotEmpty) {
      return 'bharatlytics_offline_employees_$companyId';
    }
    return _storageKey;
  }

  /// Load cached employees from SharedPreferences into fast in-memory cache
  Future<List<EmployeeModel>> loadCachedEmployees({String? companyId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final effectiveCompanyId = await _sessionCompanyId(companyId);
      final storageKey = _getStorageKey(effectiveCompanyId);
      final rawJson = prefs.getString(storageKey);
      final rawSync = prefs.getString('${_syncTimestampKey}_${effectiveCompanyId ?? "v2"}');

      if (rawSync != null) {
        _lastSyncTime = DateTime.tryParse(rawSync);
      }

      if (rawJson != null && rawJson.isNotEmpty) {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          _memoryCache = decoded
              .map((item) => EmployeeModel.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList();
          debugPrint('[OfflineEmployeeService] Loaded ${_memoryCache.length} cached employees for company $effectiveCompanyId '
              '($cachedWithMobileEmbeddingsCount with mobile 512-D embeddings)');
          return _memoryCache;
        }
      }
    } catch (e) {
      debugPrint('[OfflineEmployeeService] Error loading cached employees: $e');
    }
    return _memoryCache;
  }

  /// Persist an updated list of employees to SharedPreferences
  Future<void> saveCachedEmployees(List<EmployeeModel> employees, {String? companyId}) async {
    try {
      _memoryCache = List.from(employees);
      _lastSyncTime = DateTime.now();

      final prefs = await SharedPreferences.getInstance();
      final effectiveCompanyId = await _sessionCompanyId(companyId);
      if (effectiveCompanyId == null || effectiveCompanyId.isEmpty) {
        // Never write a roster under a shared, tenant-less key.
        debugPrint('[OfflineEmployeeService] No company context; offline roster kept in memory only');
        return;
      }
      final storageKey = _getStorageKey(effectiveCompanyId);

      // Only persist if payload size is reasonable (< 500 items) to prevent
      // mobile SharedPreferences XML explosion. Don't stamp a fresh sync time
      // for a roster that was not actually persisted.
      if (_memoryCache.length > 500) {
        // Drop the older persisted roster too, or a restart would load stale
        // (possibly deleted) people for offline matching.
        await prefs.remove(storageKey);
        debugPrint('[OfflineEmployeeService] ${_memoryCache.length} employees exceeds offline cap; not persisted');
        return;
      }
      final listData = _memoryCache.map((e) => e.toJson()).toList();
      await prefs.setString(storageKey, jsonEncode(listData));
      await prefs.setString('${_syncTimestampKey}_$effectiveCompanyId', _lastSyncTime!.toIso8601String());

      debugPrint('[OfflineEmployeeService] Saved ${_memoryCache.length} employees to offline storage '
          '($cachedWithMobileEmbeddingsCount with mobile embeddings)');
    } catch (e) {
      debugPrint('[OfflineEmployeeService] Error saving cached employees: $e');
    }
  }

  /// Wipe all cached offline roster data across all companies
  Future<void> clearAll() async {
    _memoryCache = [];
    _lastSyncTime = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys().where((k) => k.startsWith('bharatlytics_offline_')).toList();
      for (final k in keys) {
        await prefs.remove(k);
      }
      debugPrint('[OfflineEmployeeService] Purged all offline roster keys from device storage.');
    } catch (e) {
      debugPrint('[OfflineEmployeeService] Error clearing offline cache: $e');
    }
  }

  /// Synchronize the high-density offline roster with Mobile Embeddings from server
  Future<int> syncOfflineRoster(ApiClient apiClient) async {
    try {
      debugPrint('[OfflineEmployeeService] Syncing offline roster from /api/employees/sync/offline...');
      final res = await apiClient.get('/api/employees/sync/offline');

      if (res.statusCode == 200 && res.data != null) {
        final data = res.data;
        List<dynamic>? rawList;

        if (data is Map) {
          rawList = data['employees'] ?? data['data'];
        } else if (data is List) {
          rawList = data;
        }

        // An empty list is a real answer (everyone removed), not a failure.
        if (rawList != null) {
          final fetched = rawList
              .map((item) => EmployeeModel.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList();

          await saveCachedEmployees(fetched);
          return fetched.length;
        }
      }
    } catch (e) {
      debugPrint('[OfflineEmployeeService] Sync failed (falling back to existing cache): $e');
    }
    return _memoryCache.length;
  }

  /// Upsert single employee in offline cache (for realtime WebSocket updates)
  Future<void> upsertEmployeeOffline(EmployeeModel employee) async {
    var idx = _memoryCache.indexWhere((e) => e.id == employee.id);
    if (idx == -1 && employee.employeeCode.isNotEmpty) {
      idx = _memoryCache.indexWhere((e) => e.employeeCode.isNotEmpty && e.employeeCode == employee.employeeCode);
    }
    if (idx != -1) {
      _memoryCache[idx] = employee;
    } else {
      _memoryCache.insert(0, employee);
    }
    await saveCachedEmployees(_memoryCache);
  }

  /// Remove single employee from offline cache (for realtime WebSocket delete events)
  Future<void> removeEmployeeOffline(String employeeId) async {
    _memoryCache.removeWhere((e) => e.id == employeeId);
    await saveCachedEmployees(_memoryCache);
  }

  /// Compute L2 norm of a vector
  double _vectorNorm(List<double> vec) {
    double sum = 0.0;
    for (int i = 0; i < vec.length; i++) {
      sum += vec[i] * vec[i];
    }
    return sqrt(sum);
  }

  /// Perform edge-side face recognition match against cached mobile embeddings.
  /// mobileEmbedding is unit-normalized 512-D vector on the server.
  /// Threshold defaults to 0.58 (matching ArcFace mobile cosine boundary).
  Map<String, dynamic> matchFaceOffline(
    List<double> probeEmbedding, {
    double threshold = 0.58,
  }) {
    if (_memoryCache.isEmpty) {
      return {
        'matched': false,
        'offline_match': true,
        'error': 'Offline roster cache is empty. Connect to network to sync employee embeddings.',
      };
    }

    if (probeEmbedding.length != 512) {
      return {
        'matched': false,
        'offline_match': true,
        'error': 'Invalid probe embedding dimension: ${probeEmbedding.length} (expected 512)',
      };
    }

    // Ensure probe vector is unit normalized
    final probeNorm = _vectorNorm(probeEmbedding);
    if (probeNorm == 0.0) {
      return {
        'matched': false,
        'offline_match': true,
        'error': 'Probe embedding vector has zero magnitude',
      };
    }

    final normalizedProbe = probeNorm == 1.0
        ? probeEmbedding
        : probeEmbedding.map((v) => v / probeNorm).toList();

    EmployeeModel? bestMatch;
    double highestScore = -1.0;

    for (final employee in _memoryCache) {
      if (!employee.isActive) continue;

      final mobileEmb = employee.mobileEmbedding;
      if (mobileEmb == null || mobileEmb.length != 512) continue;

      // Cosine dot product (since both vectors are unit normalized)
      double dot = 0.0;
      for (int i = 0; i < 512; i++) {
        dot += normalizedProbe[i] * mobileEmb[i];
      }

      if (dot > highestScore) {
        highestScore = dot;
        bestMatch = employee;
      }
    }

    if (bestMatch != null && highestScore >= threshold) {
      debugPrint('[OfflineEmployeeService] MATCH FOUND! Employee: ${bestMatch.name} '
          '(${bestMatch.employeeCode}), score=${highestScore.toStringAsFixed(4)} >= $threshold');

      return {
        'matched': true,
        'offline_match': true,
        'person_name': bestMatch.name,
        'confidence': highestScore,
        'match_type': 'employee_offline_edge',
        'employee': bestMatch.toJson(),
      };
    }

    return {
      'matched': false,
      'offline_match': true,
      'confidence': highestScore > 0 ? highestScore : 0.0,
      'error': highestScore > 0
          ? 'Face not recognized in offline cache (confidence: ${(highestScore * 100).toStringAsFixed(1)}% < ${(threshold * 100).toStringAsFixed(1)}%)'
          : 'No biometric mobile template found for candidate',
    };
  }
}
