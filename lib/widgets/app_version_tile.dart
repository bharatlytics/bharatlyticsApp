import 'package:flutter/material.dart';

import '../core/services/app_update_service.dart';

/// Displays the installed app version and live OTA update state ("Latest" vs
/// "Update available") inside navigation drawers and menus. Tapping checks or
/// starts an available update immediately.
class AppVersionTile extends StatefulWidget {
  final String? prefix;
  final bool compact;

  const AppVersionTile({
    super.key,
    this.prefix,
    this.compact = false,
  });

  @override
  State<AppVersionTile> createState() => _AppVersionTileState();
}

class _AppVersionTileState extends State<AppVersionTile> {
  @override
  void initState() {
    super.initState();
    final current = AppUpdateService.info.value;
    if (!current.hasChecked && !current.checking) {
      AppUpdateService().refreshVersionInfo();
    } else if (current.installedBuild == null) {
      AppUpdateService().installedVersion();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppUpdateInfo>(
      valueListenable: AppUpdateService.info,
      builder: (context, info, _) {
        return ValueListenableBuilder<String?>(
          valueListenable: AppUpdateService.status,
          builder: (context, statusMsg, _) {
            final versionText = info.installedBuild != null
                ? 'v${info.installedVersion} (b${info.installedBuild})'
                : 'v${info.installedVersion}';
            final label = widget.prefix != null && widget.prefix!.isNotEmpty
                ? '${widget.prefix} · $versionText'
                : 'App $versionText';

            late final String badgeText;
            late final Color badgeBg;
            late final Color badgeFg;

            if (statusMsg != null && statusMsg.isNotEmpty) {
              badgeText = statusMsg.contains('Install unknown apps')
                  ? 'Allow install'
                  : info.updateAvailable
                      ? 'Updating…'
                      : 'Update status';
              badgeBg = const Color(0xFFFEF3C7);
              badgeFg = const Color(0xFFB45309);
            } else if (info.updateAvailable) {
              final target = info.latestVersion != null && info.latestVersion!.isNotEmpty
                  ? 'v${info.latestVersion}'
                  : 'b${info.latestBuild}';
              badgeText = 'Update $target';
              badgeBg = const Color(0xFFFEF3C7);
              badgeFg = const Color(0xFFB45309);
            } else if (info.isLatest) {
              badgeText = 'Latest';
              badgeBg = const Color(0xFFECFDF5);
              badgeFg = const Color(0xFF047857);
            } else if (info.checking) {
              badgeText = 'Checking…';
              badgeBg = const Color(0xFFF1F5F9);
              badgeFg = const Color(0xFF475569);
            } else {
              badgeText = 'Check updates';
              badgeBg = const Color(0xFFF1F5F9);
              badgeFg = const Color(0xFF475569);
            }

            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                if (statusMsg != null && statusMsg.contains('Install unknown apps')) {
                  AppUpdateService().openInstallSettings();
                } else {
                  AppUpdateService().checkNow();
                }
              },
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.compact ? 8 : 10,
                  vertical: widget.compact ? 5 : 7,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    Icon(
                      info.updateAvailable
                          ? Icons.system_update_rounded
                          : Icons.verified_outlined,
                      size: 14,
                      color: info.updateAvailable
                          ? const Color(0xFFD97706)
                          : info.isLatest
                              ? const Color(0xFF059669)
                              : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: badgeFg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

