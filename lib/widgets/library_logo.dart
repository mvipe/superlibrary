import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../data/repo.dart';
import '../services/supabase_service.dart';
import '../theme/app_colors.dart';
import 'common.dart';

/// The library's logo, or its initials on a tinted square when no logo has
/// been uploaded yet.
class LibraryLogo extends StatelessWidget {
  final String? url;
  final String name;
  final double size;
  final bool onDark;

  /// Allow a wide logo to grow up to this width (height stays [size]) so the
  /// whole picture shows. Null = square.
  final double? maxWidth;

  /// Round, like a profile photo — the default everywhere.
  final bool circle;

  const LibraryLogo({
    this.circle = true,
    super.key,
    required this.url,
    required this.name,
    this.size = 44,
    this.onDark = false,
    this.maxWidth,
  });

  String get _initials {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (parts.isEmpty) return 'L';
    return parts.take(2).map((w) => w[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final img = mediaImage(url);
    final radius = BorderRadius.circular(size * 0.22);
    if (circle) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: img != null
              ? Colors.white
              : AppColors.primary.withValues(alpha: 0.1),
          border: Border.all(color: AppColors.border, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: img != null
            ? Image(
                image: img,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _fallback(),
              )
            : _fallback(),
      );
    }
    return Container(
      width: maxWidth == null || img == null ? size : null,
      height: size,
      constraints: maxWidth == null || img == null
          ? null
          : BoxConstraints(minWidth: size, maxWidth: maxWidth!),
      padding: img != null ? EdgeInsets.all(size * 0.06) : null,
      decoration: BoxDecoration(
        // white behind a real photo so the full image shows cleanly
        color: img != null || onDark
            ? Colors.white
            : AppColors.primary.withValues(alpha: 0.1),
        borderRadius: radius,
        border: Border.all(
            color: onDark
                ? Colors.white.withValues(alpha: 0.6)
                : AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: img != null
          ? Image(
              image: img,
              // the full photo / logo, never cropped
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => _fallback(),
            )
          : _fallback(),
    );
  }

  Widget _fallback() => Center(
        child: Text(_initials,
            style: GoogleFonts.lexend(
                color: AppColors.primary,
                fontWeight: FontWeight.w800,
                fontSize: size * 0.36)),
      );
}

/// Owner card: upload / change / remove the library logo. The logo shows on
/// the drawer, receipts, member bills and the member app.
class LibraryLogoCard extends StatefulWidget {
  /// Called after the logo changed (so a parent preview can refresh).
  final VoidCallback? onChanged;

  const LibraryLogoCard({super.key, this.onChanged});

  @override
  State<LibraryLogoCard> createState() => _LibraryLogoCardState();
}

class _LibraryLogoCardState extends State<LibraryLogoCard> {
  bool _busy = false;

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _pick() async {
    final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 600,
        maxHeight: 600);
    if (x == null) return;
    setState(() => _busy = true);
    try {
      final url =
          await Repo.instance.uploadMedia(File(x.path), folder: 'logo');
      if (url == null) throw Exception('Upload failed');
      await SupabaseService.instance.setLogo(url);
      Repo.revision.value++;
      widget.onChanged?.call();
      if (mounted) _toast('Logo updated');
    } catch (e) {
      if (mounted) {
        _toast('Could not save the logo. Run supabase_v7_fixes.sql first. ($e)');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => _busy = true);
    try {
      await SupabaseService.instance.setLogo('');
      Repo.revision.value++;
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) _toast('Could not remove the logo ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = SupabaseService.instance.library;
    return PremiumCard(
      child: Row(
        children: [
          LibraryLogo(url: lib?.logoUrl, name: lib?.name ?? '', size: 64),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Library logo',
                    style: GoogleFonts.lexend(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 2),
                Text('Square image works best. Shown on receipts, bills and the member app.',
                    style: GoogleFonts.lexend(
                        fontSize: 12, color: AppColors.inkSoft)),
                const SizedBox(height: 10),
                if (_busy)
                  SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: AppColors.primary))
                else
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pick,
                        icon: const Icon(Icons.upload_rounded, size: 18),
                        label: Text(lib?.hasLogo == true ? 'Change' : 'Upload'),
                      ),
                      if (lib?.hasLogo == true)
                        TextButton(
                          onPressed: _remove,
                          style: TextButton.styleFrom(
                              foregroundColor: AppColors.danger),
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Owner card: the public join code new students type in the app.
class JoinCodeCard extends StatefulWidget {
  const JoinCodeCard({super.key});

  @override
  State<JoinCodeCard> createState() => _JoinCodeCardState();
}

class _JoinCodeCardState extends State<JoinCodeCard> {
  late Future<String?> _code;

  @override
  void initState() {
    super.initState();
    _code = _load();
  }

  Future<String?> _load() async {
    final cached = SupabaseService.instance.library?.joinCode;
    if ((cached ?? '').isNotEmpty) return cached;
    try {
      return (await SupabaseService.instance.refreshLibrary())?.joinCode;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final libName = SupabaseService.instance.library?.name ?? 'our library';
    return FutureBuilder<String?>(
      future: _code,
      builder: (context, snap) {
        final code = snap.data ?? '';
        return PremiumCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  TintedIcon(
                      icon: Icons.person_add_alt_1_rounded,
                      color: AppColors.primary,
                      bg: AppColors.primary.withValues(alpha: 0.1)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Student join code',
                            style: GoogleFonts.lexend(
                                fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                            'New students enter this in the app (Login → I\'m a member → Join a library), then book & pay for their seat.',
                            style: GoogleFonts.lexend(
                                fontSize: 12, color: AppColors.inkSoft)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (snap.connectionState == ConnectionState.waiting)
                Center(
                    child: CircularProgressIndicator(color: AppColors.primary))
              else if (code.isEmpty)
                Text('Run supabase_v7_fixes.sql to get a join code.',
                    style: GoogleFonts.lexend(
                        fontSize: 12.5, color: AppColors.inkSoft))
              else
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppColors.scaffold,
                          borderRadius: BorderRadius.circular(AppColors.rMd),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(code,
                            style: GoogleFonts.robotoMono(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 4,
                                color: AppColors.ink)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.outlined(
                      tooltip: 'Copy',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: code));
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Join code copied')));
                      },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      tooltip: 'Share',
                      onPressed: () => Share.share(
                          'Join $libName on the SuperLibrary app and book your seat online.\n'
                          'Open the app → I\'m a member → "New student? Join a library" → code: $code'),
                      icon: const Icon(Icons.share_rounded),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
