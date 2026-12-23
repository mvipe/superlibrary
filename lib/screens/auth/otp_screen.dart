import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../services/msg91_service.dart';
import '../../services/supabase_service.dart';
import '../../services/member_auth_service.dart';
import '../../services/sms_consent.dart';
import '../../services/access_control.dart';
import '../main_shell.dart';
import '../member/member_shell.dart';
import '../onboarding/onboarding_screen.dart';

class OtpScreen extends StatefulWidget {
  final String phone;

  /// Non-null when the person ticked "I am a member" on the login screen.
  /// The pair was already validated there, so [memberLookup] is the member
  /// this OTP belongs to.
  final String? memberCode;
  final MemberLookup? memberLookup;

  /// Non-null when a NEW student is joining a library with its join code.
  final JoinRequest? join;

  const OtpScreen({
    super.key,
    required this.phone,
    this.memberCode,
    this.memberLookup,
    this.join,
  });

  bool get isMember => memberCode != null && memberLookup != null;

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final List<TextEditingController> _c =
      List.generate(4, (_) => TextEditingController());
  final List<FocusNode> _f = List.generate(4, (_) => FocusNode());
  bool _loading = false;
  int _seconds = 30;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
    _listenForSms();
  }

  /// Android: auto-read the OTP SMS (one-tap "Allow" sheet), fill the boxes
  /// and verify. iOS shows the code above the keyboard via autofillHints.
  void _listenForSms() {
    SmsConsent.instance.listen(
      length: 4,
      onCode: (code) {
        if (!mounted || _loading) return;
        _distribute(code);
      },
    );
  }

  void _startTimer() {
    _seconds = 30;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_seconds == 0) {
        t.cancel();
      } else {
        setState(() => _seconds--);
      }
    });
  }

  String get _otp => _c.map((e) => e.text).join();

  Future<void> _verify() async {
    if (_otp.length != 4 || _loading) return;
    setState(() => _loading = true);
    final ok = await Msg91Service.instance.verifyOtp(widget.phone, _otp);
    if (!mounted) return;
    if (ok) {
      try {
        if (widget.join != null) {
          // ---- new student joining a library ----------------------------
          await MemberAuthService.instance
              .selfJoin(phone: widget.phone, join: widget.join!);
          if (!mounted) return;
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const MemberShell()),
            (_) => false,
          );
          return;
        }
        if (widget.isMember) {
          // ---- member sign-in ------------------------------------------
          await MemberAuthService.instance.signInWithVerifiedPhone(
            phone: widget.phone,
            memberCode: widget.memberCode!,
            found: widget.memberLookup!,
          );
          if (!mounted) return;
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (_) => const MemberShell()),
            (_) => false,
          );
          return;
        }

        // ---- library owner / manager sign-in ---------------------------
        await SupabaseService.instance.signInWithVerifiedPhone(widget.phone);
        await SupabaseService.instance.loadLibraries();
        final lib = SupabaseService.instance.library;
        if (!mounted) return;
        if (lib == null && AccessControl.instance.isStaff) {
          await SupabaseService.instance.signOut();
          if (!mounted) return;
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('No branch is assigned to your staff account. '
                  'Please ask the library owner.')));
          return;
        }
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
              builder: (_) =>
                  lib == null ? const OnboardingScreen() : const MainShell()),
          (_) => false,
        );
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sign-in failed: $e')),
        );
      }
    } else {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid OTP. Please try again.')),
      );
    }
  }

  @override
  void dispose() {
    SmsConsent.instance.stop();
    _timer?.cancel();
    for (final c in _c) {
      c.dispose();
    }
    for (final f in _f) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Text('Verify OTP',
                  style: GoogleFonts.lexend(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 8),
              RichText(
                text: TextSpan(
                  style: GoogleFonts.lexend(
                      fontSize: 15, color: AppColors.inkSoft),
                  children: [
                    const TextSpan(text: 'Enter the 4-digit code sent to\n'),
                    TextSpan(
                        text: widget.phone,
                        style: GoogleFonts.lexend(
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    if (widget.isMember) ...[
                      const TextSpan(text: '\nSigning in as '),
                      TextSpan(
                          text: widget.memberLookup!.memberName,
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      TextSpan(
                          text: ' • ${widget.memberLookup!.libraryName}'),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 40),
              AutofillGroup(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(4, (i) => _otpBox(i)),
                ),
              ),
              const SizedBox(height: 36),
              _loading
                  ? Center(
                      child: CircularProgressIndicator(color: AppColors.primary))
                  : ElevatedButton(
                      onPressed: _verify, child: const Text('Verify & Continue')),
              const SizedBox(height: 22),
              Center(
                child: _seconds > 0
                    ? Text('Resend code in 0:${_seconds.toString().padLeft(2, '0')}',
                        style: GoogleFonts.lexend(
                            color: AppColors.inkFaint, fontSize: 13))
                    : TextButton(
                        onPressed: () async {
                          await Msg91Service.instance.resendOtp(widget.phone);
                          _startTimer();
                          _listenForSms();
                        },
                        child: Text('Resend OTP',
                            style: GoogleFonts.lexend(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700)),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Spreads an SMS-autofilled code (e.g. "1234") across all four boxes.
  void _distribute(String code) {
    final digits = code.replaceAll(RegExp(r'[^0-9]'), '');
    for (var j = 0; j < 4; j++) {
      _c[j].text = j < digits.length ? digits[j] : '';
    }
    FocusScope.of(context).unfocus();
    setState(() {});
    if (_otp.length == 4 && !_loading) _verify();
  }

  Widget _otpBox(int i) {
    return SizedBox(
      width: 62,
      height: 64,
      child: TextField(
        controller: _c[i],
        focusNode: _f[i],
        autofocus: i == 0,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        // Only the first box advertises the OTP hint; autofill drops the whole
        // code here and _distribute() spreads it across the boxes.
        autofillHints: i == 0 ? const [AutofillHints.oneTimeCode] : null,
        style: GoogleFonts.lexend(
            fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.ink),
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(i == 0 ? 4 : 1),
        ],
        decoration: const InputDecoration(counterText: ''),
        onChanged: (v) {
          if (v.length > 1) {
            _distribute(v);
            return;
          }
          if (v.isNotEmpty && i < 3) _f[i + 1].requestFocus();
          if (v.isEmpty && i > 0) _f[i - 1].requestFocus();
          if (i == 3 && v.isNotEmpty && _otp.length == 4) _verify();
          setState(() {});
        },
      ),
    );
  }
}
