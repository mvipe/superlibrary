import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../services/member_auth_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/library_logo.dart';
import '../auth_gate.dart';
import 'member_id_card_screen.dart';
import 'member_library_screen.dart';

class _ProfileData {
  final Member? me;
  final LibraryInfo library;
  final MemberAccount account;
  final MemberSeat seat;
  const _ProfileData({
    this.me,
    this.library = const LibraryInfo(),
    this.account = const MemberAccount(),
    this.seat = const MemberSeat(),
  });
}

/// The member's own record, exactly as the library holds it — plus their
/// digital ID card and a direct line to the library.
class MemberProfileScreen extends StatefulWidget {
  const MemberProfileScreen({super.key});

  @override
  State<MemberProfileScreen> createState() => _MemberProfileScreenState();
}

class _MemberProfileScreenState extends State<MemberProfileScreen> {
  late Future<_ProfileData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ProfileData> _load() async {
    final repo = MemberRepo.instance;
    return _ProfileData(
      me: await repo.me(),
      library: await repo.libraryInfo(),
      account: await repo.account(),
      seat: await repo.mySeat(),
    );
  }

  void _reload() => setState(() => _future = _load());

  bool _uploading = false;

  Future<void> _changePhoto() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Take a selfie'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (src == null) return;
    final x = await ImagePicker().pickImage(
        source: src,
        imageQuality: 70,
        maxWidth: 800,
        preferredCameraDevice: CameraDevice.front);
    if (x == null) return;
    setState(() => _uploading = true);
    final res = await MemberRepo.instance.updateMyPhoto(File(x.path));
    if (!mounted) return;
    setState(() => _uploading = false);
    _toast(res.message);
    if (res.ok) {
      MemberAuthService.instance.revision.value++;
      _reload();
    }
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) {
      _toast('Your library has not saved a phone number.');
      return;
    }
    final uri = Uri.parse('tel:$digits');
    if (!await launchUrl(uri)) _toast('Could not start the call.');
  }

  Future<void> _whatsapp(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      _toast('Your library has not saved a WhatsApp number.');
      return;
    }
    final to = digits.length == 10 ? '91$digits' : digits;
    final uri = Uri.parse('https://wa.me/$to');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _toast('Could not open WhatsApp on this phone.');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _signOut() async {
    final yes = await confirmDialog(
      context,
      title: 'Log out?',
      message: 'You will need your Member ID and an OTP to sign in again.',
      confirmLabel: 'Log out',
    );
    if (yes != true) return;
    await MemberAuthService.instance.signOut();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const AuthGate()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => _reload(),
      child: FutureBuilder<_ProfileData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _ProfileData();
          final me = d.me;
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            children: [
              _headerCard(d),
              const SizedBox(height: 18),
              const SectionHeader(title: 'Membership'),
              const SizedBox(height: 12),
              _membershipCard(d),
              if (me != null && _hasPersonal(me)) ...[
                const SizedBox(height: 20),
                const SectionHeader(title: 'Your details'),
                const SizedBox(height: 12),
                _personalCard(me),
              ],
              const SizedBox(height: 20),
              const SectionHeader(title: 'Your library'),
              const SizedBox(height: 12),
              _libraryCard(d.library),
              const SizedBox(height: 20),
              _logoutButton(),
            ],
          );
        },
      ),
    );
  }

  bool _hasPersonal(Member m) =>
      (m.fatherName ?? '').isNotEmpty ||
      (m.address ?? '').isNotEmpty ||
      (m.institute ?? '').isNotEmpty ||
      (m.course ?? '').isNotEmpty ||
      m.email.isNotEmpty ||
      m.dob != null;

  // ---- header ---------------------------------------------------------
  Widget _headerCard(_ProfileData d) {
    final session = MemberAuthService.instance.session;
    final me = d.me;
    final name = me?.name ?? session?.memberName ?? 'Member';
    final code = me?.memberCode ?? session?.memberCode ?? '';

    return PremiumCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: _uploading ? null : _changePhoto,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Avatar(name: name, url: me?.photoUrl, radius: 32),
                    if (_uploading)
                      const Positioned.fill(
                        child: CircleAvatar(
                          backgroundColor: Colors.black38,
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white)),
                        ),
                      ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.camera_alt_rounded,
                            size: 13, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.lexend(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.ink)),
                        ),
                        if (me?.isVip == true) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.workspace_premium_rounded,
                              size: 17, color: AppColors.warning),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(code.isEmpty ? 'Member' : 'Member ID  •  $code',
                        style: GoogleFonts.lexend(
                            fontSize: 12.5, color: AppColors.inkSoft)),
                    const SizedBox(height: 8),
                    if (me != null)
                      StatusChip(
                          label: me.status.label,
                          color: me.status.color,
                          bg: me.status.bg),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: me == null
                  ? null
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MemberIdCardScreen(
                            member: me,
                            library: d.library,
                            seat: d.seat,
                          ),
                        ),
                      ),
              icon: Icon(Icons.badge_rounded,
                  size: 18, color: AppColors.primary),
              label: Text('View my ID card',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                    color: AppColors.primary.withValues(alpha: 0.4)),
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---- membership -----------------------------------------------------
  Widget _membershipCard(_ProfileData d) {
    final me = d.me;
    final seat = d.seat.isEmpty ? (me?.seatNo ?? '') : d.seat.seatNo;
    final money = NumberFormat.currency(
        locale: 'en_IN', symbol: '₹', decimalDigits: 0);

    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              _cell('Plan', me?.plan ?? '—'),
              _cell('Type', d.seat.shift.isEmpty ? '—' : d.seat.shift),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _cell(
                  'Join',
                  me?.joinedAt == null
                      ? '—'
                      : DateFormat('d MMM, yyyy').format(me!.joinedAt!)),
              _cell(
                  'Expiry',
                  me?.expiresAt == null
                      ? '—'
                      : DateFormat('d MMM, yyyy').format(me!.expiresAt!)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _cell('Seat', seat.isEmpty ? '—' : seat),
              _cell('Paid', money.format(d.account.paid)),
              _cell('Due', money.format(d.account.due),
                  color: d.account.due > 0 ? AppColors.danger : null),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cell(String label, String value, {Color? color}) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: GoogleFonts.lexend(
                  fontSize: 11.5, color: AppColors.inkFaint)),
          const SizedBox(height: 3),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.lexend(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color ?? AppColors.ink)),
        ],
      ),
    );
  }

  // ---- personal -------------------------------------------------------
  Widget _personalCard(Member m) {
    final rows = <(String, String)>[
      if ((m.fatherName ?? '').isNotEmpty) ("Father's name", m.fatherName!),
      if (m.dob != null) ('Date of birth', DateFormat('d MMM yyyy').format(m.dob!)),
      if ((m.gender ?? '').isNotEmpty) ('Gender', m.gender!),
      if (m.email.isNotEmpty) ('Email', m.email),
      if (m.phone.isNotEmpty) ('Mobile', displayPhone(m.phone)),
      if ((m.homePhone ?? '').isNotEmpty) ('Alternate phone', m.homePhone!),
      if ((m.address ?? '').isNotEmpty) ('Address', m.address!),
      if ((m.institute ?? '').isNotEmpty) ('Institute', m.institute!),
      if ((m.course ?? '').isNotEmpty) ('Course', m.course!),
      if ((m.uniqueId ?? '').isNotEmpty) ('ID proof', m.uniqueId!),
    ];

    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(color: AppColors.divider, height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 120,
                  child: Text(rows[i].$1,
                      style: GoogleFonts.lexend(
                          fontSize: 12.5, color: AppColors.inkFaint)),
                ),
                Expanded(
                  child: Text(rows[i].$2,
                      style: GoogleFonts.lexend(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---- library --------------------------------------------------------
  Widget _libraryCard(LibraryInfo lib) {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LibraryLogo(
                  url: lib.logoUrl, name: lib.name, size: 46, circle: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(lib.name.isEmpty ? 'Your library' : lib.name,
                        style: GoogleFonts.lexend(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    if (lib.address.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(lib.address,
                          style: GoogleFonts.lexend(
                              fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const MemberLibraryScreen()),
              ),
              icon: Icon(Icons.info_outline_rounded,
                  size: 17, color: AppColors.primary),
              label: Text('About the library',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                    color: AppColors.primary.withValues(alpha: 0.35)),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          if (lib.phone.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _call(lib.phone),
                    icon: const Icon(Icons.call_rounded, size: 17),
                    label: const Text('Call'),
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _whatsapp(lib.phone),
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

  Widget _logoutButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _signOut,
        icon: Icon(Icons.logout_rounded, size: 18, color: AppColors.danger),
        label: Text('Log out',
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w700, color: AppColors.danger)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: AppColors.danger.withValues(alpha: 0.35)),
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
      ),
    );
  }
}
