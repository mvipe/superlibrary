import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/extras_repo.dart';
import '../../models/extras.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/slider_banner.dart';

/// Manage Slider — the banner at the top of the dashboard and of every
/// member's home screen.
///
/// Two independent switches: the built-in SuperLibrary slides, and the
/// library's own. Turning both off hides the banner entirely.
class ManageSliderScreen extends StatefulWidget {
  const ManageSliderScreen({super.key});

  @override
  State<ManageSliderScreen> createState() => _ManageSliderScreenState();
}

class _ManageSliderScreenState extends State<ManageSliderScreen> {
  late Future<SliderConfig> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = ExtrasRepo.instance.sliderConfig();
  }

  void _reload() =>
      setState(() => _future = ExtrasRepo.instance.sliderConfig());

  Future<void> _setDefault(bool v) async {
    await ExtrasRepo.instance.setSliderToggles(showDefault: v);
    _reload();
  }

  Future<void> _setCustom(bool v) async {
    await ExtrasRepo.instance.setSliderToggles(showCustom: v);
    _reload();
  }

  Future<void> _addSlide() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddSliderScreen()),
    );
    if (added == true) _reload();
  }

  Future<void> _editSlide(MemberSlide s) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => AddSliderScreen(existing: s)),
    );
    if (saved == true) _reload();
  }

  Future<void> _toggleSlide(MemberSlide s) async {
    setState(() => _busy = true);
    await ExtrasRepo.instance.saveSlide(MemberSlide(
      id: s.id,
      imageUrl: s.imageUrl,
      title: s.title,
      subtitle: s.subtitle,
      linkUrl: s.linkUrl,
      active: !s.active,
      sortOrder: s.sortOrder,
    ));
    if (!mounted) return;
    setState(() => _busy = false);
    _reload();
  }

  Future<void> _deleteSlide(MemberSlide s) async {
    final yes = await confirmDialog(
      context,
      title: 'Remove this slide?',
      message: 'It will disappear from the dashboard and from every '
          'member\'s home screen.',
      confirmLabel: 'Remove',
    );
    if (yes != true) return;
    await ExtrasRepo.instance.deleteSlide(s.id);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Manage Slider')),
      body: FutureBuilder<SliderConfig>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final cfg = snap.data ?? const SliderConfig();

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            children: [
              // ---- live preview -------------------------------------
              Text('Preview',
                  style: GoogleFonts.lexend(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkFaint)),
              const SizedBox(height: 10),
              if (cfg.isEmpty)
                _bothOffNotice()
              else
                SliderBanner(key: ValueKey(cfg.items.length)),
              const SizedBox(height: 22),

              // ---- default slides -----------------------------------
              _sectionToggle(
                label: 'Default Slider',
                value: cfg.showDefault,
                onChanged: _setDefault,
              ),
              const SizedBox(height: 10),
              ...kDefaultSliderItems.map(
                  (i) => _row(item: i, dimmed: !cfg.showDefault)),

              const SizedBox(height: 10),
              const Divider(color: AppColors.border, height: 26),

              // ---- the library's own --------------------------------
              Row(
                children: [
                  Expanded(
                    child: _sectionToggle(
                      label: 'Custom Slider',
                      value: cfg.showCustom,
                      onChanged: _setCustom,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _addSlide,
                    icon: Icon(Icons.add_circle_rounded,
                        size: 20, color: AppColors.primary),
                    label: Text('Add Slider',
                        style: GoogleFonts.lexend(
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_busy)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primary)),
                )
              else if (cfg.custom.isEmpty)
                _emptyCustom()
              else
                ...cfg.custom.map((s) => _row(
                      item: SliderItem.fromSlide(s),
                      dimmed: !cfg.showCustom || !s.active,
                      slide: s,
                    )),
            ],
          );
        },
      ),
    );
  }

  // ---- pieces ---------------------------------------------------------
  Widget _sectionToggle({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          height: 30,
          child: FittedBox(
            fit: BoxFit.fitHeight,
            child: Switch(
              value: value,
              onChanged: onChanged,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(label,
            style: GoogleFonts.lexend(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.ink)),
      ],
    );
  }

  Widget _row({
    required SliderItem item,
    bool dimmed = false,
    MemberSlide? slide,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        opacity: dimmed ? 0.45 : 1,
        child: PremiumCard(
          padding: const EdgeInsets.all(10),
          onTap: slide == null ? null : () => _editSlide(slide),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppColors.rMd),
                child: SizedBox(
                  width: 116,
                  height: 74,
                  child: _thumb(item),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv('Name', item.name),
                    const SizedBox(height: 6),
                    _kv('Heading', item.heading, bold: true, lines: 2),
                  ],
                ),
              ),
              if (slide != null)
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded,
                      size: 20, color: AppColors.inkFaint),
                  onSelected: (v) {
                    if (v == 'edit') _editSlide(slide);
                    if (v == 'toggle') _toggleSlide(slide);
                    if (v == 'delete') _deleteSlide(slide);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(
                        value: 'toggle',
                        child: Text(slide.active ? 'Hide' : 'Show')),
                    const PopupMenuItem(
                        value: 'delete', child: Text('Remove')),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumb(SliderItem item) {
    if (item.isImage) {
      return Image.network(
        item.imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          color: AppColors.divider,
          alignment: Alignment.center,
          child: Icon(Icons.broken_image_rounded,
              size: 20, color: AppColors.inkFaint),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: item.gradient,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(item.icon,
          size: 26, color: Colors.white.withValues(alpha: 0.9)),
    );
  }

  Widget _kv(String key, String value, {bool bold = false, int lines = 1}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 58,
          child: Text('$key:',
              style: GoogleFonts.lexend(
                  fontSize: 11.5, color: AppColors.inkFaint)),
        ),
        Expanded(
          child: Text(value.isEmpty ? '—' : value,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.lexend(
                  fontSize: bold ? 13.5 : 13,
                  height: 1.3,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                  color: AppColors.ink)),
        ),
      ],
    );
  }

  Widget _emptyCustom() {
    return PremiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      child: Column(
        children: [
          Icon(Icons.add_photo_alternate_rounded,
              size: 30, color: AppColors.inkFaint),
          const SizedBox(height: 10),
          Text('No slides of your own yet',
              style: GoogleFonts.lexend(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 4),
          Text(
              'Add one to put your own photo and message on the dashboard '
              'and on every member\'s home screen.',
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontSize: 12.5, height: 1.4, color: AppColors.inkSoft)),
        ],
      ),
    );
  }

  Widget _bothOffNotice() {
    return PremiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Row(
        children: [
          Icon(Icons.visibility_off_rounded,
              size: 20, color: AppColors.inkFaint),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
                'Both sliders are off, so no banner is shown anywhere.',
                style: GoogleFonts.lexend(
                    fontSize: 13, color: AppColors.inkSoft)),
          ),
        ],
      ),
    );
  }
}

// =====================================================================
// Add / edit one slide
// =====================================================================
class AddSliderScreen extends StatefulWidget {
  final MemberSlide? existing;
  const AddSliderScreen({super.key, this.existing});

  @override
  State<AddSliderScreen> createState() => _AddSliderScreenState();
}

class _AddSliderScreenState extends State<AddSliderScreen> {
  late final _name = TextEditingController(text: widget.existing?.title ?? '');
  late final _heading =
      TextEditingController(text: widget.existing?.subtitle ?? '');

  File? _picked;
  late final String _imageUrl = widget.existing?.imageUrl ?? '';
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void dispose() {
    _name.dispose();
    _heading.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final x = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (x == null) return;
    setState(() => _picked = File(x.path));
  }

  Future<void> _submit() async {
    if (_picked == null && _imageUrl.isEmpty) {
      return _toast('Choose an image for the slide.');
    }

    setState(() => _saving = true);
    try {
      var url = _imageUrl;
      if (_picked != null) {
        final uploaded = await ExtrasRepo.instance.uploadSlideImage(_picked!);
        if (uploaded == null || uploaded.isEmpty) {
          if (!mounted) return;
          setState(() => _saving = false);
          _toast('Could not upload that image. Try a smaller one.');
          return;
        }
        url = uploaded;
      }

      final slide = MemberSlide(
        id: widget.existing?.id ?? '',
        imageUrl: url,
        title: _name.text.trim(),
        subtitle: _heading.text.trim(),
        linkUrl: widget.existing?.linkUrl ?? '',
        active: widget.existing?.active ?? true,
        sortOrder: widget.existing?.sortOrder ?? 0,
      );
      await ExtrasRepo.instance.saveSlide(slide, isNew: _isNew);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast('Could not save: $e');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: Text(_isNew ? 'Add Slider' : 'Edit Slider')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 28),
        children: [
          _imagePicker(),
          const SizedBox(height: 26),
          _field(controller: _name, hint: 'Name (Optional)'),
          const SizedBox(height: 14),
          _field(
              controller: _heading, hint: 'Heading (Optional)', maxLines: 2),
          const SizedBox(height: 30),
          _saving
              ? Center(
                  child: CircularProgressIndicator(color: AppColors.primary))
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 30),
                  child: ElevatedButton(
                    onPressed: _submit,
                    style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 15)),
                    child: Text('Submit',
                        style: GoogleFonts.lexend(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                  ),
                ),
          const SizedBox(height: 18),
          Text(
              'The name shows large on the banner, the heading just below it. '
              'A wide photo (about 16:7) looks best.',
              textAlign: TextAlign.center,
              style: GoogleFonts.lexend(
                  fontSize: 11.5, height: 1.45, color: AppColors.inkFaint)),
        ],
      ),
    );
  }

  /// Wide (16:7) banner-shaped picker — the same shape the slide is shown
  /// in on the dashboard, so what you pick is what you get.
  Widget _imagePicker() {
    final hasImage = _picked != null || _imageUrl.isNotEmpty;
    return AspectRatio(
      aspectRatio: 16 / 7,
      child: Stack(
        children: [
          Positioned.fill(
            child: Material(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppColors.rLg),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _pick,
                child: hasImage ? _preview() : _placeholder(),
              ),
            ),
          ),
          Positioned(
            right: 10,
            bottom: 10,
            child: InkWell(
              onTap: _pick,
              customBorder: const CircleBorder(),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                ),
                child: const Icon(Icons.photo_camera_rounded,
                    color: Colors.white, size: 20),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _preview() {
    if (_picked != null) {
      return Image.file(_picked!,
          fit: BoxFit.cover, width: double.infinity, height: double.infinity);
    }
    if (_imageUrl.isNotEmpty) {
      return Image.network(_imageUrl,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (_, __, ___) => _placeholder());
    }
    return _placeholder();
  }

  Widget _placeholder() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_photo_alternate_rounded,
                size: 46, color: AppColors.primary.withValues(alpha: 0.5)),
            const SizedBox(height: 6),
            Text('Tap to choose a wide photo',
                style: GoogleFonts.lexend(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary.withValues(alpha: 0.7))),
          ],
        ),
      );

  Widget _field({
    required TextEditingController controller,
    required String hint,
    int maxLines = 1,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      textCapitalization: TextCapitalization.words,
      style: GoogleFonts.lexend(fontSize: 15, fontWeight: FontWeight.w600),
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: AppColors.card,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      ),
    );
  }
}
