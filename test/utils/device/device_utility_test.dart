import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matricmate/utils/device/device_utility.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.abopia.matricmate/security');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'enableScreenshotBlocking and disableScreenshotBlocking invoke Android security channel',
    () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return true;
      });

      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      await AppDeviceUtils.enableScreenshotBlocking();
      await AppDeviceUtils.disableScreenshotBlocking();

      expect(calls, ['enableSecure', 'disableSecure']);
    },
  );
}
