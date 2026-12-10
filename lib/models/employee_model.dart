class EmployeeModel {
  final String id;
  final String name;
  final String employeeCode;
  final String designation;
  final String department;
  final String employmentType; // 'Permanent' or 'Contract'
  final String reportingStructure; // 'Lead: Rajiv Kumar' or 'Direct Report to Top'
  final String? reportingManagerName;
  final String? reportingManagerId;
  final int directReportsCount;
  final String email;
  final String phone;
  final String? userAccountEmail;
  final bool isBiometricVerified;
  final String status; // 'active' or 'inactive'
  final String? avatarUrl;
  final String? plantFacility;
  final DateTime? createdAt;
  final List<double>? mobileEmbedding;
  final List<double>? serverEmbedding;
  final bool hasMobileEmbedding;
  final bool hasServerEmbedding;

  const EmployeeModel({
    required this.id,
    required this.name,
    required this.employeeCode,
    required this.designation,
    required this.department,
    this.employmentType = 'Permanent',
    this.reportingStructure = 'Direct Report to Top',
    this.reportingManagerName,
    this.reportingManagerId,
    this.directReportsCount = 0,
    required this.email,
    required this.phone,
    this.userAccountEmail,
    this.isBiometricVerified = true,
    this.status = 'active',
    this.avatarUrl,
    this.plantFacility = 'Main Facility',
    this.createdAt,
    this.mobileEmbedding,
    this.serverEmbedding,
    this.hasMobileEmbedding = false,
    this.hasServerEmbedding = false,
  });

  bool get isLinkedToUser => userAccountEmail != null && userAccountEmail!.trim().isNotEmpty;
  bool get isActive => status.toLowerCase() == 'active';
  bool get isPermanent => employmentType.toLowerCase().contains('permanent');
  bool get leadsTeam => directReportsCount > 0;

  /// Resolves raw reporting IDs or manager names accurately
  String resolveManagerName(List<EmployeeModel> allEmployees) {
    // 1. If explicit reportingManagerName is provided by backend
    if (reportingManagerName != null && reportingManagerName!.trim().isNotEmpty) {
      final mgr = reportingManagerName!.trim();
      return mgr.toLowerCase().startsWith('lead:') ? mgr : 'Lead: $mgr';
    }

    // 2. If reportingStructure already contains a Lead: name
    if (reportingStructure.isNotEmpty) {
      final clean = reportingStructure.trim();
      if (clean.toLowerCase().startsWith('lead:')) {
        return clean;
      }
      if (clean != '0' &&
          clean.toLowerCase() != 'direct report to top' &&
          clean.toLowerCase() != 'direct') {
        // If it's a person name (not an ObjectId or number)
        if (!RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(clean) && !RegExp(r'^\d+$').hasMatch(clean)) {
          return 'Lead: $clean';
        }
      }
    }

    // 3. If reportingManagerId is set (ObjectId or code), find the manager in allEmployees
    final targetId = (reportingManagerId != null && reportingManagerId!.trim().isNotEmpty)
        ? reportingManagerId!.trim()
        : reportingStructure.trim();

    if (targetId.isNotEmpty && targetId != '0' && targetId.toLowerCase() != 'direct report to top') {
      final match = allEmployees.where((e) {
        return e.id == targetId ||
            e.employeeCode == targetId ||
            (int.tryParse(e.employeeCode) != null &&
                int.tryParse(targetId) != null &&
                int.tryParse(e.employeeCode) == int.tryParse(targetId));
      }).firstOrNull;

      if (match != null && match.name.isNotEmpty && match.name != 'Staff Member') {
        return 'Lead: ${match.name}';
      }
    }

    return 'Direct Report to Top';
  }

  factory EmployeeModel.fromJson(Map<String, dynamic> json) {
    // 1. Resolve Avatar URL
    final rawAvatar = json['photoUrl'] ?? json['avatarUrl'] ?? json['avatar'] ?? json['photo'] ?? json['faceImage'] ?? json['imageUrl'];
    String? resolvedAvatar;
    if (rawAvatar != null && rawAvatar.toString().trim().isNotEmpty) {
      final str = rawAvatar.toString().trim();
      final lower = str.toLowerCase();
      if (lower != 'null' && lower != 'undefined' && lower != 'none' && !lower.contains('default-avatar')) {
        resolvedAvatar = str.startsWith('/') ? 'https://app.bharatlytics.com/blgroup$str' : str;
      }
    }

    // 2. Resolve Name
    String resolvedName = '';
    if (json['employeeName'] != null && json['employeeName'].toString().trim().isNotEmpty) {
      resolvedName = json['employeeName'].toString().trim();
    } else if (json['name'] != null && json['name'].toString().trim().isNotEmpty && json['name'].toString().trim() != 'Staff Member') {
      resolvedName = json['name'].toString().trim();
    } else if (json['fullName'] != null && json['fullName'].toString().trim().isNotEmpty) {
      resolvedName = json['fullName'].toString().trim();
    } else if (json['displayName'] != null && json['displayName'].toString().trim().isNotEmpty) {
      resolvedName = json['displayName'].toString().trim();
    } else if (json['empName'] != null && json['empName'].toString().trim().isNotEmpty) {
      resolvedName = json['empName'].toString().trim();
    } else if (json['firstName'] != null) {
      final first = json['firstName'].toString().trim();
      final last = json['lastName']?.toString().trim() ?? '';
      resolvedName = '$first $last'.trim();
    } else if (json['user'] is Map && json['user']['name'] != null) {
      resolvedName = json['user']['name'].toString().trim();
    } else if (json['email'] != null && json['email'].toString().contains('@')) {
      final handle = json['email'].toString().split('@').first;
      resolvedName = handle.split(RegExp(r'[._-]')).map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '').join(' ');
    }
    if (resolvedName.isEmpty) resolvedName = 'Staff Member';

    // 3. Resolve Employee Code / Badge (Never a 24-character Mongo ObjectId)
    bool isInvalidCode(String s) => s.isEmpty || s == '00000' || (s.length == 24 && RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(s));

    String resolvedCode = '';
    final candidates = [
      json['employeeCode'],
      json['empCode'],
      json['badgeCode'],
      json['code'],
      json['badgeId'],
      json['badge'],
      json['punchCode'],
      json['idNumber'],
      json['employeeNumber'],
      json['employeeId'],
    ];

    for (final c in candidates) {
      if (c != null) {
        final str = c.toString().trim();
        if (!isInvalidCode(str)) {
          resolvedCode = str;
          break;
        }
      }
    }

    if (resolvedCode.isEmpty) {
      if (json['_id'] != null) {
        final rawId = json['_id'].toString().trim();
        resolvedCode = rawId.length > 5 ? rawId.substring(rawId.length - 5).toUpperCase() : rawId;
      } else {
        resolvedCode = '101';
      }
    }

    // 4. Resolve Department (supports Object or String)
    String resolvedDept = 'Manufacturing Ops';
    if (json['department'] is Map) {
      resolvedDept = json['department']['name']?.toString() ?? json['department']['title']?.toString() ?? 'Manufacturing Ops';
    // `department` is the field the server and web edit; `employeeDepartment`
    // is a legacy copy older app builds wrote, which goes stale after edits.
    } else if (json['department'] != null && json['department'].toString().trim().isNotEmpty) {
      resolvedDept = json['department'].toString().trim();
    } else if (json['employeeDepartment'] != null && json['employeeDepartment'].toString().trim().isNotEmpty) {
      resolvedDept = json['employeeDepartment'].toString().trim();
    } else if (json['dept'] != null && json['dept'].toString().trim().isNotEmpty) {
      resolvedDept = json['dept'].toString().trim();
    } else if (json['departmentName'] != null && json['departmentName'].toString().trim().isNotEmpty) {
      resolvedDept = json['departmentName'].toString().trim();
    }

    // 5. Resolve Designation (supports Object or String)
    String resolvedDesignation = 'Shopfloor Operator';
    if (json['designation'] is Map) {
      resolvedDesignation = json['designation']['name']?.toString() ?? json['designation']['title']?.toString() ?? 'Shopfloor Operator';
    } else if (json['employeeDesignation'] != null && json['employeeDesignation'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['employeeDesignation'].toString().trim();
    } else if (json['designation'] != null && json['designation'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['designation'].toString().trim();
    } else if (json['title'] != null && json['title'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['title'].toString().trim();
    } else if (json['jobTitle'] != null && json['jobTitle'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['jobTitle'].toString().trim();
    } else if (json['position'] != null && json['position'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['position'].toString().trim();
    } else if (json['role'] != null && json['role'].toString().trim().isNotEmpty) {
      resolvedDesignation = json['role'].toString().trim();
    }

    // 6. Resolve Reporting Structure (PRIORITIZING reportingManagerName)
    final mgrName = json['reportingManagerName']?.toString().trim();
    final mgrId = json['reportingManagerId']?.toString().trim();
    final reportsCount = int.tryParse(json['directReportsCount']?.toString() ?? '0') ?? 0;

    String resolvedReporting = 'Direct Report to Top';
    // Server records always carry reportingManagerId/Name; when present they're the
    // truth, even if empty (manager removed). The legacy keys below are fallbacks only.
    final serverOwnsManager = json.containsKey('reportingManagerId') || json.containsKey('reportingManagerName');
    if (mgrName != null && mgrName.isNotEmpty) {
      resolvedReporting = mgrName.toLowerCase().startsWith('lead:') ? mgrName : 'Lead: $mgrName';
    } else if (serverOwnsManager) {
      if (mgrId != null && mgrId.isNotEmpty) resolvedReporting = mgrId;
    } else if (json['reportingStructure'] != null && json['reportingStructure'].toString().trim().isNotEmpty) {
      resolvedReporting = json['reportingStructure'].toString().trim();
    } else if (json['reportingManager'] is Map) {
      final mName = json['reportingManager']['name'] ?? json['reportingManager']['fullName'];
      if (mName != null) resolvedReporting = 'Lead: $mName';
    } else if (json['reportingManager'] != null && json['reportingManager'].toString().trim().isNotEmpty) {
      final mgr = json['reportingManager'].toString().trim();
      resolvedReporting = mgr.toLowerCase().startsWith('lead:') ? mgr : 'Lead: $mgr';
    } else if (json['supervisor'] != null && json['supervisor'].toString().trim().isNotEmpty) {
      final sup = json['supervisor'].toString().trim();
      resolvedReporting = sup.toLowerCase().startsWith('lead:') ? sup : 'Lead: $sup';
    } else if (json['manager'] is Map) {
      final mName = json['manager']['name'] ?? json['manager']['fullName'];
      if (mName != null) resolvedReporting = 'Lead: $mName';
    } else if (mgrId != null && mgrId.isNotEmpty) {
      resolvedReporting = mgrId;
    }

    // 7. Resolve Linked User Email
    String? linkedUser;
    if (json['linkedUserAccount'] is Map && json['linkedUserAccount']['email'] != null) {
      linkedUser = json['linkedUserAccount']['email'].toString().trim();
    } else if (json['userAccountEmail'] != null && json['userAccountEmail'].toString().trim().isNotEmpty) {
      linkedUser = json['userAccountEmail'].toString().trim();
    } else if (json['user'] is Map && json['user']['email'] != null) {
      linkedUser = json['user']['email'].toString().trim();
    } else if (json['linkedUserEmail'] != null && json['linkedUserEmail'].toString().trim().isNotEmpty) {
      linkedUser = json['linkedUserEmail'].toString().trim();
    } else if (json['userEmail'] != null && json['userEmail'].toString().trim().isNotEmpty) {
      linkedUser = json['userEmail'].toString().trim();
    } else if (json['hasUserAccount'] == true || json['isUserAccount'] == true) {
      linkedUser = json['email']?.toString();
    }

    // 8. Resolve Phone & Email
    final emailVal = json['employeeEmail']?.toString() ?? json['email']?.toString() ?? '';
    final phoneVal = json['employeeMobile']?.toString() ??
        json['mobile']?.toString() ??
        json['phone']?.toString() ??
        json['phoneNumber']?.toString() ??
        json['contactNumber']?.toString() ??
        '';

    // 9. Resolve Biometrics & Dual Embeddings
    List<double>? parseEmbeddingList(dynamic raw) {
      if (raw == null) return null;
      if (raw is List) {
        if (raw.isEmpty) return null;
        if (raw.first is List) {
          final firstList = raw.first as List;
          return firstList.map((e) => double.tryParse(e.toString()) ?? 0.0).toList();
        }
        return raw.map((e) => double.tryParse(e.toString()) ?? 0.0).toList();
      }
      return null;
    }

    final rawMobile = json['mobileEmbedding'] ??
        json['embedding_mobile'] ??
        (json['faceEmbeddings'] is Map ? json['faceEmbeddings']['mobile'] : null);
    final mobileEmb = parseEmbeddingList(rawMobile);

    final rawServer = json['serverEmbedding'] ??
        json['embedding_arcface'] ??
        json['embedding'] ??
        (json['faceEmbeddings'] is Map ? json['faceEmbeddings']['server'] : null);
    final serverEmb = parseEmbeddingList(rawServer);

    final bool hasMobile = json['hasMobileEmbedding'] == true || (mobileEmb != null && mobileEmb.isNotEmpty);
    final bool hasServer = json['hasServerEmbedding'] == true || (serverEmb != null && serverEmb.isNotEmpty) || json['embeddingFileId'] != null;

    // Every record carries empty faceEmbeddings/faceEmbeddingFiles objects, so
    // their presence means nothing; trust the server flag and real vectors.
    final isBio = json['isBiometricVerified'] == true ||
        hasServer ||
        hasMobile ||
        json['embeddingState'] == 'formed' ||
        (json['embeddingStates'] is Map && json['embeddingStates']['web'] == 'formed') ||
        json['hasEmbedding'] == true;

    // 10. Resolve Status
    final statusVal = json['status']?.toString().toLowerCase() ?? (json['isActive'] == false ? 'inactive' : 'active');

    return EmployeeModel(
      id: json['_id']?.toString() ??
          json['id']?.toString() ??
          (RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(json['employeeId']?.toString() ?? '')
              ? json['employeeId'].toString()
              : 'emp_${DateTime.now().millisecondsSinceEpoch}'),
      name: resolvedName,
      employeeCode: resolvedCode,
      designation: resolvedDesignation,
      department: resolvedDept,
      employmentType: json['workerType']?.toString() ?? json['employmentType']?.toString() ?? 'Permanent Employee',
      reportingStructure: resolvedReporting,
      reportingManagerName: mgrName,
      reportingManagerId: mgrId,
      directReportsCount: reportsCount,
      email: emailVal,
      phone: phoneVal,
      userAccountEmail: linkedUser,
      isBiometricVerified: isBio,
      status: statusVal,
      avatarUrl: resolvedAvatar,
      plantFacility: json['plantLocation']?.toString() ??
          json['plantFacility']?.toString() ??
          json['facility']?.toString() ??
          json['workLocation']?.toString() ??
          json['location']?.toString() ??
          json['orgUnitName']?.toString() ??
          '',
      createdAt: json['createdAt'] != null ? DateTime.tryParse(json['createdAt'].toString()) : null,
      mobileEmbedding: mobileEmb,
      serverEmbedding: serverEmb,
      hasMobileEmbedding: hasMobile,
      hasServerEmbedding: hasServer,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'employeeName': name,
      'name': name,
      'employeeId': employeeCode,
      'empCode': employeeCode,
      'employeeDesignation': designation,
      'designation': designation,
      'department': department,
      'employeeDepartment': department,
      'workerType': employmentType,
      'employmentType': employmentType,
      'reportingStructure': reportingStructure,
      'reportingManagerName': reportingManagerName ?? (reportingStructure.startsWith('Lead: ') ? reportingStructure.replaceFirst('Lead: ', '') : ''),
      'reportingManagerId': reportingManagerId,
      'employeeEmail': email,
      'email': email,
      'employeeMobile': phone,
      'phone': phone,
      'userAccountEmail': userAccountEmail,
      'isBiometricVerified': isBiometricVerified,
      'status': status,
      'photoUrl': avatarUrl,
      'plantLocation': plantFacility,
      'workLocation': plantFacility,
      'facility': plantFacility,
      'mobileEmbedding': mobileEmbedding,
      'embedding_mobile': mobileEmbedding,
      'hasMobileEmbedding': hasMobileEmbedding,
      'hasServerEmbedding': hasServerEmbedding,
    };
  }

  /// PUT body with only the fields the user changed relative to [before].
  ///
  /// PUT /api/employees/:id `$set`s whatever it receives, so sending the full
  /// model wrote parse-time fallbacks (badge from the id, default department,
  /// absolute photo URL, null mobile embedding) over real data, and made
  /// non-admin edits fail on unchanged admin-only fields.
  Map<String, dynamic> toUpdateJson(EmployeeModel before) {
    final m = <String, dynamic>{};
    void put(String key, Object? now, Object? was) {
      if ((now ?? '').toString().trim() != (was ?? '').toString().trim()) m[key] = now;
    }

    put('employeeName', name, before.name);
    put('employeeId', employeeCode, before.employeeCode);
    put('employeeDesignation', designation, before.designation);
    put('department', department, before.department);
    // Keep the legacy copy in step so no reader sees the old value.
    if (m.containsKey('department')) m['employeeDepartment'] = department;
    put('workerType', employmentType, before.employmentType);
    put('employeeEmail', email, before.email);
    put('employeeMobile', phone, before.phone);
    put('status', status, before.status);
    put('plantLocation', plantFacility, before.plantFacility);
    // The server resolves the manager's name from the id. Older records may hold
    // the manager by name only (no id), so a change of name counts too; removing
    // the manager sends null, which clears both id and name server-side.
    final idChanged = (reportingManagerId ?? '') != (before.reportingManagerId ?? '');
    final nameChanged =
        (reportingManagerName ?? '').trim() != (before.reportingManagerName ?? '').trim() ||
            reportingStructure.trim() != before.reportingStructure.trim();
    if (idChanged || nameChanged) {
      m['reportingManagerId'] = reportingManagerId;
      // Clear the legacy display copy older builds wrote.
      m['reportingStructure'] = '';
    }
    return m;
  }

  EmployeeModel copyWith({
    String? id,
    String? name,
    String? employeeCode,
    String? designation,
    String? department,
    String? employmentType,
    String? reportingStructure,
    String? reportingManagerName,
    String? reportingManagerId,
    int? directReportsCount,
    String? email,
    String? phone,
    String? userAccountEmail,
    bool? isBiometricVerified,
    String? status,
    String? avatarUrl,
    String? plantFacility,
    DateTime? createdAt,
    List<double>? mobileEmbedding,
    List<double>? serverEmbedding,
    bool? hasMobileEmbedding,
    bool? hasServerEmbedding,
  }) {
    return EmployeeModel(
      id: id ?? this.id,
      name: name ?? this.name,
      employeeCode: employeeCode ?? this.employeeCode,
      designation: designation ?? this.designation,
      department: department ?? this.department,
      employmentType: employmentType ?? this.employmentType,
      reportingStructure: reportingStructure ?? this.reportingStructure,
      reportingManagerName: reportingManagerName ?? this.reportingManagerName,
      reportingManagerId: reportingManagerId ?? this.reportingManagerId,
      directReportsCount: directReportsCount ?? this.directReportsCount,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      userAccountEmail: userAccountEmail ?? this.userAccountEmail,
      isBiometricVerified: isBiometricVerified ?? this.isBiometricVerified,
      status: status ?? this.status,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      plantFacility: plantFacility ?? this.plantFacility,
      createdAt: createdAt ?? this.createdAt,
      mobileEmbedding: mobileEmbedding ?? this.mobileEmbedding,
      serverEmbedding: serverEmbedding ?? this.serverEmbedding,
      hasMobileEmbedding: hasMobileEmbedding ?? this.hasMobileEmbedding,
      hasServerEmbedding: hasServerEmbedding ?? this.hasServerEmbedding,
    );
  }
}

class EmployeeDirectoryStats {
  final int totalWorkforce;
  final int activeStaff;
  final int inactiveStaff;
  final int permanentCount;
  final int contractCount;
  final int linkedUserCount;
  final int unlinkedUserCount;

  const EmployeeDirectoryStats({
    required this.totalWorkforce,
    required this.activeStaff,
    required this.inactiveStaff,
    required this.permanentCount,
    required this.contractCount,
    required this.linkedUserCount,
    required this.unlinkedUserCount,
  });

  factory EmployeeDirectoryStats.fromJson(Map<String, dynamic> json, int fallbackTotal) {
    return EmployeeDirectoryStats(
      totalWorkforce: int.tryParse(json['totalWorkforce']?.toString() ?? '') ?? fallbackTotal,
      activeStaff: int.tryParse(json['activeCount']?.toString() ?? '') ?? 0,
      inactiveStaff: int.tryParse(json['inactiveCount']?.toString() ?? '') ?? 0,
      permanentCount: int.tryParse(json['permanentCount']?.toString() ?? '') ?? 0,
      contractCount: int.tryParse(json['contractualCount']?.toString() ?? '') ?? 0,
      linkedUserCount: int.tryParse(json['linkedUserCount']?.toString() ?? '') ?? 0,
      unlinkedUserCount: int.tryParse(json['unlinkedUserCount']?.toString() ?? '') ?? 0,
    );
  }

  factory EmployeeDirectoryStats.fromEmployees(List<EmployeeModel> list) {
    int total = list.length;
    int active = 0;
    int inactive = 0;
    int permanent = 0;
    int contract = 0;
    int linked = 0;
    int unlinked = 0;

    for (final emp in list) {
      if (emp.isActive) {
        active++;
      } else {
        inactive++;
      }

      if (emp.isPermanent) {
        permanent++;
      } else {
        contract++;
      }

      if (emp.isLinkedToUser) {
        linked++;
      } else {
        unlinked++;
      }
    }

    return EmployeeDirectoryStats(
      totalWorkforce: total,
      activeStaff: active,
      inactiveStaff: inactive,
      permanentCount: permanent,
      contractCount: contract,
      linkedUserCount: linked,
      unlinkedUserCount: unlinked,
    );
  }
}
