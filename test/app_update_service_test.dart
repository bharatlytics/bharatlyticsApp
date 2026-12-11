import 'dart:convert';
import 'dart:io';

import 'package:bharatlytics_mobile/core/network/api_client.dart';
import 'package:bharatlytics_mobile/core/services/app_update_service.dart';
// crypto ships with Flutter (transitive); only this test needs it directly.
// ignore: depend_on_referenced_packages
import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers like the Bharatlytics server: /latest says whether a newer build exists,
/// /download returns the APK bytes.
class FakeServer implements HttpClientAdapter {
  FakeServer(this.apk, {this.latestBuild = 3});
  final Uint8List apk;
  int latestBuild;
  final List<String> calls = [];

  String get sha => crypto.sha256.convert(apk).toString();

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.uri.path}${o.uri.query.isEmpty ? '' : '?${o.uri.query}'}');
    if (o.uri.path.endsWith('/api/tenant/app-releases/latest')) {
      final mine = int.parse(o.uri.queryParameters['build']!);
      final update = mine >= latestBuild
          ? null
          : {
              'versionCode': latestBuild,
              'versionName': '1.$latestBuild.0',
              'sha256': sha,
              'size': apk.length,
              'downloadPath': '/api/tenant/app-releases/r$latestBuild/download',
            };
      return ResponseBody.fromString(jsonEncode({'update': update}), 200,
          headers: {Headers.contentTypeHeader: ['application/json']});
    }
    if (o.uri.path.endsWith('/download')) {
      return ResponseBody.fromBytes(apk, 200, headers: {
        Headers.contentLengthHeader: ['${apk.length}'],
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
      });
    }
    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bharatlytics/app_update');
  late Directory dir;
  late FakeServer server;
  late List<Map> installs;
  String installResult = 'ok';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('upd');
    server = FakeServer(Uint8List.fromList(List<int>.generate(300000, (i) => i % 251)));
    installs = [];
    installResult = 'ok';
    AppUpdateService.supportedOverride = true;
    AppUpdateService.status.value = null;
    ApiClient.currentToken = 'device-token';
    ApiClient().dio.httpClientAdapter = server;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'version':
          return {'versionName': '1.2.0', 'versionCode': 2, 'packageName': 'com.bharatlytics.bharatlyticsai'};
        case 'updateDir':
          return dir.path;
        case 'install':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          installs.add(args);
          // What AppUpdater.kt checks before handing the file to Android.
          final bytes = File(args['path'] as String).readAsBytesSync();
          if (crypto.sha256.convert(bytes).toString() != args['sha256']) return {'ok': false, 'error': 'checksum_mismatch'};
          return installResult == 'ok' ? {'ok': true} : {'ok': false, 'error': installResult};
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    dir.deleteSync(recursive: true);
  });

  test('a newer build is downloaded intact and handed to the installer', () async {
    await AppUpdateService().checkNow();
    expect(server.calls.first, contains('/api/tenant/app-releases/latest?build=2'));
    expect(server.calls.any((c) => c.endsWith('/r3/download')), isTrue);
    expect(installs, hasLength(1));
    expect(installs.single['sha256'], server.sha);
    expect(File(installs.single['path'] as String).lengthSync(), server.apk.length);
  });

  test('nothing is downloaded when the device is already on the latest build', () async {
    server.latestBuild = 2;
    await AppUpdateService().checkNow();
    expect(server.calls.where((c) => c.contains('/download')), isEmpty);
    expect(installs, isEmpty);
  });

  test('a complete earlier download is reused, older ones are cleared', () async {
    File('${dir.path}/bharatlytics-1.apk').writeAsBytesSync([1, 2, 3]);
    File('${dir.path}/bharatlytics-3.apk').writeAsBytesSync(server.apk);
    await AppUpdateService().checkNow();
    expect(server.calls.where((c) => c.contains('/download')), isEmpty);
    expect(File('${dir.path}/bharatlytics-1.apk').existsSync(), isFalse);
    expect(installs, hasLength(1));
  });

  test('a damaged partial download is fetched again', () async {
    File('${dir.path}/bharatlytics-3.apk').writeAsBytesSync([9, 9, 9]);
    await AppUpdateService().checkNow();
    expect(server.calls.where((c) => c.contains('/download')), hasLength(1));
    expect(installs.single['sha256'], server.sha);
  });

  test('when Android has not allowed installs yet, the status says what to do', () async {
    installResult = 'needs_permission';
    await AppUpdateService().checkNow();
    expect(AppUpdateService.status.value, contains('Install unknown apps'));
  });

  test('info reports isLatest when on current server build and updateAvailable when behind', () async {
    server.latestBuild = 2;
    await AppUpdateService().refreshVersionInfo();
    expect(AppUpdateService.info.value.installedBuild, 2);
    expect(AppUpdateService.info.value.isLatest, isTrue);
    expect(AppUpdateService.info.value.updateAvailable, isFalse);

    server.latestBuild = 3;
    await AppUpdateService().refreshVersionInfo();
    expect(AppUpdateService.info.value.latestBuild, 3);
    expect(AppUpdateService.info.value.updateAvailable, isTrue);
    expect(AppUpdateService.info.value.isLatest, isFalse);
  });
}
