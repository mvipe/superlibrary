import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';
import '../services/supabase_service.dart';
import '../services/member_auth_service.dart';
import 'auth/login_screen.dart';
import 'member/member_shell.dart';
import 'onboarding/onboarding_screen.dart';
import 'main_shell.dart';

/// What the app should show on start.
enum StartStage { login, onboarding, admin, member }

/// Decides the first screen, based on the persisted session:
///   * a signed-in MEMBER  -> the member portal
///   * a signed-in ADMIN   -> onboarding (no library yet) or the app
///   * nobody signed in    -> login
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  static Future<StartStage> _resolve() async {
    // Members are checked first: a member also holds a Supabase session, but
    // they own no library, so the admin bootstrap would misread them as a
    // brand-new admin and push them into onboarding.
    final member = await MemberAuthService.instance.restore();
    if (member != null) return StartStage.member;

    final stage = await SupabaseService.instance.bootstrap();
    return switch (stage) {
      AuthStage.login => StartStage.login,
      AuthStage.onboarding => StartStage.onboarding,
      AuthStage.ready => StartStage.admin,
    };
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<StartStage>(
      future: _resolve(),
      builder: (context, snap) {
        if (!snap.hasData) return const _Splash();
        return switch (snap.data!) {
          StartStage.login => const LoginScreen(),
          StartStage.onboarding => const OnboardingScreen(),
          StartStage.admin => const MainShell(),
          StartStage.member => const MemberShell(),
        };
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.16),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  )
                ],
              ),
              child: Image.asset(
                'assets/images/superlibrarymark.png',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(Icons.menu_book_rounded,
                    color: AppColors.primary, size: 40),
              ),
            ),
            const SizedBox(height: 20),
            Text('SuperLibrary',
                style: GoogleFonts.lexend(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(height: 16),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: AppColors.primary),
            ),
          ],
        ),
      ),
    );
  }
}
