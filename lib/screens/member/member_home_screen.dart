import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/member_repo.dart';
import '../../models/extras.dart';
import '../../models/models.dart';
import '../../services/member_auth_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/slider_banner.dart';
import 'buy_seat_screen.dart';
import 'member_check_in.dart';
import 'member_transactions_screen.dart';

class _HomeData {
  final Member? me;
  final AttendanceEntry? today;
  final int presentDays;
  final List<Transaction> openLoans;
  final MemberAccount account;
  final SeatReservation? reservation;
  final MemberSeat seat;
  const _HomeData({
    this.me,
    this.today,
    this.presentDays = 0,
    this.openLoans = const [],
    this.account = const MemberAccount(),
    this.reservation,
    this.seat = const MemberSeat(),
  });

  int get openBooks => openLoans.length;
}

class MemberHomeScreen extends StatefulWidget {
  final VoidCallback? onChanged;
  const MemberHomeScreen({super.key, this.onChanged});

  /// Shared entry point for the check-in flow, so the shell's FAB and the
  /// button on this screen behave identically.
  static Future<bool> scanAndMark(BuildContext context) =>
      runMemberCheckIn(context);

  @override
  State<MemberHomeScreen> createState() => _MemberHomeScreenState();
}

class _MemberHomeScreenState extends State<MemberHomeScreen> {
  late Future<_HomeData> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_HomeData> _load() async {
    final repo = MemberRepo.instance;
    final me = await repo.me();
    final today = await repo.today();
    final days = await repo.presentDaysThisMonth();
    final open = await repo.myOpenLoans();
    final account = await repo.account();
    return _HomeData(
      me: me,
      today: today,
      presentDays: days,
      openLoans: open,
      account: account,
      reservation: await repo.myReservation(),
      seat: await repo.mySeat(),
    );
  }

  void _reload() {
    setState(() => _future = _load());
    widget.onChanged?.call();
  }

  Future<void> _checkIn() async {
    final ok = await MemberHomeScreen.scanAndMark(context);
    if (ok) _reload();
  }

  Future<void> _holdSeat() async {
    setState(() => _busy = true);
    final res = await MemberRepo.instance.reserveSeat();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res.message),
      backgroundColor: res.ok ? AppColors.success : AppColors.danger,
    ));
    if (res.ok) _reload();
  }

  Future<void> _releaseSeat() async {
    setState(() => _busy = true);
    final res = await MemberRepo.instance.releaseSeat();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(res.message)));
    if (res.ok) _reload();
  }

  Future<void> _checkOut() async {
    setState(() => _busy = true);
    final res = await MemberRepo.instance.checkOut();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res.message),
      backgroundColor: res.ok ? AppColors.success : AppColors.danger,
    ));
    if (res.ok) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => _reload(),
      child: FutureBuilder<_HomeData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _HomeData();
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            children: [
              const SliderBanner(forMember: true),
              const SizedBox(height: 18),
              _membershipCard(d.me),
              const SizedBox(height: 12),
              _buySeatCard(d.me),
              const SizedBox(height: 18),
              _checkInCard(d.today),
              const SizedBox(height: 18),
              _seatCard(d),
              const SizedBox(height: 18),
              Row(
                children: [
                  _stat(
                      '${d.presentDays}',
                      'Days present\nthis month',
                      Icons.event_available_rounded,
                      AppColors.success,
                      AppColors.successBg),
                  const SizedBox(width: 10),
                  _stat(
                      '${d.openBooks}',
                      'Books\nwith you',
                      Icons.menu_book_rounded,
                      AppColors.info,
                      AppColors.infoBg),
                  const SizedBox(width: 10),
                  _stat(
                      '₹${d.account.due.toStringAsFixed(0)}',
                      'Amount\ndue',
                      Icons.currency_rupee_rounded,
                      d.account.due > 0 ? AppColors.danger : AppColors.inkSoft,
                      d.account.due > 0
                          ? AppColors.dangerBg
                          : AppColors.divider),
                ],
              ),
              if (d.openLoans.isNotEmpty) ...[
                const SizedBox(height: 22),
                SectionHeader(
                  title: 'Books with you',
                  actionLabel: 'View all',
                  onAction: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            const MemberTransactionsScreen(showAppBar: true)),
                  ),
                ),
                const SizedBox(height: 12),
                ...d.openLoans.take(3).map(_bookTile),
              ],
            ],
          );
        },
      ),
    );
  }

  // ---- membership summary -------------------------------------------
  Widget _membershipCard(Member? me) {
    final session = MemberAuthService.instance.session;
    final expires = me?.expiresAt;
    final daysLeft = expires?.difference(DateTime.now()).inDays;

    return PremiumCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Avatar(
                  name: me?.name ?? session?.memberName ?? 'Member',
                  url: me?.photoUrl,
                  radius: 26),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(me?.name ?? session?.memberName ?? 'Member',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                        [
                          if ((me?.memberCode ?? session?.memberCode ?? '')
                              .isNotEmpty)
                            me?.memberCode ?? session!.memberCode,
                          if ((me?.plan ?? '').isNotEmpty) me!.plan!,
                          if ((me?.seatNo ?? '').isNotEmpty)
                            'Seat ${me!.seatNo}',
                        ].join('  •  '),
                        style: GoogleFonts.lexend(
                            fontSize: 12.5, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              if (me != null)
                StatusChip(
                    label: me.status.label,
                    color: me.status.color,
                    bg: me.status.bg),
            ],
          ),
          if (expires != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: (daysLeft != null && daysLeft < 7)
                    ? AppColors.warningBg
                    : AppColors.divider,
                borderRadius: BorderRadius.circular(AppColors.rMd),
              ),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded,
                      size: 15,
                      color: (daysLeft != null && daysLeft < 7)
                          ? AppColors.warning
                          : AppColors.inkSoft),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        daysLeft != null && daysLeft < 0
                            ? 'Membership expired on ${DateFormat('d MMM yyyy').format(expires)}'
                            : 'Valid till ${DateFormat('d MMM yyyy').format(expires)}'
                                '${daysLeft != null ? '  •  $daysLeft days left' : ''}',
                        style: GoogleFonts.lexend(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---- book / renew seat ---------------------------------------------
  Widget _buySeatCard(Member? me) {
    final expires = me?.expiresAt;
    final daysLeft = expires?.difference(DateTime.now()).inDays;
    final noPlan = me == null || me.planNames.isEmpty;
    final expired = daysLeft != null && daysLeft < 0;
    final soon = daysLeft != null && daysLeft >= 0 && daysLeft <= 7;
    final title = noPlan
        ? 'Book your seat'
        : expired
            ? 'Renew your seat'
            : soon
                ? 'Renew before it ends'
                : 'Extend or change plan';
    final sub = noPlan
        ? 'Pick a plan, choose a free seat and pay online'
        : expired
            ? 'Your plan has ended — renew in a minute'
            : 'Add months, change shift or seat';
    final strong = noPlan || expired || soon;
    return PremiumCard(
      onTap: () async {
        final done = await Navigator.push<bool>(
            context, MaterialPageRoute(builder: (_) => const BuySeatScreen()));
        if (done == true) _reload();
      },
      color: strong ? AppColors.primary : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: strong
                  ? Colors.white.withValues(alpha: 0.18)
                  : AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppColors.rMd),
            ),
            child: Icon(Icons.event_seat_rounded,
                color: strong ? Colors.white : AppColors.primary, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: strong ? Colors.white : AppColors.ink)),
                const SizedBox(height: 2),
                Text(sub,
                    style: GoogleFonts.lexend(
                        fontSize: 12,
                        color: strong
                            ? Colors.white.withValues(alpha: 0.9)
                            : AppColors.inkSoft)),
              ],
            ),
          ),
          Icon(Icons.arrow_forward_ios_rounded,
              size: 16, color: strong ? Colors.white : AppColors.inkFaint),
        ],
      ),
    );
  }

  // ---- today's attendance --------------------------------------------
  Widget _checkInCard(AttendanceEntry? today) {
    final checkedIn = today != null && today.isIn;
    final checkedOut = today?.isCheckedOut ?? false;
    final onLeave = !checkedOut && today?.state == AttendanceState.leave;
    final absent = !checkedOut && today?.state == AttendanceState.absent;

    return PremiumCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: checkedIn
                      ? Icons.how_to_reg_rounded
                      : Icons.qr_code_2_rounded,
                  color: checkedIn ? AppColors.success : AppColors.primary,
                  bg: (checkedIn ? AppColors.success : AppColors.primary)
                      .withValues(alpha: 0.10),
                  box: 42,
                  size: 21),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        checkedIn
                            ? 'Checked in at ${today.time}'
                            : checkedOut
                                ? 'Session finished'
                                : onLeave
                                    ? 'On leave today'
                                    : absent
                                        ? 'Marked absent today'
                                        : 'Mark today\'s attendance',
                        style: GoogleFonts.lexend(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                        checkedIn
                            ? 'Have a good session.'
                            : checkedOut
                                ? today?.checkOutTime == null
                                    ? 'You have checked out.'
                                    : 'You checked out at ${today?.checkOutTime}.'
                                : 'Scan the QR code at the library entrance.',
                        style: GoogleFonts.lexend(
                            fontSize: 12.3, color: AppColors.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_busy)
            Center(child: CircularProgressIndicator(color: AppColors.primary))
          else if (checkedIn)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _checkOut,
                icon: Icon(Icons.logout_rounded,
                    size: 18, color: AppColors.danger),
                label: Text('Check out',
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700, color: AppColors.danger)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.4)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _checkIn,
                icon: const Icon(Icons.qr_code_scanner_rounded,
                    color: Colors.white),
                label: Text(checkedOut ? 'Scan again' : 'Scan to check in',
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700, color: Colors.white)),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.place_outlined, size: 13, color: AppColors.inkFaint),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                    'Attendance can only be marked while you are at the '
                    'library, so keep location switched on.',
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkFaint)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---- holding a seat for today ---------------------------------------
  Widget _seatCard(_HomeData d) {
    final held = d.reservation != null;
    final seatNo = held
        ? d.reservation!.seatNo
        : (d.seat.isEmpty ? (d.me?.seatNo ?? '') : d.seat.seatNo);

    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: Icons.event_seat_rounded,
                  color: held ? AppColors.success : AppColors.primary,
                  bg: (held ? AppColors.success : AppColors.primary)
                      .withValues(alpha: 0.10),
                  box: 42,
                  size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        seatNo.isEmpty
                            ? 'No seat allotted yet'
                            : held
                                ? 'Seat $seatNo is held for you'
                                : 'Your seat is $seatNo',
                        style: GoogleFonts.lexend(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                        seatNo.isEmpty
                            ? 'Ask the library to allot you a seat.'
                            : held
                                ? 'Nobody else can be given it today.'
                                : 'Hold it so it stays yours today.',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              if (d.seat.shift.isNotEmpty)
                StatusChip(
                    label: d.seat.shift,
                    color: AppColors.primary,
                    bg: AppColors.primary.withValues(alpha: 0.10)),
            ],
          ),
          if (seatNo.isNotEmpty) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: held
                  ? OutlinedButton.icon(
                      onPressed: _busy ? null : _releaseSeat,
                      icon: Icon(Icons.lock_open_rounded,
                          size: 17, color: AppColors.inkSoft),
                      label: Text('Release my seat',
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700,
                              color: AppColors.inkSoft)),
                      style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12)),
                    )
                  : ElevatedButton.icon(
                      onPressed: _busy ? null : _holdSeat,
                      icon: const Icon(Icons.lock_rounded,
                          size: 17, color: Colors.white),
                      label: Text('Hold my seat for today',
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700,
                              color: Colors.white)),
                      style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12)),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bookTile(Transaction t) {
    final due = t.dueAt;
    final overdue = due != null && due.isBefore(DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(13),
        child: Row(
          children: [
            TintedIcon(
                icon: Icons.menu_book_rounded,
                color: overdue ? AppColors.danger : AppColors.info,
                bg: overdue ? AppColors.dangerBg : AppColors.infoBg,
                box: 38,
                size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.bookTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      due == null
                          ? 'Issued ${DateFormat('d MMM').format(t.time)}'
                          : overdue
                              ? 'Overdue since ${DateFormat('d MMM').format(due)}'
                              : 'Due ${DateFormat('d MMM').format(due)}',
                      style: GoogleFonts.lexend(
                          fontSize: 12,
                          color:
                              overdue ? AppColors.danger : AppColors.inkSoft)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(
      String value, String label, IconData icon, Color color, Color bg) {
    return Expanded(
      child: PremiumCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppColors.rSm)),
              child: Icon(icon, color: color, size: 17),
            ),
            const SizedBox(height: 10),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.lexend(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(height: 2),
            Text(label,
                style: GoogleFonts.lexend(
                    fontSize: 11, height: 1.25, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }
}
