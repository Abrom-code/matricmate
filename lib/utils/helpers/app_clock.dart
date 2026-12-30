import 'dart:io';
import 'package:flutter/foundation.dart';

/// Server-calibrated UTC clock helper.
///
/// Mobile device clocks can be ahead of or behind actual UTC (for instance when
/// automatic time is turned off or an incorrect timezone is configured). Using
/// [utcNow] ensures local subscription checks and token lifetime validation
/// remain accurate regardless of device clock drift.
class AppClock {
  AppClock._();

  static Duration _serverOffset = Duration.zero;
  static bool _isCalibrated = false;

  /// Whether at least one server timestamp has calibrated [_serverOffset].
  static bool get isCalibrated => _isCalibrated;

  /// Current server-calibrated offset (`serverUtc - deviceUtc`).
  @visibleForTesting
  static Duration get serverOffset => _serverOffset;

  /// Returns current UTC time adjusted by the latest server calibration offset.
  static DateTime utcNow() => DateTime.now().toUtc().add(_serverOffset);

  /// Calibrates [_serverOffset] from an authoritative server UTC timestamp.
  static void calibrateFromServerUtc(
    DateTime serverUtc, {
    DateTime? deviceUtcNow,
  }) {
    final referenceDeviceUtc = (deviceUtcNow ?? DateTime.now()).toUtc();
    _serverOffset = serverUtc.toUtc().difference(referenceDeviceUtc);
    _isCalibrated = true;
  }

  /// Parses an HTTP `Date` header (RFC 1123 / HTTP-date) and calibrates time.
  /// Returns `true` if parsing succeeded.
  static bool calibrateFromHttpDateHeader(
    String? dateHeader, {
    DateTime? deviceUtcNow,
  }) {
    if (dateHeader == null || dateHeader.trim().isEmpty) return false;
    try {
      final serverUtc = HttpDate.parse(dateHeader.trim()).toUtc();
      calibrateFromServerUtc(serverUtc, deviceUtcNow: deviceUtcNow);
      return true;
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  static void reset() {
    _serverOffset = Duration.zero;
    _isCalibrated = false;
  }
}
