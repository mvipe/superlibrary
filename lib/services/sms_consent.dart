import 'package:flutter/services.dart';

/// Android OTP auto-read using Google's SMS User Consent API (implemented
/// natively in MainActivity.kt — no extra Flutter package).
///
/// When the MSG91 OTP SMS arrives, Android shows a one-tap "Allow SuperLibrary
/// to read this message?" sheet; on Allow the code is pulled out of the SMS
/// and handed to [onCode]. Works with any SMS template (no app-hash needed)
/// and needs no SMS permission. On iOS / web this is a silent no-op — iOS
/// already offers the code above the keyboard via the oneTimeCode hint.
class SmsConsent {
  SmsConsent._();
  static final instance = SmsConsent._();

  static const _ch = MethodChannel('superlibrary/sms_consent');
  void Function(String code)? _onCode;
  int _length = 4;

  /// Starts listening for the next OTP SMS (valid ~5 minutes). Call again
  /// after "Resend OTP".
  Future<void> listen({
    required void Function(String code) onCode,
    int length = 4,
  }) async {
    _onCode = onCode;
    _length = length;
    _ch.setMethodCallHandler(_handle);
    try {
      await _ch.invokeMethod('start');
    } on MissingPluginException {
      // Not Android — nothing to do.
    } on PlatformException {
      // Play services missing / busy — user can still type the code.
    }
  }

  Future<void> stop() async {
    _onCode = null;
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (call.method != 'sms') return null;
    final text = (call.arguments ?? '').toString();
    final m = RegExp('(?<![0-9])[0-9]{$_length}(?![0-9])').firstMatch(text);
    if (m != null) _onCode?.call(m.group(0)!);
    return null;
  }
}
