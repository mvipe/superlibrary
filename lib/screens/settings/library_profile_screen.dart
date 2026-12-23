import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../config/supabase_config.dart';
import '../../data/repo.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/library_logo.dart';

/// The library's own profile: logo, name, owner, contact, address, timings
/// and about. Everything here is printed on receipts and bills, and shown to
/// members in their app. Open it from the drawer (tap the header or
/// "Library Profile") or Dashboard ⋮.
class LibraryProfileScreen extends StatefulWidget {
  const LibraryProfileScreen({super.key});

  @override
  State<LibraryProfileScreen> createState() => _LibraryProfileScreenState();
}

class _LibraryProfileScreenState extends State<LibraryProfileScreen> {
  final _name = TextEditingController();
  final _owner = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _timings = TextEditingController();
  final _about = TextEditingController();
  final _signLabel = TextEditingController();
  bool _signBusy = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _email, _address, _signLabel]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _name, _owner, _email, _address, _timings, _about, _signLabel
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final lib = SupabaseService.instance.library;
    _name.text = lib?.name ?? '';
    _owner.text = lib?.adminName ?? '';
    _email.text = lib?.adminEmail ?? '';
    _address.text = lib?.address ?? '';
    _signLabel.text = lib?.signatoryLabel ?? '';
    if (lib != null && SupabaseConfig.isConfigured) {
      try {
        final row = await Supabase.instance.client
            .from('libraries')
            .select('address, timings, about')
            .eq('id', lib.id)
            .single();
        _address.text = row['address']?.toString() ?? _address.text;
        _timings.text = row['timings']?.toString() ?? '';
        _about.text = row['about']?.toString() ?? '';
      } catch (_) {/* columns missing on very old databases */}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      _toast('Library name cannot be empty');
      return;
    }
    setState(() => _saving = true);
    try {
      await SupabaseService.instance.saveProfile(
        name: _name.text.trim(),
        adminName: _owner.text.trim(),
        adminEmail: _email.text.trim(),
        address: _address.text.trim(),
        timings: _timings.text.trim(),
        about: _about.text.trim(),
        signatoryLabel: _signLabel.text.trim(),
      );
      Repo.revision.value++;
      if (mounted) _toast('Profile saved', ok: true);
    } catch (e) {
      if (mounted) _toast('Could not save: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---- signature -----------------------------------------------------
  Future<void> _pickSignature() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Text(
                  'Sign on plain white paper with a dark pen, then take a '
                  'close, straight photo. Crop it tight around the signature.',
                  style: GoogleFonts.lexend(
                      fontSize: 12.5, color: AppColors.inkSoft)),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Take photo'),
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
    final x = await ImagePicker()
        .pickImage(source: src, imageQuality: 90, maxWidth: 900);
    if (x == null) return;
    setState(() => _signBusy = true);
    try {
      final url =
          await Repo.instance.uploadMedia(File(x.path), folder: 'signature');
      if (url == null) throw Exception('Upload failed');
      await SupabaseService.instance.setSignature(url);
      Repo.revision.value++;
      if (mounted) _toast('Signature saved — it now prints on receipts', ok: true);
    } catch (e) {
      if (mounted) {
        _toast('Could not save the signature. Run supabase_v10_signature.sql first. ($e)');
      }
    } finally {
      if (mounted) setState(() => _signBusy = false);
    }
  }

  Future<void> _removeSignature() async {
    setState(() => _signBusy = true);
    try {
      await SupabaseService.instance.setSignature('');
      Repo.revision.value++;
    } catch (e) {
      if (mounted) _toast('Could not remove: $e');
    } finally {
      if (mounted) setState(() => _signBusy = false);
    }
  }

  Widget _signatureCard() {
    final lib = SupabaseService.instance.library;
    final img = mediaImage(lib?.signatureUrl);
    return PremiumCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Owner signature',
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w700, fontSize: 15)),
          Text('Printed above the signature line on every receipt, invoice '
              'and member bill.',
              style: GoogleFonts.lexend(
                  fontSize: 12, color: AppColors.inkSoft)),
          const SizedBox(height: 12),
          // preview, the way it sits on the receipt
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppColors.rMd),
              border: Border.all(color: AppColors.border),
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: Column(
                children: [
                  SizedBox(
                    width: 160,
                    height: 56,
                    child: _signBusy
                        ? Center(
                            child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.primary)))
                        : img == null
                            ? Center(
                                child: Text('No signature yet',
                                    style: GoogleFonts.lexend(
                                        fontSize: 12,
                                        color: AppColors.inkFaint)))
                            : Image(image: img, fit: BoxFit.contain),
                  ),
                  Container(width: 160, height: 1, color: AppColors.inkFaint),
                  const SizedBox(height: 4),
                  Text(
                      _signLabel.text.trim().isEmpty
                          ? 'Authorised Signatory'
                          : _signLabel.text.trim(),
                      style: GoogleFonts.lexend(
                          fontSize: 11, color: AppColors.inkSoft)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _signBusy ? null : _pickSignature,
                icon: const Icon(Icons.draw_rounded, size: 18),
                label: Text(img == null ? 'Add signature' : 'Change'),
              ),
              if (img != null)
                TextButton(
                  onPressed: _signBusy ? null : _removeSignature,
                  style:
                      TextButton.styleFrom(foregroundColor: AppColors.danger),
                  child: const Text('Remove'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _field('Text under signature', _signLabel,
              icon: Icons.badge_outlined,
              hint: 'Authorised Signatory (e.g. Manager, Owner)'),
        ],
      ),
    );
  }

  void _toast(String m, {bool ok = false}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: ok ? AppColors.success : null, content: Text(m)));

  Widget _field(String label, TextEditingController c,
      {IconData? icon,
      String? hint,
      int lines = 1,
      TextInputType? keyboard,
      bool readOnly = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                  color: AppColors.ink)),
          const SizedBox(height: 7),
          TextField(
            controller: c,
            maxLines: lines,
            readOnly: readOnly,
            keyboardType: keyboard,
            style: GoogleFonts.lexend(fontSize: 14),
            decoration: InputDecoration(
              hintText: hint,
              prefixIcon: icon == null ? null : Icon(icon, size: 20),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lib = SupabaseService.instance.library;
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Library Profile')),
      bottomNavigationBar: _loading
          ? null
          : Container(
              padding: EdgeInsets.fromLTRB(
                  18, 10, 18, MediaQuery.of(context).padding.bottom + 12),
              color: AppColors.card,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Colors.white))
                    : const Text('Save Profile'),
              ),
            ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primary))
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
              children: [
                // ---- preview: how it looks on receipts & bills -------------
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: AppColors.heroGradient),
                    borderRadius: BorderRadius.circular(AppColors.rLg),
                  ),
                  child: Row(
                    children: [
                      LibraryLogo(
                          url: lib?.logoUrl,
                          name: _name.text,
                          size: 58,
                          onDark: true),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                _name.text.isEmpty
                                    ? 'Your Library'
                                    : _name.text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.lexend(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 17)),
                            if (_address.text.isNotEmpty)
                              Text(_address.text,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.lexend(
                                      color: Colors.white
                                          .withValues(alpha: 0.9),
                                      fontSize: 12)),
                            Text(
                                [
                                  if ((lib?.adminPhone ?? '').isNotEmpty)
                                    lib!.adminPhone,
                                  if (_email.text.isNotEmpty) _email.text,
                                ].join('  •  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.lexend(
                                    color:
                                        Colors.white.withValues(alpha: 0.9),
                                    fontSize: 11.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text('Shown on receipts, bills, the Members screen and the member app.',
                    style: GoogleFonts.lexend(
                        fontSize: 11.5, color: AppColors.inkFaint)),
                const SizedBox(height: 18),
                const SectionHeader(title: 'Logo'),
                const SizedBox(height: 12),
                LibraryLogoCard(onChanged: () => setState(() {})),
                const SizedBox(height: 22),
                const SectionHeader(title: 'Details'),
                const SizedBox(height: 12),
                PremiumCard(
                  child: Column(
                    children: [
                      _field('Library name', _name,
                          icon: Icons.storefront_rounded),
                      _field('Owner name', _owner,
                          icon: Icons.person_outline_rounded),
                      _field('Mobile (login number)',
                          TextEditingController(text: lib?.adminPhone ?? ''),
                          icon: Icons.phone_iphone_rounded,
                          readOnly: true),
                      _field('Email', _email,
                          icon: Icons.alternate_email_rounded,
                          keyboard: TextInputType.emailAddress),
                      _field('Address', _address,
                          icon: Icons.place_outlined,
                          hint: 'Street, area, city',
                          lines: 2),
                      _field('Timings', _timings,
                          icon: Icons.schedule_rounded,
                          hint: '6 am – 11 pm, all days'),
                      _field('About (optional)', _about,
                          hint: 'Rules, facilities, anything members should know',
                          lines: 3),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                const SectionHeader(title: 'Signature'),
                const SizedBox(height: 12),
                _signatureCard(),
                const SizedBox(height: 22),
                const SectionHeader(title: 'New students'),
                const SizedBox(height: 12),
                const JoinCodeCard(),
              ],
            ),
    );
  }
}
