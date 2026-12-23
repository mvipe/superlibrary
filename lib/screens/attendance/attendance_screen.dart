import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../models/models.dart';
import '../../data/repo.dart';
import '../../services/supabase_service.dart';
import '../../widgets/common.dart';
import '../scan/scan_screen.dart';

/// Attendance — Present / Absent / Leave / Check-Out, for any date.
///
/// * Present   — checked in and still inside the library.
/// * Check-Out — checked in and left (check-out time recorded).
/// * Absent    — members marked absent, or due that day with no record.
/// * Leave     — members marked as on leave.
///
/// Every row shows the member's check-in and check-out time.
class AttendanceScreen extends StatefulWidget {
  final bool startOnScan;
  const AttendanceScreen({super.key, this.startOnScan = false});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _DayData {
  final DateTime day;
  final List<AttendanceEntry> entries;
  final List<Member> members;
  const _DayData(this.day, this.entries, this.members);

  Map<String, Member> get byId => {for (final m in members) m.id: m};

  List<AttendanceEntry> get present => entries.where((a) => a.isIn).toList();
  List<AttendanceEntry> get checkedOut =>
      entries.where((a) => a.isCheckedOut).toList();

  /// Members who came in that day. A visit outranks a Leave / Absent mark.
  Set<String> get _visited => entries
      .where((a) => a.attended)
      .map((a) => a.memberId)
      .whereType<String>()
      .toSet();

  List<AttendanceEntry> get leave {
    final seen = _visited;
    return entries
        .where((a) =>
            !a.attended &&
            a.state == AttendanceState.leave &&
            (a.memberId == null || seen.add(a.memberId!)))
        .toList();
  }

  /// Members marked absent, or due that day with no record at all.
  List<Member> get absent {
    final accountedFor = {
      ..._visited,
      ...leave.map((a) => a.memberId).whereType<String>(),
    };
    final marked = entries
        .where((a) => !a.attended && a.state == AttendanceState.absent)
        .map((a) => a.memberId)
        .toSet();
    return members
        .where((m) =>
            !accountedFor.contains(m.id) &&
            (marked.contains(m.id) || m.expectedOn(day)))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  late Future<_DayData> _future;
  DateTime _day = DateTime.now();
  int _filter = 0; // 0 All, 1 Present, 2 Check-Out, 3 Absent, 4 Leave
  bool _marking = false;

  static const _tabs = ['All', 'Present', 'Check-Out', 'Absent', 'Leave'];

  bool get _isToday {
    final n = DateTime.now();
    return _day.year == n.year && _day.month == n.month && _day.day == n.day;
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
    if (widget.startOnScan) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
    }
  }

  Future<_DayData> _load() async {
    final day = _day;
    final r = await Future.wait([
      Repo.instance.attendanceOn(day),
      Repo.instance.members(),
    ]);
    return _DayData(
        day, r[0] as List<AttendanceEntry>, r[1] as List<Member>);
  }

  void _reload() => setState(() => _future = _load());

  void _setDay(DateTime d) {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final pick = DateTime(d.year, d.month, d.day);
    if (pick.isAfter(today)) return; // no future dates
    setState(() {
      _day = pick;
      _future = _load();
    });
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (d != null) _setDay(d);
  }

  void _snack(String m, {Color? bg}) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m), backgroundColor: bg));

  Future<void> _mark(Member m) async {
    setState(() => _marking = true);
    final ok = await Repo.instance.markAttendance(m, AttendanceState.present);
    if (!mounted) return;
    setState(() => _marking = false);
    if (ok) {
      _snack('${m.name} checked in', bg: AppColors.success);
    } else {
      _snack('${m.name} is already checked in');
    }
    _reload();
  }

  String _saveError(Object e) => '$e'.contains('attendance_state_check')
      ? 'Could not save. Run supabase_v13_attendance_fixes.sql in Supabase, '
          'then try again.'
      : 'Could not update attendance: $e';

  /// Marks [m] Present / Absent / Leave on the selected day. [visit] is their
  /// check-in that day, if any, which Absent or Leave would replace.
  Future<void> _setStatus(Member m, AttendanceState state,
      {AttendanceEntry? visit}) async {
    if (_marking) return;
    final day = _day;
    DateTime? at;

    if (visit != null) {
      final ok = await confirmDialog(context,
          title: 'Mark ${state.label.toLowerCase()}?',
          message: '${m.name} checked in at ${visit.time}. This visit will be '
              'changed to ${state.label.toLowerCase()}.',
          confirmLabel: 'Change',
          danger: false);
      if (ok != true || !mounted) return;
    } else if (state == AttendanceState.present && !_isToday) {
      final t = await showTimePicker(
        context: context,
        initialTime: const TimeOfDay(hour: 9, minute: 0),
        helpText: 'Check-in time',
      );
      if (t == null || !mounted) return;
      at = DateTime(day.year, day.month, day.day, t.hour, t.minute);
    }

    setState(() => _marking = true);
    try {
      final changed = await Repo.instance
          .setAttendanceStatus(m, state, day: day, at: at);
      if (!mounted) return;
      _snack(
        changed
            ? '${m.name} marked ${state.label.toLowerCase()}'
            : '${m.name} is already marked ${state.label.toLowerCase()}',
        bg: state.color,
      );
      _reload();
    } catch (e) {
      if (mounted) _snack(_saveError(e));
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  Future<void> _markByCode(String code) async {
    final query = code.trim().toLowerCase();
    if (query.isEmpty) return;
    setState(() => _marking = true);
    final members = await Repo.instance.members();
    Member? match;
    for (final m in members) {
      if (m.memberCode.toLowerCase() == query ||
          m.id.toLowerCase() == query ||
          (query.length >= 6 &&
              m.phone.replaceAll(RegExp(r'[^0-9]'), '').contains(query))) {
        match = m;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _marking = false);
    if (match == null) {
      _snack('No member found for "$code"');
      return;
    }
    if (!_isToday) _setDay(DateTime.now());
    await _mark(match);
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(
          builder: (_) => const ScanScreen(title: 'Scan Member QR')),
    );
    if (code != null) _markByCode(code);
  }

  Future<void> _pickMember() async {
    final members = (await Repo.instance.members())
        .where((m) => m.status != MemberStatus.inactive)
        .toList();
    if (!mounted) return;
    final m = await showSearchablePicker<Member>(
      context,
      title: 'Check in member',
      items: members,
      label: (m) => m.name,
      subtitle: (m) => '${m.memberCode} • ${m.phone}',
      searchHint: 'Search by name, ID or phone',
    );
    if (m != null) await _mark(m);
  }

  Future<void> _checkOut(AttendanceEntry a) async {
    try {
      await Repo.instance.checkOut(a.id);
      if (!mounted) return;
      _snack('${a.memberName} checked out');
      _reload();
    } catch (e) {
      if (mounted) _snack(_saveError(e));
    }
  }

  Future<void> _export() async {
    final d = await _load();
    final lib = SupabaseService.instance.library?.name ?? 'Library';
    final day = DateFormat('d MMM yyyy').format(_day);
    final buf = StringBuffer()
      ..writeln('$lib — Attendance Report ($day)')
      ..writeln('')
      ..writeln('Name,Status,Check-In,Check-Out');
    for (final a in [...d.present, ...d.checkedOut, ...d.leave]) {
      final status = a.isCheckedOut ? AttendanceState.checkedOut : a.state;
      buf.writeln('${a.memberName},${status.label},'
          '${a.attended ? a.time : '-'},'
          '${a.checkOutTime ?? '-'}');
    }
    for (final m in d.absent) {
      buf.writeln('${m.name},Absent,-,-');
    }
    buf
      ..writeln('')
      ..writeln('Present: ${d.present.length}')
      ..writeln('Check-Out: ${d.checkedOut.length}')
      ..writeln('Absent: ${d.absent.length}')
      ..writeln('Leave: ${d.leave.length}');
    await Share.share(buf.toString(), subject: '$lib Attendance — $day');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Attendance'),
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.pop(context))
            : null,
        actions: [
          IconButton(
            tooltip: 'Export report',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: _export,
          ),
        ],
      ),
      body: FutureBuilder<_DayData>(
        future: _future,
        builder: (context, snap) {
          final d = snap.data ?? _DayData(_day, const [], const []);
          final loading = snap.connectionState == ConnectionState.waiting;
          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () async {
              final f = _load();
              setState(() => _future = f);
              await f;
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 100),
              children: [
                _dateBar(),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _summaryTile('Present', '${d.present.length}',
                        AppColors.success, AppColors.successBg,
                        Icons.how_to_reg_rounded, 1),
                    const SizedBox(width: 10),
                    _summaryTile('Absent', '${d.absent.length}',
                        AppColors.danger, AppColors.dangerBg,
                        Icons.person_off_rounded, 3),
                    const SizedBox(width: 10),
                    _summaryTile('Check-Out', '${d.checkedOut.length}',
                        AppColors.info, AppColors.infoBg,
                        Icons.logout_rounded, 2),
                  ],
                ),
                if (_isToday) ...[
                  const SizedBox(height: 18),
                  _scanCard(),
                ],
                const SizedBox(height: 18),
                FilterTabs(
                    tabs: _tabs,
                    selected: _filter,
                    onChanged: (i) => setState(() => _filter = i)),
                const SizedBox(height: 14),
                if (loading)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(
                        child: CircularProgressIndicator(
                            color: AppColors.primary)),
                  )
                else
                  ..._rows(d),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _rows(_DayData d) {
    final byId = d.byId;
    final entries = switch (_filter) {
      1 => d.present,
      2 => d.checkedOut,
      3 => const <AttendanceEntry>[],
      4 => d.leave,
      _ => [...d.present, ...d.checkedOut],
    };
    final absent = (_filter == 0 || _filter == 3) ? d.absent : const <Member>[];
    final leave = _filter == 0 ? d.leave : const <AttendanceEntry>[];
    if (entries.isEmpty && absent.isEmpty && leave.isEmpty) {
      return [
        EmptyState(
            icon: Icons.event_available_rounded,
            title: switch (_filter) {
              1 => 'Nobody inside right now',
              2 => 'No check-outs',
              3 => 'Nobody absent',
              4 => 'No members on leave',
              _ => 'No attendance on this day',
            },
            subtitle: _isToday && _filter != 3
                ? 'Scan or select a member to check them in.'
                : null),
      ];
    }
    return [
      ...entries.map((a) => _entryTile(a, byId[a.memberId])),
      if (absent.isNotEmpty && _filter == 0) ...[
        const SizedBox(height: 6),
        Text('Absent (${absent.length})',
            style: GoogleFonts.lexend(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.inkSoft)),
        const SizedBox(height: 10),
      ],
      ...absent.map(_absentTile),
      if (leave.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text('Leave (${leave.length})',
            style: GoogleFonts.lexend(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.inkSoft)),
        const SizedBox(height: 10),
        ...leave.map((a) => _entryTile(a, byId[a.memberId])),
      ],
    ];
  }

  Widget _dateBar() {
    final label = _isToday
        ? 'Today, ${DateFormat('d MMM yyyy').format(_day)}'
        : DateFormat('EEE, d MMM yyyy').format(_day);
    return PremiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: () =>
                _setDay(_day.subtract(const Duration(days: 1))),
          ),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppColors.rMd),
              onTap: _pickDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.calendar_month_rounded,
                        size: 18, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: AppColors.ink)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!_isToday)
            TextButton(
                onPressed: () => _setDay(DateTime.now()),
                child: const Text('Today'))
          else
            IconButton(
              icon: Icon(Icons.chevron_right_rounded,
                  color: AppColors.inkFaint.withValues(alpha: 0.4)),
              onPressed: null,
            ),
          if (!_isToday)
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => _setDay(_day.add(const Duration(days: 1))),
            ),
        ],
      ),
    );
  }

  Widget _summaryTile(String label, String value, Color color, Color bg,
      IconData icon, int tab) {
    final sel = _filter == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _filter = sel ? 0 : tab),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(AppColors.rLg),
            border: Border.all(color: sel ? color : AppColors.border),
            boxShadow: AppTheme.softShadow,
          ),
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
                  style: GoogleFonts.lexend(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5, color: AppColors.inkSoft)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scanCard() {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: Icons.qr_code_2_rounded,
                  color: AppColors.primary,
                  bg: AppColors.primary.withValues(alpha: 0.10),
                  box: 40,
                  size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Check In',
                        style: GoogleFonts.lexend(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    Text('Scan a member QR or select a member',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_marking)
            Center(child: CircularProgressIndicator(color: AppColors.primary))
          else
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _scan,
                    icon: const Icon(Icons.qr_code_scanner_rounded,
                        color: Colors.white, size: 20),
                    label: const Text('Scan QR'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickMember,
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 50)),
                    icon: const Icon(Icons.search_rounded, size: 20),
                    label: const Text('Select'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  String _duration(AttendanceEntry a) {
    final end = a.checkedOutAt ?? (a.isIn && _isToday ? DateTime.now() : null);
    if (end == null) return '';
    final m = end.difference(a.markedAt).inMinutes;
    if (m < 0) return '';
    final h = m ~/ 60, r = m % 60;
    return h > 0 ? '${h}h ${r}m' : '${r}m';
  }

  Widget _timeChip(IconData icon, String label, String value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(label.isEmpty ? value : '$label $value',
            style: GoogleFonts.lexend(
                fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
      ],
    );
  }

  Widget _entryTile(AttendanceEntry a, Member? m) {
    final dur = _duration(a);
    final onLeave = a.state == AttendanceState.leave;
    final checkedOut = a.isCheckedOut;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Avatar(name: a.memberName, url: m?.photoUrl, radius: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.memberName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: AppColors.ink)),
                  const SizedBox(height: 4),
                  if (onLeave)
                    Text(DateFormat('d MMM yyyy').format(a.markedAt),
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft))
                  else
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        _timeChip(Icons.login_rounded, 'In', a.time,
                            AppColors.success),
                        if (checkedOut)
                          _timeChip(Icons.logout_rounded, 'Out',
                              a.checkOutTime ?? '—', AppColors.info),
                        if (dur.isNotEmpty)
                          _timeChip(Icons.timer_outlined, '', dur,
                              AppColors.inkFaint),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (onLeave)
              StatusChip(
                  label: AttendanceState.leave.label,
                  color: AttendanceState.leave.color,
                  bg: AttendanceState.leave.bg)
            else if (!checkedOut)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const StatusChip(
                      label: 'Present',
                      color: AppColors.success,
                      bg: AppColors.successBg),
                  if (_isToday) ...[
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () => _checkOut(a),
                      borderRadius: BorderRadius.circular(AppColors.rSm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                            color: AppColors.infoBg,
                            borderRadius:
                                BorderRadius.circular(AppColors.rSm)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.logout_rounded,
                                size: 13, color: AppColors.info),
                            const SizedBox(width: 4),
                            Text('Check-Out',
                                style: GoogleFonts.lexend(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.info)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              )
            else
              const StatusChip(
                  label: 'Checked Out',
                  color: AppColors.info,
                  bg: AppColors.infoBg),
            if (m != null) _changeMenu(a, m),
          ],
        ),
      ),
    );
  }

  /// Corrects a wrong mark: Leave -> Present / Absent, a visit -> Absent / Leave.
  Widget _changeMenu(AttendanceEntry a, Member m) {
    final options = [
      if (!a.attended) AttendanceState.present,
      AttendanceState.absent,
      if (a.attended) AttendanceState.leave,
    ];
    return PopupMenuButton<AttendanceState>(
      tooltip: 'Change status',
      enabled: !_marking,
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.more_vert_rounded,
          size: 20, color: AppColors.inkFaint),
      onSelected: (s) => _setStatus(m, s, visit: a.attended ? a : null),
      itemBuilder: (_) => [
        for (final s in options)
          PopupMenuItem(value: s, child: Text('Mark ${s.label.toLowerCase()}')),
      ],
    );
  }

  Widget _absentTile(Member m) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Avatar(name: m.name, url: m.photoUrl, radius: 22),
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
                          fontSize: 14.5,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      [
                        m.memberCode,
                        if ((m.seatNo ?? '').isNotEmpty) 'Seat ${m.seatNo}',
                        if (m.plan != null) m.plan!,
                      ].join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              children: [
                _statusAction(m, AttendanceState.present),
                const SizedBox(height: 4),
                _statusAction(m, AttendanceState.absent),
                const SizedBox(height: 4),
                _statusAction(m, AttendanceState.leave),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusAction(Member member, AttendanceState state) {
    final label = state == AttendanceState.present ? 'Present' : state.label;
    return InkWell(
      onTap: _marking ? null : () => _setStatus(member, state),
      borderRadius: BorderRadius.circular(AppColors.rSm),
      child: Container(
        width: 68,
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: state.bg,
          borderRadius: BorderRadius.circular(AppColors.rSm),
        ),
        child: Text(label,
            maxLines: 1,
            style: GoogleFonts.lexend(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: state.color)),
      ),
    );
  }
}
