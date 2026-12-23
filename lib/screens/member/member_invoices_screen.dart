import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/member_repo.dart';
import '../../models/extras.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import 'member_bill.dart';

class _BillingData {
  final Member? me;
  final LibraryInfo library;
  final MemberAccount account;
  final MemberSeat seat;
  final List<Invoice> invoices;
  final List<Payment> payments;
  final PaymentRequest? openRequest;

  const _BillingData({
    this.me,
    this.library = const LibraryInfo(),
    this.account = const MemberAccount(),
    this.seat = const MemberSeat(),
    this.invoices = const [],
    this.payments = const [],
    this.openRequest,
  });
}

/// The member's money view: their membership bill, every payment the library
/// has recorded, and any invoice raised to them.
class MemberInvoicesScreen extends StatefulWidget {
  const MemberInvoicesScreen({super.key});

  @override
  State<MemberInvoicesScreen> createState() => _MemberInvoicesScreenState();
}

class _MemberInvoicesScreenState extends State<MemberInvoicesScreen> {
  late Future<_BillingData> _future;
  int _tab = 0;

  static final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_BillingData> _load() async {
    final repo = MemberRepo.instance;
    return _BillingData(
      me: await repo.me(),
      library: await repo.libraryInfo(),
      account: await repo.account(),
      seat: await repo.mySeat(),
      invoices: await repo.myInvoices(),
      payments: await repo.myPayments(),
      openRequest: await repo.myOpenPaymentRequest(),
    );
  }

  void _reload() => setState(() => _future = _load());

  bool _requesting = false;

  Future<void> _requestToPay(_BillingData d) async {
    final yes = await confirmDialog(
      context,
      title: 'Tell the library you want to pay?',
      message:
          'They will see a request for ${_money.format(d.account.due)} and '
          'collect it from you. No money is taken through the app.',
      confirmLabel: 'Send request',
      danger: false,
    );
    if (yes != true) return;

    setState(() => _requesting = true);
    final res = await MemberRepo.instance.requestPayment();
    if (!mounted) return;
    setState(() => _requesting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res.message),
      backgroundColor: res.ok ? AppColors.success : AppColors.danger,
    ));
    if (res.ok) _reload();
  }

  void _openMembershipBill(_BillingData d) {
    final me = d.me;
    if (me == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MemberBillScreen(
          title: 'Membership Bill',
          bill: BillData.membership(
            member: me,
            library: d.library,
            account: d.account,
            seat: d.seat,
          ),
        ),
      ),
    );
  }

  void _openInvoice(_BillingData d, Invoice inv) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MemberBillScreen(
          bill: BillData.fromInvoice(
            invoice: inv,
            library: d.library,
            member: d.me,
            seat: d.seat,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => _reload(),
      child: FutureBuilder<_BillingData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _BillingData();

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            children: [
              _summary(d.account),
              const SizedBox(height: 18),
              if (d.me != null) ...[
                _membershipBillCard(d),
                const SizedBox(height: 20),
              ],
              FilterTabs(
                tabs: const ['Payments', 'Invoices'],
                selected: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: 16),
              if (_tab == 0)
                ...[
                  if (d.payments.isEmpty)
                    const EmptyState(
                        icon: Icons.currency_rupee_rounded,
                        title: 'No payments recorded',
                        subtitle:
                            'Fees and fines recorded by your library will appear here.')
                  else
                    ...d.payments.map((p) => _paymentTile(p, d)),
                ]
              else
                ...[
                  if (d.invoices.isEmpty)
                    const EmptyState(
                        icon: Icons.receipt_long_rounded,
                        title: 'No invoices yet',
                        subtitle:
                            'Invoices raised by your library will appear here. '
                            'Your membership bill is above.')
                  else
                    ...d.invoices.map((inv) => _invoiceTile(d, inv)),
                ],
            ],
          );
        },
      ),
    );
  }

  // ---- top summary ----------------------------------------------------
  Widget _summary(MemberAccount a) {
    return Row(
      children: [
        _tile(_money.format(a.paid), 'Paid', AppColors.success,
            AppColors.successBg, Icons.verified_rounded),
        const SizedBox(width: 10),
        _tile(
            _money.format(a.due),
            'Due',
            a.due > 0 ? AppColors.danger : AppColors.inkSoft,
            a.due > 0 ? AppColors.dangerBg : AppColors.divider,
            Icons.account_balance_wallet_rounded),
        const SizedBox(width: 10),
        _tile(
            _money.format(a.fines),
            'Fines',
            a.fines > 0 ? AppColors.warning : AppColors.inkSoft,
            a.fines > 0 ? AppColors.warningBg : AppColors.divider,
            Icons.gavel_rounded),
      ],
    );
  }

  // ---- membership bill ------------------------------------------------
  Widget _membershipBillCard(_BillingData d) {
    final me = d.me!;
    final due = d.account.due;
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      onTap: () => _openMembershipBill(d),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: Icons.card_membership_rounded,
                  color: AppColors.primary,
                  bg: AppColors.primary.withValues(alpha: 0.10),
                  box: 42,
                  size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Membership Bill',
                        style: GoogleFonts.lexend(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                        [
                          if ((me.plan ?? '').isNotEmpty) me.plan!,
                          if (me.expiresAt != null)
                            'till ${DateFormat('d MMM yyyy').format(me.expiresAt!)}',
                        ].join('  •  '),
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 20, color: AppColors.inkFaint),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: due > 0 ? AppColors.dangerBg : AppColors.successBg,
              borderRadius: BorderRadius.circular(AppColors.rMd),
            ),
            child: Row(
              children: [
                Icon(
                    due > 0
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 17,
                    color: due > 0 ? AppColors.danger : AppColors.success),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                      due > 0
                          ? 'Due amount ${_money.format(due)} — please clear it at the library.'
                          : 'No dues. Your account is clear.',
                      style: GoogleFonts.lexend(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: due > 0
                              ? AppColors.danger
                              : AppColors.success)),
                ),
              ],
            ),
          ),
          if (due > 0) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: _requesting
                  ? Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primary))
                  : d.openRequest != null
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppColors.warningBg,
                            borderRadius:
                                BorderRadius.circular(AppColors.rMd),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.hourglass_top_rounded,
                                  size: 17, color: AppColors.warning),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                    'Payment request sent \u2014 the library will '
                                    'collect ${_money.format(d.openRequest!.amount)} from you.',
                                    style: GoogleFonts.lexend(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.warning)),
                              ),
                            ],
                          ),
                        )
                      : ElevatedButton.icon(
                          onPressed: () => _requestToPay(d),
                          icon: const Icon(Icons.send_rounded,
                              size: 17, color: Colors.white),
                          label: Text('Request to pay',
                              style: GoogleFonts.lexend(
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white)),
                          style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  vertical: 12)),
                        ),
            ),
          ],
        ],
      ),
    );
  }

  // ---- invoice + payment rows ------------------------------------------
  Widget _invoiceTile(_BillingData d, Invoice inv) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        onTap: () => _openInvoice(d, inv),
        child: Row(
          children: [
            TintedIcon(
                icon: Icons.receipt_long_rounded,
                color: AppColors.primary,
                bg: AppColors.primary.withValues(alpha: 0.10),
                box: 42,
                size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      inv.invoiceNo.isEmpty
                          ? 'Invoice'
                          : 'Invoice ${inv.invoiceNo}',
                      style: GoogleFonts.lexend(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      '${DateFormat('d MMM yyyy').format(inv.date)}'
                      '  •  ${inv.items.length} item${inv.items.length == 1 ? '' : 's'}',
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            Text(_money.format(inv.total),
                style: GoogleFonts.lexend(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: AppColors.inkFaint),
          ],
        ),
      ),
    );
  }

  Widget _paymentTile(Payment p, _BillingData d) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MemberBillScreen(
              title: 'Payment Receipt',
              bill: BillData.payment(
                payment: p,
                library: d.library,
                member: d.me,
                seat: d.seat,
              ),
            ),
          ),
        ),
        padding: const EdgeInsets.all(13),
        child: Row(
          children: [
            TintedIcon(
                icon: p.type == PaymentType.fine
                    ? Icons.gavel_rounded
                    : Icons.card_membership_rounded,
                color: p.status.color,
                bg: p.status.bg,
                box: 38,
                size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.titleWithNote,
                      style: GoogleFonts.lexend(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      '${p.dateTimeLabel}'
                      '  •  ${p.method.toUpperCase()}',
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_money.format(p.amount),
                    style: GoogleFonts.lexend(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink)),
                const SizedBox(height: 4),
                StatusChip(
                    label: p.status.label,
                    color: p.status.color,
                    bg: p.status.bg),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(String value, String label, Color color, Color bg,
      IconData icon) {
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
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            Text(label,
                style: GoogleFonts.lexend(
                    fontSize: 11.5, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }
}
