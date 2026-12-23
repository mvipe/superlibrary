import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../models/models.dart';
import '../../data/repo.dart';
import '../../services/supabase_service.dart';
import '../../widgets/common.dart';
import '../../widgets/slider_banner.dart';
import '../payments/payments_screen.dart';
import '../attendance/attendance_screen.dart';
import '../members/members_screen.dart';
import '../books/books_screen.dart';
import '../issue_return/issue_return_screen.dart';
import '../reports/reports_screen.dart';
import '../seat/seat_screen.dart';
import '../expenses/expenses_screen.dart';
import '../expiring/expiring_screen.dart';
import '../ai/ai_assistant_screen.dart';
import '../branch/branch_screen.dart';
import '../reports/collection_report_screen.dart';
import '../master/master_screen.dart';
import '../shift/shift_screen.dart';
import '../loans/loans_screen.dart';
import '../notifications/notifications_screen.dart';
import '../activity/recent_activity_screen.dart';
import '../settings/library_profile_screen.dart';
import '../../data/notifications_repo.dart';
import '../../models/staff.dart';
import '../../services/access_control.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback onMenu;
  const DashboardScreen({super.key, required this.onMenu});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late Future<DashboardData> _future;
  late Future<(List<Member>, Map<String, double>)> _expiring;
  int _unread = 0;

  @override
  void initState() {
    super.initState();
    _reloadAll();
    Repo.revision.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    Repo.revision.removeListener(_onDataChanged);
    super.dispose();
  }

  void _reloadAll() {
    _future = Repo.instance.dashboard();
    _expiring = _loadExpiring();
    _loadBadge();
  }

  Future<void> _loadBadge() async {
    try {
      final list = await NotificationsRepo.instance.load();
      if (!mounted) return;
      setState(() => _unread = NotificationsRepo.instance.unreadCount(list));
    } catch (_) {}
  }

  Future<void> _openNotifications() async {
    await Navigator.push(context,
        MaterialPageRoute(builder: (_) => const NotificationsScreen()));
    if (mounted) _loadBadge();
  }

  Future<(List<Member>, Map<String, double>)> _loadExpiring() async {
    final r = await Future.wait([
      Repo.instance.expiringSoon(days: 3),
      Repo.instance.duesByMember(),
    ]);
    return (r[0] as List<Member>, r[1] as Map<String, double>);
  }

  // Any write anywhere in the app bumps Repo.revision; refresh live stats.
  void _onDataChanged() {
    if (mounted) setState(_reloadAll);
  }

  Future<void> _refresh() async {
    setState(_reloadAll);
    await _future;
  }

  String get _greetWord {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good Morning';
    if (h < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  @override
  Widget build(BuildContext context) {
    final lib = SupabaseService.instance.library;
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _refresh,
          child: FutureBuilder<DashboardData>(
            future: _future,
            builder: (context, snap) {
              final d = snap.data;
              return ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 100),
                children: [
                  _topBar(context),
                  const SizedBox(height: 14),
                  // The library's own banner, managed under Manage Slider.
                  const SliderBanner(),
                  const SizedBox(height: 18),
                  _greeting(lib),
                  const SizedBox(height: 18),
                  _heroCard(d),
                  const SizedBox(height: 14),
                  if (can(StaffModule.books)) ...[
                    _issuedRow(d),
                    const SizedBox(height: 12),
                  ],
                  if (can(StaffModule.payments)) ...[
                    _profitCard(d),
                    const SizedBox(height: 12),
                    _feesRow(d),
                  ],
                  const SizedBox(height: 22),
                  _expiringSection(context),
                  const SizedBox(height: 4),
                  const SectionHeader(title: 'Quick Access'),
                  const SizedBox(height: 14),
                  _quickAccess(context),
                  const SizedBox(height: 22),
                  _aiBanner(context),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final libs = SupabaseService.instance.libraries;
    final current = SupabaseService.instance.library;
    return Row(
      children: [
        GestureDetector(
          onTap: widget.onMenu,
          child: Container(
            padding: const EdgeInsets.all(6),
            child: const Icon(Icons.menu_rounded, size: 26),
          ),
        ),
        const Spacer(),
        // One-tap branch switcher chip.
        GestureDetector(
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const BranchScreen())),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppColors.rMd),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Icon(Icons.account_tree_rounded,
                    size: 16, color: AppColors.primary),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 90),
                  child: Text(current?.name ?? 'Branch',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink)),
                ),
                if (libs.length > 1) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.unfold_more_rounded,
                      size: 15, color: AppColors.inkFaint),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Notifications',
          onPressed: _openNotifications,
          icon: Badge(
            isLabelVisible: _unread > 0,
            backgroundColor: AppColors.danger,
            label: Text(_unread > 9 ? '9+' : '$_unread',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700)),
            child: Icon(
                _unread > 0
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                size: 26,
                color: AppColors.ink),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          icon: const Icon(Icons.more_vert_rounded,
              size: 24, color: AppColors.ink),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppColors.rMd)),
          onSelected: (v) {
            switch (v) {
              case 'activity':
                _push(const RecentActivityScreen());
              case 'profile':
                _push(const LibraryProfileScreen());
              case 'reports':
                _push(const ReportsScreen());
              case 'branches':
                _push(const BranchScreen());
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
                value: 'activity',
                child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.history_rounded),
                    title: Text('Recent Activity'))),
            PopupMenuItem(
                value: 'profile',
                child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.storefront_rounded),
                    title: Text('Library Profile'))),
            PopupMenuItem(
                value: 'reports',
                child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.insert_chart_outlined_rounded),
                    title: Text('Reports'))),
            PopupMenuItem(
                value: 'branches',
                child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.account_tree_rounded),
                    title: Text('Branches'))),
          ],
        ),
      ],
    );
  }

  Widget _greeting(Library? lib) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$_greetWord, 👋',
                  style: GoogleFonts.lexend(
                      fontSize: 14.5, color: AppColors.inkSoft)),
              const SizedBox(height: 4),
              Text(
                  AccessControl.instance.isStaff
                      ? '${AccessControl.instance.staff!.name} (${AccessControl.instance.roleLabel})'
                      : '${lib?.adminName ?? 'Admin'} (Admin)',
                  style: GoogleFonts.lexend(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 2),
              Text('Welcome to ${lib?.name ?? 'your library'}',
                  style: GoogleFonts.lexend(
                      fontSize: 14, color: AppColors.inkSoft)),
            ],
          ),
        ),
        Container(
          width: 84,
          height: 70,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: AppColors.heroGradient),
            borderRadius: BorderRadius.circular(AppColors.rLg),
          ),
          child: const Icon(Icons.auto_stories_rounded,
              color: Colors.white, size: 36),
        ),
      ],
    );
  }

  Widget _heroCard(DashboardData? d) {
    final date = DateFormat('d MMM, yyyy | EEEE').format(DateTime.now());
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: AppColors.heroGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppColors.rXl),
        boxShadow: AppTheme.heroShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text("Today's Overview",
                  style: GoogleFonts.lexend(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(date,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _heroStat(Icons.how_to_reg_rounded, 'Live Members',
                  '${d?.liveMembers ?? 0}'),
              _heroStat(Icons.groups_rounded, 'Total Members',
                  '${d?.totalMembers ?? 0}'),
              _heroStat(Icons.credit_card_rounded, 'Active',
                  '${d?.activeMemberships ?? 0}'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroStat(IconData icon, String label, String value) {
    return Expanded(
      child: GestureDetector(
        onTap: () => _push(gate(StaffModule.members, const MembersScreen())),
        behavior: HitTestBehavior.opaque,
        child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(AppColors.rMd),
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 9.5,
                        height: 1.1)),
                Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _issuedRow(DashboardData? d) {
    return Row(
      children: [
        Expanded(
          child: _issuedCard(Icons.library_books_rounded, AppColors.info,
              AppColors.infoBg, 'Books Issued', '${d?.booksIssued ?? 0}',
              () => _push(const LoansScreen(view: LoanView.issued))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _issuedCard(
              Icons.assignment_turned_in_rounded,
              AppColors.success,
              AppColors.successBg,
              'Books Returned',
              '${d?.booksReturned ?? 0}',
              () => _push(const LoansScreen(view: LoanView.returned))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _issuedCard(Icons.error_outline_rounded, AppColors.danger,
              AppColors.dangerBg, 'Overdue Books', '${d?.overdueBooks ?? 0}',
              () => _push(const LoansScreen(view: LoanView.overdue))),
        ),
      ],
    );
  }

  final _rupee =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  /// Profit, the SuperCoaching way: money actually collected (paid fees)
  /// minus expenses entered — for today, and for this month so far.
  Widget _profitCard(DashboardData? d) {
    String money(double v) =>
        '${v < 0 ? '−' : ''}${_rupee.format(v.abs())}';
    Widget figure(String label, double v, Color c, {bool big = false}) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.lexend(
                      fontSize: 11, color: AppColors.inkSoft)),
              const SizedBox(height: 3),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(money(v),
                    style: GoogleFonts.lexend(
                        fontSize: big ? 17 : 15,
                        fontWeight: FontWeight.w800,
                        color: c)),
              ),
            ],
          ),
        );
    Widget divider() => Container(
        width: 1,
        height: 30,
        margin: const EdgeInsets.symmetric(horizontal: 10),
        color: AppColors.border);
    final today = d?.todayProfit ?? 0;
    final month = d?.monthProfit ?? 0;
    Color pc(double v) => v >= 0 ? AppColors.success : AppColors.danger;
    return PremiumCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      onTap: () => _push(const ReportsScreen()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.today_rounded, size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              Text('Today',
                  style: GoogleFonts.lexend(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const Spacer(),
              Text(DateFormat('d MMM').format(DateTime.now()),
                  style: GoogleFonts.lexend(
                      fontSize: 11, color: AppColors.inkFaint)),
            ],
          ),
          const SizedBox(height: 10),
          Row(children: [
            figure("Collection", d?.todayIncome ?? 0, AppColors.success),
            divider(),
            figure("Expense", d?.todayExpense ?? 0, AppColors.danger),
            divider(),
            figure('Net Profit', today, pc(today), big: true),
          ]),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.calendar_month_rounded,
                  size: 16, color: AppColors.primary),
              const SizedBox(width: 6),
              Text('This month',
                  style: GoogleFonts.lexend(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const Spacer(),
              Text('Tap for report',
                  style: GoogleFonts.lexend(
                      fontSize: 11, color: AppColors.inkFaint)),
            ],
          ),
          const SizedBox(height: 10),
          Row(children: [
            figure('Collection', d?.monthIncome ?? 0, AppColors.success),
            divider(),
            figure('Expense', d?.monthExpense ?? 0, AppColors.danger),
            divider(),
            figure('Net Profit', month, pc(month), big: true),
          ]),
        ],
      ),
    );
  }

  /// Pending + Overdue fees, straight on the dashboard.
  Widget _feesRow(DashboardData? d) {
    return Row(
      children: [
        Expanded(
          child: _feeCard(
              Icons.schedule_rounded,
              AppColors.warning,
              AppColors.warningBg,
              'Pending Fees',
              _rupee.format(d?.pendingFees ?? 0),
              '${d?.pendingCount ?? 0} member(s)',
              () => _push(const MembersScreen(initialFee: 2))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _feeCard(
              Icons.warning_amber_rounded,
              AppColors.danger,
              AppColors.dangerBg,
              'Overdue Fees',
              _rupee.format(d?.overdueFees ?? 0),
              '${d?.overdueCount ?? 0} member(s)',
              () => _push(const MembersScreen(initialFee: 2))),
        ),
      ],
    );
  }

  Widget _feeCard(IconData icon, Color color, Color bg, String label,
      String value, String sub, VoidCallback onTap) {
    return PremiumCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      child: Row(
        children: [
          TintedIcon(icon: icon, color: color, bg: bg, box: 38, size: 19),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        fontSize: 11, color: AppColors.inkSoft)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value,
                      style: GoogleFonts.lexend(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: color)),
                ),
                Text(sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        fontSize: 10.5, color: AppColors.inkFaint)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _push(Widget screen) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => screen));

  Widget _issuedCard(IconData icon, Color color, Color bg, String label,
      String value, VoidCallback onTap) {
    return PremiumCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TintedIcon(icon: icon, color: color, bg: bg, box: 38, size: 19),
          const SizedBox(height: 10),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  GoogleFonts.lexend(fontSize: 11, color: AppColors.inkSoft)),
          const SizedBox(height: 2),
          Text(value,
              style: GoogleFonts.lexend(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
        ],
      ),
    );
  }

  Widget _quickAccess(BuildContext context) {
    final items = <(IconData, Color, Color, String, Widget)>[
      if (can(StaffModule.members))
        (Icons.person_add_alt_1_rounded, const Color(0xFF7C3AED),
            AppColors.tintPurple, 'Members', const MembersScreen()),
      if (can(StaffModule.books))
        (Icons.menu_book_rounded, AppColors.info, AppColors.tintBlue, 'Books',
            const BooksScreen()),
      if (can(StaffModule.issueReturn))
        (Icons.swap_horiz_rounded, AppColors.warning, AppColors.tintAmber,
            'Issue / Return', const IssueReturnScreen()),
      if (can(StaffModule.payments))
        (Icons.currency_rupee_rounded, AppColors.success, AppColors.tintMint,
            'Payments', const PaymentsScreen()),
      if (can(StaffModule.seats))
        (Icons.event_seat_rounded, const Color(0xFF0EA5A0),
            AppColors.tintMint, 'Seat', const SeatScreen()),
      if (can(StaffModule.attendance))
        (Icons.calendar_month_rounded, const Color(0xFFEC4899),
            AppColors.tintPink, 'Attendance', const AttendanceScreen()),
      if (can(StaffModule.members))
        (Icons.timelapse_rounded, AppColors.danger, AppColors.dangerBg,
            'Plan Expiry', const ExpiringScreen()),
      if (can(StaffModule.payments))
        (Icons.receipt_long_rounded, AppColors.success, AppColors.tintMint,
            'Collection', const CollectionReportScreen()),
      if (can(StaffModule.expenses))
        (Icons.account_balance_wallet_rounded, AppColors.warning,
            AppColors.tintAmber, 'Expenses', const ExpensesScreen()),
      if (can(StaffModule.seats))
        (Icons.access_time_filled_rounded, const Color(0xFF0EA5A0),
            AppColors.tintMint, 'Plans', const ShiftScreen()),
      (Icons.dashboard_customize_rounded, const Color(0xFF7C3AED),
          AppColors.tintPurple, 'Master', const MasterScreen()),
      if (can(StaffModule.reports))
        (Icons.bar_chart_rounded, const Color(0xFF7C3AED),
            AppColors.tintPurple, 'Reports', const ReportsScreen()),
    ];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 14,
        crossAxisSpacing: 12,
        childAspectRatio: 0.74,
      ),
      itemBuilder: (context, i) {
        final it = items[i];
        return GestureDetector(
          onTap: () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => it.$5)),
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(AppColors.rLg),
                  border: Border.all(color: AppColors.border),
                  boxShadow: AppTheme.softShadow,
                ),
                child: Center(
                  child: TintedIcon(
                      icon: it.$1, color: it.$2, bg: it.$3, box: 44, size: 22),
                ),
              ),
              const SizedBox(height: 6),
              Text(it.$4,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.ink)),
            ],
          ),
        );
      },
    );
  }

  Widget _aiBanner(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(context,
          MaterialPageRoute(builder: (_) => const AiAssistantScreen())),
      child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.tintPurple.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppColors.rLg),
        border: Border.all(color: const Color(0xFFE3DBFB)),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppColors.rMd),
            ),
            child: const Icon(Icons.smart_toy_rounded,
                color: Color(0xFF7C3AED), size: 28),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('AI Assistant',
                        style: GoogleFonts.lexend(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(width: 8),
                    StatusChip(
                        label: 'NEW',
                        color: Colors.white,
                        bg: AppColors.primary),
                  ],
                ),
                const SizedBox(height: 2),
                Text('Ask anything about your library',
                    style: GoogleFonts.lexend(
                        fontSize: 12.5, color: AppColors.inkSoft)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: AppColors.inkFaint),
        ],
      ),
    ),
    );
  }

  Widget _expiringSection(BuildContext context) {
    return FutureBuilder<(List<Member>, Map<String, double>)>(
      future: _expiring,
      builder: (context, snap) {
        final members = snap.data?.$1 ?? [];
        if (members.isEmpty) return const SizedBox.shrink();
        final dues = snap.data?.$2 ?? {};
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
                title: 'Expiring in 3 days',
                actionLabel: 'View All',
                onAction: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const ExpiringScreen()))),
            const SizedBox(height: 12),
            ...members.take(3).map((m) {
              final d = Repo.daysToExpiry(m);
              final expired = d < 0;
              final due = dues[m.id] ?? 0;
              final label = expired
                  ? 'Expired ${-d}d ago'
                  : d == 0
                      ? 'Today'
                      : d == 1
                          ? 'Tomorrow'
                          : 'in $d days';
              final color = expired
                  ? AppColors.danger
                  : (d <= 3 ? AppColors.warning : AppColors.info);
              final bg = expired
                  ? AppColors.dangerBg
                  : (d <= 3 ? AppColors.warningBg : AppColors.infoBg);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: PremiumCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Avatar(name: m.name, url: m.photoUrl, radius: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.lexend(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14.5)),
                            Text(
                                '${m.plan ?? 'No plan'}${due > 0 ? ' • Due ₹${due.toStringAsFixed(0)}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.lexend(
                                    fontSize: 12,
                                    color: due > 0
                                        ? AppColors.danger
                                        : AppColors.inkSoft)),
                          ],
                        ),
                      ),
                      StatusChip(label: label, color: color, bg: bg),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 14),
          ],
        );
      },
    );
  }


}
