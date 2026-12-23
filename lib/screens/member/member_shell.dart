import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/member_repo.dart';
import '../../services/member_auth_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/library_logo.dart';
import '../auth_gate.dart';
import 'member_attendance_screen.dart';
import 'member_home_screen.dart';
import 'member_invoices_screen.dart';
import 'member_profile_screen.dart';

/// The member-side app. Four tabs, and one big button that does the thing
/// members actually open the app for: scan the library QR to mark attendance.
class MemberShell extends StatefulWidget {
  const MemberShell({super.key});

  @override
  State<MemberShell> createState() => _MemberShellState();
}

class _MemberShellState extends State<MemberShell> {
  int _index = 0;

  /// Bumped after a check-in, or after switching library, so the visible tab
  /// reloads against the new data.
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  final _auth = MemberAuthService.instance;

  /// The library's name + logo for the app bar.
  late Future<LibraryInfo> _info = MemberRepo.instance.libraryInfo();

  @override
  void initState() {
    super.initState();
    _auth.revision.addListener(_onMembershipChanged);
    // Refresh the list so the switcher is right even on a restored session.
    _auth.loadMemberships().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _auth.revision.removeListener(_onMembershipChanged);
    _revision.dispose();
    super.dispose();
  }

  void _onMembershipChanged() {
    if (!mounted) return;
    setState(() => _info = MemberRepo.instance.libraryInfo());
    _revision.value++;
  }

  // ---- switching between libraries ------------------------------------
  Future<void> _openSwitcher() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _LibrarySwitcher(
        memberships: _auth.memberships,
        activeId: _auth.session?.memberId ?? '',
      ),
    );
    if (picked == null || picked == _auth.session?.memberId) return;
    await _auth.switchTo(picked);
    if (!mounted) return;
    setState(() => _index = 0);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Switched to ${_auth.session?.libraryName ?? ''}'),
      backgroundColor: AppColors.success,
    ));
  }

  Future<void> _signOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Log out?',
            style: GoogleFonts.lexend(fontWeight: FontWeight.w700)),
        content: Text('You will need your Member ID and OTP to sign in again.',
            style: GoogleFonts.lexend(fontSize: 13.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('Log out',
                  style: TextStyle(color: AppColors.danger))),
        ],
      ),
    );
    if (yes != true) return;
    await MemberAuthService.instance.signOut();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const AuthGate()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = MemberAuthService.instance.session;

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 18,
        title: InkWell(
          onTap: _auth.hasMultiple ? _openSwitcher : null,
          borderRadius: BorderRadius.circular(AppColors.rMd),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FutureBuilder<LibraryInfo>(
                future: _info,
                builder: (context, snap) => Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: LibraryLogo(
                      url: snap.data?.logoUrl,
                      name: snap.data?.name ?? me?.libraryName ?? '',
                      size: 38,
                      circle: true),
                ),
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                        me?.memberName.isNotEmpty == true
                            ? me!.memberName
                            : 'Member',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink)),
                    Text(
                        [
                          if ((me?.libraryName ?? '').isNotEmpty)
                            me!.libraryName,
                          if ((me?.memberCode ?? '').isNotEmpty)
                            me!.memberCode,
                        ].join('  •  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                            fontSize: 11.5, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              if (_auth.hasMultiple) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.swap_horiz_rounded,
                          size: 15, color: AppColors.primary),
                      const SizedBox(width: 4),
                      Text('${_auth.memberships.length}',
                          style: GoogleFonts.lexend(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout_rounded),
            onPressed: _signOut,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: _revision,
        builder: (context, rev, _) => IndexedStack(
          index: _index,
          children: [
            MemberHomeScreen(
              key: ValueKey('home-$rev'),
              onChanged: () => _revision.value++,
            ),
            MemberAttendanceScreen(key: ValueKey('att-$rev')),
            MemberInvoicesScreen(key: ValueKey('inv-$rev')),
            MemberProfileScreen(key: ValueKey('me-$rev')),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      floatingActionButton: Container(
        width: 62,
        height: 62,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: AppTheme.heroShadow,
        ),
        child: FloatingActionButton(
          onPressed: () async {
            final marked = await _scan();
            if (marked) _revision.value++;
          },
          backgroundColor: AppColors.primary,
          elevation: 0,
          shape: const CircleBorder(),
          child: const Icon(Icons.qr_code_scanner_rounded,
              color: Colors.white, size: 28),
        ),
      ),
      bottomNavigationBar: _MemberBottomBar(
        index: _index,
        onTap: (i) => setState(() => _index = i),
      ),
    );
  }

  Future<bool> _scan() async {
    // Imported lazily through the home screen's helper so the flow lives in
    // exactly one place.
    return MemberHomeScreen.scanAndMark(context);
  }
}

class _MemberBottomBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  const _MemberBottomBar({required this.index, required this.onTap});

  static const _items = [
    (Icons.home_rounded, 'Home'),
    (Icons.event_available_rounded, 'Attendance'),
    (Icons.receipt_long_rounded, 'Payments'),
    (Icons.person_rounded, 'Profile'),
  ];

  @override
  Widget build(BuildContext context) {
    return BottomAppBar(
      color: AppColors.card,
      elevation: 0,
      height: 74,
      padding: EdgeInsets.zero,
      shape: const CircularNotchedRectangle(),
      notchMargin: 8,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            _tab(0),
            _tab(1),
            const SizedBox(width: 62), // notch gap
            _tab(2),
            _tab(3),
          ],
        ),
      ),
    );
  }

  Widget _tab(int i) {
    final active = i == index;
    return Expanded(
      child: InkWell(
        onTap: () => onTap(i),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(_items[i].$1,
                size: 22,
                color: active ? AppColors.primary : AppColors.inkFaint),
            const SizedBox(height: 4),
            Text(_items[i].$2,
                style: GoogleFonts.lexend(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? AppColors.primary : AppColors.inkFaint)),
          ],
        ),
      ),
    );
  }
}

/// Lists every library this phone is a member of, so a student who studies
/// at more than one can move between them — the same idea as the admin's
/// branch switch.
class _LibrarySwitcher extends StatelessWidget {
  final List<MemberMembership> memberships;
  final String activeId;

  const _LibrarySwitcher({
    required this.memberships,
    required this.activeId,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            Text('Your libraries',
                style: GoogleFonts.lexend(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(height: 2),
            Text('Switch to see that library\'s attendance, books and dues.',
                style: GoogleFonts.lexend(
                    fontSize: 12.5, color: AppColors.inkSoft)),
            const SizedBox(height: 16),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: memberships.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) => _tile(context, memberships[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, MemberMembership m) {
    final active = m.memberId == activeId;
    final expired = m.expiresAt != null &&
        m.expiresAt!.isBefore(DateTime.now());

    return InkWell(
      onTap: () => Navigator.pop(context, m.memberId),
      borderRadius: BorderRadius.circular(AppColors.rLg),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primary.withValues(alpha: 0.06)
              : AppColors.card,
          borderRadius: BorderRadius.circular(AppColors.rLg),
          border: Border.all(
            color: active
                ? AppColors.primary.withValues(alpha: 0.45)
                : AppColors.border,
            width: active ? 1.4 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: (active ? AppColors.primary : AppColors.inkFaint)
                    .withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppColors.rMd),
              ),
              child: Icon(Icons.local_library_rounded,
                  size: 20,
                  color: active ? AppColors.primary : AppColors.inkSoft),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.libraryName.isEmpty ? 'Library' : m.libraryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      [
                        if (m.memberCode.isNotEmpty) m.memberCode,
                        if (m.plan.isNotEmpty) m.plan,
                        if (m.dueAmount > 0)
                          'Due \u20B9${m.dueAmount.toStringAsFixed(0)}',
                      ].join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 12,
                          color: m.dueAmount > 0
                              ? AppColors.danger
                              : AppColors.inkSoft)),
                ],
              ),
            ),
            if (active)
              Icon(Icons.check_circle_rounded,
                  size: 20, color: AppColors.primary)
            else if (expired)
              const StatusChip(
                  label: 'Expired',
                  color: AppColors.danger,
                  bg: AppColors.dangerBg),
          ],
        ),
      ),
    );
  }
}
