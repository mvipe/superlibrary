import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// The member's own attendance history — this month at a glance, then every
/// day (present, absent or leave), newest first.
class MemberAttendanceScreen extends StatefulWidget {
  const MemberAttendanceScreen({super.key});

  @override
  State<MemberAttendanceScreen> createState() =>
      _MemberAttendanceScreenState();
}

class _MemberAttendanceScreenState extends State<MemberAttendanceScreen> {
  late Future<List<AttendanceEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = MemberRepo.instance.myHistory();
  }

  void _reload() =>
      setState(() => _future = MemberRepo.instance.myHistory());

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => _reload(),
      child: FutureBuilder<List<AttendanceEntry>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final list = snap.data ?? const <AttendanceEntry>[];
          final now = DateTime.now();

          final month = list.where((a) =>
              a.markedAt.year == now.year && a.markedAt.month == now.month);
          int daysOf(Iterable<AttendanceEntry> rows) => rows
              .map((a) => DateFormat('yyyy-MM-dd').format(a.markedAt))
              .toSet()
              .length;
          final monthDays = daysOf(month.where((a) => a.attended));
          final absentDays = daysOf(month.where(
              (a) => !a.attended && a.state == AttendanceState.absent));
          final leaveDays = daysOf(month.where(
              (a) => !a.attended && a.state == AttendanceState.leave));
          final totalDays = daysOf(list.where((a) => a.attended));
          final monthName = DateFormat('MMMM').format(now);

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            children: [
              Row(
                children: [
                  _tile('$monthDays', 'Present in $monthName',
                      AppColors.success, AppColors.successBg,
                      Icons.event_available_rounded),
                  const SizedBox(width: 10),
                  _tile('$totalDays', 'Present, last 90 days', AppColors.info,
                      AppColors.infoBg, Icons.calendar_month_rounded),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _tile('$absentDays', 'Absent in $monthName',
                      AppColors.danger, AppColors.dangerBg,
                      Icons.person_off_rounded),
                  const SizedBox(width: 10),
                  _tile('$leaveDays', 'Leave in $monthName',
                      AppColors.warning, AppColors.warningBg,
                      Icons.event_busy_rounded),
                ],
              ),
              const SizedBox(height: 22),
              const SectionHeader(title: 'Visit history'),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const EmptyState(
                    icon: Icons.event_busy_rounded,
                    title: 'No visits yet',
                    subtitle:
                        'Scan the library QR code to mark your first attendance.')
              else
                ..._grouped(list),
            ],
          );
        },
      ),
    );
  }

  /// Groups entries under a "Today / Yesterday / 12 Aug 2026" heading.
  List<Widget> _grouped(List<AttendanceEntry> list) {
    final out = <Widget>[];
    String? lastKey;
    for (final a in list) {
      final key = DateFormat('yyyy-MM-dd').format(a.markedAt);
      if (key != lastKey) {
        lastKey = key;
        out.add(Padding(
          padding: EdgeInsets.only(top: out.isEmpty ? 0 : 14, bottom: 8),
          child: Text(_dayLabel(a.markedAt),
              style: GoogleFonts.lexend(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkSoft)),
        ));
      }
      out.add(_row(a));
    }
    return out;
  }

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final diff = today.difference(that).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('EEEE, d MMM yyyy').format(d);
  }

  Widget _row(AttendanceEntry a) {
    final onLeave = a.state == AttendanceState.leave;
    final absent = a.state == AttendanceState.absent;
    final present = a.attended;
    final status = present
        ? AttendanceState.present
        : onLeave
            ? AttendanceState.leave
            : absent
                ? AttendanceState.absent
                : a.state;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(13),
        child: Row(
          children: [
            TintedIcon(
                icon: present
                    ? Icons.login_rounded
                    : onLeave
                        ? Icons.event_busy_rounded
                        : Icons.person_off_rounded,
                color: status.color,
                bg: status.bg,
                box: 38,
                size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      present
                          ? 'Checked in at ${a.time}'
                          : onLeave
                              ? 'On leave'
                              : absent
                                  ? 'Absent'
                                  : status.label,
                      style: GoogleFonts.lexend(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(DateFormat('d MMM yyyy').format(a.markedAt),
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            StatusChip(
                label: status.label,
                color: status.color,
                bg: status.bg),
          ],
        ),
      ),
    );
  }

  Widget _tile(String value, String label, Color color, Color bg,
      IconData icon) {
    return Expanded(
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppColors.rSm)),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(height: 10),
            Text(value,
                style: GoogleFonts.lexend(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            Text(label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.lexend(
                    fontSize: 11.5, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }
}
