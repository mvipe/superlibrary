import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/staff.dart';
import '../theme/app_colors.dart';

/// Who is using the admin app right now — the library OWNER, or a STAFF
/// member the owner added under Staff Management — and what they may open.
///
/// The owner can do everything. Staff only see the modules ticked on their
/// staff profile; owner-only areas (branches, subscription, staff, payment
/// settings, seat count, slider) are never shown to staff.
class AccessControl {
  AccessControl._();
  static final instance = AccessControl._();

  Staff? _staff;

  /// The signed-in staff profile, or null when the owner is signed in.
  Staff? get staff => _staff;
  bool get isStaff => _staff != null;
  bool get isOwner => _staff == null;

  void setStaff(Staff? s) => _staff = s;
  void clear() => _staff = null;

  /// Whether the current user may open [module] (see [StaffModule]).
  bool can(String module) {
    final s = _staff;
    if (s == null) return true; // owner
    return s.permissions.contains(module);
  }

  String get roleLabel => _staff == null ? 'Admin' : _staff!.role.label;
}

/// Shorthand used across the screens.
bool can(String module) => AccessControl.instance.can(module);
bool get isOwner => AccessControl.instance.isOwner;

/// Returns [screen] when allowed, otherwise a polite "no access" page.
Widget gate(String module, Widget screen) =>
    can(module) ? screen : NoAccessScreen(module: module);

Widget ownerOnly(Widget screen) =>
    isOwner ? screen : const NoAccessScreen(module: 'owner');

class NoAccessScreen extends StatelessWidget {
  final String module;
  const NoAccessScreen({super.key, required this.module});

  @override
  Widget build(BuildContext context) {
    final label = StaffModule.labelOf(module);
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.pop(context))
            : null,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: AppColors.dangerBg,
                  borderRadius: BorderRadius.circular(AppColors.rXl),
                ),
                child: const Icon(Icons.lock_rounded,
                    color: AppColors.danger, size: 36),
              ),
              const SizedBox(height: 16),
              Text('No access',
                  style: GoogleFonts.lexend(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 6),
              Text(
                  module == 'owner'
                      ? 'Only the library owner can open this.'
                      : 'Your role does not include $label. '
                          'Ask the library owner to give you access.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.lexend(
                      fontSize: 13.5, color: AppColors.inkSoft)),
            ],
          ),
        ),
      ),
    );
  }
}
