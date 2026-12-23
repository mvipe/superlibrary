import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../models/staff.dart';
import '../../services/access_control.dart';
import '../../services/supabase_service.dart';
import '../../widgets/common.dart';
import '../../widgets/add_seats_dialog.dart';
import '../shift/shift_screen.dart';
import '../tax/tax_screen.dart';
import '../seat/seat_screen.dart';
import '../branch/branch_screen.dart';
import '../settings/theme_screen.dart';
import '../settings/payment_settings_screen.dart';
import '../sms/sms_screen.dart';
import '../invoice/invoice_screen.dart';
import '../staff/staff_screen.dart';

class _MasterItem {
  final IconData icon;
  final Color color;
  final Color bg;
  final String title;
  final String subtitle;
  final Widget? screen;
  final Future<void> Function(BuildContext)? action;
  const _MasterItem(this.icon, this.color, this.bg, this.title, this.subtitle,
      {this.screen, this.action});
}

/// "Master" — the configuration hub. Everything the library owner sets up once
/// (plans, taxes, seats, branches, staff, payments, theme, SMS) lives here.
class MasterScreen extends StatefulWidget {
  const MasterScreen({super.key});

  @override
  State<MasterScreen> createState() => _MasterScreenState();
}

class _MasterScreenState extends State<MasterScreen> {
  Future<void> _addSeats(BuildContext context) async {
    final total = await showAddSeatsDialog(context);
    if (total != null && context.mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Seats updated — $total seats in total')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final seats = SupabaseService.instance.library?.effectiveTotalSeats ?? 30;
    final items = <_MasterItem>[
      if (isOwner)
        _MasterItem(
            Icons.add_box_rounded,
            AppColors.success,
            AppColors.successBg,
            'Add New Seat',
            'Add one or many seats at once • now $seats seats',
            action: _addSeats),
      if (can(StaffModule.seats)) ...[
        _MasterItem(
            Icons.access_time_filled_rounded,
            AppColors.primary,
            AppColors.dangerBg,
            'Plans & Shifts',
            'Create the plans members can buy',
            screen: const ShiftScreen()),
        _MasterItem(Icons.event_seat_rounded, const Color(0xFF0EA5A0),
            AppColors.tintMint, 'Seat Management', 'Allot seats per shift',
            screen: const SeatScreen()),
      ],
      if (isOwner) ...[
        _MasterItem(
            Icons.badge_rounded,
            const Color(0xFF2563EB),
            AppColors.infoBg,
            'Staff Management',
            'Add staff, logins & permissions for all branches',
            screen: const StaffScreen()),
        _MasterItem(
            Icons.account_balance_wallet_rounded,
            const Color(0xFF0B72E7),
            AppColors.infoBg,
            'Payment Settings',
            'Your Razorpay — fees & online seat booking',
            screen: const PaymentSettingsScreen()),
        _MasterItem(
            Icons.account_tree_rounded,
            const Color(0xFF7C3AED),
            AppColors.tintPurple,
            'Branch Management',
            'Add and switch libraries',
            screen: const BranchScreen()),
      ],
      if (can(StaffModule.settings)) ...[
        _MasterItem(Icons.percent_rounded, AppColors.info, AppColors.infoBg,
            'Tax Management', 'GST / service charges on fees',
            screen: const TaxScreen()),
        _MasterItem(
            Icons.receipt_long_rounded,
            AppColors.success,
            AppColors.successBg,
            'Invoice Management',
            'Generate & share invoices',
            screen: const InvoiceScreen()),
        _MasterItem(Icons.sms_rounded, AppColors.warning, AppColors.warningBg,
            'Auto SMS Reminder', 'Expiry & welcome messages',
            screen: const SmsScreen()),
      ],
      _MasterItem(Icons.palette_rounded, const Color(0xFFEC4899),
          AppColors.tintPink, 'App Theme', 'Change the app colour',
          screen: const ThemeScreen()),
    ];
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Master'),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, i) {
          final it = items[i];
          return PremiumCard(
            padding: const EdgeInsets.all(14),
            onTap: () {
              if (it.action != null) {
                it.action!(context);
              } else if (it.screen != null) {
                Navigator.push(
                    context, MaterialPageRoute(builder: (_) => it.screen!));
              }
            },
            child: Row(
              children: [
                TintedIcon(
                    icon: it.icon,
                    color: it.color,
                    bg: it.bg,
                    box: 48,
                    size: 24),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(it.title,
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700, fontSize: 15.5)),
                      const SizedBox(height: 2),
                      Text(it.subtitle,
                          style: GoogleFonts.lexend(
                              fontSize: 12.5, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Icon(
                    it.action != null
                        ? Icons.add_circle_outline_rounded
                        : Icons.chevron_right_rounded,
                    color: AppColors.inkFaint),
              ],
            ),
          );
        },
      ),
    );
  }
}
