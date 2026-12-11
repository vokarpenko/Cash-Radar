import 'dart:async';
import 'dart:convert';

import 'package:cash_radar/config/app_config.dart';
import 'package:cash_radar/features/auth/fast_login.dart';
import 'package:cash_radar/features/auth/fast_login_screen.dart';
import 'package:cash_radar/features/auth/local_lock.dart';
import 'package:cash_radar/features/auth/secure_session_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _device = 'b84f1897-93f4-4b6e-9494-865285097e9c';
const _owner = '7b2efe4a-4ab1-4b3c-b4ef-2686fa1ec9e4';
const _challenge = 'd1702994-d89b-446e-91d8-33bddb519180';
const _config = AppConfig(
  url: 'https://cashradar.test',
  publishableKey: 'test-key',
);

class _Keys extends FastLoginKeys {
  Uint8List? signed;
  String? code;
  bool biometricsAvailable = true;
  int availabilityChecks = 0;

  @override
  Future<bool> biometricAvailable() async {
    availabilityChecks++;
    return biometricsAvailable;
  }

  @override
  Future<String> sign(String id, String kind, Uint8List message) async {
    if (code case final failure?) throw FastLoginException(failure);
    signed = message;
    return 'synthetic-signature';
  }

  @override
  Future<void> cancel() async {}
}

class _Fixture {
  _Fixture({required this.onVerify, bool biometric = false}) {
    sdk = GoTrueClient(
      url: '${_config.url}/auth/v1',
      autoRefreshToken: false,
      httpClient: MockClient((request) async {
        sdkRequests.add(request.url.path);
        return http.Response('', 204);
      }),
    );
    controller = FastLoginController(
      config: _config,
      auth: sdk,
      storage: storage,
      record: FastLoginRecord(_device, _owner, biometric ? _device : null),
      keys: keys,
      enabled: true,
      now: () => now,
      api: FastLoginApi(
        _config,
        client: MockClient((request) async {
          expect(request.headers['authorization'], isNull);
          final payload = jsonDecode(request.body) as Map;
          requests.add(payload);
          if (payload['action'] == 'challenge') {
            return http.Response(
              jsonEncode({
                'challenge': _challenge,
                'nonce': 'test-nonce',
                'audience': 'test-app',
              }),
              200,
            );
          }
          return onVerify();
        }),
      ),
    );
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
  }

  final Future<http.Response> Function() onVerify;
  DateTime now = DateTime(2026, 1, 1);
  final storage = SecureSessionStorage(_config.url, persistent: false);
  final keys = _Keys();
  late final GoTrueClient sdk;
  late final FastLoginController controller;
  final requests = <Map>[];
  final sdkRequests = <String>[];

  void dispose() {
    controller.dispose();
    sdk.dispose();
  }
}

http.Response _session() {
  String segment(Map data) =>
      base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
  final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  final access =
      "${segment({'alg': 'HS256'})}.${segment({'exp': expiry})}.c2ln";
  return http.Response(
    jsonEncode({
      'session': {
        'access_token': access,
        'token_type': 'bearer',
        'refresh_token': 'synthetic-refresh',
        'expires_in': 3600,
        'user': {
          'id': _owner,
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00.000Z',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
        },
      },
    }),
    200,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PIN setup uses the unlock keypad and returns four digits', (
    tester,
  ) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showFourDigitPinDialog(
                    context,
                    'Придумайте PIN-код',
                  );
                },
                child: const Text('Начать'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Начать'));
    await tester.pumpAndSettle();
    expect(find.text('Придумайте PIN-код'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(find.text(digit));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(result, '1234');
    await tester.tap(find.text('Начать'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Отмена'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('local biometric cancellation does not retry on resume', (
    tester,
  ) async {
    const storage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    const localAuth = MethodChannel('plugins.flutter.io/local_auth');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var attempts = 0;
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method == 'read') return jsonEncode({'biometric': true});
      return null;
    });
    messenger.setMockMethodCallHandler(localAuth, (call) async {
      if (call.method == 'authenticate') {
        attempts++;
        return false;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(storage, null);
      messenger.setMockMethodCallHandler(localAuth, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LocalLockGate(
          owner: 'test-owner',
          signOut: () async {},
          offerSetup: false,
          child: const Text('Открыто'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(attempts, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(find.text('Введите\nкороткий код'), findsOneWidget);
    await tester.tap(find.text('1'));
    await tester.pump();
    expect(attempts, 1);
    await tester.tap(find.byIcon(Icons.fingerprint));
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  testWidgets(
    'PIN keypad stays larger and above the bottom on a compact screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final digits = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PinUnlockView(
            digits: 0,
            error: 'Неверный PIN-код.',
            onDigit: digits.add,
            onDelete: () {},
            onPassword: () {},
          ),
        ),
      );

      final zero = find.text('0');
      final button = find.ancestor(
        of: zero,
        matching: find.byType(InkResponse),
      );
      final bounds = tester.getRect(button);
      expect(tester.widget<Text>(zero).style?.fontSize, 36);
      expect(bounds.width, 80);
      expect(bounds.height, greaterThanOrEqualTo(48));
      expect(bounds.bottom, lessThanOrEqualTo(640 - 28));
      await tester.tapAt(bounds.center + const Offset(34, 0));
      expect(digits, ['0']);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'enrolled startup never reads or persists a cached Supabase session',
    () async {
      final storageValues = {
        'cash_radar_auth_cashradar.test': 'previous-session',
      };
      const secureChannel = MethodChannel(
        'plugins.it_nomadsurahman.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(secureChannel, (call) async {
        calls.add(call.method);
        return storageValues[(call.arguments as Map)['key']];
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(secureChannel, null),
      );
      final storage = SecureSessionStorage(_config.url, persistent: false);
      await storage.initialize();
      expect(await storage.accessToken(), isNull);
      expect(await storage.hasAccessToken(), isFalse);
      await storage.persistSession('fresh-session');
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'four digits submit PIN and protected session is absent until proof returns',
    (tester) async {
      final response = Completer<http.Response>();
      final fixture = _Fixture(onVerify: () => response.future);
      await tester.pumpWidget(
        MaterialApp(home: FastLoginScreen(controller: fixture.controller)),
      );
      expect(fixture.controller.locked, isTrue);
      expect(fixture.keys.availabilityChecks, 0);
      for (final digit in ['0', '0', '7']) {
        await tester.tap(find.text(digit));
      }
      expect(fixture.requests, isEmpty);
      await tester.tap(find.text('4'));
      await tester.pump();
      expect(fixture.sdk.currentSession, isNull);
      expect(fixture.sdkRequests, isEmpty);
      expect(fixture.requests.last['pin'], '0074');
      expect(jsonDecode(utf8.decode(fixture.keys.signed!)), [
        'CashRadar fast login v1',
        'test-app',
        'pin',
        _device,
        _challenge,
        'test-nonce',
        '0074',
      ]);
      response.complete(_session());
      await tester.pump();
      expect(fixture.sdk.currentSession?.user.id, _owner);
      expect(fixture.controller.locked, isFalse);
      expect(fixture.sdkRequests, isEmpty);

      fixture.controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
      expect(fixture.sdk.currentSession, isNotNull);
      expect(fixture.controller.locked, isFalse);
      await tester.pump();
      fixture.now = fixture.now.add(const Duration(minutes: 4, seconds: 59));
      fixture.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(fixture.sdk.currentSession, isNotNull);
      expect(fixture.controller.locked, isFalse);
      expect(fixture.sdkRequests, isEmpty);
      fixture.controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
      fixture.now = fixture.now.add(const Duration(minutes: 5));
      fixture.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(fixture.sdk.currentSession, isNull);
      expect(fixture.controller.locked, isTrue);
      await tester.pump();
      expect(fixture.sdkRequests, ['/auth/v1/logout']);
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
      await tester.pump(Duration.zero);
    },
  );

  testWidgets('background interruption invalidates an in-flight result', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final fixture = _Fixture(onVerify: () => response.future);
    await tester.pumpWidget(
      MaterialApp(home: FastLoginScreen(controller: fixture.controller)),
    );
    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(find.text(digit));
    }
    await tester.pump();
    expect(fixture.requests.last['action'], 'verify');
    fixture.controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
    fixture.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    response.complete(_session());
    await tester.pump();
    expect(fixture.sdk.currentSession, isNull);
    expect(fixture.sdkRequests, isEmpty);
    expect(fixture.controller.locked, isTrue);
    await tester.pumpWidget(const SizedBox());
    fixture.dispose();
  });

  testWidgets('session is cleared when the background timeout fires', (
    tester,
  ) async {
    final fixture = _Fixture(onVerify: () async => _session());
    await fixture.controller.unlock(pin: '1234');
    expect(fixture.controller.locked, isFalse);

    fixture.controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 5));
    expect(fixture.controller.locked, isTrue);
    expect(fixture.sdk.currentSession, isNull);
    fixture.dispose();
  });

  testWidgets('opens biometrics automatically when a locked screen resumes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final response = Completer<http.Response>();
    final fixture = _Fixture(biometric: true, onVerify: () => response.future);
    await tester.pumpWidget(
      MaterialApp(home: FastLoginScreen(controller: fixture.controller)),
    );
    expect(fixture.requests, isEmpty);
    expect(fixture.keys.availabilityChecks, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(fixture.keys.availabilityChecks, 1);
    expect(fixture.requests.map((request) => request['action']), [
      'challenge',
      'verify',
    ]);
    expect(fixture.requests.map((request) => request['operation']), [
      'biometric',
      'biometric',
    ]);
    expect(fixture.sdk.currentSession, isNull);

    response.complete(_session());
    await tester.pump();
    expect(fixture.controller.locked, isFalse);
    expect(fixture.sdk.currentSession?.user.id, _owner);
    await tester.pumpWidget(const SizedBox());
    fixture.dispose();
    await tester.pump(Duration.zero);
  });

  testWidgets('unavailable biometrics leave the PIN screen ready', (
    tester,
  ) async {
    final fixture = _Fixture(biometric: true, onVerify: () async => _session());
    fixture.keys.biometricsAvailable = false;
    await tester.pumpWidget(
      MaterialApp(home: FastLoginScreen(controller: fixture.controller)),
    );
    await tester.pump();
    expect(fixture.keys.availabilityChecks, 1);
    expect(fixture.requests, isEmpty);
    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(find.text(digit));
    }
    await tester.pump();
    expect(fixture.requests.last['operation'], 'pin');
    expect(fixture.sdk.currentSession?.user.id, _owner);
    await tester.pumpWidget(const SizedBox());
    fixture.dispose();
    await tester.pump(Duration.zero);
  });

  testWidgets(
    'biometric cancellation, key invalidation and network failure leave password and PIN available',
    (tester) async {
      final fixture = _Fixture(
        biometric: true,
        onVerify: () async {
          throw http.ClientException('network unavailable');
        },
      );
      fixture.keys.code = 'cancelled';
      await tester.pumpWidget(
        MaterialApp(home: FastLoginScreen(controller: fixture.controller)),
      );
      await tester.pump();
      expect(
        find.text(const FastLoginException('cancelled').message),
        findsOneWidget,
      );
      expect(fixture.requests.single['operation'], 'biometric');
      expect(fixture.sdk.currentSession, isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(fixture.keys.availabilityChecks, 1);
      expect(fixture.requests, hasLength(1));

      fixture.keys.code = 'biometric_changed';
      await tester.tap(find.byIcon(Icons.fingerprint));
      await tester.pump();
      expect(
        find.text(const FastLoginException('biometric_changed').message),
        findsOneWidget,
      );
      expect(fixture.sdk.currentSession, isNull);
      expect(fixture.requests.last['action'], 'challenge');
      fixture.keys.code = null;
      for (final digit in ['1', '2', '3', '4']) {
        await tester.tap(find.text(digit));
      }
      await tester.pump();
      expect(
        find.text(const FastLoginException('network').message),
        findsOneWidget,
      );
      expect(fixture.sdk.currentSession, isNull);

      await tester.tap(find.byTooltip('Войти в аккаунт заново'));
      expect(fixture.controller.locked, isFalse);
      expect(fixture.sdk.currentSession, isNull);
      expect(fixture.sdkRequests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      fixture.dispose();
    },
  );
}
