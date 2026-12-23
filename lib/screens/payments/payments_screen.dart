import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../models/models.dart';
import '../../data/repo.dart';
import '../../services/supabase_service.dart';
import '../../widgets/common.dart';
import '../../services/pdf_service.dart';
import '../../widgets/bill_actions.dart';
import 'collect_fee.dart';
import '../members/members_screen.dart';

class PaymentsScreen extends StatefulWidget {
  /// 0 All, 1 Paid, 2 Pending Dues (pending + overdue), 3 Advance.
  final int initialFilter;
  const PaymentsScreen({super.key, this.initialFilter = 0});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  int _filter = 0;
  late Future<List<Payment>> _future;
  late Future<PaymentTotals> _totals;
  static const _tabs = ['All', 'Paid', 'Pending Dues', 'Advance'];
  final _rupee =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _load();
  }

  Future<void> _collectFor(Payment p) async {
    final list = await Repo.instance.members();
    final m = list.where((x) => x.id == p.memberId).toList();
    if (!mounted) return;
    final saved =
        await showCollectFee(context, member: m.isEmpty ? null : m.first);
    if (saved == true) _reload();
  }

  /// Members whose plan ran out unpaid — they owe a monthly fee that is not
  /// a payment row yet (fee engine).
  int _renewCount = 0;
  double _renewAmount = 0;

  void _load() {
    _future = Repo.instance.paymentsMarked();
    _totals = Repo.instance.paymentTotals();
    Repo.instance.feeSummaries().then((m) {
      final r = m.values.where((f) => f.accrued > 0);
      if (mounted) {
        setState(() {
          _renewCount = r.length;
          _renewAmount = r.fold<double>(0, (s, f) => s + f.accrued);
        });
      }
    }).catchError((_) {});
  }

  void _reload() => setState(_load);

  List<Payment> _apply(List<Payment> list) => switch (_filter) {
        1 => list
            .where((p) => p.status == PaymentStatus.paid && !p.isAdvance)
            .toList(),
        // overdue first, then pending — both are money owed
        2 => list.where((p) => p.status != PaymentStatus.paid).toList()
          ..sort((a, b) => (a.status == PaymentStatus.overdue ? 0 : 1)
              .compareTo(b.status == PaymentStatus.overdue ? 0 : 1)),
        3 => list.where((p) => p.isAdvance).toList(),
        _ => list,
      };

  Future<void> _collect() async {
    final saved = await showCollectFee(context);
    if (saved == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Payments'),
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.pop(context))
            : null,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
            child: FutureBuilder<PaymentTotals>(
              future: _totals,
              builder: (context, snap) {
                final t = snap.data ??
                    PaymentTotals(collection: 0, fine: 0, pending: 0);
                return Row(
                  children: [
                    _summaryTile(
                        'Total Collection',
                        _rupee.format(t.collection),
                        AppColors.success,
                        AppColors.successBg,
                        Icons.trending_up_rounded),
                    const SizedBox(width: 10),
                    _summaryTile('Fine Collected', _rupee.format(t.fine),
                        AppColors.warning, AppColors.warningBg,
                        Icons.error_outline_rounded),
                    const SizedBox(width: 10),
                    _summaryTile('Pending', _rupee.format(t.pending),
                        AppColors.danger, AppColors.dangerBg,
                        Icons.schedule_rounded),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: FilterTabs(
                tabs: _tabs,
                selected: _filter,
                onChanged: (i) => setState(() => _filter = i)),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: FutureBuilder<List<Payment>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return Center(
                      child:
                          CircularProgressIndicator(color: AppColors.primary));
                }
                final filtered = _apply(snap.data ?? []);
                final renewBanner = _filter == 2 && _renewCount > 0
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                        child: PremiumCard(
                          color: AppColors.dangerBg,
                          padding: const EdgeInsets.all(12),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      const MembersScreen(initialFee: 2))),
                          child: Row(
                            children: [
                              const Icon(Icons.autorenew_rounded,
                                  color: AppColors.danger),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                    '$_renewCount member${_renewCount == 1 ? '' : 's'} '
                                    'still studying after the plan ended — '
                                    '${_rupee.format(_renewAmount)} monthly fees due',
                                    style: GoogleFonts.lexend(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.danger)),
                              ),
                              const Icon(Icons.chevron_right_rounded,
                                  color: AppColors.danger),
                            ],
                          ),
                        ),
                      )
                    : null;
                if (filtered.isEmpty && renewBanner != null) {
                  return ListView(children: [renewBanner]);
                }
                if (filtered.isEmpty) {
                  return EmptyState(
                      icon: Icons.receipt_long_rounded,
                      title: switch (_filter) {
                        2 => 'No pending dues',
                        3 => 'No advance payments',
                        _ => 'No payments yet',
                      },
                      subtitle: switch (_filter) {
                        2 => 'Pending and overdue fees show here. A fee turns '
                            'overdue after its due-reminder date (or plan '
                            'expiry) has passed.',
                        3 => 'Shows the latest payment of members who are paid '
                            'ahead (no dues, plan runs beyond this month). '
                            'It moves back to Paid on its own as months pass.',
                        _ => 'Collect a fee to see it here.',
                      });
                }
                final list = ListView.separated(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 100),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, i) => _paymentTile(filtered[i]),
                );
                if (renewBanner == null) return list;
                return Column(
                    children: [renewBanner, Expanded(child: list)]);
              },
            ),
          ),
        ],
      ),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: FloatingActionButton.extended(
          onPressed: _collect,
          backgroundColor: AppColors.primary,
          icon: const Icon(Icons.add_rounded, color: Colors.white),
          label: Text('Collect Fee',
              style: GoogleFonts.lexend(
                  color: Colors.white, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  Widget _summaryTile(
      String label, String value, Color color, Color bg, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppColors.rLg),
          border: Border.all(color: AppColors.border),
          boxShadow: AppTheme.softShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: bg, borderRadius: BorderRadius.circular(AppColors.rSm)),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: GoogleFonts.lexend(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
            ),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.lexend(
                    fontSize: 10.5, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }

  String _receiptNo(Payment p) {
    final id = p.id.replaceAll('-', '');
    return id.substring(id.length >= 6 ? id.length - 6 : 0).toUpperCase();
  }

  String _receiptText(Payment p, Member? m) {
    final lib = SupabaseService.instance.library;
    final d = DateFormat('d MMM yyyy');
    final plan = (m?.plan ?? '').isNotEmpty ? 'Plan       : ${m!.plan}\n' : '';
    final start =
        m?.startDate != null ? 'Plan Start : ${d.format(m!.startDate!)}\n' : '';
    final expiry =
        m?.expiresAt != null ? 'Expiry     : ${d.format(m!.expiresAt!)}\n' : '';
    final seat = (m?.seatNo ?? '').isNotEmpty ? 'Seat No    : ${m!.seatNo}\n' : '';
    return '''
======= FEE RECEIPT =======
${lib?.name ?? 'SuperLibrary'}

Receipt No : ${_receiptNo(p)}
Date       : ${DateFormat('d MMM yyyy').format(p.date)}
Time       : ${DateFormat('h:mm a').format(p.date)}
Member     : ${p.memberName} (${p.memberCode})
For        : ${p.titleWithNote}
Method     : ${p.method}
Status     : ${p.status.label}
$plan$start$expiry$seat
Amount     : ${_rupee.format(p.amount)}
===========================
Thank you!''';
  }

  /// SuperCoaching-style receipt: tapping a payment opens View / Share PDF /
  /// Print / WhatsApp / SMS.
  Future<void> _showReceipt(Payment p) async {
    Member? m;
    double balance = 0;
    try {
      final all = await Repo.instance.members();
      final hit = all.where((x) => x.id == p.memberId);
      if (hit.isNotEmpty) m = hit.first;
    } catch (_) {}
    FeeSummary? fee;
    try {
      if (p.memberId != null) {
        fee = (await Repo.instance.feeSummaries())[p.memberId!];
        balance = fee?.dues ?? 0;
      }
    } catch (_) {}
    if (!mounted) return;
    final lib = SupabaseService.instance.library;
    final paid = p.status == PaymentStatus.paid;
    final pdf = BillPdf(
      title: 'FEE RECEIPT',
      number: 'RCPT-${_receiptNo(p)}',
      date: p.date,
      libraryName: lib?.name ?? 'SuperLibrary',
      libraryAddress: lib?.address ?? '',
      libraryPhone: lib?.adminPhone ?? '',
      libraryEmail: lib?.adminEmail ?? '',
      libraryTimings: lib?.timings ?? '',
      logoUrl: lib?.logoUrl,
      signatureUrl: lib?.signatureUrl,
      memberPhotoUrl: m?.photoUrl ?? Repo.instance.photoOf(p.memberId),
      signatoryLabel: lib?.signatoryLabel ?? '',
      billTo: [
        ('Name', m?.name ?? p.memberName),
        ('ID', m?.memberCode ?? p.memberCode),
        ('Seat', m?.seatNo ?? ''),
        ('Ph', displayPhone(m?.phone ?? '')),
      ],
      details: [
        ('Mode', p.method.toUpperCase()),
        ('Status', p.status.label),
        ('Plan', m?.plan ?? ''),
        ('Plan Start', m?.startDate == null ? '' : BillPdf.day(m!.startDate)),
        ('Expiry', m?.expiresAt == null ? '' : BillPdf.day(m!.expiresAt)),
        if (fee?.paidTill != null && !(fee!.state.owes))
          ('Paid till', BillPdf.day(fee.paidTill)),
        if ((fee?.advance ?? 0) > 0.5)
          ('Advance', _rupee.format(fee!.advance)),
      ],
      items: [
        (
          p.type == PaymentType.fine
              ? (p.note.trim().isEmpty ? 'Fine' : 'Fine — ${p.note.trim()}')
              : p.isAdvance
                  ? 'Advance payment${(m?.plan ?? '').isNotEmpty ? ' — ${m!.plan}' : ''}'
                  : 'Membership fee${(m?.plan ?? '').isNotEmpty ? ' — ${m!.plan}' : ''}',
          p.amount
        )
      ],
      total: p.amount,
      paid: paid ? p.amount : 0,
      batchCost: p.isAdvance && p.type == PaymentType.membership
          ? fee?.monthlyFee
          : null,
      advanceGiven: p.isAdvance && p.type == PaymentType.membership
          ? p.amount
          : null,
      // like SuperCoaching: what the member still owes overall
      due: paid ? balance : p.amount,
      note: p.type == PaymentType.membership && p.note.trim().isNotEmpty
          ? 'Remark: ${p.note.trim()}'
          : '',
    );
    await showBillActions(
      context,
      pdf: pdf,
      heading: 'RCPT-${_receiptNo(p)}',
      subheading: '${p.memberName} • ${p.dateTimeLabel}',
      phone: m?.phone ?? '',
      message: _receiptText(p, m),
    );
  }

  Widget _paymentTile(Payment p) {
    final isFine = p.type == PaymentType.fine;
    return PremiumCard(
      padding: const EdgeInsets.all(12),
      onTap: () => _showReceipt(p),
      child: Row(
        children: [
          Avatar(name: p.memberName, url: p.photoUrl, radius: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.memberName,
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: AppColors.ink)),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Icon(
                        isFine
                            ? Icons.error_outline_rounded
                            : Icons.verified_rounded,
                        size: 13,
                        color: isFine ? AppColors.warning : AppColors.success),
                    const SizedBox(width: 4),
                    Text('${p.titleWithNote} • ${p.method}',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(p.dateTimeLabel,
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkFaint)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_rupee.format(p.amount),
                  style: GoogleFonts.lexend(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isFine ? AppColors.danger : AppColors.ink)),
              const SizedBox(height: 6),
              p.isAdvance
                  ? const StatusChip(
                      label: 'Advance',
                      color: AppColors.info,
                      bg: AppColors.infoBg)
                  : StatusChip(
                      label: p.status.label,
                      color: p.status.color,
                      bg: p.status.bg),
              if (p.isOutstanding && p.memberId != null) ...[
                const SizedBox(height: 6),
                InkWell(
                  onTap: () => _collectFor(p),
                  borderRadius: BorderRadius.circular(AppColors.rSm),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(AppColors.rSm)),
                    child: Text('Collect',
                        style: GoogleFonts.lexend(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
