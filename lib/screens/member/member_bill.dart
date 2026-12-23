import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/library_logo.dart';
import '../../services/pdf_service.dart';
import '../../widgets/bill_actions.dart';

/// Everything printed on one bill. Built either from the member's own
/// membership record, or from an invoice the library raised.
class BillData {
  final String invoiceNo;
  final DateTime date;

  // who it is for
  final String memberName;
  final String memberAddress;
  final String memberPhone;
  final String memberId;
  final String seatNo;
  final String memberPhotoUrl;

  // who it is from
  final LibraryInfo library;

  // what it is for
  final String program;
  final DateTime? startDate;
  final DateTime? expiryDate;
  final List<InvoiceItem> items;

  // the money
  final double amount;
  final double discount;
  final double taxPercent;
  final double paid;
  final double due;

  final String notes;

  const BillData({
    required this.invoiceNo,
    required this.date,
    required this.memberName,
    required this.library,
    this.memberAddress = '',
    this.memberPhone = '',
    this.memberId = '',
    this.seatNo = '',
    this.memberPhotoUrl = '',
    this.program = '',
    this.startDate,
    this.expiryDate,
    this.items = const [],
    this.amount = 0,
    this.discount = 0,
    this.taxPercent = 0,
    this.paid = 0,
    this.due = 0,
    this.notes = '',
  });

  /// "11 Dec 2026, 4:35 PM" — the time is left out for date-only values.
  static String when(DateTime d) => (d.hour == 0 && d.minute == 0)
      ? DateFormat('d MMM yyyy').format(d)
      : DateFormat('d MMM yyyy, h:mm a').format(d);

  /// A receipt for one payment the member made.
  factory BillData.payment({
    required Payment payment,
    required LibraryInfo library,
    required Member? member,
    required MemberSeat seat,
  }) {
    final id = payment.id.replaceAll('-', '');
    final paid = payment.status == PaymentStatus.paid;
    return BillData(
      invoiceNo:
          'RCPT-${id.length > 6 ? id.substring(id.length - 6).toUpperCase() : id.toUpperCase()}',
      date: payment.date,
      memberName: member?.name ?? payment.memberName,
      memberAddress: member?.address ?? '',
      memberPhone: member?.phone ?? '',
      memberId: member?.memberCode ?? payment.memberCode,
      memberPhotoUrl: member?.photoUrl ?? '',
      seatNo: seat.isEmpty ? (member?.seatNo ?? '') : seat.seatNo,
      library: library,
      program: member?.plan ?? '',
      startDate: member?.startDate,
      expiryDate: member?.expiresAt,
      items: [
        InvoiceItem(
            description: payment.type == PaymentType.fine
                ? (payment.note.trim().isEmpty ? 'Fine' : 'Fine — ${payment.note.trim()}')
                : 'Membership fee${(member?.plan ?? '').isNotEmpty ? ' — ${member!.plan}' : ''}',
            amount: payment.amount),
      ],
      amount: payment.amount,
      paid: paid ? payment.amount : 0,
      due: paid ? 0 : payment.amount,
      notes: 'Paid by ${payment.method.toUpperCase()} • ${payment.status.label}',
    );
  }

  static String _shortId(String id) =>
      id.length <= 6 ? id.toUpperCase() : id.substring(0, 6).toUpperCase();

  double get taxAmount => (amount - discount) * taxPercent / 100;
  double get finalAmount => amount - discount + taxAmount;

  /// The membership bill — assembled from the member's own record, so it is
  /// always available even when the library has not raised a formal invoice.
  factory BillData.membership({
    required Member member,
    required LibraryInfo library,
    required MemberAccount account,
    required MemberSeat seat,
  }) {
    // a negative due is credit (paid ahead), not money owed
    final due = member.dueAmount < 0 ? 0.0 : member.dueAmount;
    return BillData(
      invoiceNo: 'MEM-${member.memberCode.isEmpty ? _shortId(member.id) : member.memberCode}',
      date: member.billDate ?? member.startDate ?? member.joinedAt ?? DateTime.now(),
      memberName: member.name,
      memberAddress: member.address ?? '',
      memberPhone: member.phone,
      memberId: member.memberCode,
      memberPhotoUrl: member.photoUrl ?? '',
      seatNo: seat.isEmpty ? (member.seatNo ?? '') : seat.seatNo,
      library: library,
      program: member.plan ?? '',
      startDate: member.startDate ?? member.joinedAt,
      expiryDate: member.expiresAt,
      amount: account.paid + due,
      paid: account.paid,
      due: due,
    );
  }

  /// A bill for an invoice the library raised in the Invoices module.
  factory BillData.fromInvoice({
    required Invoice invoice,
    required LibraryInfo library,
    required Member? member,
    required MemberSeat seat,
  }) {
    return BillData(
      invoiceNo: invoice.invoiceNo,
      date: invoice.date,
      memberName: invoice.billTo.isNotEmpty
          ? invoice.billTo
          : (member?.name ?? ''),
      memberAddress: member?.address ?? '',
      memberPhone: invoice.phone.isNotEmpty
          ? invoice.phone
          : (member?.phone ?? ''),
      memberId: member?.memberCode ?? '',
      memberPhotoUrl: member?.photoUrl ?? '',
      seatNo: seat.isEmpty ? (member?.seatNo ?? '') : seat.seatNo,
      library: library,
      items: invoice.items,
      amount: invoice.subtotal,
      taxPercent: invoice.taxPercent,
      notes: invoice.notes,
    );
  }

  String asText() {
    final money = NumberFormat.currency(
        locale: 'en_IN', symbol: '\u20B9', decimalDigits: 2);
    final lines = <String>[
      library.name,
      if (library.address.isNotEmpty) library.address,
      if (library.phone.isNotEmpty) 'Phone: ${library.phone}',
      '',
      'Invoice: $invoiceNo',
      'Date: ${when(date)}',
      '',
      'Name: $memberName',
      if (memberId.isNotEmpty) 'Member ID: $memberId',
      if (memberPhone.isNotEmpty) 'Mobile: $memberPhone',
      if (seatNo.isNotEmpty) 'Seat No: $seatNo',
      '',
      if (items.isNotEmpty)
        for (final i in items) '${i.description} - ${money.format(i.amount)}',
      if (items.isEmpty && program.isNotEmpty) 'Program: $program',
      if (startDate != null && expiryDate != null)
        'Period: ${DateFormat('dd-MM-yyyy').format(startDate!)} to '
            '${DateFormat('dd-MM-yyyy').format(expiryDate!)}',
      '',
      'Amount: ${money.format(amount)}',
      if (discount > 0) 'Discount: ${money.format(discount)}',
      if (taxPercent > 0)
        'Tax (${taxPercent.toStringAsFixed(taxPercent % 1 == 0 ? 0 : 1)}%): '
            '${money.format(taxAmount)}',
      'Final Amount: ${money.format(finalAmount)}',
      if (paid > 0) 'Paid Amount: ${money.format(paid)}',
      'Due Amount: ${money.format(due)}',
      if (notes.isNotEmpty) ...['', notes],
    ];
    return lines.join('\n');
  }
}

/// A member-facing bill, laid out like the printed receipt libraries hand
/// out: library on the right, member on the left, then the amount block.
class MemberBillScreen extends StatelessWidget {
  final BillData bill;
  final String title;

  const MemberBillScreen({
    super.key,
    required this.bill,
    this.title = 'Invoice',
  });

  static final _money =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  Future<void> _whatsapp(BuildContext context) async {
    final digits = bill.library.phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Your library has not saved a WhatsApp number.')));
      return;
    }
    final to = digits.length == 10 ? '91$digits' : digits;
    final uri = Uri.parse(
        'https://wa.me/$to?text=${Uri.encodeComponent(bill.asText())}');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not open WhatsApp on this phone.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.card,
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
        children: [
          _invoiceNoRow(),
          const Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 18),
          _parties(),
          const SizedBox(height: 18),
          const Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 14),
          if (bill.items.isNotEmpty) _itemTable() else _programTable(),
          const SizedBox(height: 16),
          _amounts(),
          if (bill.notes.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(bill.notes,
                style: GoogleFonts.lexend(
                    fontSize: 12.5, color: AppColors.inkSoft)),
          ],
          if (bill.library.signatureUrl.isNotEmpty) ...[
            const SizedBox(height: 22),
            Align(
              alignment: Alignment.centerRight,
              child: Column(
                children: [
                  SizedBox(
                    width: 140,
                    height: 50,
                    child: Image.network(bill.library.signatureUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox()),
                  ),
                  Container(width: 140, height: 1, color: AppColors.inkFaint),
                  const SizedBox(height: 3),
                  Text(
                      bill.library.signatoryLabel.trim().isEmpty
                          ? 'Authorised Signatory'
                          : bill.library.signatoryLabel.trim(),
                      style: GoogleFonts.lexend(
                          fontSize: 11, color: AppColors.inkSoft)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 26),
          _actions(context),
        ],
      ),
    );
  }

  Widget _invoiceNoRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        children: [
          LibraryLogo(
              url: bill.library.logoUrl,
              name: bill.library.name,
              size: 72,
              circle: true),
          const SizedBox(height: 10),
          Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text('Invoice : ',
              style: GoogleFonts.lexend(
                  fontSize: 15, color: AppColors.inkSoft)),
          Text(bill.invoiceNo,
              style: GoogleFonts.lexend(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
        ],
          ),
          const SizedBox(height: 4),
          Text(BillData.when(bill.date),
              style: GoogleFonts.lexend(
                  fontSize: 12.5, color: AppColors.inkSoft)),
        ],
      ),
    );
  }

  Widget _parties() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Billed to
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (bill.memberPhotoUrl.isNotEmpty)
                Container(
                  width: 60,
                  height: 60,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.border, width: 1.2),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.network(bill.memberPhotoUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                          Icons.person_rounded,
                          color: AppColors.inkFaint)),
                ),
              _line('Name', bill.memberName),
              _line('Address', bill.memberAddress),
              _line('Mobile', bill.memberPhone),
              _line('Member ID', bill.memberId),
              _line('Seat No', bill.seatNo),
            ],
          ),
        ),
        const SizedBox(width: 14),
        // Billed by
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(bill.library.name,
                  textAlign: TextAlign.right,
                  style: GoogleFonts.lexend(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 4),
              if (bill.library.address.isNotEmpty)
                _right('Address: ${bill.library.address}'),
              if (bill.library.email.isNotEmpty)
                _right('Email: ${bill.library.email}'),
              if (bill.library.phone.isNotEmpty)
                _right('Phone: ${bill.library.phone}'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _line(String label, String value) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text('$label : $value',
          style: GoogleFonts.lexend(
              fontSize: 13, height: 1.35, color: AppColors.ink)),
    );
  }

  Widget _right(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text,
          textAlign: TextAlign.right,
          style: GoogleFonts.lexend(
              fontSize: 12.5, height: 1.35, color: AppColors.inkSoft)),
    );
  }

  // ---- the membership period table -----------------------------------
  Widget _programTable() {
    final head = ['Invoice\nDate', 'Program', 'Start Date', 'Expiry\nDate',
        'Amount'];
    final row = [
      (bill.date.hour == 0 && bill.date.minute == 0)
          ? DateFormat('MMMM d,\nyyyy').format(bill.date)
          : DateFormat('MMM d, yyyy\nh:mm a').format(bill.date),
      bill.program.isEmpty ? '—' : bill.program,
      bill.startDate == null
          ? '—'
          : DateFormat('dd-MM-yyyy').format(bill.startDate!),
      bill.expiryDate == null
          ? '—'
          : DateFormat('dd-MM-yyyy').format(bill.expiryDate!),
      _money.format(bill.amount),
    ];

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(
            head.length,
            (i) => Expanded(
              flex: i == 4 ? 2 : 3,
              child: Text(head[i],
                  textAlign: i == 4 ? TextAlign.right : TextAlign.left,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5,
                      height: 1.25,
                      color: AppColors.inkFaint)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(
            row.length,
            (i) => Expanded(
              flex: i == 4 ? 2 : 3,
              child: Text(row[i],
                  textAlign: i == 4 ? TextAlign.right : TextAlign.left,
                  style: GoogleFonts.lexend(
                      fontSize: 12.5,
                      height: 1.3,
                      fontWeight: i == 4 ? FontWeight.w700 : FontWeight.w500,
                      color: AppColors.ink)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _dateCell(String label, DateTime? d) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: GoogleFonts.lexend(
                  fontSize: 11, color: AppColors.inkFaint)),
          Text(d == null ? '—' : DateFormat('d MMM yyyy').format(d),
              style: GoogleFonts.lexend(
                  fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.ink)),
        ],
      );

  Future<void> _sharePdf(BuildContext context) async {
    final receipt = title.toUpperCase().contains('RECEIPT');
    final pdf = BillPdf(
        title: receipt ? 'FEE RECEIPT' : 'INVOICE',
        a5: receipt,
        number: bill.invoiceNo,
        date: bill.date,
        libraryName: bill.library.name,
        libraryAddress: bill.library.address,
        libraryPhone: bill.library.phone,
        libraryEmail: bill.library.email,
        libraryTimings: bill.library.timings,
        logoUrl: bill.library.logoUrl,
        memberPhotoUrl: bill.memberPhotoUrl,
        signatureUrl: bill.library.signatureUrl,
        signatoryLabel: bill.library.signatoryLabel,
        billTo: [
          ('Name', bill.memberName),
          ('ID', bill.memberId),
          ('Seat', bill.seatNo),
          ('Ph', bill.memberPhone),
          ('Address', bill.memberAddress),
        ],
        details: [
          ('Plan', bill.program),
          ('Plan Start', bill.startDate == null ? '' : BillPdf.day(bill.startDate)),
          ('Expiry', bill.expiryDate == null ? '' : BillPdf.day(bill.expiryDate)),
        ],
        items: bill.items.isNotEmpty
            ? [for (final i in bill.items) (i.description, i.amount)]
            : [
                (
                  bill.program.isEmpty ? 'Membership' : 'Membership — ${bill.program}',
                  bill.amount
                )
              ],
        adjustments: [
          if (bill.discount > 0) ('Discount', -bill.discount),
          if (bill.taxPercent > 0)
            (
              'Tax (${bill.taxPercent.toStringAsFixed(bill.taxPercent % 1 == 0 ? 0 : 1)}%)',
              bill.taxAmount
            ),
        ],
        total: bill.finalAmount,
        paid: bill.paid,
        due: bill.due,
        note: bill.notes,
      );
    await showBillActions(
      context,
      pdf: pdf,
      heading: bill.invoiceNo,
      subheading: '${bill.library.name} • ${BillData.when(bill.date)}',
    );
  }

  // ---- an itemised invoice -------------------------------------------
  Widget _itemTable() {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Description',
                  style: GoogleFonts.lexend(
                      fontSize: 11.5, color: AppColors.inkFaint)),
            ),
            Text('Amount',
                style: GoogleFonts.lexend(
                    fontSize: 11.5, color: AppColors.inkFaint)),
          ],
        ),
        const SizedBox(height: 10),
        if (bill.startDate != null || bill.expiryDate != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.scaffold,
              borderRadius: BorderRadius.circular(AppColors.rMd),
            ),
            child: Row(
              children: [
                Expanded(child: _dateCell('Plan Start', bill.startDate)),
                Expanded(child: _dateCell('Expiry Date', bill.expiryDate)),
              ],
            ),
          ),
        ...bill.items.map((i) => Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(i.description,
                        style: GoogleFonts.lexend(
                            fontSize: 13, color: AppColors.ink)),
                  ),
                  Text(_money.format(i.amount),
                      style: GoogleFonts.lexend(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink)),
                ],
              ),
            )),
      ],
    );
  }

  // ---- the money block ------------------------------------------------
  Widget _amounts() {
    return Column(
      children: [
        if (bill.discount > 0) _row('Discount', bill.discount),
        if (bill.taxPercent > 0)
          _row(
              'Tax (${bill.taxPercent.toStringAsFixed(bill.taxPercent % 1 == 0 ? 0 : 1)}%)',
              bill.taxAmount),
        _row('Final Amount', bill.finalAmount, bold: true),
        if (bill.paid > 0) _row('Paid Amount', bill.paid, bold: true),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: bill.due > 0 ? AppColors.danger : AppColors.success,
            borderRadius: BorderRadius.circular(AppColors.rMd),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(bill.due > 0 ? 'Due Amount' : 'Fully Paid',
                    style: GoogleFonts.lexend(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
              ),
              Text(_money.format(bill.due),
                  style: GoogleFonts.lexend(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(String label, double value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                textAlign: TextAlign.right,
                style: GoogleFonts.lexend(
                    fontSize: bold ? 14.5 : 13,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    color: bold ? AppColors.ink : AppColors.inkSoft)),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 96,
            child: Text(_money.format(value),
                textAlign: TextAlign.right,
                style: GoogleFonts.lexend(
                    fontSize: bold ? 15 : 13,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                    color: AppColors.ink)),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            onPressed: () => _whatsapp(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.chat_rounded,
                size: 18, color: Colors.white),
            label: Text('WhatsApp',
                style: GoogleFonts.lexend(
                    fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton.icon(
            onPressed: () => _sharePdf(context),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.picture_as_pdf_rounded,
                size: 18, color: Colors.white),
            label: Text('Share PDF',
                style: GoogleFonts.lexend(
                    fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ),
      ],
    );
  }
}
