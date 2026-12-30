import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matricmate/data/services/clock_skew_http_client.dart';
import 'package:matricmate/utils/helpers/app_clock.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _buildJwtWithExp(int expSeconds) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'sub': 'u-1', 'exp': expSeconds})))
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

Session _makeSession({required int expSeconds, String refreshToken = 'rt-1'}) {
  return Session(
    accessToken: _buildJwtWithExp(expSeconds),
    refreshToken: refreshToken,
    tokenType: 'bearer',
    expiresIn: 3600,
    user: const User(
      id: 'u-1',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-12-30T09:00:00Z',
    ),
  );
}

void main() {
  tearDown(() {
    AppClock.reset();
  });

  group('AppClock', () {
    test('calibrates offset from HTTP Date header and ignores invalid dates', () {
      final serverTime = DateTime.utc(2026, 12, 30, 9, 0, 0);
      final skewedDeviceUtc = DateTime.utc(2026, 12, 30, 12, 0, 0);

      final ok = AppClock.calibrateFromHttpDateHeader(
        HttpDate.format(serverTime),
        deviceUtcNow: skewedDeviceUtc,
      );

      expect(ok, isTrue);
      expect(AppClock.isCalibrated, isTrue);
      expect(AppClock.serverOffset, const Duration(hours: -3));

      expect(AppClock.calibrateFromHttpDateHeader(null), isFalse);
      expect(AppClock.calibrateFromHttpDateHeader('not-a-date'), isFalse);
    });
  });

  group('ClockSkewHttpClient', () {
    test('suppresses redundant refresh_token requests while server lifetime remains', () async {
      final serverNow = DateTime.now().toUtc();
      final serverExpSec = (serverNow.millisecondsSinceEpoch ~/ 1000) + 3500;
      final session = _makeSession(expSeconds: serverExpSec, refreshToken: 'rt-live');

      var innerCalls = 0;
      final mockInner = MockClient((req) async {
        innerCalls++;
        if (req.url.path.endsWith('/rest/v1/users')) {
          return http.Response(
            '[]',
            200,
            headers: {'date': HttpDate.format(serverNow)},
          );
        }
        return http.Response('{}', 200);
      });

      final client = ClockSkewHttpClient(
        inner: mockInner,
        sessionProvider: () => session,
      );

      // 1. First REST call calibrates AppClock from the server Date header
      await client.get(Uri.parse('https://example.supabase.co/rest/v1/users'));
      expect(innerCalls, 1);
      expect(AppClock.isCalibrated, isTrue);

      // 2. Subsequent refresh_token request for current session is satisfied locally
      final refreshRes = await client.post(
        Uri.parse('https://example.supabase.co/auth/v1/token?grant_type=refresh_token'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refresh_token': 'rt-live'}),
      );

      expect(refreshRes.statusCode, 200);
      expect(innerCalls, 1, reason: 'Should not hit network when token is valid on server');
      final parsed = Session.fromJson(jsonDecode(refreshRes.body));
      expect(parsed?.accessToken, session.accessToken);
      expect(parsed?.refreshToken, 'rt-live');
    });

    test('forwards refresh_token to network when close to server expiry or after 401', () async {
      final serverNow = DateTime.now().toUtc();
      final expiringSoonExp = (serverNow.millisecondsSinceEpoch ~/ 1000) + 60;
      final expiringSession = _makeSession(expSeconds: expiringSoonExp, refreshToken: 'rt-exp');

      var refreshNetworkCalls = 0;
      final mockInner = MockClient((req) async {
        if (req.url.path.endsWith('/auth/v1/token')) {
          refreshNetworkCalls++;
          final renewed = _makeSession(
            expSeconds: (serverNow.millisecondsSinceEpoch ~/ 1000) + 3600,
            refreshToken: 'rt-new',
          );
          return http.Response(
            jsonEncode(renewed.toJson()),
            200,
            headers: {
              'date': HttpDate.format(serverNow),
              'content-type': 'application/json',
            },
          );
        }
        if (req.url.path.endsWith('/rest/v1/force401')) {
          return http.Response(
            '{"message":"JWT invalid"}',
            401,
            headers: {'date': HttpDate.format(serverNow)},
          );
        }
        return http.Response('[]', 200, headers: {'date': HttpDate.format(serverNow)});
      });

      var activeSession = expiringSession;
      final client = ClockSkewHttpClient(
        inner: mockInner,
        sessionProvider: () => activeSession,
      );

      // Calibrate clock first
      await client.get(Uri.parse('https://example.supabase.co/rest/v1/ping'));

      // Near expiry (60s <= 120s threshold) -> hits real server
      final r1 = await client.post(
        Uri.parse('https://example.supabase.co/auth/v1/token?grant_type=refresh_token'),
        body: jsonEncode({'refresh_token': 'rt-exp'}),
      );
      expect(r1.statusCode, 200);
      expect(refreshNetworkCalls, 1);

      // Update active session to long-lived one
      activeSession = Session.fromJson(jsonDecode(r1.body))!;

      // A 401 from resource API must force the next refresh over the network
      await client.get(Uri.parse('https://example.supabase.co/rest/v1/force401'));
      await client.post(
        Uri.parse('https://example.supabase.co/auth/v1/token?grant_type=refresh_token'),
        body: jsonEncode({'refresh_token': 'rt-new'}),
      );
      expect(refreshNetworkCalls, 2);
    });
  });
}
