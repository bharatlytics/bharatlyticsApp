import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'core/services/app_update_service.dart';
import 'core/services/location_trace_service.dart';
import 'core/services/notification_service.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/screens/auth_gate.dart';
import 'providers/attendance_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/cctv_alert_provider.dart';
import 'providers/employee_provider.dart';
import 'providers/people_tracking_provider.dart';
import 'providers/vms_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Set system UI overlay styling
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const BharatlyticsMobileApp());
}

class BharatlyticsMobileApp extends StatelessWidget {
  const BharatlyticsMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => LocationTraceService()),
        ChangeNotifierProvider(create: (_) => NotificationService()),
        ChangeNotifierProvider(create: (_) => EmployeeProvider()),
        ChangeNotifierProvider(create: (_) => VmsProvider()),
        ChangeNotifierProvider(create: (_) => CctvAlertProvider()),
        ChangeNotifierProvider(create: (_) => AttendanceProvider()),
        ChangeNotifierProvider(create: (_) => PeopleTrackingProvider()),
      ],
      child: MaterialApp(
        title: 'Bharatlytics Mobile',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.light,
        home: const AuthGate(),
        builder: (context, child) => _AppUpdateBannerHost(child: child),
      ),
    );
  }
}

/// Shows live OTA update progress / install prompts over any active screen.
class _AppUpdateBannerHost extends StatelessWidget {
  final Widget? child;
  const _AppUpdateBannerHost({required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (child != null) child!,
        ValueListenableBuilder<String?>(
          valueListenable: AppUpdateService.status,
          builder: (context, msg, _) {
            if (msg == null || msg.isEmpty) return const SizedBox.shrink();
            final needsPerm = msg.contains('Install unknown apps');
            final isWorking = msg.contains('downloading') || msg.contains('Downloading') || msg.contains('Installing');
            return SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Material(
                    elevation: 6,
                    borderRadius: BorderRadius.circular(12),
                    color: const Color(0xFF0F172A),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          if (isWorking)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          else
                            Icon(
                              needsPerm ? Icons.security_outlined : Icons.system_update_outlined,
                              size: 18,
                              color: Colors.white,
                            ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              msg,
                              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w500),
                            ),
                          ),
                          if (needsPerm)
                            TextButton(
                              onPressed: () => AppUpdateService().openInstallSettings(),
                              child: const Text('Settings', style: TextStyle(color: Color(0xFF38BDF8))),
                            ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 16, color: Colors.white70),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => AppUpdateService.status.value = null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

