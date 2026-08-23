import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/member_repo.dart';
import '../../services/location_service.dart';
import '../../theme/app_colors.dart';
import '../scan/scan_screen.dart';

/// The whole "member marks attendance" flow in one call:
///   scan the library QR -> read GPS -> ask the server to mark attendance
///   -> show the member what happened.
///
/// Returns true when attendance was actually marked (or was already marked
/// today), so the caller can refresh.
Future<bool> runMemberCheckIn(BuildContext context) async {
  final qr = await Navigator.push<String>(
    context,
    MaterialPageRoute(
        builder: (_) => const ScanScreen(title: 'Scan Library QR')),
  );
  if (qr == null || qr.isEmpty || !context.mounted) return false;

  // Show a blocking spinner while we read GPS and call the server.
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BusyDialog(),
  );

  final loc = await LocationService.instance.current();
  CheckInResult result;
  try {
    result = await MemberRepo.instance.checkIn(
      qr,
      lat: loc.position?.latitude,
      lng: loc.position?.longitude,
    );
  } catch (_) {
    result = CheckInResult(
        ok: false,
        code: 'error',
        message: 'Could not reach the server. Check your internet and '
            'try again.');
  }

  if (!context.mounted) return false;
  Navigator.pop(context); // close the spinner

  // If the server refused for want of a location, show the reason the phone
  // gave us rather than the generic server text.
  final message = (result.code == 'no_location' && loc.error != null)
      ? loc.error!
      : result.message;

  await showDialog(
    context: context,
    builder: (_) => _ResultDialog(ok: result.ok, message: message),
  );
  return result.ok;
}

class _BusyDialog extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppColors.rXl)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppColors.primary),
            const SizedBox(height: 18),
            Text('Checking you in…',
                style: GoogleFonts.lexend(
                    fontWeight: FontWeight.w600, color: AppColors.ink)),
            const SizedBox(height: 4),
            Text('Confirming you are at the library',
                textAlign: TextAlign.center,
                style: GoogleFonts.lexend(
                    fontSize: 12, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }
}

class _ResultDialog extends StatelessWidget {
  final bool ok;
  final String message;
  const _ResultDialog({required this.ok, required this.message});

  @override
  Widget build(BuildContext context) {
    final color = ok ? AppColors.success : AppColors.danger;
    final bg = ok ? AppColors.successBg : AppColors.dangerBg;
    return Dialog(
      backgroundColor: AppColors.card,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppColors.rXl)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: Icon(
                  ok
                      ? Icons.check_circle_rounded
                      : Icons.error_outline_rounded,
                  color: color,
                  size: 34),
            ),
            const SizedBox(height: 18),
            Text(ok ? 'Attendance marked' : 'Not marked',
                style: GoogleFonts.lexend(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: GoogleFonts.lexend(
                    fontSize: 13.5, height: 1.45, color: AppColors.inkSoft)),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
