import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../core/services/offline_employee_service.dart';
import '../models/employee_model.dart';
import 'auth_provider.dart';

/// Representation of an official Designation record from Tenant Master
class MasterDesignation {
  final String id;
  final String title;
  final String? code;
  final String? band;
  final int? level;
  final String? category;
  final bool isManagerial;

  const MasterDesignation({
    required this.id,
    required this.title,
    this.code,
    this.band,
    this.level,
    this.category,
    this.isManagerial = false,
  });

  factory MasterDesignation.fromJson(Map<String, dynamic> json) {
    return MasterDesignation(
      id: (json['_id'] ?? json['id'] ?? '').toString(),
      title: (json['title'] ?? json['name'] ?? '').toString().trim(),
      code: json['code']?.toString(),
      band: json['band']?.toString(),
      level: json['level'] is int ? json['level'] as int : int.tryParse(json['level']?.toString() ?? ''),
      category: json['category']?.toString(),
      isManagerial: json['isManagerial'] == true,
    );
  }
}

class EmployeeProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();
  final OfflineEmployeeService _offlineService = OfflineEmployeeService();

  List<EmployeeModel> _employees = [];
  List<EmployeeModel> _filteredEmployees = [];
  bool _isLoading = false;
  String? _errorMessage;
  String _searchQuery = '';
  String _selectedDepartment = 'All';
  String _selectedStatus = 'All';
  bool _filterBiometricsPending = false;
  List<String> _plants = [];
  List<MasterDesignation> _masterDesignations = [];
  List<String> _masterDepartments = [];
  EmployeeDirectoryStats? _serverStats;

  // Realtime WebSocket & Sync state
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _wsPingTimer;
  Timer? _wsReconnectTimer;
  bool _isRealtimeConnected = false;
  int _reconnectAttempts = 0;
  /// Bumped on every teardown so callbacks from an old socket (previous
  /// user/tenant) can never reschedule or mutate state.
  int _wsGeneration = 0;
  bool _disposed = false;
  String? _sessionToken;
  Timer? _sessionDebounce;

  bool get isRealtimeConnected => _isRealtimeConnected;
  OfflineEmployeeService get offlineService => _offlineService;

  List<EmployeeModel> get employees => _searchQuery.isEmpty &&
          _selectedDepartment == 'All' &&
          _selectedStatus == 'All' &&
          !_filterBiometricsPending
      ? _employees
      : _filteredEmployees;

  List<EmployeeModel> get allEmployees => _employees;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get searchQuery => _searchQuery;
  String get selectedDepartment => _selectedDepartment;
  String get selectedStatus => _selectedStatus;
  bool get filterBiometricsPending => _filterBiometricsPending;
  int get pendingBiometricsCount => _employees.where((e) => !e.isBiometricVerified).length;

  EmployeeDirectoryStats get stats => _serverStats ?? EmployeeDirectoryStats.fromEmployees(_employees);

  List<MasterDesignation> get masterDesignations => List.unmodifiable(_masterDesignations);

  List<String> get availableDepartments {
    final depts = <String>{
      ..._masterDepartments,
      ..._employees.map((e) => e.department).where((d) => d.trim().isNotEmpty),
    }.toList();
    depts.sort();
    return ['All', ...depts];
  }

  /// Strictly return plants from Master, supplemented only by actual workforce assignments
  List<String> get availablePlants {
    final list = <String>{
      ..._plants,
      ..._employees.map((e) => e.plantFacility ?? '').where((p) => p.trim().isNotEmpty),
    }.toList();
    list.sort();
    return list;
  }

  List<String> get availableFacilities => availablePlants;
  List<String> get availableWorkLocations => availablePlants;

  /// Strictly return designations from Organization Master (e.g. "Sr Manager" from Designations Master)
  List<String> get availableDesignations {
    if (_masterDesignations.isNotEmpty) {
      final list = _masterDesignations.map((d) => d.title).where((t) => t.isNotEmpty).toSet().toList();
      list.sort();
      return list;
    }
    // If master API has not returned designations yet, fallback strictly to non-empty
    // designations currently assigned to actual employees in directory.
    final fromEmployees = _employees
        .map((e) => e.designation.trim())
        .where((d) => d.isNotEmpty)
        .toSet()
        .toList();
    fromEmployees.sort();
    return fromEmployees;
  }

  EmployeeProvider() {
    AuthProvider.registerSessionPurgeCallback(clearWorkforce);
    ApiClient.tokenNotifier.addListener(_onTokenChanged);
    _bootstrap();
  }

  /// Loads data only when a session exists. Before login there is nothing to
  /// fetch (and unauthenticated calls just 401); login triggers [_onTokenChanged].
  Future<void> _bootstrap() async {
    try {
      await ApiClient.ensureSessionLoaded();
    } catch (_) {}
    if (_disposed) return;
    final token = ApiClient.currentToken;
    if (token == null || token.isEmpty) return;
    // Loading the session may itself have fired _onTokenChanged; load once.
    _sessionDebounce?.cancel();
    _sessionToken = token;
    await _loadInitialOfflineCache();
    _loadSessionData();
  }

  void _loadSessionData() {
    fetchEmployees();
    fetchPlantsMaster();
    fetchDesignationsMaster();
    fetchDepartmentsMaster();
    initRealtimeSync();
  }

  /// Session transitions: sign-out tears realtime down; a new sign-in (no
  /// previous token) loads data. A silent refresh of the same session keeps
  /// the socket, which was authenticated at handshake.
  void _onTokenChanged() {
    if (_disposed) return;
    final token = ApiClient.currentToken;
    if (token == null || token.isEmpty) {
      _sessionToken = null;
      _sessionDebounce?.cancel();
      _teardownRealtime();
      return;
    }
    final wasSignedOut = _sessionToken == null;
    _sessionToken = token;
    if (!wasSignedOut) return;
    // Login sets the token before the tenant id (after /me); wait briefly so
    // fetches and the company channel use the new tenant.
    _sessionDebounce?.cancel();
    _sessionDebounce = Timer(const Duration(milliseconds: 1500), () {
      if (!_disposed && ApiClient.currentToken != null) _loadSessionData();
    });
  }

  Future<void> _loadInitialOfflineCache() async {
    final cached = await _offlineService.loadCachedEmployees();
    if (cached.isNotEmpty && _employees.isEmpty) {
      _employees = cached;
      _applyFilters();
      notifyListeners();
      debugPrint('[EmployeeProvider] Restored ${_employees.length} employees instantly from offline cache');
    }
  }

  Future<void> fetchEmployees() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      // Always fetch the FULL roster. Search/department/status are applied
      // client-side in _applyFilters(). Sending them to the server used to
      // replace the master list (and the offline face-match cache) with the
      // filtered subset, so clearing the search still showed only the last
      // match until the app restarted.
      // Page through the whole roster (the server caps a page at 5000).
      const pageSize = 2000;
      final res = await _apiClient.get(
        AppConfig.employeesEndpoint,
        queryParameters: {'limit': pageSize, 'page': 1},
      );

      if (res.statusCode == 200 && res.data != null) {
        final data = res.data;
        List<dynamic>? rawList;

        if (data is List) {
          rawList = data;
        } else if (data is Map) {
          rawList = data['employees'] ?? data['data']?['employees'] ?? data['data'] ?? data['results'];
          if (data['metrics'] != null && data['metrics'] is Map) {
            final totalWorkforce = int.tryParse(data['total']?.toString() ?? '') ?? (rawList?.length ?? 0);
            _serverStats = EmployeeDirectoryStats.fromJson(Map<String, dynamic>.from(data['metrics']), totalWorkforce);
          }
          final total = int.tryParse(data['total']?.toString() ?? '') ?? 0;
          if (rawList is List && rawList.length >= pageSize && total > rawList.length) {
            rawList = List<dynamic>.from(rawList);
            for (var page = 2; rawList.length < total && page <= 10; page++) {
              final more = await _apiClient.get(AppConfig.employeesEndpoint,
                  queryParameters: {'limit': pageSize, 'page': page});
              final list = more.data is Map ? more.data['employees'] : null;
              if (list is! List || list.isEmpty) break;
              rawList.addAll(list);
            }
          }
        }

        if (rawList != null) {
          debugPrint('[EmployeeProvider] rawList received: ${rawList.length} employees');
          final fetched = <EmployeeModel>[];
          for (final item in rawList) {
            try {
              if (item is Map) {
                fetched.add(EmployeeModel.fromJson(Map<String, dynamic>.from(item)));
              }
            } catch (err, stack) {
              debugPrint('[EmployeeProvider] Error parsing employee: $err\n$stack');
            }
          }
          debugPrint('[EmployeeProvider] Successfully parsed ${fetched.length} / ${rawList.length} employees');
          _employees = fetched;
          _applyFilters();
          // The offline face roster comes from /sync/offline (it carries the mobile
          // embeddings; this list strips them), so refresh that instead of overwriting it.
          unawaited(_offlineService.syncOfflineRoster(_apiClient));
        }
      }
    } on DioException catch (e) {
      debugPrint('Employee API response code: ${e.response?.statusCode}');
      if (_employees.isEmpty) {
        final cached = await _offlineService.loadCachedEmployees();
        if (cached.isNotEmpty) {
          _employees = cached;
          debugPrint('[EmployeeProvider] Restored ${_employees.length} employees from offline cache due to network failure');
        }
      }
    } catch (e) {
      debugPrint('Employee fetch error: $e');
      if (_employees.isEmpty) {
        final cached = await _offlineService.loadCachedEmployees();
        if (cached.isNotEmpty) {
          _employees = cached;
        }
      }
    } finally {
      _isLoading = false;
      _applyFilters();
      notifyListeners();
    }
  }

  /// Wipe all tenant cached workforce data upon logout or company switch
  void clearWorkforce() {
    debugPrint('[EmployeeProvider] Purging all workforce cache and offline templates.');
    _employees = [];
    _filteredEmployees = [];
    _serverStats = null;
    _plants = [];
    _masterDesignations = [];
    _masterDepartments = [];
    _searchQuery = '';
    _selectedDepartment = 'All';
    _selectedStatus = 'All';
    _filterBiometricsPending = false;
    // The socket is authenticated as (and subscribed for) the old tenant.
    _teardownRealtime();
    _offlineService.clearAll();
    if (!_disposed) notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query.trim().toLowerCase();
    _applyFilters();
    notifyListeners();
  }

  void setDepartment(String department) {
    _selectedDepartment = department;
    _applyFilters();
    notifyListeners();
  }

  void setStatus(String status) {
    _selectedStatus = status;
    _applyFilters();
    notifyListeners();
  }

  void setFilterBiometricsPending(bool value) {
    _filterBiometricsPending = value;
    _applyFilters();
    notifyListeners();
  }

  void toggleFilterBiometricsPending() {
    _filterBiometricsPending = !_filterBiometricsPending;
    _applyFilters();
    notifyListeners();
  }

  Future<void> fetchPlantsMaster() async {
    try {
      final fetched = <String>{};

      // 1. Fetch from /api/tenant/plants (enriched plants & physical org units)
      try {
        final res = await _apiClient.get('/api/tenant/plants');
        if (res.statusCode == 200 && res.data != null && res.data is Map) {
          final raw = res.data['plants'] ?? res.data['facilities'] ?? res.data['locations'];
          if (raw is List) {
            for (final item in raw) {
              if (item is Map) {
                final name = (item['name'] ?? item['plantName'] ?? item['facilityName'])?.toString().trim();
                final code = (item['plantCode'] ?? item['code'])?.toString().trim();
                if (name != null && name.isNotEmpty) {
                  fetched.add(code != null && code.isNotEmpty ? '$name ($code)' : name);
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[EmployeeProvider] /api/tenant/plants note: $e');
      }

      // 2. Fetch from Unified Entity Engine (/api/tenant/org/entities)
      try {
        final resEnt = await _apiClient.get('/api/tenant/org/entities', queryParameters: {'limit': 200});
        if (resEnt.statusCode == 200 && resEnt.data != null && resEnt.data is Map) {
          final rawEntities = resEnt.data['entities'];
          if (rawEntities is List) {
            for (final entity in rawEntities) {
              if (entity is Map) {
                final name = entity['name']?.toString().trim();
                final code = entity['code']?.toString().trim();
                if (name != null && name.isNotEmpty) {
                  fetched.add(code != null && code.isNotEmpty ? '$name ($code)' : name);
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[EmployeeProvider] /api/tenant/org/entities note: $e');
      }

      // 3. Also query /api/tenant/org/units to ensure any hierarchy plant/unit is captured
      try {
        final resOrg = await _apiClient.get('/api/tenant/org/units');
        if (resOrg.statusCode == 200 && resOrg.data != null && resOrg.data is Map) {
          final rawUnits = resOrg.data['units'];
          if (rawUnits is List) {
            for (final unit in rawUnits) {
              if (unit is Map) {
                final name = unit['name']?.toString().trim();
                final code = unit['code']?.toString().trim();
                if (name != null && name.isNotEmpty) {
                  fetched.add(code != null && code.isNotEmpty ? '$name ($code)' : name);
                }
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[EmployeeProvider] /api/tenant/org/units note: $e');
      }

      if (fetched.isNotEmpty) {
        _plants = fetched.toList()..sort();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[EmployeeProvider] Plants/facilities master fetch error: $e');
    }
  }

  Future<void> fetchDepartmentsMaster() async {
    try {
      final fetched = <String>{};

      // 1. Fetch from /api/tenant/departments
      try {
        final res = await _apiClient.get('/api/tenant/departments');
        if (res.statusCode == 200 && res.data != null && res.data is Map) {
          final raw = res.data['departments'];
          if (raw is List) {
            for (final item in raw) {
              if (item is Map) {
                final name = (item['deptName'] ?? item['name'])?.toString().trim();
                if (name != null && name.isNotEmpty) fetched.add(name);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[EmployeeProvider] /api/tenant/departments note: $e');
      }

      // 2. Query department-type entities from Unified Entity Engine
      try {
        final resEnt = await _apiClient.get('/api/tenant/org/entities', queryParameters: {'limit': 200});
        if (resEnt.statusCode == 200 && resEnt.data != null && resEnt.data is Map) {
          final rawEntities = resEnt.data['entities'];
          if (rawEntities is List) {
            for (final entity in rawEntities) {
              if (entity is Map) {
                final type = entity['unitTypeName']?.toString().toUpperCase() ?? '';
                if (type.contains('DEPT') || type.contains('TEAM') || type.contains('POD') || type.contains('DIVISION')) {
                  final name = entity['name']?.toString().trim();
                  if (name != null && name.isNotEmpty) fetched.add(name);
                }
              }
            }
          }
        }
      } catch (_) {}

      if (fetched.isNotEmpty) {
        _masterDepartments = fetched.toList()..sort();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[EmployeeProvider] Departments master fetch error: $e');
    }
  }

  Future<void> fetchDesignationsMaster() async {
    try {
      final res = await _apiClient.get('/api/tenant/designations');
      if (res.statusCode == 200 && res.data != null && res.data is Map) {
        final raw = res.data['designations'];
        if (raw is List) {
          _masterDesignations = raw
              .whereType<Map>()
              .map((m) => MasterDesignation.fromJson(Map<String, dynamic>.from(m)))
              .where((d) => d.title.isNotEmpty)
              .toList();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[EmployeeProvider] Designations master fetch error: $e');
    }
  }

  Future<bool> createMasterDesignation({
    required String title,
    String? code,
    String? band,
    String? category,
  }) async {
    try {
      final res = await _apiClient.post(
        '/api/tenant/designations',
        data: {
          'title': title.trim(),
          if (code != null && code.isNotEmpty) 'code': code.trim(),
          if (band != null && band.isNotEmpty) 'band': band.trim(),
          if (category != null && category.isNotEmpty) 'category': category.trim(),
        },
      );
      if (res.statusCode == 200 || res.statusCode == 201) {
        await fetchDesignationsMaster();
        return true;
      }
    } catch (e) {
      debugPrint('[EmployeeProvider] Create master designation error: $e');
    }
    return false;
  }

  void _applyFilters() {
    _filteredEmployees = _employees.where((emp) {
      if (_filterBiometricsPending && emp.isBiometricVerified) {
        return false;
      }

      final matchQuery = _searchQuery.isEmpty ||
          emp.name.toLowerCase().contains(_searchQuery) ||
          emp.employeeCode.toLowerCase().contains(_searchQuery) ||
          emp.designation.toLowerCase().contains(_searchQuery) ||
          emp.department.toLowerCase().contains(_searchQuery) ||
          emp.email.toLowerCase().contains(_searchQuery) ||
          emp.phone.toLowerCase().contains(_searchQuery) ||
          emp.reportingStructure.toLowerCase().contains(_searchQuery);

      final matchDept = _selectedDepartment == 'All' || emp.department.toLowerCase() == _selectedDepartment.toLowerCase();

      final matchStatus = _selectedStatus == 'All' || emp.status.toLowerCase() == _selectedStatus.toLowerCase();

      return matchQuery && matchDept && matchStatus;
    }).toList();
  }

  Future<Map<String, dynamic>> createEmployee(EmployeeModel employee) async {
    _isLoading = true;
    notifyListeners();

    try {
      final res = await _apiClient.post(
        AppConfig.employeesEndpoint,
        data: employee.toJson(),
      );

      EmployeeModel newEmp = employee;
      if (res.statusCode == 200 || res.statusCode == 201) {
        if (res.data is Map) {
          final raw = res.data['employee'] ?? res.data['data'] ?? res.data;
          if (raw is Map) {
            newEmp = EmployeeModel.fromJson(Map<String, dynamic>.from(raw));
          }
        }
      }

      _employees.insert(0, newEmp);
      _applyFilters();
      _offlineService.upsertEmployeeOffline(newEmp);
      _isLoading = false;
      notifyListeners();
      return {'success': true, 'employee': newEmp};
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final err = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Server error creating employee');
      return {'success': false, 'error': err};
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  /// [before] is the record the edit form started from; only changed fields are sent.
  Future<Map<String, dynamic>> updateEmployee(String id, EmployeeModel updated, {EmployeeModel? before}) async {
    final base = before ?? _employees.where((e) => e.id == id).firstOrNull;
    if (base == null) {
      return {'success': false, 'error': 'This employee is no longer in the list. Refresh and try again.'};
    }
    final body = updated.toUpdateJson(base);
    if (body.isEmpty) return {'success': true, 'employee': base};

    _isLoading = true;
    notifyListeners();

    try {
      final res = await _apiClient.put(
        '${AppConfig.employeesEndpoint}/$id',
        data: body,
      );

      EmployeeModel saved = updated;
      if (res.statusCode == 200) {
        if (res.data is Map) {
          final raw = res.data['employee'] ?? res.data['data'] ?? res.data;
          if (raw is Map) {
            saved = EmployeeModel.fromJson(Map<String, dynamic>.from(raw));
          }
        }
      }

      final idx = _employees.indexWhere((e) => e.id == id);
      if (idx != -1) {
        _employees[idx] = saved;
        _applyFilters();
      }
      _offlineService.upsertEmployeeOffline(saved);

      _isLoading = false;
      notifyListeners();
      return {'success': true, 'employee': saved};
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final err = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Server error updating employee');
      return {'success': false, 'error': err};
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> uploadEmployeePhoto(
    String employeeId,
    List<int> imageBytes, {
    String filename = 'photo.jpg',
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final formData = FormData.fromMap({
        'photo': MultipartFile.fromBytes(imageBytes, filename: filename),
      });

      final res = await _apiClient.post(
        '${AppConfig.employeesEndpoint}/$employeeId/photo',
        data: formData,
      );

      // Only treat as success if server explicitly confirms it
      final bool serverSuccess = (res.statusCode == 200 || res.statusCode == 201) &&
          res.data is Map &&
          (res.data['success'] == true || res.data['photoUrl'] != null);

      if (!serverSuccess) {
        _isLoading = false;
        notifyListeners();
        final errMsg = (res.data is Map ? res.data['error']?.toString() : null) ?? 'Photo upload rejected by server';
        return {'success': false, 'error': errMsg};
      }

      final String? photoUrl = res.data['photoUrl']?.toString();

      // Update employee in local list only after confirmed success
      unawaited(_refreshOne(employeeId));

      _isLoading = false;
      notifyListeners();
      return {'success': true, 'photoUrl': photoUrl};
    } on DioException catch (e) {
      debugPrint('Employee photo upload API response: ${e.response?.statusCode}');
      _isLoading = false;
      notifyListeners();
      final err = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Photo upload failed');
      return {'success': false, 'error': err};
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> uploadEmployeeMultiAnglePhotos(
    String employeeId, {
    required List<int> centerBytes,
    List<int>? leftBytes,
    List<int>? rightBytes,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final map = <String, dynamic>{
        'center': MultipartFile.fromBytes(centerBytes, filename: 'center.jpg'),
      };
      if (leftBytes != null && leftBytes.isNotEmpty) {
        map['left'] = MultipartFile.fromBytes(leftBytes, filename: 'left.jpg');
      }
      if (rightBytes != null && rightBytes.isNotEmpty) {
        map['right'] = MultipartFile.fromBytes(rightBytes, filename: 'right.jpg');
      }

      final formData = FormData.fromMap(map);
      final res = await _apiClient.post(
        '${AppConfig.employeesEndpoint}/$employeeId/photos-multi',
        data: formData,
      );

      final bool serverSuccess = (res.statusCode == 200 || res.statusCode == 201) &&
          res.data is Map &&
          (res.data['success'] == true || res.data['photoUrl'] != null);

      if (!serverSuccess) {
        debugPrint('[EmployeeProvider] Multi-angle upload non-success: ${res.statusCode}');
        _isLoading = false;
        notifyListeners();
        final errMsg = (res.data is Map ? res.data['error']?.toString() : null) ??
            'Biometric upload rejected by server';
        return {'success': false, 'error': errMsg};
      }

      final String? photoUrl = res.data['photoUrl']?.toString();

      // Reload the server's record (photo URL, embedding state) rather than guessing.
      unawaited(_refreshOne(employeeId));

      _isLoading = false;
      notifyListeners();
      return {'success': true, 'photoUrl': photoUrl, 'actorImages': res.data['actorImages']};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      debugPrint('[EmployeeProvider] Multi-angle upload DioException: $status');
      // Only an older backend without the multi-angle route justifies the
      // single-photo fallback. Auth, validation and server errors must surface
      // to the user instead of being masked by a second upload.
      // A JSON 404 ("Employee not found") means the record is gone, not an old backend.
      final missingRecord = status == 404 && e.response?.data is Map;
      if (missingRecord) _removeLocal(employeeId);
      if (status == 405 || (status == 404 && !missingRecord)) {
        return await uploadEmployeePhoto(employeeId, centerBytes);
      }
      _isLoading = false;
      notifyListeners();
      final data = e.response?.data;
      final err = data is Map && data['error'] != null
          ? data['error'].toString()
          : (status == null
              ? 'No connection to server. Check the network and try again.'
              : 'Biometric upload failed (HTTP $status)');
      return {'success': false, 'error': err, 'retryable': status == null || status >= 500};
    } catch (e) {
      debugPrint('[EmployeeProvider] Multi-angle upload error: $e');
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Server-side registration quality gate (InsightFace: single face, size,
  /// pose, brightness, blur). Returns the FR payload (`valid`, `code`, `error`,
  /// `yaw`, ...). When the FR service cannot be reached the result carries
  /// `unavailable: true` so callers can degrade to on-device checks only,
  /// mirroring the backend's own fail-open behaviour on `/photo`.
  Future<Map<String, dynamic>> validateFaceRegistration(
    List<int> imageBytes, {
    bool requireStraight = true,
  }) async {
    try {
      final base64Image = base64Encode(imageBytes);
      final res = await _apiClient.post(
        '/api/face-recognition/validate-registration',
        data: {'photo_base64': base64Image, 'require_straight': requireStraight},
      );
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'valid': false, 'unavailable': true, 'error': 'Unexpected validation response'};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      final err = data is Map && data['error'] != null
          ? data['error'].toString()
          : (e.message ?? 'Validation check failed');
      // 400 = genuine rejection of the photo; anything else (timeouts, 5xx,
      // 503 FR down, no network) means "could not check".
      if (status == 400 && data is Map) {
        return {...Map<String, dynamic>.from(data), 'valid': false};
      }
      return {'valid': false, 'unavailable': true, 'error': err};
    } catch (e) {
      return {'valid': false, 'unavailable': true, 'error': e.toString()};
    }
  }

  /// Tenant-scoped check whether this face is already enrolled for someone
  /// else. Returns `exists`, `person_id`, `person_name`, `confidence`. A result
  /// with `checked: false` or an `error` means "unknown", never "no duplicate".
  Future<Map<String, dynamic>> checkDuplicateFace(List<int> imageBytes) async {
    try {
      final res = await _apiClient.post(
        '/api/face-recognition/check-duplicate',
        data: {'photo_base64': base64Encode(imageBytes)},
      );
      if (res.data is Map) return Map<String, dynamic>.from(res.data as Map);
      return {'exists': false, 'checked': false};
    } catch (e) {
      return {'exists': false, 'checked': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> recalculateBiometrics(String employeeId) async {
    _isLoading = true;
    notifyListeners();

    try {
      final res = await _apiClient.post('${AppConfig.employeesEndpoint}/$employeeId/recalculate-biometrics');
      _isLoading = false;
      notifyListeners();
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'success': true, 'message': 'Biometric embeddings successfully refreshed'};
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final data = e.response?.data;
      final msg = data is Map ? (data['error'] ?? data['message'])?.toString() : null;
      return {
        'success': false,
        'error': msg ?? (e.response == null ? 'No connection to server.' : 'Recalculation failed (HTTP ${e.response?.statusCode}).'),
      };
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Deletes on the server first; the local row is removed only once the
  /// server confirms. On failure the row stays and [errorMessage] explains why.
  Future<bool> deleteEmployee(String id) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _apiClient.delete('${AppConfig.employeesEndpoint}/$id');
      _employees.removeWhere((e) => e.id == id);
      _applyFilters();
      await _offlineService.removeEmployeeOffline(id);
      return true;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      final serverMsg = data is Map ? (data['error'] ?? data['message'])?.toString() : null;
      if (status == 404) {
        // Already gone on the server: reconcile locally.
        _employees.removeWhere((e) => e.id == id);
        _applyFilters();
        await _offlineService.removeEmployeeOffline(id);
        return true;
      }
      _errorMessage = serverMsg ??
          (status == 403
              ? 'You do not have permission to remove this employee.'
              : status == null
                  ? 'No connection. The employee was not removed.'
                  : 'Could not remove the employee (HTTP $status).');
      return false;
    } catch (e) {
      _errorMessage = 'Could not remove the employee: $e';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // REALTIME WEBSOCKET SYNC
  // ─────────────────────────────────────────────────────────────────────────────

  void initRealtimeSync() {
    _connectRealtimeWebSocket();
  }

  void _teardownRealtime() {
    _wsGeneration++;
    for (final t in _wsRefreshTimers.values) {
      t.cancel();
    }
    _wsRefreshTimers.clear();
    _rosterSyncTimer?.cancel();
    _wsPingTimer?.cancel();
    _wsPingTimer = null;
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    _wsSubscription?.cancel();
    _wsSubscription = null;
    try {
      _wsChannel?.sink.close();
    } catch (_) {}
    _wsChannel = null;
    _reconnectAttempts = 0;
    if (_isRealtimeConnected) {
      _isRealtimeConnected = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _connectRealtimeWebSocket() {
    if (_disposed) return;
    final token = ApiClient.currentToken;
    // No session: stay disconnected; _onTokenChanged reconnects on login.
    if (token == null || token.isEmpty) return;

    _teardownRealtime();
    final gen = _wsGeneration;

    try {
      // Token goes in Sec-WebSocket-Protocol, never the URL (proxy/access logs).
      final channel = WebSocketChannel.connect(
        Uri.parse(AppConfig.wsUrl),
        protocols: AppConfig.wsAuthProtocols(token),
      );
      _wsChannel = channel;

      channel.ready.then((_) {
        if (gen != _wsGeneration || _disposed) return;
        _isRealtimeConnected = true;
        _reconnectAttempts = 0;
        notifyListeners();
        debugPrint('[EmployeeProvider] Realtime WebSocket connected');

        // Subscribe to employees roster channel and company-scoped channel
        channel.sink.add(jsonEncode({'type': 'subscribe', 'channel': 'employees'}));
        if (ApiClient.currentCompanyId != null && ApiClient.currentCompanyId!.isNotEmpty) {
          channel.sink.add(jsonEncode({
            'type': 'subscribe',
            'channel': 'employee_${ApiClient.currentCompanyId}',
          }));
        }

        // Keep-alive heartbeat ping every 25 seconds
        _wsPingTimer?.cancel();
        _wsPingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
          try {
            channel.sink.add(jsonEncode({'type': 'ping', 'timestamp': DateTime.now().millisecondsSinceEpoch}));
          } catch (_) {}
        });
      }).catchError((err) {
        debugPrint('[EmployeeProvider] WebSocket connection error: $err');
        _scheduleWsReconnect(gen);
      });

      _wsSubscription = channel.stream.listen(
        (raw) {
          if (gen == _wsGeneration) _handleWsMessage(raw);
        },
        onError: (err) {
          debugPrint('[EmployeeProvider] WebSocket stream error: $err');
          _scheduleWsReconnect(gen);
        },
        onDone: () {
          debugPrint('[EmployeeProvider] WebSocket stream closed');
          _scheduleWsReconnect(gen);
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('[EmployeeProvider] WebSocket connection failed: $e');
      _scheduleWsReconnect(gen);
    }
  }

  /// One reconnect per failed socket: `ready` errors and stream errors for the
  /// same socket both land here, so only the first one schedules.
  void _scheduleWsReconnect(int gen) {
    if (gen != _wsGeneration || _disposed) return;
    if (_wsReconnectTimer?.isActive ?? false) return;
    _isRealtimeConnected = false;
    _wsPingTimer?.cancel();
    notifyListeners();

    final delaySeconds = min(30, 2 * (1 << min(_reconnectAttempts, 4))) + Random().nextInt(3);
    _reconnectAttempts++;
    _wsReconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      if (gen != _wsGeneration) return;
      final attempts = _reconnectAttempts;
      _connectRealtimeWebSocket();
      _reconnectAttempts = attempts; // keep backoff across the teardown
    });
  }

  final Map<String, Timer> _wsRefreshTimers = {};
  Timer? _rosterSyncTimer;

  void _handleWsMessage(dynamic raw) {
    try {
      final decoded = jsonDecode(raw.toString());
      if (decoded is! Map) return;

      // Server frames are {channel, payload: {type, event, employeeId, employee}}.
      final payload = decoded['payload'] is Map ? decoded['payload'] as Map : decoded;
      final type = (payload['type'] ?? payload['event'] ?? '').toString().replaceAll('.', '_');
      if (!type.startsWith('employee_')) return;
      final emp = payload['employee'] is Map ? payload['employee'] as Map : const {};
      final id = (payload['employeeId'] ?? emp['employeeId'] ?? emp['id'] ?? emp['_id'])?.toString();
      if (id == null || id.isEmpty) return;

      if (type == 'employee_deleted') {
        _wsRefreshTimers.remove(id)?.cancel();
        _removeLocal(id);
        return;
      }
      // Event payloads are partial (ids + a few flags); treat them as a signal
      // and reload the record. Debounced: each event arrives on several channels.
      _wsRefreshTimers.remove(id)?.cancel();
      _wsRefreshTimers[id] = Timer(const Duration(milliseconds: 400), () {
        _wsRefreshTimers.remove(id);
        unawaited(_refreshOne(id));
      });
      // New face vectors reach offline matching only through /sync/offline.
      if (type.contains('embedding') || type == 'employee_updated') {
        _rosterSyncTimer?.cancel();
        _rosterSyncTimer = Timer(const Duration(seconds: 3), () {
          unawaited(_offlineService.syncOfflineRoster(_apiClient));
        });
      }
    } catch (e) {
      debugPrint('[EmployeeProvider] WS message parse error: $e');
    }
  }

  void _removeLocal(String id) {
    _employees.removeWhere((e) => e.id == id);
    _offlineService.removeEmployeeOffline(id);
    _applyFilters();
    if (!_disposed) notifyListeners();
  }

  /// Reloads one employee from the server; drops it locally if it's gone.
  Future<void> _refreshOne(String id) async {
    if (_disposed) return;
    try {
      final res = await _apiClient.get('${AppConfig.employeesEndpoint}/$id');
      final raw = res.data is Map ? res.data['employee'] : null;
      if (raw is! Map || _disposed) return;
      final fresh = EmployeeModel.fromJson(Map<String, dynamic>.from(raw));
      final idx = _employees.indexWhere((e) => e.id == id);
      if (idx != -1) {
        _employees[idx] = fresh;
      } else {
        _employees.insert(0, fresh);
      }
      _applyFilters();
      notifyListeners();
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      // 404: deleted elsewhere. 403: moved out of this user's scope.
      if (code == 404 || code == 403) _removeLocal(id);
    } catch (e) {
      debugPrint('[EmployeeProvider] refresh $id failed: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionDebounce?.cancel();
    ApiClient.tokenNotifier.removeListener(_onTokenChanged);
    AuthProvider.unregisterSessionPurgeCallback(clearWorkforce);
    _teardownRealtime();
    super.dispose();
  }
}
