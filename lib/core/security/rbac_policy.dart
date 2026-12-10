import '../../models/user_model.dart';
import '../../models/vms_visit_model.dart';

/// Client-side mirror of the backend's VMS RBAC model.
///
/// The server is always authoritative — this layer exists purely to shape the
/// UI so a user is never shown an action they cannot perform. It mirrors the
/// role sets in `server/modules/vms/utils/rbacScope.js` and the module gate in
/// `requireVMSModuleAccess`.
///
/// IMPORTANT: VMS actions on the backend are gated by ROLES + host-scope, not by
/// fine-grained permission strings. `effectivePlatformPermissions` covers only
/// the 7 non-VMS platform features and is intentionally not consulted here.
class RbacPolicy {
  final UserModel? user;

  const RbacPolicy(this.user);

  // ── Role sets (lowercased), mirrored from the backend ──────────────────────

  /// Full platform administrators.
  static const Set<String> adminRoles = {
    'super_admin',
    'superadmin',
    'company_super_admin',
    'admin',
  };

  /// Roles allowed to manage VMS watchlist / blacklist (VMS_ROLES.SECURITY + super_admin).
  static const Set<String> vmsSecurityRoles = {
    'super_admin',
    'company_super_admin',
    'admin',
    'vms_admin',
    'security_guard',
    'receptionist',
  };

  /// Roles allowed to edit VMS settings (VMS_ROLES.CONFIG_ADMIN + super_admin).
  static const Set<String> vmsConfigAdminRoles = {
    'super_admin',
    'company_super_admin',
    'admin',
    'vms_admin',
  };

  /// VMS full-access roles — company-wide visit visibility (`isFullAccess`).
  ///
  /// SINGLE SOURCE OF TRUTH: this set MUST be kept byte-for-byte in sync with the
  /// server's `isFullAccess` role list in
  /// `server/modules/vms/utils/rbacScope.js` (getVMSUserScopeFilter). Any role not
  /// in this set is host-scoped for VIEWING on the backend, so the UI must not show
  /// it company-wide visits.
  ///
  /// NOTE: `gate_operator` is intentionally NOT here — on the backend it is a
  /// directory-read-only role, not a VMS full-access role, so it is host-scoped for
  /// viewing. (It still gets gate ACTIONS via [canPerformGateAction], which mirrors
  /// the server's tenant-scoped gate-action routes.)
  ///
  /// 'manager' / 'lead' / 'kam' are NOT full-access: the server scopes them to
  /// their own hosted visits plus their reporting subtree. Guard roles are
  /// full-access within their FACILITY (orgUnit subtree) — the server applies
  /// that facility filter; every list the app receives is already scoped.
  static const Set<String> vmsFullAccessRoles = {
    // VMS_ADMIN_ROLES
    'super_admin',
    'superadmin',
    'company_super_admin',
    'admin',
    'vms_admin',
    // VMS_GUARD_ROLES (facility-scoped server-side)
    'security_guard',
    'security',
    'receptionist',
    'device_kiosk',
  };

  /// Roles that may manage the employee master (mirrors the server's admin
  /// bypass in computeEffectivePlatformPermissions + HR admin).
  static const Set<String> employeeManagerRoles = {
    'super_admin',
    'superadmin',
    'company_super_admin',
    'admin',
    'hr_admin',
  };

  // ── Normalized user facts ───────────────────────────────────────────────────

  Set<String> get _roles {
    final r = <String>{};
    if (user == null) return r;
    r.addAll(user!.roles.map((e) => e.toLowerCase().trim()));
    if (user!.role.trim().isNotEmpty) r.add(user!.role.toLowerCase().trim());
    return r;
  }

  Set<String> get _modules =>
      (user?.effectiveRbacModules ?? const []).map((e) => e.toLowerCase().trim()).toSet();

  bool get isDevice => user?.isDevice == true || _roles.contains('device_kiosk');

  bool get _isAdmin => _roles.intersection(adminRoles).isNotEmpty;

  /// Platform (cross-tenant) super admin.
  bool get isSuperAdmin => _roles.contains('super_admin') || _roles.contains('superadmin');

  /// Company-level administrator (not the platform super admin).
  bool get isClientAdmin =>
      !isSuperAdmin && _hasAnyRole(const {'client_admin', 'admin', 'company_super_admin'});

  bool get isSecurityGuard => _hasAnyRole(const {'security_guard', 'guard', 'security', 'kiosk'});

  bool get isEmployee => _hasAnyRole(const {'employee', 'host', 'operator'});

  /// Generic module entitlement from `effectiveRbacModules`: '*' (all), the
  /// exact module id, or a sub-module of it ('<id>-...'). Exact keys only —
  /// no fuzzy substring matching.
  bool hasModule(String id) {
    if (user == null) return false;
    final key = id.toLowerCase().trim();
    if (key.isEmpty) return false;
    final mods = _modules;
    if (mods.contains('*') || mods.contains(key)) return true;
    return mods.any((m) => m.startsWith('$key-'));
  }

  bool get hasHrmsModule => user != null && (_isAdmin || hasModule('hrms'));

  bool get hasAccessControlModule => user != null && (_isAdmin || hasModule('access-control'));

  /// Create / edit / delete employees. Admin roles + hr_admin, or an explicit
  /// `effectivePlatformPermissions.employees.create|edit` grant from the server.
  bool get canManageEmployees {
    if (user == null || isDevice) return false;
    if (_hasAnyRole(employeeManagerRoles)) return true;
    final emp = user!.effectivePlatformPermissions['employees'];
    return emp != null && (emp['create'] == true || emp['edit'] == true);
  }

  bool get canDeleteEmployees {
    if (user == null || isDevice) return false;
    if (_hasAnyRole(employeeManagerRoles)) return true;
    return user!.effectivePlatformPermissions['employees']?['delete'] == true;
  }

  bool _hasAnyRole(Set<String> allowed) => _roles.intersection(allowed).isNotEmpty;

  /// The effective IAM data-scope resolved by the backend.
  /// Structure-agnostic: 'self' | 'org' | 'company'. Admins/devices are 'company'.
  /// Legacy 'department'/'plant' values fold into 'org'.
  String get dataScope {
    if (user == null) return 'self';
    if (_isAdmin || isDevice) return 'company';
    var s = user!.dataScope.toLowerCase().trim();
    if (const {'department', 'plant', 'facility', 'site', 'region'}.contains(s)) {
      s = 'org';
    }
    return const {'self', 'org', 'company'}.contains(s) ? s : 'self';
  }

  // ── Module entitlement (mirrors requireVMSModuleAccess) ─────────────────────

  /// Whether the user can access the VMS module at all.
  bool get hasVmsModule {
    if (user == null) return false;
    if (_isAdmin || isDevice) return true;
    return hasModule('vms');
  }

  /// Whether the user sees beyond their own hosted records (company-wide visits).
  ///
  /// Faithful mirror of the backend `isFullAccess` decision in
  /// `getVMSUserScopeFilter`: a user has company-wide visibility if they hold a VMS
  /// full-access role ([vmsFullAccessRoles]), are a device/kiosk session, or their
  /// resolved IAM data-scope is 'company'. Everyone else is host-scoped for viewing.
  bool get canViewAllVisits {
    if (user == null) return false;
    if (_isAdmin || isDevice) return true;
    if (_hasAnyRole(vmsFullAccessRoles)) return true;
    return dataScope == 'company';
  }

  /// Whether a given visit belongs to the current user as host/creator.
  /// Mirrors the host-scope match in getVMSUserScopeFilter.
  bool isHostOf(VmsVisitModel visit) {
    if (user == null) return false;
    final email = user!.email.toLowerCase().trim();
    final id = user!.id.trim();
    final empCode = (user!.linkedEmployeeCode ?? '').trim();
    // The authoritative link: the visit's host employee is MY employee record.
    final empId = (user!.linkedEmployeeId ?? '').trim();

    final hostEmail = (visit.hostEmail ?? '').toLowerCase().trim();
    final hostId = (visit.hostEmployeeId ?? '').trim();

    // Ids / email only. Display names are not unique and must never grant scope.
    if (hostId.isNotEmpty) {
      if (id.isNotEmpty && hostId == id) return true;
      if (empId.isNotEmpty && hostId == empId) return true;
      if (empCode.isNotEmpty && hostId == empCode) return true;
    }
    if (email.isNotEmpty && hostEmail.isNotEmpty && hostEmail == email) return true;
    return false;
  }

  /// Whether a given visitor belongs to the current user as host/creator.
  bool isHostOfVisitor(Map<String, dynamic> visitor) {
    if (user == null) return false;
    final email = user!.email.toLowerCase().trim();
    final id = user!.id.trim();
    final empCode = (user!.linkedEmployeeCode ?? '').trim();

    final vHostId = (visitor['hostEmployeeId'] ??
            visitor['hostId'] ??
            visitor['createdBy'] ??
            visitor['creatorId'] ??
            visitor['registeredBy'])
        ?.toString()
        .trim() ??
        '';
    final vHostEmail = (visitor['hostEmail'] ?? visitor['email'])
        ?.toString()
        .toLowerCase()
        .trim() ??
        '';

    final empId = (user!.linkedEmployeeId ?? '').trim();
    if (vHostId.isNotEmpty) {
      if (id.isNotEmpty && vHostId == id) return true;
      if (empId.isNotEmpty && vHostId == empId) return true;
      if (empCode.isNotEmpty && vHostId == empCode) return true;
    }
    // Ids / email only — display names are not unique.
    if (email.isNotEmpty && vHostEmail.isNotEmpty && vHostEmail == email) return true;

    return false;
  }

  /// Whether this visit is within the user's authoritative VIEW/EDIT scope (what
  /// the backend's host-scoped buildScopedDocFilter would allow them to read or
  /// mutate as a record owner — e.g. approve/reject, edit, delete).
  bool isVisitInScope(VmsVisitModel visit) {
    if (!hasVmsModule) return false;
    if (canViewAllVisits) return true;
    return isHostOf(visit);
  }

  /// Whether the user may perform a GATE ACTION (check-in / check-out / extend /
  /// gate NDA sign-off) on this visit.
  ///
  /// Mirrors the backend's `tenantScopeOnly` resolution on the gate-action routes
  /// (`/checkin`, `/checkout`, `/extend`, `/belongings`, `/approve-exit`, `/sign-nda`):
  /// any VMS-entitled operator may act on any visit WITHIN THEIR TENANT, not only
  /// visits they personally host. Every visit the app holds is already tenant-scoped
  /// by the server, so module entitlement is the correct client-side gate here.
  ///
  /// This is the fix for the gate asymmetry where a non-host operator saw a visit
  /// (tenant-scoped display) but the Check-In button was hidden/failed (host-scoped).
  bool canPerformGateAction(VmsVisitModel visit) => hasVmsModule;

  // ── VMS action capabilities ─────────────────────────────────────────────────
  // Record-ownership actions (approve/reject) stay host-scoped to mirror the
  // backend. Physical gate actions (check-in/out, extend) are tenant-scoped.

  bool canApprove(VmsVisitModel visit) => isVisitInScope(visit);
  bool canReject(VmsVisitModel visit) => isVisitInScope(visit);
  bool canCheckIn(VmsVisitModel visit) => canPerformGateAction(visit);
  bool canCheckOut(VmsVisitModel visit) => canPerformGateAction(visit);
  bool canExtend(VmsVisitModel visit) => canPerformGateAction(visit);
  bool canApproveExit(VmsVisitModel visit) => canPerformGateAction(visit);

  /// Any VMS-entitled user can pre-register / create a visitor (requireVMSModule only).
  bool get canCreateVisitor => hasVmsModule;

  /// Watchlist / blacklist management requires the VMS security role set.
  bool get canManageWatchlist => _hasAnyRole(vmsSecurityRoles);

  /// Whether the user can scan visitor gate passes at the gate / reception.
  /// Restricted to security guards, receptionists, and VMS/platform admins.
  bool get canScanGatePass => hasVmsModule && _hasAnyRole(vmsSecurityRoles);

  /// Whether the user can manually launch Hardware Kiosk Station Mode from the app.
  /// Physical kiosks log in via dedicated hardware device credentials (isDevice: true).
  /// This manual enclave switch is restricted to admins and VMS admins for station setup.
  bool get canLaunchKioskMode => hasVmsModule && (_isAdmin || _roles.contains('vms_admin'));

  /// Editing VMS settings requires the config-admin role set.
  bool get canEditVmsSettings => _hasAnyRole(vmsConfigAdminRoles);

  /// A concise label for the current VMS access level, for UI badges.
  String get vmsAccessLabel {
    if (!hasVmsModule) return 'No VMS Access';
    if (isDevice) return 'Kiosk Terminal';
    if (canManageWatchlist && canViewAllVisits) return 'VMS Security';
    if (canViewAllVisits) return 'Full Visit Access';
    return 'Host Access';
  }

  // ── People Tracking & CCTV ──────────────────────────────────────────────────
  // NOTE: the backend people-tracking router currently checks only auth +
  // tenant (no module/role gate). These getters shape the UI so camera
  // configuration stays with admins / security leads.

  /// Roles allowed to add, edit or remove CCTV cameras from the app.
  static const Set<String> ptConfigRoles = {
    'super_admin',
    'superadmin',
    'company_super_admin',
    'admin',
    'security_admin',
    'security_lead',
  };

  bool get hasPeopleTrackingModule {
    if (user == null) return false;
    if (_isAdmin) return true;
    const keys = {'*', 'people-tracking', 'tracking', 'cctv', 'surveillance', 'vision'};
    return _modules.any(keys.contains);
  }

  /// Camera CRUD (add / edit / delete).
  bool get canManageCameras => hasPeopleTrackingModule && _hasAnyRole(ptConfigRoles);
}
