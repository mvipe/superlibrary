import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/pdf_service.dart';
import '../theme/app_colors.dart';

/// Builds the PDF with a small loader in front.
Future<Uint8List?> _build(BuildContext context, BillPdf pdf) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(
      child: Card(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4)),
            SizedBox(width: 14),
            Text('Generating PDF…'),
          ]),
        ),
      ),
    ),
  );
  try {
    return await pdf.bytes();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not create PDF: $e')));
    }
    return null;
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

Future<void> viewBillPdf(BuildContext context, BillPdf pdf) async {
  final data = await _build(context, pdf);
  if (data == null || !context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
      builder: (_) => PdfPreviewScreen(bytes: data, pdf: pdf)));
}

Future<void> shareBillPdf(BuildContext context, BillPdf pdf) async {
  final data = await _build(context, pdf);
  if (data == null) return;
  try {
    await Printing.sharePdf(bytes: data, filename: pdf.fileName);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not share: $e')));
    }
  }
}

Future<void> printBillPdf(BuildContext context, BillPdf pdf) async {
  final data = await _build(context, pdf);
  if (data == null || !context.mounted) return;
  var printed = false;
  try {
    printed = await BillPdf.printBytes(data, '${pdf.title} ${pdf.number}',
        format: pdf.format);
  } catch (_) {}
  if (!printed && context.mounted) {
    // No print service on this phone — open the viewer (Share from there).
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
        builder: (_) => PdfPreviewScreen(bytes: data, pdf: pdf)));
  }
}

Future<void> _openWhatsapp(BuildContext context, String phone, String text) async {
  var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length > 10) digits = digits.substring(digits.length - 10);
  final to = '91$digits';
  final uri = Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(text)}');
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
      context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open WhatsApp.')));
  }
}

Future<void> _openSms(BuildContext context, String phone, String text) async {
  var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length > 10) digits = digits.substring(digits.length - 10);
  final uri = Uri.parse('sms:+91$digits?body=${Uri.encodeComponent(text)}');
  if (!await launchUrl(uri) && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Could not open SMS.')));
  }
}

/// SuperCoaching-style action sheet for a receipt / invoice:
/// View · Share PDF · Print · WhatsApp · SMS.
Future<void> showBillActions(
  BuildContext context, {
  required BillPdf pdf,
  required String heading,
  required String subheading,
  String phone = '',
  String message = '',
}) {
  Widget tile(BuildContext c, IconData icon, String label, Color color,
          VoidCallback onTap) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppColors.rMd)),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(label,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600, color: AppColors.ink)),
        trailing:
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkFaint),
        onTap: () {
          Navigator.pop(c);
          onTap();
        },
      );

  final hasPhone = phone.replaceAll(RegExp(r'[^0-9]'), '').length >= 10;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppColors.rMd)),
                  child: Icon(Icons.receipt_long_rounded,
                      color: AppColors.primary, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(heading,
                          style: GoogleFonts.lexend(
                              fontWeight: FontWeight.w700, fontSize: 16)),
                      Text(subheading,
                          style: GoogleFonts.lexend(
                              fontSize: 12.5, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Text(BillPdf.money(pdf.paid > 0 ? pdf.paid : pdf.total),
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                        color: AppColors.success)),
              ],
            ),
            const SizedBox(height: 14),
            tile(c, Icons.visibility_rounded, 'View ${_cap(pdf.title)}',
                AppColors.primary, () => viewBillPdf(context, pdf)),
            tile(c, Icons.picture_as_pdf_rounded, 'Share ${_cap(pdf.title)} PDF',
                AppColors.danger, () => shareBillPdf(context, pdf)),
            tile(c, Icons.print_rounded, 'Print ${_cap(pdf.title)}',
                AppColors.info, () => printBillPdf(context, pdf)),
            if (hasPhone && message.isNotEmpty) ...[
              tile(c, Icons.chat_rounded, 'Send on WhatsApp', AppColors.success,
                  () => _openWhatsapp(context, phone, message)),
              tile(c, Icons.sms_outlined, 'Send SMS', AppColors.warning,
                  () => _openSms(context, phone, message)),
            ],
          ],
        ),
      ),
    ),
  );
}

String _cap(String t) {
  final s = t.toLowerCase();
  return s.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' ');
}

/// In-app PDF viewer with Share and Print buttons.
class PdfPreviewScreen extends StatefulWidget {
  final Uint8List bytes;
  final BillPdf pdf;
  const PdfPreviewScreen({super.key, required this.bytes, required this.pdf});

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  bool _busy = false;

  Future<void> _print() async {
    setState(() => _busy = true);
    try {
      final ok = await BillPdf.printBytes(
          widget.bytes, '${widget.pdf.title} ${widget.pdf.number}',
          format: widget.pdf.format);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'No printer service on this phone. Use Share → your printer app or save as PDF.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Print failed: $e. Use Share instead.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() =>
      Printing.sharePdf(bytes: widget.bytes, filename: widget.pdf.fileName);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: Text('${_cap(widget.pdf.title)} ${widget.pdf.number}'),
        actions: [
          IconButton(
              tooltip: 'Share',
              onPressed: _share,
              icon: const Icon(Icons.share_rounded)),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PdfPreview(
              build: (_) async => widget.bytes,
              useActions: false,
              canChangeOrientation: false,
              canChangePageFormat: false,
              canDebug: false,
              pdfFileName: widget.pdf.fileName,
              maxPageWidth: 640,
              loadingWidget:
                  CircularProgressIndicator(color: AppColors.primary),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _share,
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Share'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _busy ? null : _print,
                      icon: const Icon(Icons.print_rounded,
                          size: 18, color: Colors.white),
                      label: Text(_busy ? 'Printing…' : 'Print'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
