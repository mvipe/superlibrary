import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../services/member_auth_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// The student picks their plan(s), how many months and a free seat, then
/// pays online straight into the library owner's Razorpay. The server
/// creates the order and checks Razorpay's signature before the seat is
/// booked — so a seat is never given without a real payment.
///
/// If the library has not switched on online payments, the same choice is
/// sent to the library as a request to pay at the desk.
///
/// Returns true when something was booked / requested.
class BuySeatScreen extends StatefulWidget {
  const BuySeatScreen({super.key});

  @override
  State<BuySeatScreen> createState() => _BuySeatScreenState();
}

class _BuySeatScreenState extends State<BuySeatScreen> {
  static const _monthOptions = [1, 2, 3, 6, 12];
  final _rupee =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  SeatMap? _map;
  Object? _error;
  bool _loading = true;
  bool _paying = false;

  final List<String> _plans = [];
  int _months = 1;
  int? _seat;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final m = await MemberRepo.instance.seatMap();
      Member? me;
      try {
        me = await MemberRepo.instance.me();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _map = m;
        // Start from what the member has today, so "renew" is one tap.
        final names = m.shifts.map((s) => s.name).toSet();
        _plans
          ..clear()
          ..addAll((me?.planNames ?? const <String>[]).where(names.contains));
        _seat = m.mySeat;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  double get _perMonth => (_map?.shifts ?? const <Shift>[])
      .where((s) => _plans.contains(s.name))
      .fold<double>(0, (t, s) => t + s.fee);
  double get _total => _perMonth * _months;

  bool _seatOk(int n) => _map?.isFree(n, _plans) ?? false;

  static const _fullDay = 'Full Day';
  bool get _hasFullDay => _plans.contains(_fullDay);

  void _togglePlan(String name) {
    // Full Day already covers every shift, so the others can't be added
    // alongside it.
    if (_hasFullDay && name != _fullDay) return;
    setState(() {
      if (name == _fullDay && !_plans.contains(_fullDay)) {
        _plans
          ..clear()
          ..add(_fullDay);
      } else {
        _plans.contains(name) ? _plans.remove(name) : _plans.add(name);
      }
      // keep the plans in the library's own order
      final order = _map!.shifts.map((s) => s.name).toList();
      _plans.sort((a, b) => order.indexOf(a).compareTo(order.indexOf(b)));
      if (_seat != null && !_seatOk(_seat!)) _seat = null;
    });
  }

  Future<void> _pay() async {
    if (_plans.isEmpty || _paying) return;
    final map = _map!;
    final summary =
        '${_plans.join(' + ')} • ${_monthsLabel(_months)}${_seat != null ? ' • Seat $_seat' : ''}';

    setState(() => _paying = true);
    final res = map.online
        ? await MemberRepo.instance
            .buySeat(shifts: List.of(_plans), months: _months, seatNo: _seat)
        : await MemberRepo.instance.requestPayment(
            amount: _total,
            method: 'cash',
            note: 'Seat booking: $summary',
          );
    if (!mounted) return;
    setState(() => _paying = false);

    if (!res.ok) {
      if (res.code == 'cancelled') {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(res.message)));
      } else {
        await _result(false, res.message);
      }
      if (res.message.contains('taken')) _load();
      return;
    }
    MemberAuthService.instance.revision.value++;
    await _result(
        true,
        map.online
            ? res.message
            : 'Request sent for $summary (${_rupee.format(_total)}). '
                'Pay at the library desk — your seat is confirmed once '
                'the library collects it.');
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _result(bool ok, String message) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.card,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppColors.rLg)),
          icon: Icon(ok ? Icons.check_circle_rounded : Icons.error_rounded,
              color: ok ? AppColors.success : AppColors.danger, size: 40),
          title: Text(ok ? 'Done' : 'Could not complete',
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w800, fontSize: 18)),
          content: Text(message,
              textAlign: TextAlign.center,
              style:
                  GoogleFonts.lexend(fontSize: 14, color: AppColors.inkSoft)),
          actions: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK')),
            ),
          ],
        ),
      );

  static String _monthsLabel(int m) =>
      m == 12 ? '1 year' : '$m month${m == 1 ? '' : 's'}';

  // ===================================================================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Book / Renew Seat')),
      bottomNavigationBar: _map == null ? null : _bottomBar(),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primary))
          : _error != null
              ? _errorView()
              : RefreshIndicator(
                  color: AppColors.primary,
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
                    children: [
                      if (!_map!.online) _deskBanner(),
                      _step('1', 'Choose your plan(s)',
                          'Pick more than one for several shifts'),
                      const SizedBox(height: 10),
                      ..._map!.shifts.map(_planTile),
                      if (_map!.shifts.isEmpty)
                        Text('The library has not added any plans yet.',
                            style: GoogleFonts.lexend(
                                color: AppColors.inkSoft, fontSize: 13)),
                      const SizedBox(height: 20),
                      _step('2', 'For how long?', null),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _monthOptions.map(_monthChip).toList(),
                      ),
                      const SizedBox(height: 22),
                      _step('3', 'Pick a seat',
                          _plans.isEmpty ? 'Choose a plan first' : 'Optional — leave empty and the library will allot one'),
                      const SizedBox(height: 10),
                      if (_plans.isNotEmpty && _map!.seatsUnknown)
                        Text(
                            'The library will allot your seat when they confirm.',
                            style: GoogleFonts.lexend(
                                fontSize: 12.5, color: AppColors.inkSoft)),
                      if (_plans.isNotEmpty && !_map!.seatsUnknown)
                        ..._seatSections(),
                      const SizedBox(height: 8),
                      if (_plans.isNotEmpty && !_map!.seatsUnknown) _legend(),
                    ],
                  ),
                ),
    );
  }

  Widget _errorView() => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          EmptyState(
              icon: Icons.event_seat_outlined,
              title: 'Could not load seats',
              subtitle: '${_error ?? ''}'
                  .replaceFirst('Exception: ', '')
                  .trim()
                  .isEmpty
                  ? 'Check your internet and try again.'
                  : '$_error'.replaceFirst('Exception: ', '')),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton(
                onPressed: _load, child: const Text('Try again')),
          ),
        ],
      );

  Widget _deskBanner() => Container(
        margin: const EdgeInsets.only(bottom: 18),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.infoBg,
          borderRadius: BorderRadius.circular(AppColors.rMd),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.storefront_rounded, color: AppColors.info),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  'This library takes payment at the desk. Choose your plan '
                  'and seat — we\'ll send it to the library and they will '
                  'confirm when you pay.',
                  style: GoogleFonts.lexend(
                      fontSize: 12.5, height: 1.4, color: AppColors.ink)),
            ),
          ],
        ),
      );

  Widget _step(String n, String title, String? sub) => Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(AppColors.rSm)),
            child: Text(n,
                style: GoogleFonts.lexend(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700, fontSize: 15.5)),
                if (sub != null)
                  Text(sub,
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
              ],
            ),
          ),
        ],
      );

  Widget _planTile(Shift s) {
    final on = _plans.contains(s.name);
    final covered = _hasFullDay && s.name != _fullDay;
    return GestureDetector(
      onTap: covered ? null : () => _togglePlan(s.name),
      child: Opacity(
        opacity: covered ? 0.45 : 1,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: on ? AppColors.primary.withValues(alpha: 0.06) : AppColors.card,
          borderRadius: BorderRadius.circular(AppColors.rMd),
          border: Border.all(
              color: on ? AppColors.primary : AppColors.border,
              width: on ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Icon(
                covered
                    ? Icons.indeterminate_check_box_rounded
                    : on
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                color: on ? AppColors.primary : AppColors.inkFaint),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.name,
                      style: GoogleFonts.lexend(
                          fontWeight: FontWeight.w700, fontSize: 14.5)),
                  if (covered)
                    Text('Included in Full Day',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft))
                  else if (s.startTime.isNotEmpty || s.endTime.isNotEmpty)
                    Text('${s.startTime} – ${s.endTime}',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            Text('${_rupee.format(s.fee)}/mo',
                style: GoogleFonts.lexend(
                    fontWeight: FontWeight.w800, fontSize: 14)),
          ],
        ),
      ),
      ),
    );
  }

  Widget _monthChip(int m) {
    final sel = _months == m;
    return GestureDetector(
      onTap: () => setState(() => _months = m),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: sel ? AppColors.primary : AppColors.card,
          borderRadius: BorderRadius.circular(AppColors.rMd),
          border: Border.all(color: sel ? AppColors.primary : AppColors.border),
        ),
        child: Text(_monthsLabel(m),
            style: GoogleFonts.lexend(
                color: sel ? Colors.white : AppColors.inkSoft,
                fontWeight: FontWeight.w600,
                fontSize: 13)),
      ),
    );
  }

  /// Seats grouped by floor when the library has floors, else one grid.
  List<Widget> _seatSections() {
    final map = _map!;
    final total = map.totalSeats;
    if (total <= 0) {
      return [
        Text('No seats set up yet.',
            style: GoogleFonts.lexend(color: AppColors.inkSoft, fontSize: 13))
      ];
    }
    final floors = map.floors.where((f) => f.to >= f.from).toList();
    if (floors.isEmpty) {
      return [_grid(List<int>.generate(total, (i) => i + 1))];
    }
    final out = <Widget>[];
    final covered = <int>{};
    for (final f in floors) {
      final seats = [
        for (var n = f.from; n <= f.to && n <= total; n++) n,
      ];
      covered.addAll(seats);
      if (seats.isEmpty) continue;
      out
        ..add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Text(f.name,
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: AppColors.inkSoft)),
        ))
        ..add(_grid(seats));
    }
    final rest = [
      for (var n = 1; n <= total; n++)
        if (!covered.contains(n)) n,
    ];
    if (rest.isNotEmpty) {
      out
        ..add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Text('Other seats',
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: AppColors.inkSoft)),
        ))
        ..add(_grid(rest));
    }
    return out;
  }

  Widget _grid(List<int> seats) => GridView.count(
        crossAxisCount: 6,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        children: seats.map(_seatBox).toList(),
      );

  Widget _seatBox(int n) {
    final free = _seatOk(n);
    final sel = _seat == n;
    final Color bg;
    final Color fg;
    if (sel) {
      bg = AppColors.primary;
      fg = Colors.white;
    } else if (free) {
      bg = AppColors.successBg;
      fg = AppColors.success;
    } else {
      bg = AppColors.divider;
      fg = AppColors.inkFaint;
    }
    return GestureDetector(
      onTap: free ? () => setState(() => _seat = sel ? null : n) : null,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppColors.rSm),
          border: Border.all(
              color: sel ? AppColors.primary : bg, width: sel ? 1.5 : 1),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_seat_rounded, size: 15, color: fg),
            Text('$n',
                style: GoogleFonts.lexend(
                    fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
          ],
        ),
      ),
    );
  }

  Widget _legend() {
    Widget dot(Color c, String l) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                    color: c, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 6),
            Text(l,
                style: GoogleFonts.lexend(
                    fontSize: 11.5, color: AppColors.inkSoft)),
          ],
        );
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        dot(AppColors.successBg, 'Free'),
        dot(AppColors.divider, 'Taken'),
        dot(AppColors.primary, 'Your pick'),
      ],
    );
  }

  Widget _bottomBar() {
    final online = _map!.online;
    final ready = _plans.isNotEmpty && _total > 0;
    return Container(
      padding: EdgeInsets.fromLTRB(
          18, 12, 18, MediaQuery.of(context).padding.bottom + 12),
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_rupee.format(_total),
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w800, fontSize: 20)),
                Text(
                    _plans.isEmpty
                        ? 'No plan selected'
                        : '${_rupee.format(_perMonth)}/mo × ${_monthsLabel(_months)}'
                            '${_seat != null ? ' • Seat $_seat' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkSoft)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(140, 50),
              padding: const EdgeInsets.symmetric(horizontal: 20),
            ),
            onPressed: ready && !_paying ? _pay : null,
            icon: _paying
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Icon(online ? Icons.lock_rounded : Icons.send_rounded,
                    size: 18, color: Colors.white),
            label: Text(online ? 'Pay now' : 'Send request'),
          ),
        ],
      ),
    );
  }
}
