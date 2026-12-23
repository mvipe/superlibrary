import 'dart:typed_data';

import 'dart:io';

import 'package:flutter/painting.dart' show MemoryImage, ResizeImage;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../theme/app_colors.dart';

/// One printable bill — fee receipt or invoice — laid out the same way as
/// SuperCoaching's receipts: a coloured header band with the logo, the
/// member block, an item table, a bordered amount box, plan dates and a
/// signature line. Viewed in-app, shared as a PDF file or printed.
class BillPdf {
  final String title; // FEE RECEIPT | INVOICE
  final String number;
  final DateTime date;

  final String libraryName;
  final String libraryAddress;
  final String libraryPhone;
  final String libraryEmail;
  final String libraryTimings;
  final String? logoUrl;

  /// The member's own profile photo, shown in full beside their name.
  final String? memberPhotoUrl;

  /// Owner's signature image, printed above the signatory line.
  final String? signatureUrl;

  /// Text under the signature line; empty = "Authorised Signatory".
  final String signatoryLabel;

  /// Member block (left): name first, then ID / seat / phone lines.
  final List<(String, String)> billTo;

  /// Right block: Mode, Plan, Start, Expiry …
  final List<(String, String)> details;

  final List<(String, double)> items;

  /// Rows shown above the total inside the amount box (Discount, Tax …).
  final List<(String, double)> adjustments;
  final double total;
  final double paid;
  final double due;
  final double? batchCost;
  final double? advanceGiven;
  final String note;

  /// Receipts print on A5 (like SuperCoaching), invoices on A4.
  final bool a5;

  const BillPdf({
    required this.title,
    required this.number,
    required this.date,
    required this.libraryName,
    this.libraryAddress = '',
    this.libraryPhone = '',
    this.libraryEmail = '',
    this.libraryTimings = '',
    this.logoUrl,
    this.signatureUrl,
    this.signatoryLabel = '',
    this.memberPhotoUrl,
    this.billTo = const [],
    this.details = const [],
    this.items = const [],
    this.adjustments = const [],
    required this.total,
    this.paid = 0,
    this.due = 0,
    this.batchCost,
    this.advanceGiven,
    this.note = '',
    this.a5 = true,
  });

  PdfPageFormat get format => a5 ? PdfPageFormat.a5 : PdfPageFormat.a4;
  String get fileName =>
      '${title.replaceAll(' ', '_')}_${number.replaceAll(RegExp(r'[^A-Za-z0-9\-]'), '')}.pdf';

  // ---- fonts: bundled DejaVu has the ₹ sign; fall back to "Rs." ---------
  static pw.Font? _regular;
  static pw.Font? _bold;
  static bool _tried = false;

  static Future<void> _loadFonts() async {
    if (_tried) return;
    _tried = true;
    try {
      _regular =
          pw.Font.ttf(await rootBundle.load('assets/fonts/DejaVuSans.ttf'));
      _bold = pw.Font.ttf(
          await rootBundle.load('assets/fonts/DejaVuSans-Bold.ttf'));
    } catch (_) {
      _regular = null;
      _bold = null;
    }
  }

  static String money(double v) {
    final f = NumberFormat.currency(
        locale: 'en_IN',
        symbol: _regular != null ? '₹' : 'Rs. ',
        decimalDigits: 0);
    return v < 0 ? '- ${f.format(-v)}' : f.format(v);
  }

  static String day(DateTime? d) =>
      d == null ? '-' : DateFormat('d MMM yyyy').format(d);

  static String _when(DateTime d) => (d.hour == 0 && d.minute == 0)
      ? DateFormat('d MMM yyyy').format(d)
      : DateFormat('d MMM yyyy, h:mm a').format(d);

  // ---- images (logo, signature) — cached per URL ----------------------
  static final Map<String, pw.ImageProvider> _imgCache = {};

  Future<pw.ImageProvider?> _logo() => _image(logoUrl);

  static Future<pw.ImageProvider?> _image(String? url) async {
    final u = (url ?? '').trim();
    if (u.isEmpty) return null;
    if (_imgCache.containsKey(u)) return _imgCache[u];
    try {
      Uint8List? bytes;
      if (u.startsWith('http')) {
        // two tries — a slow phone network should not drop the photo
        for (var i = 0; i < 2 && bytes == null; i++) {
          try {
            final r = await http
                .get(Uri.parse(u))
                .timeout(const Duration(seconds: 15));
            if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
              bytes = r.bodyBytes;
            }
          } catch (_) {}
        }
      } else {
        // photo picked on this phone but not uploaded (preview mode)
        final f = File(u);
        if (await f.exists()) bytes = await f.readAsBytes();
      }
      if (bytes == null) return null;
      pw.ImageProvider img;
      try {
        // Flutter's decoder handles JPEG/PNG/WebP/HEIC and phone rotation;
        // keep it small so big camera photos never fail.
        img = await flutterImageProvider(
            ResizeImage(MemoryImage(bytes), width: 400, allowUpscaling: false));
      } catch (_) {
        img = pw.MemoryImage(bytes);
      }
      _imgCache[u] = img;
      return img;
    } catch (_) {
      return null;
    }
  }

  // ---- amount in words (Indian system) -----------------------------------
  static const _ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen'
  ];
  static const _tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety'
  ];

  static String _two(int n) => n < 20
      ? _ones[n]
      : '${_tens[n ~/ 10]}${n % 10 > 0 ? ' ${_ones[n % 10]}' : ''}';

  static String _three(int n) {
    final h = n ~/ 100, r = n % 100;
    return [
      if (h > 0) '${_ones[h]} Hundred',
      if (r > 0) _two(r),
    ].join(' ');
  }

  /// 1250 -> "Rupees One Thousand Two Hundred Fifty Only"
  static String inWords(double amount) {
    var n = amount.round();
    if (n <= 0) return 'Rupees Zero Only';
    final parts = <String>[];
    final crore = n ~/ 10000000;
    n %= 10000000;
    final lakh = n ~/ 100000;
    n %= 100000;
    final thousand = n ~/ 1000;
    n %= 1000;
    if (crore > 0) parts.add('${_three(crore)} Crore');
    if (lakh > 0) parts.add('${_two(lakh)} Lakh');
    if (thousand > 0) parts.add('${_two(thousand)} Thousand');
    if (n > 0) parts.add(_three(n));
    return 'Rupees ${parts.join(' ')} Only';
  }

  // ---- build ----------------------------------------------------------
  /// A plain, real-looking receipt: black text on white, thin rules, rounded
  /// square logo and student photo. Colour is used only for the PAID / DUE stamp
  /// and a balance that is still due.
  Future<Uint8List> bytes() async {
    await _loadFonts();
    final logo = await _logo();
    final sign = await _image(signatureUrl);
    final photo = await _image(memberPhotoUrl);
    final doc = pw.Document(
      title: '$title $number',
      author: libraryName,
      theme: _regular != null
          ? pw.ThemeData.withFont(base: _regular!, bold: _bold ?? _regular!)
          : pw.ThemeData.base(),
    );

    const ink = PdfColors.black;
    const soft = PdfColors.black;
    const rule = PdfColor.fromInt(0xFFD7D7D7);
    final accent = PdfColor.fromInt(AppColors.primary.toARGB32());
    const green = PdfColor.fromInt(0xFF15803D);
    const red = PdfColor.fromInt(0xFFE94B55);
    final isPaid = due <= 0.009 && (paid > 0 || total <= 0);

    String initials(String s) {
      final p = s.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
      return p.take(2).map((w) => w[0].toUpperCase()).join();
    }

    pw.Widget amountRow(String k, double v,
            {bool bold = false, PdfColor color = ink, double size = 10}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
          child: pw.Row(children: [
            pw.Expanded(
                child: pw.Text(k,
                    style: pw.TextStyle(
                        fontSize: size,
                        color: bold ? ink : soft,
                        fontWeight: bold ? pw.FontWeight.bold : null))),
            pw.Text(money(v),
                style: pw.TextStyle(
                    fontSize: size,
                    color: color,
                    fontWeight: bold ? pw.FontWeight.bold : null)),
          ]),
        );

    final name = billTo.isNotEmpty ? billTo.first.$2 : '';
    final memberLines =
        billTo.skip(1).where((e) => e.$2.trim().isNotEmpty).toList();
    final detailLines = details.where((e) => e.$2.trim().isNotEmpty).toList();

    String detailValue(String key) {
      for (final (k, v) in detailLines) {
        if (k == key) return v;
      }
      return '';
    }

    pw.Widget planCard(String label, String value) => pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF7F7F7),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(label,
                    style: const pw.TextStyle(fontSize: 8.5, color: soft)),
                pw.SizedBox(height: 3),
                pw.Text(value.isEmpty ? '-' : value,
                    style: pw.TextStyle(
                        fontSize: 11,
                        color: accent,
                        fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
        );

    doc.addPage(pw.Page(
      pageFormat: format,
      margin: const pw.EdgeInsets.fromLTRB(20, 20, 20, 18),
      build: (c) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            height: 82,
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: pw.BoxDecoration(
              color: accent,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(7)),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Container(
                  width: 58,
                  height: 58,
                  decoration: pw.BoxDecoration(
                    color: PdfColors.white,
                    borderRadius:
                        const pw.BorderRadius.all(pw.Radius.circular(10)),
                  ),
                  alignment: pw.Alignment.center,
                  child: logo != null
                      ? pw.ClipRRect(
                          horizontalRadius: 10,
                          verticalRadius: 10,
                          child: pw.Image(logo, fit: pw.BoxFit.cover),
                        )
                      : pw.Text(initials(libraryName),
                          style: pw.TextStyle(
                              fontSize: 20,
                              color: ink,
                              fontWeight: pw.FontWeight.bold)),
                ),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  flex: 3,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Text(libraryName.isEmpty ? 'Library' : libraryName,
                          style: pw.TextStyle(
                              fontSize: 14,
                              color: PdfColors.white,
                              fontWeight: pw.FontWeight.bold)),
                      if (libraryPhone.isNotEmpty)
                        pw.Text('Ph: $libraryPhone',
                            style: const pw.TextStyle(
                                fontSize: 8.5, color: PdfColors.white)),
                      if (libraryAddress.isNotEmpty)
                        pw.Text(libraryAddress,
                            style: const pw.TextStyle(
                                fontSize: 8.5, color: PdfColors.white),
                            maxLines: 2),
                      if (libraryEmail.isNotEmpty)
                        pw.Text(libraryEmail,
                            style: const pw.TextStyle(
                                fontSize: 8.5, color: PdfColors.white)),
                    ],
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    pw.Text(title,
                        style: pw.TextStyle(
                            fontSize: 12,
                            color: PdfColors.white,
                            fontWeight: pw.FontWeight.bold)),
                    pw.Text(number,
                        style: pw.TextStyle(
                            fontSize: 8.5,
                            color: PdfColors.white,
                            fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                width: 52,
                height: 58,
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  borderRadius:
                      const pw.BorderRadius.all(pw.Radius.circular(3)),
                  border: pw.Border.all(color: rule, width: 0.6),
                ),
                alignment: pw.Alignment.center,
                child: photo != null
                    ? pw.ClipRRect(
                        horizontalRadius: 3,
                        verticalRadius: 3,
                        child: pw.Image(photo, fit: pw.BoxFit.cover),
                      )
                    : pw.Text(initials(name.isEmpty ? '?' : name),
                        style: pw.TextStyle(
                            fontSize: 14,
                            color: ink,
                            fontWeight: pw.FontWeight.bold)),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(name,
                        style: pw.TextStyle(
                            fontSize: 13,
                            color: ink,
                            fontWeight: pw.FontWeight.bold)),
                    for (final (k, v) in memberLines)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 1),
                        child: pw.Text('$k: $v',
                            style:
                                const pw.TextStyle(fontSize: 8.5, color: soft)),
                      ),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('Date: ${_when(date)}',
                      style: pw.TextStyle(
                          fontSize: 8.5,
                          color: ink,
                          fontWeight: pw.FontWeight.bold)),
                  pw.Text('Mode: ${detailValue('Mode')}',
                      style: const pw.TextStyle(fontSize: 8.5, color: soft)),
                  pw.Text('Status: ${isPaid ? 'Paid' : 'Due'}',
                      style: const pw.TextStyle(fontSize: 8.5, color: soft)),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Row(
            children: [
              planCard('Plan', detailValue('Plan')),
              pw.SizedBox(width: 8),
              planCard('Plan Start', detailValue('Plan Start')),
              pw.SizedBox(width: 8),
              planCard('Expiry Date', detailValue('Expiry')),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Container(
            decoration: pw.BoxDecoration(
              color: accent,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
            ),
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Text('Description',
                      style: pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.white,
                          fontWeight: pw.FontWeight.bold)),
                ),
                pw.Text('Amount',
                    style: pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.white,
                        fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: rule, width: 0.7),
              ),
            ),
            child: pw.Column(
              children: [
                for (final item in items)
                  pw.Row(
                    children: [
                      pw.Expanded(
                        child: pw.Text(item.$1,
                            style:
                                const pw.TextStyle(fontSize: 9.5, color: soft)),
                      ),
                      pw.Text(money(item.$2),
                          style: const pw.TextStyle(
                              fontSize: 9.5,
                              color: ink,
                              fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: accent, width: 0.8),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(7)),
            ),
            padding: const pw.EdgeInsets.fromLTRB(10, 7, 10, 7),
            child: pw.Column(
              children: [
                if (batchCost != null && advanceGiven != null) ...[
                  amountRow('Plan / batch fee (per month)', batchCost!),
                  amountRow('Advance given', advanceGiven!,
                      bold: true, color: green),
                  amountRow('Balance Due', due,
                      color: due > 0.009 ? red : ink),
                ] else ...[
                  amountRow('Total Amount', total),
                  amountRow('Amount Received', paid,
                      color: paid > 0 ? green : ink),
                  amountRow('Balance Due', due,
                      color: due > 0.009 ? red : ink),
                ],
              ],
            ),
          ),
          if (note.trim().isNotEmpty) ...[
            pw.SizedBox(height: 7),
            pw.Text(note, style: const pw.TextStyle(fontSize: 8, color: soft)),
          ],
          pw.Spacer(),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Transform.rotate(
                    angle: -0.02,
                    child: pw.Container(
                      margin: const pw.EdgeInsets.only(bottom: 5),
                      padding: const pw.EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(
                            color: isPaid ? green : red, width: 1.2),
                        borderRadius:
                            const pw.BorderRadius.all(pw.Radius.circular(3)),
                      ),
                      child: pw.Text(isPaid ? 'PAID' : 'DUE',
                          style: pw.TextStyle(
                              fontSize: 12,
                              color: isPaid ? green : red,
                              fontWeight: pw.FontWeight.bold,
                              letterSpacing: 2)),
                    ),
                  ),
                  pw.Text('Thank you for studying with us!',
                      style: const pw.TextStyle(fontSize: 8.5, color: soft)),
                  pw.SizedBox(height: 3),
                  pw.Text(
                      'This is a computer-generated ${title.toLowerCase()}.',
                      style: const pw.TextStyle(fontSize: 7.5, color: soft)),
                ],
              ),
              pw.Spacer(),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (sign != null)
                    pw.Container(
                      width: 130,
                      height: 28,
                      alignment: pw.Alignment.bottomCenter,
                      child: pw.Image(sign, fit: pw.BoxFit.contain),
                    )
                  else
                    pw.SizedBox(height: 28),
                  pw.Container(width: 140, height: 0.6, color: ink),
                  pw.SizedBox(height: 3),
                  pw.Text(
                      signatoryLabel.trim().isEmpty
                          ? 'Authorised Signatory'
                          : signatoryLabel.trim(),
                      style: const pw.TextStyle(fontSize: 8, color: soft)),
                ],
              ),
            ],
          ),
        ],
      ),
    ));
    return doc.save();
  }

  // ---- output -----------------------------------------------------------
  Future<void> share() async =>
      Printing.sharePdf(bytes: await bytes(), filename: fileName);

  /// System print dialog. Returns false when the phone has no print service.
  static Future<bool> printBytes(Uint8List data, String name,
      {PdfPageFormat format = PdfPageFormat.a5}) async {
    final info = await Printing.info();
    if (!info.canPrint) return false;
    await Printing.layoutPdf(
      onLayout: (_) async => data,
      name: name,
      format: format,
      dynamicLayout: false,
    );
    return true;
  }
}
