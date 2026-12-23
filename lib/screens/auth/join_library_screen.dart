import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../services/member_auth_service.dart';
import '../../services/msg91_service.dart';
import '../../theme/app_colors.dart';
import 'otp_screen.dart';

/// A new student joins a library on their own: the library's join code
/// (shown on the owner's "Library QR Code" screen), their name and mobile.
/// After the OTP they land in the member app, where they book and pay for
/// their seat.
class JoinLibraryScreen extends StatefulWidget {
  final String initialPhone;
  const JoinLibraryScreen({super.key, this.initialPhone = ''});

  @override
  State<JoinLibraryScreen> createState() => _JoinLibraryScreenState();
}

class _JoinLibraryScreenState extends State<JoinLibraryScreen> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  late final _phone = TextEditingController(text: widget.initialPhone);
  bool _loading = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _continue() async {
    final code = _code.text.trim().toUpperCase();
    final name = _name.text.trim();
    final digits = _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (code.length < 4) {
      _toast('Enter the library join code (ask the library or see their QR poster)');
      return;
    }
    if (name.length < 2) {
      _toast('Enter your full name');
      return;
    }
    if (digits.length != 10) {
      _toast('Enter a valid 10-digit mobile number');
      return;
    }
    setState(() => _loading = true);
    String? libName;
    try {
      libName = await MemberAuthService.instance.libraryForJoinCode(code);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('Could not check that code. Please try again.');
      return;
    }
    if (!mounted) return;
    if (libName == null) {
      setState(() => _loading = false);
      _toast('No library has the code "$code". Please check it.');
      return;
    }

    final phone = '+91$digits';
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
          join: JoinRequest(code: code, name: name, libraryName: libName!),
        ),
      ),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 16),
        child: Text(t,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600, color: AppColors.ink)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Join a library')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            Text('New here?',
                style: GoogleFonts.lexend(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(height: 6),
            Text(
                'Join your library, pick a seat and pay — all from your phone.',
                style: GoogleFonts.lexend(
                    fontSize: 14, color: AppColors.inkSoft)),
            _label('Library join code'),
            TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                LengthLimitingTextInputFormatter(8),
              ],
              style: GoogleFonts.lexend(
                  fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 2),
              decoration: const InputDecoration(
                hintText: 'e.g. K7Q2MX',
                prefixIcon: Icon(Icons.storefront_rounded),
              ),
            ),
            _label('Your full name'),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                hintText: 'As you want it on your receipt',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
            ),
            _label('Mobile number'),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(10),
              ],
              decoration: const InputDecoration(
                hintText: '98765 43210',
                prefixIcon: Icon(Icons.phone_iphone_rounded),
                prefixText: '+91 ',
              ),
            ),
            const SizedBox(height: 28),
            _loading
                ? Center(
                    child: CircularProgressIndicator(color: AppColors.primary))
                : ElevatedButton(
                    onPressed: _continue,
                    child: const Text('Send OTP & Join'),
                  ),
            const SizedBox(height: 14),
            Text(
                'Already a member? Go back and sign in with your Member ID.',
                textAlign: TextAlign.center,
                style:
                    GoogleFonts.lexend(fontSize: 12.5, color: AppColors.inkFaint)),
          ],
        ),
      ),
    );
  }
}
