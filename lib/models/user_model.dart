import 'package:flutter/material.dart';

class AccessibleApp {
  final String id;
  final String title;
  final String? shortTitle;
  final String category;
  final String description;
  final IconData icon;
  final String badgeText;
  final Color badgeColor;
  final Color accentGradientStart;
  final Color accentGradientEnd;
  final bool isEnabled;
  final bool isAuthorized;
  final String requiredRole;

  const AccessibleApp({
    required this.id,
    required this.title,
    this.shortTitle,
    required this.category,
    required this.description,
    required this.icon,
    required this.badgeText,
    required this.badgeColor,
    required this.accentGradientStart,
    required this.accentGradientEnd,
    this.isEnabled = true,
    this.isAuthorized = true,
    this.requiredRole = 'Enterprise IT Provisioning',
  });

  String get displayName => (shortTitle != null && shortTitle!.isNotEmpty) ? shortTitle! : title;

  AccessibleApp copyWith({
    bool? isAuthorized,
  }) {
    return AccessibleApp(
      id: id,
      title: title,
      shortTitle: shortTitle,
      category: category,
      description: description,
      icon: icon,
      badgeText: badgeText,
      badgeColor: badgeColor,
      accentGradientStart: accentGradientStart,
      accentGradientEnd: accentGradientEnd,
      isEnabled: isEnabled,
      isAuthorized: isAuthorized ?? this.isAuthorized,
      requiredRole: requiredRole,
    );
  }
}

class UserModel {
  final String id;
  final String email;
  final String name;
  final String role; // 'client_admin', 'company_super_admin', 'facility_manager', 'employee', 'security_guard', 'super_admin'
  final List<String> roles;
  final List<String> attachedIamRoles;
  final String? linkedEmployeeName;
  final String? linkedEmployeeCode;
  /// Mongo _id of the employee record linked to this account (the VMS host id).
  final String? linkedEmployeeId;
  final List<String> effectiveRbacModules;
  /// Modules the COMPANY has actually subscribed to (from company.enabledModules in the JWT).
  /// This gates the app launcher — only subscribed modules are visible at all.
  final List<String> companyEnabledModules;
  final String? companyId;
  final String? companyName;
  final String? companyCode;
  final String? companyLogo;
  final String? avatarUrl;
  final String? department;
  final String? designation;
  final bool biometricsActive;
  final bool isDevice;
  final List<String> permissions;
  final Map<String, dynamic> effectivePlatformPermissions;

  /// Permission grants the server enforces for this session, e.g.
  /// `vms.gate:manage`, `vms.*:view`, `*` (see the platform RBAC standard).
  /// Null when the server did not send them (older server or an old cached
  /// profile); RbacPolicy then falls back to its role-name rules.
  final List<String>? grants;
  final List<Map<String, dynamic>> activeSessions;

  /// IAM data-scope resolved by the backend: 'self' | 'department' | 'plant' | 'company'.
  final String dataScope;
  final List<String> allowedDepartments;
  final List<String> allowedPlants;

  /// Transient flag: a neutral placeholder built from a restored token before the
  /// real profile has loaded. Never persisted, never admin. The UI should show a
  /// "restoring session" state and hide every privileged surface while this is true.
  final bool isProvisional;

  String get companyInitials {
    final name = (companyName ?? '').trim();
    if (name.isEmpty) return 'ENT';
    final parts = name.split(RegExp(r'\s+'));
    final initials = parts.map((p) => p.isNotEmpty ? p[0].toUpperCase() : '').take(3).join();
    return initials.isNotEmpty ? initials : 'ENT';
  }

  UserModel({
    required this.id,
    required this.email,
    required this.name,
    required this.role,
    this.roles = const [],
    this.attachedIamRoles = const [],
    this.linkedEmployeeName,
    this.linkedEmployeeCode,
    this.linkedEmployeeId,
    this.effectiveRbacModules = const [],
    this.companyEnabledModules = const ['vms', 'hrms'],
    this.companyId,
    this.companyName,
    this.companyCode,
    this.companyLogo,
    this.avatarUrl,
    this.department,
    this.designation,
    this.biometricsActive = true,
    this.isDevice = false,
    this.permissions = const [],
    this.effectivePlatformPermissions = const {},
    this.grants,
    this.activeSessions = const [],
    this.dataScope = 'self',
    this.allowedDepartments = const ['*'],
    this.allowedPlants = const ['*'],
    this.isProvisional = false,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final company = json['company'] is Map ? json['company'] as Map<String, dynamic> : null;
    
    // Resolve full company logo URL if relative
    String? rawLogo = json['companyLogo'] ??
        json['logoUrl'] ??
        company?['logo'] ??
        company?['logoUrl'] ??
        company?['companyLogo'];

    if (rawLogo != null && rawLogo.toString().trim().isNotEmpty) {
      final strLogo = rawLogo.toString().trim();
      if (strLogo.contains('branding/logo/6a9e94c116419e7fff7941ca')) {
        // This is Bharatlytics platform branding, not the tenant company logo
        rawLogo = null;
      } else if (strLogo.startsWith('/')) {
        rawLogo = 'https://app.bharatlytics.com/blgroup$strLogo';
      }
    } else {
      rawLogo = null;
    }

    final bioInfo = json['biometricInfo'] is Map ? json['biometricInfo'] as Map : null;
    final linkedEmpMap = json['linkedEmployee'] is Map ? json['linkedEmployee'] as Map : null;

    String? rawAvatar = json['avatarUrl'] ??
        json['photoUrl'] ??
        bioInfo?['photoUrl']?.toString() ??
        linkedEmpMap?['photoUrl']?.toString() ??
        json['avatar'] ??
        json['profilePicture'];
    if (rawAvatar != null && rawAvatar.isNotEmpty && rawAvatar.startsWith('/')) {
      rawAvatar = 'https://app.bharatlytics.com/blgroup$rawAvatar';
    }

    final rawName = json['name'] ?? json['fullName'] ?? json['displayName'];
    final emailVal = json['email']?.toString() ?? '';
    String computedName = 'Enterprise User';
    if (rawName != null && rawName.toString().trim().isNotEmpty && rawName.toString().trim() != 'Enterprise User') {
      computedName = rawName.toString().trim();
    } else if (emailVal.isNotEmpty) {
      final handle = emailVal.split('@').first;
      computedName = handle.split(RegExp(r'[._-]')).map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '').join(' ');
    }

    final roleVal = json['role']?.toString() ??
        (json['roles'] is List && (json['roles'] as List).isNotEmpty ? (json['roles'] as List).first.toString() : 'employee');

    final rolesList = json['roles'] is List && (json['roles'] as List).isNotEmpty
        ? List<String>.from((json['roles'] as List).map((r) => r.toString()))
        : [roleVal];

    // Parse IAM Attached Roles
    final List<String> iamRoles = [];
    void addRoleItem(dynamic r) {
      if (r == null) return;
      if (r is Map) {
        final roleName = r['name'] ?? r['title'] ?? r['roleName'] ?? r['displayName'] ?? r['slug'];
        if (roleName != null && roleName.toString().trim().isNotEmpty) {
          iamRoles.add(roleName.toString().trim());
        }
      } else {
        final s = r.toString().trim();
        if (s.isNotEmpty) iamRoles.add(s);
      }
    }

    if (json['attachedIamRoles'] is List && (json['attachedIamRoles'] as List).isNotEmpty) {
      for (final r in (json['attachedIamRoles'] as List)) {
        addRoleItem(r);
      }
    } else if (json['selectedRoles'] is List && (json['selectedRoles'] as List).isNotEmpty) {
      for (final r in (json['selectedRoles'] as List)) {
        addRoleItem(r);
      }
    } else if (rolesList.isNotEmpty) {
      iamRoles.addAll(rolesList);
    }

    // Parse Linked Employee Info
    String? empName = json['linkedEmployeeName'] ?? json['linkedEmployee']?['name'];
    String? empCode = json['linkedEmployeeCode'] ?? json['linkedEmployee']?['employeeCode'] ?? json['employeeCode'];
    if (json['linkedEmployee'] is Map) {
      empName ??= json['linkedEmployee']['name']?.toString();
      empCode ??= json['linkedEmployee']['employeeCode']?.toString();
    }
    // Clean up empCode: if it is a Mongo ObjectId or long hex hash, discard it so UI never displays an ObjectId
    if (empCode != null && (UserModel.isMongoObjectId(empCode) || RegExp(r'^[0-9a-fA-F]{16,}$').hasMatch(empCode.trim()))) {
      empCode = null;
    }

    // Parse Effective RBAC Modules (user-level IAM)
    final List<String> rbacModules = [];
    if (json['allowedModules'] is List && (json['allowedModules'] as List).isNotEmpty) {
      rbacModules.addAll((json['allowedModules'] as List).map((m) => m.toString()));
    } else if (json['effectiveRbacModules'] is List && (json['effectiveRbacModules'] as List).isNotEmpty) {
      rbacModules.addAll((json['effectiveRbacModules'] as List).map((m) => m.toString()));
    } else {
      rbacModules.addAll([]);
    }

    // Parse Company Subscription Modules (company-level entitlements)
    final List<String> companyModules = [];
    if (json['enabledModules'] is List && (json['enabledModules'] as List).isNotEmpty) {
      companyModules.addAll((json['enabledModules'] as List).map((m) => m.toString().toLowerCase()));
    } else if (company?['enabledModules'] is List && (company!['enabledModules'] as List).isNotEmpty) {
      companyModules.addAll((company['enabledModules'] as List).map((m) => m.toString().toLowerCase()));
    } else {
      // Safe baseline: only VMS + HRMS if server doesn't send company modules
      companyModules.addAll(['vms', 'hrms']);
    }

    // Parse Active Sessions / Devices
    final List<Map<String, dynamic>> sessions = [];
    if (json['activeSessions'] is List) {
      for (final s in (json['activeSessions'] as List)) {
        if (s is Map) sessions.add(Map<String, dynamic>.from(s));
      }
    }

    // Parse Effective Platform Permissions
    final Map<String, dynamic> platformPerms = {};
    if (json['effectivePlatformPermissions'] is Map) {
      (json['effectivePlatformPermissions'] as Map).forEach((k, v) {
        if (v is Map) {
          platformPerms[k.toString()] = Map<String, dynamic>.from(v);
        } else {
          platformPerms[k.toString()] = v;
        }
      });
    }

    final resolvedCompanyName = json['companyName']?.toString() ??
        company?['companyName']?.toString() ??
        company?['name']?.toString() ??
        json['organization']?.toString() ??
        'Enterprise Portal';

    final compInitials = resolvedCompanyName.trim().isNotEmpty
        ? resolvedCompanyName.trim().split(RegExp(r'\s+')).map((w) => w.isNotEmpty ? w[0] : '').join().toUpperCase()
        : 'ENT';

    final resolvedCompanyCode = json['companyCode']?.toString() ??
        company?['companyCode']?.toString() ??
        company?['code']?.toString() ??
        (compInitials.length > 5 ? compInitials.substring(0, 5) : compInitials);

    final bool isBioActive = json['biometricsActive'] == true ||
        json['faceEnrolled'] == true ||
        bioInfo?['registered'] == true ||
        bioInfo?['isBiometricRegistered'] == true ||
        (linkedEmpMap != null && linkedEmpMap['isBiometricRegistered'] == true) ||
        (rawAvatar != null && rawAvatar.isNotEmpty && !rawAvatar.contains('default'));

    return UserModel(
      id: json['_id']?.toString() ?? json['id']?.toString() ?? '',
      email: emailVal,
      name: computedName,
      role: roleVal,
      roles: rolesList,
      attachedIamRoles: iamRoles,
      linkedEmployeeName: empName ?? computedName,
      linkedEmployeeCode: empCode,
      linkedEmployeeId: (json['linkedEmployeeId'] ??
              (json['linkedEmployee'] is Map ? json['linkedEmployee']['id'] : null))
          ?.toString(),
      effectiveRbacModules: rbacModules,
      companyEnabledModules: companyModules,
      companyId: json['companyId']?.toString() ?? company?['_id']?.toString() ?? company?['id']?.toString(),
      companyName: resolvedCompanyName,
      companyCode: resolvedCompanyCode,
      companyLogo: rawLogo,
      avatarUrl: rawAvatar,
      department: json['department']?.toString() ?? 'Operations & Security Intelligence',
      designation: json['designation']?.toString() ?? json['title']?.toString() ?? 'Platform Member',
      biometricsActive: isBioActive,
      isDevice: json['isDevice'] == true ||
          json['isKiosk'] == true ||
          rolesList.contains('device_kiosk') ||
          roleVal == 'device_kiosk' ||
          roleVal == 'kiosk',
      dataScope: (json['dataScope'] ?? 'self').toString().toLowerCase(),
      allowedDepartments: json['allowedDepartments'] is List && (json['allowedDepartments'] as List).isNotEmpty
          ? List<String>.from((json['allowedDepartments'] as List).map((e) => e.toString()))
          : const ['*'],
      allowedPlants: json['allowedPlants'] is List && (json['allowedPlants'] as List).isNotEmpty
          ? List<String>.from((json['allowedPlants'] as List).map((e) => e.toString()))
          : const ['*'],
      permissions: json['permissions'] is List ? List<String>.from(json['permissions']) : [],
      effectivePlatformPermissions: platformPerms,
      grants: json['grants'] is List ? List<String>.from((json['grants'] as List).map((e) => e.toString())) : null,
      activeSessions: sessions,
    );
  }

  // ─── Module entitlement helpers ──────────────────────────────────────────

  /// Whether the COMPANY has subscribed to this module key.
  /// Module keys from backend: 'vms', 'hrms', 'people-tracking', 'room-booking', 'canteen', 'ai-agents'
  bool _companyHasModule(List<String> companyModuleKeys) {
    final enabled = companyEnabledModules.map((m) => m.toLowerCase()).toSet();
    if (enabled.contains('*')) return true;
    return companyModuleKeys.any((k) => enabled.contains(k));
  }

  /// Whether the USER has RBAC permission for this module.
  bool _userHasRbac(List<String> keys) {
    final modules = effectiveRbacModules.map((m) => m.toLowerCase()).toList();
    final roleLower = role.toLowerCase();

    // Platform super_admin is strictly for company tenant management, not operational tenant micro-apps
    if (roleLower == 'super_admin') {
      return false;
    }

    if (modules.contains('*')) {
      return true;
    }

    // If the user has an explicit module restriction, strictly enforce it
    if (modules.isNotEmpty) {
      return keys.any((k) => modules.contains(k));
    }

    // Company super admin with no explicit restrictions inherits company entitlement
    if (roleLower == 'company_super_admin' || roleLower == 'admin') {
      return true;
    }

    for (final k in keys) {
      if (permissions.any((p) => p.toLowerCase().contains(k))) { return true; }
    }
    return false;
  }

  // Returns only the apps this user can access:
  // App must be BOTH company-subscribed AND user RBAC-permitted.
  List<AccessibleApp> get accessibleApps {
    final List<AccessibleApp> apps = [];

    for (final app in defaultApps) {
      bool companyOk = false;
      bool userOk = false;

      if (app.id == 'vms_gatekeeper') {
        companyOk = _companyHasModule(['vms', 'visitor-management']);
        userOk = _userHasRbac(['vms', 'visitor-management', 'gatekeeper', 'visitor']);
      } else if (app.id == 'hrms_attendance') {
        companyOk = _companyHasModule(['hrms', 'attendance', 'workforce']);
        userOk = _userHasRbac(['hrms', 'attendance', 'workforce', 'employees']);
      } else if (app.id == 'cctv_vision') {
        companyOk = _companyHasModule(['people-tracking', 'cctv', 'surveillance']);
        userOk = _userHasRbac(['people-tracking', 'tracking', 'cctv', 'surveillance', 'vision']);
      } else if (app.id == 'meeting_room_booking') {
        companyOk = _companyHasModule(['room-booking', 'meeting', 'facilities']);
        userOk = _userHasRbac(['meeting', 'room', 'facilities', 'booking']);
      } else if (app.id == 'canteen_management') {
        companyOk = _companyHasModule(['canteen', 'food', 'meals']);
        userOk = _userHasRbac(['canteen', 'food', 'meals', 'catering']);
      } else if (app.id == 'ai_nexus') {
        companyOk = _companyHasModule(['ai-agents', 'ai', 'nexus']);
        userOk = _userHasRbac(['ai', 'ai_nexus', 'nexus', 'copilot']);
      }

      if (companyOk && userOk) {
        apps.add(app);
      }
    }

    // Minimum: show VMS only if company is subscribed to VMS (prevents blank launcher)
    if (apps.isEmpty && _companyHasModule(['vms', 'visitor-management'])) {
      final vms = defaultApps.firstWhere(
        (a) => a.id == 'vms_gatekeeper',
        orElse: () => defaultApps.first,
      );
      apps.add(vms);
    }

    return apps;
  }

  // Returns only company-subscribed apps with isAuthorized reflecting user RBAC.
  // Un-subscribed modules are EXCLUDED entirely (not shown as locked).
  List<AccessibleApp> get allMarketplaceApps {
    final authorizedIds = accessibleApps.map((a) => a.id).toSet();
    // Only include apps whose module the company has subscribed to
    return defaultApps.where((app) {
      if (app.id == 'vms_gatekeeper') return _companyHasModule(['vms', 'visitor-management']);
      if (app.id == 'hrms_attendance') return _companyHasModule(['hrms', 'attendance', 'workforce']);
      if (app.id == 'cctv_vision') return _companyHasModule(['people-tracking', 'cctv', 'surveillance']);
      if (app.id == 'meeting_room_booking') return _companyHasModule(['room-booking', 'meeting', 'facilities']);
      if (app.id == 'canteen_management') return _companyHasModule(['canteen', 'food', 'meals']);
      if (app.id == 'ai_nexus') return _companyHasModule(['ai-agents', 'ai', 'nexus']);
      return false;
    }).map((app) {
      return app.copyWith(isAuthorized: authorizedIds.contains(app.id));
    }).toList();
  }

  static const List<AccessibleApp> defaultApps = [
    AccessibleApp(
      id: 'vms_gatekeeper',
      title: 'Visitor Management (VMS)',
      shortTitle: 'VMS',
      category: 'ACCESS CONTROL',
      description: 'Digital visitor check-in, pre-registration, host notifications, gate badge printing & overstay alerts.',
      icon: Icons.badge_rounded,
      badgeText: 'GATEWAY SYNCED',
      badgeColor: Color(0xFF4338CA),
      accentGradientStart: Color(0xFF4338CA),
      accentGradientEnd: Color(0xFF6366F1),
      requiredRole: 'VMS Gatekeeper & Security Enclave',
    ),
    AccessibleApp(
      id: 'hrms_attendance',
      title: 'Smart HRMS & Workforce Attendance',
      shortTitle: 'Smart HRMS',
      category: 'WORKFORCE & ROSTER',
      description: 'Enterprise AI Attendance, CCTV Face Recognition, Multi-Shift 24x7 Roster, and Leave Management.',
      icon: Icons.access_time_filled_rounded,
      badgeText: 'HR ACTIVE',
      badgeColor: Color(0xFF0D9488),
      accentGradientStart: Color(0xFF0D9488),
      accentGradientEnd: Color(0xFF14B8A6),
      requiredRole: 'HR Executive or Workforce Admin',
    ),
    AccessibleApp(
      id: 'cctv_vision',
      title: 'People Tracking & CCTV',
      shortTitle: 'People & CCTV',
      category: 'SECURITY & SURVEILLANCE',
      description: 'Real-time face recognition, camera stream analytics, spatial occupancy, and forensic visual search.',
      icon: Icons.videocam_rounded,
      badgeText: 'EDGE AI',
      badgeColor: Color(0xFF0284C7),
      accentGradientStart: Color(0xFF0284C7),
      accentGradientEnd: Color(0xFF38BDF8),
      requiredRole: 'Security Operations & AI Vision Lead',
    ),
    AccessibleApp(
      id: 'meeting_room_booking',
      title: 'Meeting Room Booking',
      shortTitle: 'Room Booking',
      category: 'OPERATIONS & FACILITIES',
      description: 'Atomic conflict-free room reservation, floor map spatial picks, check-in auto-release & calendar sync.',
      icon: Icons.meeting_room_rounded,
      badgeText: 'FACILITIES',
      badgeColor: Color(0xFF7C3AED),
      accentGradientStart: Color(0xFF7C3AED),
      accentGradientEnd: Color(0xFFA855F7),
      requiredRole: 'Facilities Administrator',
    ),
    AccessibleApp(
      id: 'canteen_management',
      title: 'Canteen Management',
      shortTitle: 'Canteen Hub',
      category: 'OPERATIONS & FACILITIES',
      description: 'Subsidized meal pre-ordering, digital QR tokens, food counter tablet kiosks, and corporate meal credits.',
      icon: Icons.restaurant_rounded,
      badgeText: 'MEAL PASS',
      badgeColor: Color(0xFFD97706),
      accentGradientStart: Color(0xFFD97706),
      accentGradientEnd: Color(0xFFF59E0B),
      requiredRole: 'Canteen & Food Services Lead',
    ),
    AccessibleApp(
      id: 'ai_nexus',
      title: 'Nexus AI Operational Copilot',
      shortTitle: 'Nexus AI',
      category: 'ENTERPRISE INTELLIGENCE',
      description: 'Natural language plant analytics, automated safety audits, conversational headcount queries & summaries.',
      icon: Icons.auto_awesome_rounded,
      badgeText: 'AI COPILOT',
      badgeColor: Color(0xFF4F46E5),
      accentGradientStart: Color(0xFF4F46E5),
      accentGradientEnd: Color(0xFF818CF8),
      requiredRole: 'Executive AI Copilot Provisioning',
    ),
  ];

  /// Check whether a given string is a 24-character hexadecimal MongoDB ObjectId
  static bool isMongoObjectId(String? str) {
    if (str == null) return false;
    final trimmed = str.trim();
    if (trimmed.length != 24) return false;
    return RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(trimmed);
  }

  /// Converts technical role slugs or identifiers to clean, human-readable titles
  /// Example: 'custom_regular_employee_msx39xi4' -> 'Regular Employee'
  /// Example: 'hr_admin' -> 'HR Admin'
  static String formatRoleName(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty || isMongoObjectId(cleaned)) return '';

    // Strip custom_ prefix
    if (cleaned.toLowerCase().startsWith('custom_')) {
      cleaned = cleaned.substring(7);
    }
    // Strip random hash suffixes like _msx39xi4 or -msx39xi4 (6 to 10 alphanumeric chars at the end)
    cleaned = cleaned.replaceAll(RegExp(r'[_-][a-z0-9]{6,10}$', caseSensitive: false), '');

    // Replace underscores and hyphens with spaces
    cleaned = cleaned.replaceAll(RegExp(r'[_-]+'), ' ').trim();

    // Split into words and format
    final words = cleaned.split(' ').where((w) => w.isNotEmpty).map((w) {
      final lower = w.toLowerCase();
      if (lower == 'hr') return 'HR';
      if (lower == 'iam') return 'IAM';
      if (lower == 'vms') return 'VMS';
      if (lower == 'cctv') return 'CCTV';
      if (lower == 'ai') return 'AI';
      if (lower == 'it') return 'IT';
      if (lower == 'admin' || lower == 'administrator') return 'Admin';
      if (lower == 'ceo') return 'CEO';
      if (lower == 'cto') return 'CTO';
      if (lower == 'ops') return 'Operations';
      return '${lower[0].toUpperCase()}${lower.substring(1)}';
    }).toList();

    return words.join(' ');
  }

  /// Clean, user-friendly roles list excluding raw Mongo ObjectIds
  List<String> get userFriendlyRoles {
    final List<String> list = [];
    final seen = <String>{};

    for (final r in attachedIamRoles) {
      if (isMongoObjectId(r)) continue;
      final formatted = formatRoleName(r);
      if (formatted.isNotEmpty && !seen.contains(formatted.toLowerCase())) {
        seen.add(formatted.toLowerCase());
        list.add(formatted);
      }
    }

    if (list.isEmpty) {
      for (final r in roles) {
        if (isMongoObjectId(r)) continue;
        final formatted = formatRoleName(r);
        if (formatted.isNotEmpty && !seen.contains(formatted.toLowerCase())) {
          seen.add(formatted.toLowerCase());
          list.add(formatted);
        }
      }
    }

    if (list.isEmpty) {
      final des = designation?.trim();
      if (des != null && des.isNotEmpty && !isMongoObjectId(des) && des != 'Platform Member') {
        list.add(des);
      } else {
        list.add('Platform Member');
      }
    }

    return list;
  }

  /// Primary display role suitable for headers and greeting banners
  String get primaryDisplayRole {
    final des = designation?.trim();
    if (des != null && des.isNotEmpty && !isMongoObjectId(des) && des != 'Platform Member') {
      return des;
    }
    final friendly = userFriendlyRoles;
    if (friendly.isEmpty) return 'Platform Member';
    final adminOrLead = friendly.firstWhere(
      (r) => r.toLowerCase().contains('admin') || r.toLowerCase().contains('manager') || r.toLowerCase().contains('lead'),
      orElse: () => friendly.first,
    );
    return adminOrLead;
  }

  /// Clean employee badge/code (returns null if empty or if it was a Mongo ObjectId)
  String? get cleanEmployeeCode {
    if (linkedEmployeeCode == null || linkedEmployeeCode!.trim().isEmpty) return null;
    final clean = linkedEmployeeCode!.trim();
    if (isMongoObjectId(clean) || RegExp(r'^[0-9a-fA-F]{16,}$').hasMatch(clean)) return null;
    return clean;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    '_id': id,
    'email': email,
    'name': name,
    'role': role,
    'roles': roles,
    'attachedIamRoles': attachedIamRoles,
    'linkedEmployeeName': linkedEmployeeName,
    'linkedEmployeeCode': linkedEmployeeCode,
    'linkedEmployeeId': linkedEmployeeId,
    'effectiveRbacModules': effectiveRbacModules,
    'enabledModules': companyEnabledModules,
    'companyId': companyId,
    'companyName': companyName,
    'companyCode': companyCode,
    'companyLogo': companyLogo,
    'avatarUrl': avatarUrl,
    'department': department,
    'designation': designation,
    'biometricsActive': biometricsActive,
    'isDevice': isDevice,
    'permissions': permissions,
    'effectivePlatformPermissions': effectivePlatformPermissions,
    if (grants != null) 'grants': grants,
    'activeSessions': activeSessions,
    'dataScope': dataScope,
    'allowedDepartments': allowedDepartments,
    'allowedPlants': allowedPlants,
  };
}

