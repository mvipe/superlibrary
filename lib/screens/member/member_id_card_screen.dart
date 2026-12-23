import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/library_logo.dart';

/// The member's digital library card.
///
/// The QR holds their member code, which is exactly what the library's own
/// scanner already looks for — so a member can be checked in at the desk by
/// showing this screen, with nothing new to install on the library's side.
class MemberIdCardScreen extends StatefulWidget {
  final Member member;
  final LibraryInfo library;
  final MemberSeat seat;

  const MemberIdCardScreen({
    super.key,
    required this.member,
    required this.library,
    required this.seat,
  });

  @override
  State<MemberIdCardScreen> createState() => _MemberIdCardScreenState();
}

class _MemberIdCardScreenState extends State<MemberIdCardScreen> {
  final GlobalKey _cardKey = GlobalKey();
  bool _sharing = false;

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      final boundary = _cardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;

      final image = await boundary.toImage(pixelRatio: 3);
      final ByteData? data =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;

      final dir = await Directory.systemTemp.createTemp('sl_card');
      final file = File('${dir.path}/library-id-card.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);

      await Share.shareXFiles([XFile(file.path)],
          subject: '${widget.member.name} — library ID card');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not create the card image.')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final seat = widget.seat.isEmpty ? (m.seatNo ?? '') : widget.seat.seatNo;

    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('My ID Card')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        children: [
          RepaintBoundary(
            key: _cardKey,
            child: _card(m, seat),
          ),
          const SizedBox(height: 22),
          _sharing
              ? Center(
                  child: CircularProgressIndicator(color: AppColors.primary))
              : ElevatedButton.icon(
                  onPressed: _share,
                  icon: const Icon(Icons.ios_share_rounded,
                      size: 18, color: Colors.white),
                  label: Text('Save / Share card',
                      style: GoogleFonts.lexend(
                          fontWeight: FontWeight.w700, color: Colors.white)),
                ),
          const SizedBox(height: 12),
          Text(
              'Show this card at the desk — the library can scan the code to '
              'pull up your record.',
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontSize: 11.5, height: 1.4, color: AppColors.inkFaint)),
        ],
      ),
    );
  }

  Widget _card(Member m, String seat) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // ---- library banner ------------------------------------------
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: AppColors.heroGradient),
            ),
            child: Row(
              children: [
                // White disc so any logo (or the initials) reads on the banner.
                Container(
                  decoration: const BoxDecoration(
                      color: Colors.white, shape: BoxShape.circle),
                  child: LibraryLogo(
                      url: widget.library.logoUrl,
                      name: widget.library.name,
                      size: 48),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          widget.library.name.isEmpty
                              ? 'Library'
                              : widget.library.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                      if (widget.library.address.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(widget.library.address,
                            style: GoogleFonts.lexend(
                                fontSize: 11.5,
                                color: Colors.white.withValues(alpha: 0.9))),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ---- member ---------------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.border, width: 2),
                  ),
                  child: Avatar(name: m.name, url: m.photoUrl, radius: 34),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.ink)),
                      const SizedBox(height: 4),
                      Text(
                          m.memberCode.isEmpty
                              ? 'Member'
                              : 'ID  ${m.memberCode}',
                          style: GoogleFonts.lexend(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ---- details grid ---------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
            child: Row(
              children: [
                _fact('Plan', m.plan ?? '—'),
                _fact('Shift',
                    widget.seat.shift.isEmpty ? '—' : widget.seat.shift),
                _fact('Seat', seat.isEmpty ? '—' : seat),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
            child: Row(
              children: [
                _fact(
                    'Member since',
                    m.joinedAt == null
                        ? '—'
                        : DateFormat('MMM yyyy').format(m.joinedAt!)),
                _fact(
                    'Valid till',
                    m.expiresAt == null
                        ? '—'
                        : DateFormat('d MMM yyyy').format(m.expiresAt!)),
              ],
            ),
          ),

          const SizedBox(height: 16),
          const Divider(color: AppColors.divider, height: 1),

          // ---- QR --------------------------------------------------------
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: QrImageView(
                    data: m.memberCode.isEmpty ? m.id : m.memberCode,
                    version: QrVersions.auto,
                    size: 86,
                    gapless: true,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Scan at the desk',
                          style: GoogleFonts.lexend(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 3),
                      Text(
                          'This code identifies you to the library staff.',
                          style: GoogleFonts.lexend(
                              fontSize: 11.5,
                              height: 1.35,
                              color: AppColors.inkSoft)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fact(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: GoogleFonts.lexend(
                  fontSize: 10.5, color: AppColors.inkFaint)),
          const SizedBox(height: 2),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.lexend(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
        ],
      ),
    );
  }
}
