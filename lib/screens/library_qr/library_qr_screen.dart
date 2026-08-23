import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/supabase_config.dart';
import '../../services/location_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// The library's attendance settings: the QR members scan, plus the location
/// and radius that decide where that scan is accepted.
class LibraryQrConfig {
  final String libraryId;
  final String libraryName;
  final String address;
  final String timings;
  final String about;
  final String qrSecret;
  final double? latitude;
  final double? longitude;
  final int geofenceM;

  const LibraryQrConfig({
    required this.libraryId,
    required this.libraryName,
    required this.qrSecret,
    this.address = '',
    this.timings = '',
    this.about = '',
    this.latitude,
    this.longitude,
    this.geofenceM = 150,
  });

  /// What actually goes into the QR image.
  String get payload => 'SLIB1:$libraryId:$qrSecret';

  bool get hasLocation => latitude != null && longitude != null;
}

class LibraryQrScreen extends StatefulWidget {
  const LibraryQrScreen({super.key});

  @override
  State<LibraryQrScreen> createState() => _LibraryQrScreenState();
}

class _LibraryQrScreenState extends State<LibraryQrScreen> {
  late Future<LibraryQrConfig?> _future;
  bool _busy = false;
  bool _exporting = false;
  final GlobalKey _qrKey = GlobalKey();

  bool get _live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<LibraryQrConfig?> _load() async {
    final lib = SupabaseService.instance.library;
    if (lib == null) return null;

    if (!_live) {
      return LibraryQrConfig(
        libraryId: lib.id,
        libraryName: lib.name,
        qrSecret: 'preview-secret',
      );
    }

    final row = await _c
        .from('libraries')
        .select('id, name, address, timings, about, qr_secret, latitude, longitude, geofence_m')
        .eq('id', lib.id)
        .single();

    return LibraryQrConfig(
      libraryId: row['id'].toString(),
      libraryName: row['name']?.toString() ?? lib.name,
      address: row['address']?.toString() ?? '',
      timings: row['timings']?.toString() ?? '',
      about: row['about']?.toString() ?? '',
      qrSecret: row['qr_secret']?.toString() ?? '',
      latitude: (row['latitude'] as num?)?.toDouble(),
      longitude: (row['longitude'] as num?)?.toDouble(),
      geofenceM: (row['geofence_m'] as num?)?.toInt() ?? 150,
    );
  }

  void _reload() => setState(() => _future = _load());

  // ---- actions --------------------------------------------------------
  Future<void> _useCurrentLocation(LibraryQrConfig cfg) async {
    setState(() => _busy = true);
    final loc = await LocationService.instance.current();
    if (!mounted) return;

    if (!loc.ok) {
      setState(() => _busy = false);
      _toast(loc.error ?? 'Could not read your location.', ok: false);
      return;
    }

    if (_live) {
      await _c.from('libraries').update({
        'latitude': loc.position!.latitude,
        'longitude': loc.position!.longitude,
      }).eq('id', cfg.libraryId);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('Library location saved.');
    _reload();
  }

  Future<void> _saveMemberDetails(
      LibraryQrConfig cfg, String address, String timings, String about) async {
    if (_live) {
      await _c.from('libraries').update({
        'address': address.trim(),
        'timings': timings.trim(),
        'about': about.trim(),
      }).eq('id', cfg.libraryId);
    }
    if (!mounted) return;
    _toast('Saved. Members will see this in the app.');
    _reload();
  }

  Future<void> _saveRadius(LibraryQrConfig cfg, int metres) async {
    if (_live) {
      await _c
          .from('libraries')
          .update({'geofence_m': metres}).eq('id', cfg.libraryId);
    }
  }

  Future<void> _clearLocation(LibraryQrConfig cfg) async {
    final yes = await confirmDialog(
      context,
      title: 'Turn off the location check?',
      message: 'Members will then be able to mark attendance from anywhere '
          'they can see the QR code.',
      confirmLabel: 'Turn off',
    );
    if (yes != true) return;
    if (_live) {
      await _c.from('libraries').update({
        'latitude': null,
        'longitude': null,
      }).eq('id', cfg.libraryId);
    }
    if (!mounted) return;
    _reload();
  }

  Future<void> _regenerate(LibraryQrConfig cfg) async {
    final yes = await confirmDialog(
      context,
      title: 'Generate a new QR code?',
      message: 'The printed code at your entrance will stop working and must '
          'be replaced. Do this if someone has copied or shared it.',
      confirmLabel: 'Generate new',
    );
    if (yes != true) return;

    final secret = DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
        DateTime.now().millisecond.toRadixString(36);
    if (_live) {
      await _c
          .from('libraries')
          .update({'qr_secret': secret}).eq('id', cfg.libraryId);
    }
    if (!mounted) return;
    _reload();
    _toast('New QR generated. Print and put it up.');
  }

  /// Renders the whole printable poster — library name, the QR with the
  /// SuperLibrary badge in the middle, and the instructions — to a PNG the
  /// owner can save, send to a printer, or share.
  Future<void> _shareQr(LibraryQrConfig cfg) async {
    setState(() => _exporting = true);
    try {
      final boundary =
          _qrKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;

      final image = await boundary.toImage(pixelRatio: 4);
      final ByteData? data =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;

      final dir = await Directory.systemTemp.createTemp('sl_qr');
      final safe = cfg.libraryName
          .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
          .toLowerCase();
      final file = File('${dir.path}/${safe.isEmpty ? 'library' : safe}'
          '-attendance-qr.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);

      await Share.shareXFiles(
        [XFile(file.path)],
        subject: '${cfg.libraryName} — attendance QR',
        text: 'Print this and put it up at the entrance. Members scan it in '
            'the SuperLibrary app to mark attendance.',
      );
    } catch (_) {
      if (mounted) _toast('Could not create the QR image.', ok: false);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _toast(String msg, {bool ok = true}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: ok ? AppColors.success : AppColors.danger,
    ));
  }

  // ---- ui -------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Library QR Code')),
      body: FutureBuilder<LibraryQrConfig?>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final cfg = snap.data;
          if (cfg == null || cfg.qrSecret.isEmpty) {
            return const EmptyState(
                icon: Icons.qr_code_2_rounded,
                title: 'No QR code yet',
                subtitle:
                    'Run supabase_member_portal.sql in your Supabase project, '
                    'then reopen this screen.');
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 32),
            children: [
              _qrCard(cfg),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Where attendance is accepted'),
              const SizedBox(height: 12),
              _locationCard(cfg),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Shown to members'),
              const SizedBox(height: 12),
              _MemberDetailsCard(
                key: ValueKey('det-${cfg.address}-${cfg.timings}'),
                address: cfg.address,
                timings: cfg.timings,
                about: cfg.about,
                onSave: (a, t, b) => _saveMemberDetails(cfg, a, t, b),
              ),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Security'),
              const SizedBox(height: 12),
              _securityCard(cfg),
            ],
          );
        },
      ),
    );
  }

  Widget _qrCard(LibraryQrConfig cfg) {
    return PremiumCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          RepaintBoundary(
            key: _qrKey,
            child: _poster(cfg),
          ),
          const SizedBox(height: 16),
          _exporting
              ? Center(
                  child: CircularProgressIndicator(color: AppColors.primary))
              : SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _shareQr(cfg),
                    icon: const Icon(Icons.download_rounded,
                        size: 18, color: Colors.white),
                    label: Text('Download / Print',
                        style: GoogleFonts.lexend(
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                ),
          const SizedBox(height: 10),
          Text(
              'Saves as an image. Print it, or send it to a print shop, and '
              'stick it at your entrance.',
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontSize: 11.5, height: 1.4, color: AppColors.inkFaint)),
        ],
      ),
    );
  }

  /// The printable sheet. Everything inside this widget ends up in the PNG,
  /// so it is deliberately self-contained and always on white.
  Widget _poster(LibraryQrConfig cfg) {
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
      child: Column(
        children: [
          Text(cfg.libraryName,
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
          if (cfg.address.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(cfg.address,
                textAlign: TextAlign.center,
                style: GoogleFonts.lexend(
                    fontSize: 12, color: AppColors.inkSoft)),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(30),
            ),
            child: Text('SCAN TO MARK ATTENDANCE',
                style: GoogleFonts.lexend(
                    fontSize: 12,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary)),
          ),
          const SizedBox(height: 18),
          _qrWithBadge(cfg),
          const SizedBox(height: 18),
          _step(1, 'Open SuperLibrary and tick "I am a member"'),
          _step(2, 'Sign in with your Member ID and mobile'),
          _step(3, 'Tap the scan button and point it here'),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: Image.asset('assets/images/superlibrarymark.png',
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Icon(
                        Icons.menu_book_rounded,
                        size: 14,
                        color: AppColors.inkFaint)),
              ),
              const SizedBox(width: 6),
              Text('Powered by SuperLibrary',
                  style: GoogleFonts.lexend(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkFaint)),
            ],
          ),
        ],
      ),
    );
  }

  /// The QR itself, with the SuperLibrary badge sitting in the middle.
  ///
  /// The badge covers a few modules, so the code is generated at the highest
  /// error-correction level — it still scans with the centre obscured.
  Widget _qrWithBadge(LibraryQrConfig cfg) {
    const size = 236.0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppColors.rLg),
        border: Border.all(color: AppColors.border),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          QrImageView(
            data: cfg.payload,
            version: QrVersions.auto,
            size: size,
            gapless: true,
            backgroundColor: Colors.white,
            errorCorrectionLevel: QrErrorCorrectLevel.H,
          ),
          Container(
            width: 58,
            height: 58,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Image.asset(
              'assets/images/superlibrarymark.png',
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Icon(Icons.menu_book_rounded,
                  color: AppColors.primary, size: 26),
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(int n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 19,
            height: 19,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle),
            child: Text('$n',
                style: GoogleFonts.lexend(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(text,
                style: GoogleFonts.lexend(
                    fontSize: 12.5, height: 1.35, color: AppColors.ink)),
          ),
        ],
      ),
    );
  }

  Widget _locationCard(LibraryQrConfig cfg) {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TintedIcon(
                  icon: cfg.hasLocation
                      ? Icons.location_on_rounded
                      : Icons.location_off_rounded,
                  color: cfg.hasLocation
                      ? AppColors.success
                      : AppColors.warning,
                  bg: cfg.hasLocation
                      ? AppColors.successBg
                      : AppColors.warningBg,
                  box: 40,
                  size: 19),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        cfg.hasLocation
                            ? 'Location check is ON'
                            : 'Location check is OFF',
                        style: GoogleFonts.lexend(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(
                        cfg.hasLocation
                            ? 'Members must be within ${cfg.geofenceM} m of the library.'
                            : 'Anyone with a photo of the QR could mark attendance.',
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
              ),
            ],
          ),
          if (cfg.hasLocation) ...[
            const SizedBox(height: 14),
            Text(
                'Saved at ${cfg.latitude!.toStringAsFixed(5)}, '
                '${cfg.longitude!.toStringAsFixed(5)}',
                style: GoogleFonts.lexend(
                    fontSize: 12, color: AppColors.inkFaint)),
            const SizedBox(height: 10),
            _RadiusSlider(
              initial: cfg.geofenceM,
              onSettled: (v) => _saveRadius(cfg, v),
            ),
          ],
          const SizedBox(height: 14),
          if (_busy)
            Center(child: CircularProgressIndicator(color: AppColors.primary))
          else
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _useCurrentLocation(cfg),
                    icon: const Icon(Icons.my_location_rounded,
                        size: 18, color: Colors.white),
                    label: Text(
                        cfg.hasLocation
                            ? 'Update location'
                            : 'Use my current location',
                        style: GoogleFonts.lexend(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontSize: 13.5)),
                  ),
                ),
                if (cfg.hasLocation) ...[
                  const SizedBox(width: 10),
                  IconButton(
                    tooltip: 'Turn off location check',
                    onPressed: () => _clearLocation(cfg),
                    icon: Icon(Icons.location_off_rounded,
                        color: AppColors.danger),
                  ),
                ],
              ],
            ),
          const SizedBox(height: 8),
          Text(
              'Stand inside the library when you tap this — the spot you '
              'save becomes the centre of the allowed area.',
              style: GoogleFonts.lexend(
                  fontSize: 11.5, height: 1.4, color: AppColors.inkFaint)),
        ],
      ),
    );
  }

  Widget _securityCard(LibraryQrConfig cfg) {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      onTap: () => _regenerate(cfg),
      child: Row(
        children: [
          TintedIcon(
              icon: Icons.autorenew_rounded,
              color: AppColors.warning,
              bg: AppColors.warningBg,
              box: 40,
              size: 19),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Generate a new QR code',
                    style: GoogleFonts.lexend(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
                const SizedBox(height: 2),
                Text('Use this if the old code has been copied or shared.',
                    style: GoogleFonts.lexend(
                        fontSize: 12, color: AppColors.inkSoft)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded,
              size: 20, color: AppColors.inkFaint),
        ],
      ),
    );
  }
}

class _RadiusSlider extends StatefulWidget {
  final int initial;
  final ValueChanged<int> onSettled;
  const _RadiusSlider({required this.initial, required this.onSettled});

  @override
  State<_RadiusSlider> createState() => _RadiusSliderState();
}

class _RadiusSliderState extends State<_RadiusSlider> {
  late double _value = widget.initial.toDouble().clamp(50, 1000);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Allowed radius',
                style: GoogleFonts.lexend(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink)),
            const Spacer(),
            Text('${_value.round()} m',
                style: GoogleFonts.lexend(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary)),
          ],
        ),
        Slider(
          value: _value,
          min: 50,
          max: 1000,
          divisions: 19,
          activeColor: AppColors.primary,
          onChanged: (v) => setState(() => _value = v),
          onChangeEnd: (v) => widget.onSettled(v.round()),
        ),
        Text(
            'A smaller radius is stricter. 100–200 m suits most libraries; '
            'raise it if members report being turned away.',
            style: GoogleFonts.lexend(
                fontSize: 11.5, height: 1.4, color: AppColors.inkFaint)),
      ],
    );
  }
}

/// The library details members see: printed on every bill and ID card, and
/// shown on the member's "About the library" page.
class _MemberDetailsCard extends StatefulWidget {
  final String address;
  final String timings;
  final String about;
  final void Function(String address, String timings, String about) onSave;

  const _MemberDetailsCard({
    super.key,
    required this.address,
    required this.timings,
    required this.about,
    required this.onSave,
  });

  @override
  State<_MemberDetailsCard> createState() => _MemberDetailsCardState();
}

class _MemberDetailsCardState extends State<_MemberDetailsCard> {
  late final _address = TextEditingController(text: widget.address);
  late final _timings = TextEditingController(text: widget.timings);
  late final _about = TextEditingController(text: widget.about);

  @override
  void dispose() {
    _address.dispose();
    _timings.dispose();
    _about.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PremiumCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Library details',
              style: GoogleFonts.lexend(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 2),
          Text('Printed on member bills and ID cards, and shown on their '
              '"About the library" page.',
              style: GoogleFonts.lexend(
                  fontSize: 12, height: 1.4, color: AppColors.inkSoft)),
          const SizedBox(height: 14),
          _label('Address'),
          TextField(
            controller: _address,
            maxLines: 2,
            style: GoogleFonts.lexend(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'Street, area, city',
              prefixIcon: Icon(Icons.place_outlined),
            ),
          ),
          const SizedBox(height: 14),
          _label('Timings'),
          TextField(
            controller: _timings,
            style: GoogleFonts.lexend(fontSize: 14),
            decoration: const InputDecoration(
              hintText: '6 am \u2013 11 pm, all days',
              prefixIcon: Icon(Icons.schedule_rounded),
            ),
          ),
          const SizedBox(height: 14),
          _label('About (optional)'),
          TextField(
            controller: _about,
            maxLines: 3,
            style: GoogleFonts.lexend(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'Rules, facilities, anything members should know',
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => widget.onSave(
                  _address.text, _timings.text, _about.text),
              style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12)),
              child: Text('Save details',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Text(text,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: AppColors.ink)),
      );
}
