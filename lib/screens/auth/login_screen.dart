import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../config/msg91_config.dart';
import '../../services/msg91_service.dart';
import '../../services/member_auth_service.dart';
import 'join_library_screen.dart';
import 'otp_screen.dart';

enum _LoginRole { library, staff, student }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _memberCode = TextEditingController();
  bool _loading = false;

  _LoginRole _role = _LoginRole.library;
  bool get _isMember => _role == _LoginRole.student;

  @override
  void dispose() {
    _phone.dispose();
    _memberCode.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final digits = _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 10) {
      _toast('Enter a valid 10-digit mobile number');
      return;
    }

    final code = _memberCode.text.trim();
    if (_isMember && code.isEmpty) {
      _toast('Enter your Member ID (printed on your library card)');
      return;
    }

    setState(() => _loading = true);
    final phone = '+91$digits';

    // Member path: confirm the member ID + mobile pair exists BEFORE we spend
    // an SMS on it, so a wrong ID fails with a clear message.
    MemberLookup? found;
    if (_isMember) {
      try {
        found = await MemberAuthService.instance.lookup(code, phone);
      } catch (_) {
        if (!mounted) return;
        setState(() => _loading = false);
        _toast('Could not check that Member ID. Please try again.');
        return;
      }
      if (found == null) {
        if (!mounted) return;
        setState(() => _loading = false);
        _toast('No member found with ID "$code" and this mobile number. '
            'Please check with your library.');
        return;
      }
    }

    final ok = await Msg91Service.instance.sendOtp(phone);
    if (!mounted) return;
    setState(() => _loading = false);

    if (!ok) {
      _toast('Could not send OTP. Try again.');
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OtpScreen(
          phone: phone,
          memberCode: _isMember ? code : null,
          memberLookup: found,
        ),
      ),
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _logo(),
              const SizedBox(height: 22),
              Text('SuperLibrary',
                  style: GoogleFonts.lexend(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 6),
              Text(
                  switch (_role) {
                    _LoginRole.library => 'Manage your library like a pro.',
                    _LoginRole.staff =>
                      'Sign in to your library staff account.',
                    _LoginRole.student =>
                      'Sign in to mark attendance and see your records.',
                  },
                  style: GoogleFonts.lexend(
                      fontSize: 14.5, color: AppColors.inkSoft)),
              const SizedBox(height: 24),

              Text('Continue as',
                  style: GoogleFonts.lexend(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink)),
              const SizedBox(height: 10),
              Row(
                children: [
                  _roleOption(_LoginRole.library, 'Library',
                      Icons.local_library_rounded),
                  const SizedBox(width: 8),
                  _roleOption(_LoginRole.staff, 'Staff', Icons.badge_rounded),
                  const SizedBox(width: 8),
                  _roleOption(
                      _LoginRole.student, 'Student', Icons.school_rounded),
                ],
              ),
              const SizedBox(height: 24),

              // ---- mobile number ----------------------------------------
              Text(
                  _role == _LoginRole.student
                      ? 'Student Mobile Number'
                      : _role == _LoginRole.staff
                          ? 'Staff Mobile Number'
                          : 'Library Owner Mobile Number',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w600, color: AppColors.ink)),
              const SizedBox(height: 10),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                style: GoogleFonts.lexend(
                    fontSize: 16, fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: '98765 43210',
                  prefixIcon: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('🇮🇳 +91',
                            style: GoogleFonts.lexend(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        Container(
                            width: 1, height: 24, color: AppColors.border),
                      ],
                    ),
                  ),
                ),
              ),

              // ---- member ID (member mode only) -------------------------
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: _isMember
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 18),
                          Text('Member ID',
                              style: GoogleFonts.lexend(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink)),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _memberCode,
                            textCapitalization: TextCapitalization.characters,
                            style: GoogleFonts.lexend(
                                fontSize: 16, fontWeight: FontWeight.w600),
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(20),
                            ],
                            decoration: const InputDecoration(
                              hintText: 'e.g. M00125',
                              prefixIcon: Icon(Icons.badge_outlined),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                              'The ID on your library card, and the number '
                              'your library has on file.',
                              style: GoogleFonts.lexend(
                                  fontSize: 11.5, color: AppColors.inkFaint)),
                          const SizedBox(height: 14),
                          InkWell(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => JoinLibraryScreen(
                                    initialPhone: _phone.text.trim()),
                              ),
                            ),
                            borderRadius: BorderRadius.circular(AppColors.rMd),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color:
                                    AppColors.primary.withValues(alpha: 0.06),
                                borderRadius:
                                    BorderRadius.circular(AppColors.rMd),
                                border: Border.all(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.25)),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.person_add_alt_1_rounded,
                                      color: AppColors.primary, size: 20),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                        'New student? Join a library & book your seat',
                                        style: GoogleFonts.lexend(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.primary)),
                                  ),
                                  Icon(Icons.arrow_forward_rounded,
                                      color: AppColors.primary, size: 18),
                                ],
                              ),
                            ),
                          ),
                        ],
                      )
                    : const SizedBox(width: double.infinity),
              ),

              const SizedBox(height: 26),
              _loading
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child:
                            CircularProgressIndicator(color: AppColors.primary),
                      ),
                    )
                  : ElevatedButton(
                      onPressed: _sendOtp,
                      child: const Text('Send OTP'),
                    ),
              const SizedBox(height: 16),
              Center(
                child: Text('We will send a verification code via SMS',
                    style: GoogleFonts.lexend(
                        fontSize: 12.5, color: AppColors.inkFaint)),
              ),
              // Hidden by default — see Msg91Config.showTestHint.
              if (Msg91Config.enableTestBypass && Msg91Config.showTestHint) ...[
                const SizedBox(height: 22),
                _testLoginCard(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The SuperLibrary mark, on the white card the artwork was drawn for.
  Widget _logo() {
    return Container(
      width: 96,
      height: 96,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.18),
            blurRadius: 22,
            offset: const Offset(0, 10),
          )
        ],
      ),
      child: Image.asset(
        'assets/images/superlibrarymark.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) =>
            Icon(Icons.menu_book_rounded, size: 44, color: AppColors.primary),
      ),
    );
  }

  Widget _roleOption(_LoginRole role, String label, IconData icon) {
    final selected = _role == role;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _role = role),
        borderRadius: BorderRadius.circular(AppColors.rMd),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.09)
                : AppColors.card,
            borderRadius: BorderRadius.circular(AppColors.rMd),
            border: Border.all(
                color: selected ? AppColors.primary : AppColors.border,
                width: selected ? 1.5 : 1),
          ),
          child: Column(
            children: [
              Icon(icon,
                  size: 20,
                  color: selected ? AppColors.primary : AppColors.inkSoft),
              const SizedBox(height: 5),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.primary : AppColors.inkSoft)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _testLoginCard() {
    return InkWell(
      onTap: () => setState(() => _phone.text = Msg91Config.testPhone),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.18)),
        ),
        child: Row(
          children: [
            Icon(Icons.science_rounded, size: 18, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: GoogleFonts.lexend(
                      fontSize: 12.5, color: AppColors.inkSoft),
                  children: const [
                    TextSpan(text: 'Test login  •  '),
                    TextSpan(
                        text: Msg91Config.testPhone,
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: AppColors.ink)),
                    TextSpan(text: '   OTP '),
                    TextSpan(
                        text: Msg91Config.testOtp,
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: AppColors.ink)),
                  ],
                ),
              ),
            ),
            Text('Tap to fill',
                style: GoogleFonts.lexend(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary)),
          ],
        ),
      ),
    );
  }
}
