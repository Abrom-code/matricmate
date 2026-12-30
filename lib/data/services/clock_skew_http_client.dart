import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:matricmate/utils/helpers/app_clock.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// HTTP client wrapper for [Supabase] that calibrates [AppClock] from HTTP
/// `Date` headers and suppresses redundant `grant_type=refresh_token` storms
/// caused when a phone's local clock is ahead of real UTC time.
class ClockSkewHttpClient extends http.BaseClient {
  ClockSkewHttpClient({
    http.Client? inner,
    Session? Function()? sessionProvider,
    this.minValidRemainingSeconds = 120,
  })  : _inner = inner ?? http.Client(),
        _sessionProvider = sessionProvider;

  final http.Client _inner;
  Session? Function()? _sessionProvider;

  /// Minimum remaining real server lifetime (in seconds) before allowing an
  /// actual network refresh-token call.
  final int minValidRemainingSeconds;

  bool _forceNextNetworkRefresh = false;

  /// Wires the session reader after [Supabase.initialize] completes.
  set sessionProvider(Session? Function()? provider) {
    _sessionProvider = provider;
  }

  bool _isRefreshTokenRequest(http.BaseRequest request) {
    return request.method.toUpperCase() == 'POST' &&
        request.url.path.endsWith('/auth/v1/token') &&
        request.url.queryParameters['grant_type'] == 'refresh_token';
  }

  String? _extractRefreshToken(http.BaseRequest request) {
    if (request is! http.Request || request.body.isEmpty) return null;
    try {
      final decoded = jsonDecode(request.body);
      if (decoded is Map) {
        return decoded['refresh_token']?.toString();
      }
    } catch (_) {}
    return null;
  }

  http.StreamedResponse? _tryBuildCachedRefreshResponse(
    http.BaseRequest request,
  ) {
    if (_forceNextNetworkRefresh || !AppClock.isCalibrated) return null;

    final session = _sessionProvider?.call();
    if (session == null ||
        session.accessToken.isEmpty ||
        session.refreshToken == null ||
        session.expiresAt == null) {
      return null;
    }

    final reqRefreshToken = _extractRefreshToken(request);
    if (reqRefreshToken == null || reqRefreshToken != session.refreshToken) {
      return null;
    }

    final serverNowSec = AppClock.utcNow().millisecondsSinceEpoch ~/ 1000;
    final remainingSec = session.expiresAt! - serverNowSec;
    if (remainingSec <= minValidRemainingSeconds) {
      return null;
    }

    final bytes = utf8.encode(jsonEncode(session.toJson()));
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      contentLength: bytes.length,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isRefresh = _isRefreshTokenRequest(request);
    if (isRefresh) {
      final synthetic = _tryBuildCachedRefreshResponse(request);
      if (synthetic != null) {
        return synthetic;
      }
    }

    final response = await _inner.send(request);
    AppClock.calibrateFromHttpDateHeader(response.headers['date']);

    if (isRefresh) {
      if (response.statusCode >= 200 && response.statusCode < 300) {
        _forceNextNetworkRefresh = false;
      }
    } else if (response.statusCode == 401) {
      // If a resource server rejects the access token, ensure the next
      // refresh goes all the way to Supabase Auth rather than using cache.
      _forceNextNetworkRefresh = true;
    }

    return response;
  }

  @override
  void close() => _inner.close();
}
