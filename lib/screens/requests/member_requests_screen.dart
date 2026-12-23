import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/extras_repo.dart';
import '../../data/repo.dart';
import '../../models/extras.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

class _RequestData {
  final List<PaymentRequest> payments;
  final List<SeatReservation> seats;
  const _RequestData({this.payments = const [], this.seats = const []});
}

/// What members have asked for: dues they want to pay, and seats they have
/// held for today.
class MemberRequestsScreen extends StatefulWidget {
  const MemberRequestsScreen({super.key});

  @override
  State<MemberRequestsScreen> createState() => _MemberRequestsScreenState();
}

class _MemberRequestsScreenState extends State<MemberRequestsScreen> {
  late Future<_RequestData> _future;
  int _tab = 0;

  static final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_RequestData> _load() async {
    // warm the photo cache so each request shows the member's photo
    try {
      await Repo.instance.members();
    } catch (_) {}
    final repo = ExtrasRepo.instance;
    return _RequestData(
      payments: await repo.paymentRequests(),
      seats: await repo.reservations(),
    );
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _collect(PaymentRequest r) async {
    final yes = await confirmDialog(
      context,
      title: 'Collected ${_money.format(r.amount)}?',
      message: 'This records the payment against ${r.memberName} and takes '
          'the amount off their dues.',
      confirmLabel: 'Yes, collected',
      danger: false,
    );
    if (yes != true) return;
    try {
      await ExtrasRepo.instance.collectRequest(r);
      if (!mounted) return;
      _toast('Payment recorded.');
      _reload();
    } catch (e) {
      if (!mounted) return;
      _toast('Could not record it: $e', ok: false);
    }
  }

  Future<void> _cancel(PaymentRequest r) async {
    final yes = await confirmDialog(
      context,
      title: 'Cancel this request?',
      message: 'The member will see it is no longer pending.',
      confirmLabel: 'Cancel request',
    );
    if (yes != true) return;
    await ExtrasRepo.instance.cancelRequest(r.id);
    _reload();
  }

  Future<void> _release(SeatReservation r) async {
    final yes = await confirmDialog(
      context,
      title: 'Free seat ${r.seatNo}?',
      message: '${r.memberName} will no longer be holding it for today.',
      confirmLabel: 'Free seat',
    );
    if (yes != true) return;
    await ExtrasRepo.instance.releaseReservation(r.id);
    _reload();
  }

  void _toast(String msg, {bool ok = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: ok ? AppColors.success : AppColors.danger,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Member Requests'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _reload,
          ),
        ],
      ),
      body: FutureBuilder<_RequestData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _RequestData();
          final pending =
              d.payments.where((p) => p.status == RequestStatus.pending).length;

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
            children: [
              FilterTabs(
                tabs: [
                  'Payments ($pending)',
                  'Seats held (${d.seats.length})',
                ],
                selected: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: 16),
              if (_tab == 0)
                ...[
                  if (d.payments.isEmpty)
                    const EmptyState(
                        icon: Icons.request_quote_rounded,
                        title: 'No payment requests',
                        subtitle:
                            'When a member taps "Request to pay" on their dues, '
                            'it lands here.')
                  else
                    ...d.payments.map(_paymentCard),
                ]
              else
                ...[
                  if (d.seats.isEmpty)
                    const EmptyState(
                        icon: Icons.event_seat_rounded,
                        title: 'No seats held today',
                        subtitle:
                            'Members who hold their seat from the app show up '
                            'here for the day.')
                  else
                    ...d.seats.map(_seatCard),
                ],
            ],
          );
        },
      ),
    );
  }

  Widget _paymentCard(PaymentRequest r) {
    final pending = r.status == RequestStatus.pending;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(15),
        child: Column(
          children: [
            Row(
              children: [
                Avatar(name: r.memberName, url: Repo.instance.photoOf(r.memberId), radius: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.memberName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(
                          [
                            if (r.memberCode.isNotEmpty) r.memberCode,
                            DateFormat('d MMM, h:mm a').format(r.createdAt),
                          ].join('  •  '),
                          style: GoogleFonts.lexend(
                              fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(_money.format(r.amount),
                        style: GoogleFonts.lexend(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink)),
                    const SizedBox(height: 4),
                    StatusChip(
                        label: r.status.label,
                        color: r.status.color,
                        bg: r.status.bg),
                  ],
                ),
              ],
            ),
            if (r.note.isNotEmpty) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(r.note,
                    style: GoogleFonts.lexend(
                        fontSize: 12.5, color: AppColors.inkSoft)),
              ),
            ],
            if (pending) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _cancel(r),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: AppColors.border),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      child: Text('Cancel',
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w600,
                              color: AppColors.inkSoft)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      onPressed: () => _collect(r),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.success,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                      ),
                      icon: const Icon(Icons.check_rounded,
                          size: 17, color: Colors.white),
                      label: Text('Mark collected',
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              fontSize: 13.5)),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _seatCard(SeatReservation r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            TintedIcon(
                icon: Icons.event_seat_rounded,
                color: AppColors.primary,
                bg: AppColors.primary.withValues(alpha: 0.10),
                box: 42,
                size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Seat ${r.seatNo}',
                      style: GoogleFonts.lexend(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      [
                        r.memberName,
                        if (r.shift.isNotEmpty) r.shift,
                      ].join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Free this seat',
              icon: Icon(Icons.lock_open_rounded,
                  size: 20, color: AppColors.danger),
              onPressed: () => _release(r),
            ),
          ],
        ),
      ),
    );
  }
}
