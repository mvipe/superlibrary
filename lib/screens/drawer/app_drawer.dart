import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../services/supabase_service.dart';
import '../../widgets/common.dart';
import '../../widgets/library_logo.dart';
import '../auth_gate.dart';
import '../members/members_screen.dart';
import '../books/books_screen.dart';
import '../payments/payments_screen.dart';
import '../attendance/attendance_screen.dart';
import '../library_qr/library_qr_screen.dart';
import '../today/today_screen.dart';
import '../floor/floor_screen.dart';
import '../slides/manage_slider_screen.dart';
import '../requests/member_requests_screen.dart';
import '../issue_return/issue_return_screen.dart';
import '../reports/reports_screen.dart';
import '../reports/collection_report_screen.dart';
import '../settings/theme_screen.dart';
import '../seat/seat_screen.dart';
import '../shift/shift_screen.dart';
import '../enquiry/enquiry_screen.dart';
import '../expenses/expenses_screen.dart';
import '../tax/tax_screen.dart';
import '../sms/sms_screen.dart';
import '../branch/branch_screen.dart';
import '../subscription/subscription_screen.dart';
import '../expiring/expiring_screen.dart';
import '../support/support_screen.dart';
import '../refer/refer_screen.dart';
import '../ai/ai_assistant_screen.dart';
import '../master/master_screen.dart';
import '../staff/staff_screen.dart';
import '../settings/library_profile_screen.dart';
import '../activity/recent_activity_screen.dart';
import '../../models/staff.dart';
import '../../services/access_control.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  void _go(BuildContext context, Widget screen) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: AppColors.card,
      width: MediaQuery.of(context).size.width * 0.82,
      child: SafeArea(
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  if (isOwner)
                    _tile(Icons.storefront_rounded, 'Library Profile',
                        badge: 'NEW',
                        onTap: () =>
                            _go(context, const LibraryProfileScreen())),
                  _tile(Icons.auto_awesome_rounded, 'AI Assistant',
                      badge: 'NEW',
                      onTap: () => _go(context, const AiAssistantScreen())),
                  if (can(StaffModule.members))
                    _tile(Icons.today_rounded, 'Today',
                        badge: 'NEW',
                        onTap: () => _go(context, const TodayScreen())),
                  if (can(StaffModule.members))
                    _tile(Icons.groups_rounded, 'Member Management',
                        onTap: () => _go(context, const MembersScreen())),
                  if (isOwner)
                    _tile(Icons.badge_rounded, 'Staff Management',
                        badge: 'NEW',
                        onTap: () => _go(context, const StaffScreen())),
                  if (can(StaffModule.books))
                    _tile(Icons.menu_book_rounded, 'Books',
                        onTap: () => _go(context, const BooksScreen())),
                  if (can(StaffModule.issueReturn))
                    _tile(Icons.swap_horiz_rounded, 'Issue / Return',
                        onTap: () => _go(context, const IssueReturnScreen())),
                  if (can(StaffModule.payments))
                    _tile(Icons.currency_rupee_rounded, 'Payments',
                        onTap: () => _go(context, const PaymentsScreen())),
                  if (can(StaffModule.attendance))
                    _tile(Icons.qr_code_2_rounded, 'Library QR Code',
                        badge: 'NEW',
                        onTap: () => _go(context, const LibraryQrScreen())),
                  if (can(StaffModule.members))
                    _tile(Icons.mark_email_unread_rounded, 'Member Requests',
                        badge: 'NEW',
                        onTap: () =>
                            _go(context, const MemberRequestsScreen())),
                  if (isOwner)
                    _tile(Icons.view_carousel_rounded, 'Manage Slider',
                        badge: 'NEW',
                        onTap: () =>
                            _go(context, const ManageSliderScreen())),
                  if (can(StaffModule.attendance))
                    _tile(Icons.event_available_rounded, 'Attendance',
                        onTap: () => _go(context, const AttendanceScreen())),
                  if (can(StaffModule.members))
                    _tile(Icons.timelapse_rounded, 'Expiring Memberships',
                        onTap: () => _go(context, const ExpiringScreen())),
                  if (can(StaffModule.seats)) ...[
                    _tile(Icons.event_seat_rounded, 'Seat Management',
                        onTap: () => _go(context, const SeatScreen())),
                    _tile(Icons.layers_rounded, 'Floor Management',
                        badge: 'NEW',
                        onTap: () => _go(context, const FloorScreen())),
                    _tile(Icons.access_time_filled_rounded, 'Plans & Shifts',
                        onTap: () => _go(context, const ShiftScreen())),
                  ],
                  if (can(StaffModule.enquiry))
                    _tile(Icons.assignment_rounded, 'Enquiry Management',
                        onTap: () => _go(context, const EnquiryScreen())),
                  if (can(StaffModule.expenses))
                    _tile(Icons.account_balance_wallet_rounded,
                        'Manage Expenses',
                        onTap: () => _go(context, const ExpensesScreen())),
                  if (can(StaffModule.payments))
                    _tile(Icons.receipt_long_rounded, 'Collection Report',
                        onTap: () =>
                            _go(context, const CollectionReportScreen())),
                  if (can(StaffModule.reports))
                    _tile(Icons.insert_chart_outlined_rounded, 'Reports',
                        onTap: () => _go(context, const ReportsScreen())),
                  if (can(StaffModule.books))
                    _tile(Icons.history_rounded, 'Recent Activity',
                        onTap: () =>
                            _go(context, const RecentActivityScreen())),
                  if (can(StaffModule.settings)) ...[
                    _tile(Icons.percent_rounded, 'Tax Management',
                        onTap: () => _go(context, const TaxScreen())),
                    _tile(Icons.sms_rounded, 'Auto SMS Reminder',
                        onTap: () => _go(context, const SmsScreen())),
                  ],
                  const _DrawerDivider(),
                  _tile(Icons.dashboard_customize_rounded, 'Master',
                      onTap: () => _go(context, const MasterScreen())),
                  if (isOwner)
                    _tile(Icons.account_tree_rounded, 'Branch Management',
                        onTap: () => _go(context, const BranchScreen())),
                  _tile(Icons.palette_rounded, 'App Theme',
                      onTap: () => _go(context, const ThemeScreen())),
                  if (isOwner) ...[
                    _tile(Icons.workspace_premium_rounded, 'Subscription',
                        onTap: () =>
                            _go(context, const SubscriptionScreen())),
                    _tile(Icons.card_giftcard_rounded, 'Refer & Earn',
                        onTap: () => _go(context, const ReferScreen())),
                  ],
                  _tile(Icons.help_outline_rounded, 'Need Help?',
                      onTap: () => _go(context, const SupportScreen())),
                  const _DrawerDivider(),
                  _tile(Icons.logout_rounded, 'Logout', danger: true,
                      onTap: () async {
                    await SupabaseService.instance.signOut();
                    if (context.mounted) {
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const AuthGate()),
                        (_) => false,
                      );
                    }
                  }),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('SuperLibrary • v1.0.0',
                  style: GoogleFonts.lexend(
                      color: AppColors.inkFaint, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final lib = SupabaseService.instance.library;
    final count = SupabaseService.instance.libraries.length;
    return GestureDetector(
      onTap: () => _go(
          context, isOwner ? const LibraryProfileScreen() : const BranchScreen()),
      child: Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: AppColors.heroGradient),
        borderRadius: BorderRadius.circular(AppColors.rLg),
      ),
      child: Row(
        children: [
          LibraryLogo(
              url: lib?.logoUrl,
              name: lib?.name ?? 'Library',
              size: 52,
              onDark: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                          AccessControl.instance.isStaff
                              ? '${AccessControl.instance.staff!.name} (${AccessControl.instance.roleLabel})'
                              : '${lib?.adminName ?? 'Admin'} (Admin)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16)),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.verified, color: Colors.white, size: 16),
                  ],
                ),
                const SizedBox(height: 2),
                Text(lib?.name ?? 'Your Library',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600)),
                if ((lib?.adminEmail ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(lib!.adminEmail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 12)),
                ],
              ],
            ),
          ),
          GestureDetector(
            onTap: () => _go(context, const BranchScreen()),
            child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(AppColors.rSm)),
                child: const Icon(Icons.swap_horiz_rounded,
                    color: Colors.white, size: 18),
              ),
              const SizedBox(height: 4),
              Text(count > 1 ? '$count branches' : 'Switch',
                  style: GoogleFonts.lexend(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 9.5)),
            ],
          ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _tile(IconData icon, String label,
      {bool danger = false, String? badge, VoidCallback? onTap}) {
    return ListTile(
      onTap: onTap,
      dense: true,
      visualDensity: const VisualDensity(vertical: -1),
      leading: Icon(icon,
          size: 21, color: danger ? AppColors.danger : AppColors.primary),
      title: Row(
        children: [
          Text(label,
              style: GoogleFonts.lexend(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: danger ? AppColors.danger : AppColors.ink)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            StatusChip(
                label: badge, color: Colors.white, bg: AppColors.primary),
          ],
        ],
      ),
    );
  }
}

class _DrawerDivider extends StatelessWidget {
  const _DrawerDivider();
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Divider(height: 1),
      );
}
