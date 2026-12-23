import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/notifications_repo.dart';
import '../../models/staff.dart';
import '../../services/access_control.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../expiring/expiring_screen.dart';
import '../loans/loans_screen.dart';
import '../payments/payments_screen.dart';
import '../requests/member_requests_screen.dart';
import '../today/today_screen.dart';

/// The bell on the dashboard: everything that needs the admin's attention.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late Future<List<AppNotice>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<AppNotice>> _load() async {
    final all = await NotificationsRepo.instance.load();
    final list = all.where(_allowed).toList();
    NotificationsRepo.instance.markAllSeen(list);
    return list;
  }

  /// Staff only see notices for modules they can open.
  static bool _allowed(AppNotice n) => switch (n.target) {
        NoticeTarget.overdueFees ||
        NoticeTarget.pendingFees =>
          can(StaffModule.payments),
        NoticeTarget.expiring ||
        NoticeTarget.requests ||
        NoticeTarget.today =>
          can(StaffModule.members),
        NoticeTarget.overdueBooks => can(StaffModule.books),
      };

  Widget _screenFor(NoticeTarget t) => switch (t) {
        NoticeTarget.overdueFees => const PaymentsScreen(initialFilter: 2),
        NoticeTarget.pendingFees => const PaymentsScreen(initialFilter: 2),
        NoticeTarget.expiring => const ExpiringScreen(),
        NoticeTarget.overdueBooks => const LoansScreen(view: LoanView.overdue),
        NoticeTarget.requests => const MemberRequestsScreen(),
        NoticeTarget.today => const TodayScreen(),
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Notifications'),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async {
          final f = _load();
          setState(() => _future = f);
          await f;
        },
        child: FutureBuilder<List<AppNotice>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return Center(
                  child: CircularProgressIndicator(color: AppColors.primary));
            }
            final list = snap.data ?? const <AppNotice>[];
            if (list.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 120),
                  EmptyState(
                      icon: Icons.notifications_off_rounded,
                      title: 'All caught up',
                      subtitle:
                          'No overdue fees, expiring plans or overdue books.'),
                ],
              );
            }
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, i) {
                final n = list[i];
                return PremiumCard(
                  padding: const EdgeInsets.all(14),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => _screenFor(n.target))),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TintedIcon(
                          icon: n.icon,
                          color: n.color,
                          bg: n.bg,
                          box: 42,
                          size: 21),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(n.title,
                                style: GoogleFonts.lexend(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14.5,
                                    color: AppColors.ink)),
                            if (n.body.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(n.body,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.lexend(
                                      fontSize: 12.5,
                                      height: 1.35,
                                      color: AppColors.inkSoft)),
                            ],
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded,
                          color: AppColors.inkFaint),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
