import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/member_repo.dart';
import '../../models/extras.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

class _LibData {
  final LibraryInfo info;
  final List<Floor> floors;
  final MemberSeat seat;
  const _LibData({
    this.info = const LibraryInfo(),
    this.floors = const [],
    this.seat = const MemberSeat(),
  });
}

/// Everything a member might want to know about the library they study at:
/// where it is, when it opens, how to reach it, and which floor their seat
/// is on.
class MemberLibraryScreen extends StatefulWidget {
  const MemberLibraryScreen({super.key});

  @override
  State<MemberLibraryScreen> createState() => _MemberLibraryScreenState();
}

class _MemberLibraryScreenState extends State<MemberLibraryScreen> {
  late Future<_LibData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_LibData> _load() async {
    final repo = MemberRepo.instance;
    return _LibData(
      info: await repo.libraryInfo(),
      floors: await repo.floors(),
      seat: await repo.mySeat(),
    );
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return;
    await launchUrl(Uri.parse('tel:$digits'));
  }

  Future<void> _whatsapp(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return;
    final to = digits.length == 10 ? '91$digits' : digits;
    await launchUrl(Uri.parse('https://wa.me/$to'),
        mode: LaunchMode.externalApplication);
  }

  Future<void> _directions(String address) async {
    final uri = Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('About the library')),
      body: FutureBuilder<_LibData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _LibData();
          final info = d.info;
          final mySeat = d.seat.isEmpty ? '' : d.seat.seatNo;
          Floor? myFloor;
          if (mySeat.isNotEmpty) {
            for (final f in d.floors) {
              if (f.holdsSeat(mySeat)) {
                myFloor = f;
                break;
              }
            }
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
            children: [
              _headerCard(info),
              if (info.about.isNotEmpty) ...[
                const SizedBox(height: 18),
                const SectionHeader(title: 'About'),
                const SizedBox(height: 12),
                PremiumCard(
                  padding: const EdgeInsets.all(16),
                  child: Text(info.about,
                      style: GoogleFonts.lexend(
                          fontSize: 13.5,
                          height: 1.55,
                          color: AppColors.inkSoft)),
                ),
              ],
              if (d.floors.isNotEmpty) ...[
                const SizedBox(height: 20),
                const SectionHeader(title: 'Floors'),
                const SizedBox(height: 12),
                ...d.floors.map((f) => _floorTile(
                    f, myFloor != null && myFloor.id == f.id, mySeat)),
              ],
              const SizedBox(height: 20),
              _contactCard(info),
            ],
          );
        },
      ),
    );
  }

  Widget _headerCard(LibraryInfo info) {
    return PremiumCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: Icons.local_library_rounded,
                  color: AppColors.primary,
                  bg: AppColors.primary.withValues(alpha: 0.10),
                  box: 48,
                  size: 23),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                    info.name.isEmpty ? 'Your library' : info.name,
                    style: GoogleFonts.lexend(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink)),
              ),
            ],
          ),
          if (info.address.isNotEmpty) ...[
            const SizedBox(height: 16),
            _fact(Icons.place_outlined, 'Address', info.address),
          ],
          if (info.timings.isNotEmpty) ...[
            const SizedBox(height: 12),
            _fact(Icons.schedule_rounded, 'Timings', info.timings),
          ],
          if (info.address.isNotEmpty) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _directions(
                    '${info.name} ${info.address}'.trim()),
                icon: const Icon(Icons.directions_rounded, size: 17),
                label: const Text('Get directions'),
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _fact(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.inkFaint),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5, color: AppColors.inkFaint)),
              const SizedBox(height: 2),
              Text(value,
                  style: GoogleFonts.lexend(
                      fontSize: 13.5,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _floorTile(Floor f, bool mine, String mySeat) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            TintedIcon(
                icon: Icons.layers_rounded,
                color: mine ? AppColors.success : AppColors.inkSoft,
                bg: mine ? AppColors.successBg : AppColors.divider,
                box: 38,
                size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.name,
                      style: GoogleFonts.lexend(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      [
                        'Seats ${f.seatFrom}–${f.seatTo}',
                        if (f.shifts.isNotEmpty) f.shifts.join(', '),
                      ].join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
            if (mine)
              StatusChip(
                  label: 'Your seat $mySeat',
                  color: AppColors.success,
                  bg: AppColors.successBg),
          ],
        ),
      ),
    );
  }

  Widget _contactCard(LibraryInfo info) {
    if (info.phone.isEmpty && info.email.isEmpty) {
      return const SizedBox.shrink();
    }
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Get in touch',
              style: GoogleFonts.lexend(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          if (info.email.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(info.email,
                style: GoogleFonts.lexend(
                    fontSize: 13, color: AppColors.inkSoft)),
          ],
          if (info.phone.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _call(info.phone),
                    icon: const Icon(Icons.call_rounded, size: 17),
                    label: const Text('Call'),
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _whatsapp(info.phone),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.chat_rounded,
                        size: 17, color: Colors.white),
                    label: Text('WhatsApp',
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
    );
  }
}
