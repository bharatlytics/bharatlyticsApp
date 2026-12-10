/// Permission keys and matching — the same rules the server enforces
/// (`server/shared/rbac`) and the web app uses (`frontend/src/utils/permissions.js`).
///
/// A key looks like `vms.visits:approve` (`<app>.<area>:<action>`). A grant may use
/// `*` for any part (`vms.*:view`, `vms.visits:*`) or be `*` on its own.
library;

class PermissionKey {
  final String module;
  final String resource;
  final String action;
  const PermissionKey(this.module, this.resource, this.action);

  static final RegExp _re = RegExp(r'^([a-z0-9-]+|\*)\.([a-z0-9_-]+|\*):([a-z]+|\*)$');

  /// Parses a key or grant; null when it is not a valid key.
  static PermissionKey? parse(String raw) {
    final key = raw.trim();
    if (key == '*') return const PermissionKey('*', '*', '*');
    final m = _re.firstMatch(key);
    if (m == null) return null;
    return PermissionKey(m.group(1)!, m.group(2)!, m.group(3)!);
  }
}

bool _part(String grant, String key) => grant == '*' || grant == key;

/// True when [grant] covers the concrete permission [key].
bool grantCovers(String grant, String key) {
  final g = PermissionKey.parse(grant);
  final k = PermissionKey.parse(key);
  if (g == null || k == null) return false;
  return _part(g.module, k.module) && _part(g.resource, k.resource) && _part(g.action, k.action);
}

/// True when any of [grants] covers [key].
bool grantsCover(Iterable<String> grants, String key) => grants.any((g) => grantCovers(g, key));
