import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../theme/app_colors.dart';
import '../../models/models.dart';
import '../../data/repo.dart';
import '../../services/razorpay_service.dart';
import '../../services/supabase_service.dart';
import '../../services/access_control.dart';
import '../../widgets/common.dart';
import '../settings/payment_settings_screen.dart';

/// Collect a fee. Pass [member] to open it pre-filled for that member.
Future<bool?> showCollectFee(BuildContext context, {Member? member}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CollectFee(initial: member),
  );
}

class _CollectFee extends StatefulWidget {
  final Member? initial;
  const _CollectFee({this.initial});

  @override
  State<_CollectFee> createState() => _CollectFeeState();
}

class _CollectFeeState extends State<_CollectFee> {
  final _amount = TextEditingController(text: '500');
  /// Why the fine is charged / any remark — saved on the payment and printed
  /// on the receipt.
  final _remark = TextEditingController();
  Member? _member;
  PaymentType _type = PaymentType.membership;
  String _method = 'cash';
  bool _saving = false;
  List<Shift> _plans = [];
  double _outstanding = 0;
  FeeSummary? _fee;
  final _rupeeFmt =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  bool get _rzpConnected =>
      SupabaseService.instance.library?.hasRazorpay ?? false;

  @override
  void initState() {
    super.initState();
    Repo.instance.shifts().then((p) {
      if (mounted) setState(() => _plans = p);
    });
    final m = widget.initial;
    if (m != null) {
      _member = m;
      Future.microtask(() => _selectMember(m));
    }
  }

  Future<void> _selectMember(Member m) async {
    if (!mounted) return;
    setState(() => _member = m);
    final dues = await Repo.instance.outstandingFor(m.id);
    final plans = _plans.isEmpty ? await Repo.instance.shifts() : _plans;
    if (!mounted) return;
    // Fee rows + months used since the plan ran out (fee engine).
    final sum = Repo.summarize(m, Repo.monthlyFeeFor(m, plans), dues);
    final owed = sum.dues;
    setState(() {
      _fee = sum;
      _outstanding = owed;
      if (_type == PaymentType.membership) {
        if (owed > 0) {
          // Default to clearing what they owe.
          _amount.text = owed.toStringAsFixed(0);
        } else if (sum.monthlyFee > 0) {
          // Default to exactly one month of the member's selected plans.
          _amount.text = sum.monthlyFee.toStringAsFixed(0);
        }
      }
    });
  }

  Future<void> _pickMember() async {
    final members = await Repo.instance.members();
    if (!mounted) return;
    final m = await showSearchablePicker<Member>(
      context,
      title: 'Select member',
      items: members,
      label: (m) => m.name,
      subtitle: (m) => '${m.memberCode} • ${m.phone}',
      searchHint: 'Search by name, ID or phone',
    );
    if (m == null) return;
    await _selectMember(m);
  }

  @override
  void dispose() {
    _amount.dispose();
    _remark.dispose();
    super.dispose();
  }

  Future<void> _collect() async {
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    if (_member == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Select a member and enter a valid amount')));
      return;
    }
    if (_type == PaymentType.fine && _remark.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Write why this fine is charged (e.g. Late book return)')));
      return;
    }
    setState(() => _saving = true);

    if (_method == 'razorpay') {
      final lib = SupabaseService.instance.library;
      if (!_rzpConnected) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Connect your Razorpay account first '
                '(Master → Payment Settings).')));
        return;
      }
      final result = await RazorpayService.instance.checkout(
        amount: amount,
        memberName: _member!.name,
        description: _type == PaymentType.membership
            ? 'Membership Fee'
            : 'Library Fine — ${_remark.text.trim()}',
        contact: _member!.phone,
        email: _member!.email,
        keyId: lib?.razorpayKeyId,
        businessName: lib?.name,
      );
      if (!result.success) {
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(result.message ?? 'Payment cancelled')));
        return;
      }
    }

    try {
      // Clears the member's pending / overdue dues first, then records any
      // extra as a new payment — so Cash really settles what they owe.
      await Repo.instance.collectPayment(
        member: _member!,
        amount: amount,
        method: _method,
        type: _type,
        note: _remark.text.trim(),
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, true);
      messenger.showSnackBar(SnackBar(
          content: Text(
              '${_rupeeFmt.format(amount)} collected (${_method.toUpperCase()}) '
              'from ${_member!.name}')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.scaffold,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(4)),
                ),
              ),
              Text('Collect Fee',
                  style: GoogleFonts.lexend(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 18),
              _label('Member'),
              const SizedBox(height: 6),
              PickerField(
                hint: 'Select member',
                value: _member?.name,
                sub: _member == null
                    ? null
                    : '${_member!.memberCode}'
                        '${_member!.plan != null ? ' • ${_member!.plan} plan' : ''}',
                icon: Icons.expand_more_rounded,
                onTap: _pickMember,
              ),
              if (_member != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _outstanding > 0
                        ? AppColors.dangerBg
                        : AppColors.successBg,
                    borderRadius: BorderRadius.circular(AppColors.rMd),
                  ),
                  child: Text(
                      _outstanding > 0
                          ? 'Due: ${_rupeeFmt.format(_outstanding)}'
                              '${(_fee?.monthsOwed ?? 0) > 0 ? ' (incl. ${_fee!.monthsOwed} month${_fee!.monthsOwed == 1 ? '' : 's'} since plan ended)' : ''}'
                              ' — this payment clears it first. Anything extra '
                              'extends the plan (Advance).'
                          : (_fee?.state == FeeState.advance
                              ? 'Advance ${_rupeeFmt.format(_fee!.advance)} • paid till '
                                  '${_fee!.paidTill == null ? 'credit for your plan' : DateFormat('d MMM yyyy').format(_fee!.paidTill!)}. '
                                  'This payment extends it further.'
                              : _fee?.paidTill != null
                                  ? 'No pending dues • paid till '
                                      '${DateFormat('d MMM yyyy').format(_fee!.paidTill!)}. '
                                      'Paying now extends the plan (Advance).'
                                  : 'No pending dues'),
                      style: GoogleFonts.lexend(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _outstanding > 0
                              ? AppColors.danger
                              : AppColors.success)),
                ),
              ],
              const SizedBox(height: 16),
              _label('Type'),
              const SizedBox(height: 8),
              Row(
                children: [
                  _choice('Membership', _type == PaymentType.membership,
                      () => setState(() => _type = PaymentType.membership)),
                  const SizedBox(width: 8),
                  _choice('Fine', _type == PaymentType.fine,
                      () => setState(() => _type = PaymentType.fine)),
                ],
              ),
              const SizedBox(height: 16),
              _label('Amount (₹)'),
              const SizedBox(height: 6),
              TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.currency_rupee_rounded, size: 18)),
              ),
              if (_type == PaymentType.membership &&
                  (_fee?.monthlyFee ?? 0) > 0) ...[
                const SizedBox(height: 5),
                Text(
                    'Plan / batch fee: ${_rupeeFmt.format(_fee!.monthlyFee)} per month. '
                    'You can collect a partial or multiple months; extra is kept as advance.',
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkSoft)),
              ],
              const SizedBox(height: 16),
              _label(_type == PaymentType.fine
                  ? 'Reason for fine *'
                  : 'Remark (optional)'),
              const SizedBox(height: 6),
              TextField(
                controller: _remark,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 2,
                minLines: 1,
                decoration: InputDecoration(
                  hintText: _type == PaymentType.fine
                      ? 'e.g. Late return of book, damaged seat, lost ID card'
                      : 'e.g. Paid by father, part payment',
                  prefixIcon: const Icon(Icons.edit_note_rounded, size: 20),
                ),
              ),
              if (_type == PaymentType.fine) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final q in const [
                      'Late book return',
                      'Book damaged',
                      'Book lost',
                      'Late fee payment',
                      'Rule violation',
                    ])
                      ActionChip(
                        label: Text(q,
                            style: GoogleFonts.lexend(fontSize: 11.5)),
                        onPressed: () => setState(() => _remark.text = q),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              _label('Payment Method'),
              const SizedBox(height: 8),
              Row(
                children: [
                  _choice('Cash', _method == 'cash',
                      () => setState(() => _method = 'cash'),
                      icon: Icons.payments_rounded),
                  const SizedBox(width: 8),
                  _choice('UPI', _method == 'upi',
                      () => setState(() => _method = 'upi'),
                      icon: Icons.qr_code_rounded),
                  const SizedBox(width: 8),
                  _choice('Razorpay', _method == 'razorpay',
                      () => setState(() => _method = 'razorpay'),
                      icon: Icons.account_balance_wallet_rounded),
                ],
              ),
              if (_method == 'upi') ...[
                const SizedBox(height: 8),
                Text('Use this when the member paid to your UPI directly.',
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkSoft)),
              ],
              if (_method == 'razorpay' && !_rzpConnected) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningBg,
                    borderRadius: BorderRadius.circular(AppColors.rMd),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                            'Razorpay is not connected. Connect your own '
                            'account so fees go straight to you.',
                            style: GoogleFonts.lexend(
                                fontSize: 12, color: AppColors.ink)),
                      ),
                      if (isOwner)
                        TextButton(
                          onPressed: () async {
                            await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const PaymentSettingsScreen()));
                            if (mounted) setState(() {});
                          },
                          child: const Text('Connect'),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _saving ? null : _collect,
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Colors.white))
                    : Text(_method == 'razorpay'
                        ? 'Pay with Razorpay'
                        : 'Collect Payment'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String t) => Text(t,
      style: GoogleFonts.lexend(
          fontWeight: FontWeight.w600, fontSize: 13.5, color: AppColors.ink));

  Widget _choice(String label, bool sel, VoidCallback onTap, {IconData? icon}) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: sel ? AppColors.primary : AppColors.card,
            borderRadius: BorderRadius.circular(AppColors.rMd),
            border: Border.all(color: sel ? AppColors.primary : AppColors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon,
                    size: 16,
                    color: sel ? Colors.white : AppColors.inkSoft),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.lexend(
                        color: sel ? Colors.white : AppColors.inkSoft,
                        fontWeight: FontWeight.w600,
                        fontSize: 13)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
