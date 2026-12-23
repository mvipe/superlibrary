import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import '../../theme/app_colors.dart';
import '../../models/models.dart';
import '../../data/repo.dart';
import '../scan/scan_screen.dart';
import '../../widgets/common.dart';

Future<bool?> showBookForm(BuildContext context, {Book? existing}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _BookForm(existing: existing),
  );
}

const _accents = [
  Color(0xFFE8622A),
  Color(0xFF2FB6A6),
  Color(0xFF7C3AED),
  Color(0xFFEF4444),
  Color(0xFFF59E0B),
  Color(0xFF3B82F6),
];

class _BookForm extends StatefulWidget {
  final Book? existing;
  const _BookForm({this.existing});

  @override
  State<_BookForm> createState() => _BookFormState();
}

class _BookFormState extends State<_BookForm> {
  late final TextEditingController _title;
  late final TextEditingController _author;
  late final TextEditingController _isbn;
  late String _category;
  List<String> _categories = const ['General'];
  late final TextEditingController _copies;
  late Color _accent;
  bool _saving = false;
  String? _coverUrl;
  bool _uploading = false;

  Future<void> _pickCover(ImageSource source) async {
    final x = await ImagePicker().pickImage(
        source: source, imageQuality: 75, maxWidth: 800);
    if (x == null) return;
    setState(() => _uploading = true);
    try {
      final url =
          await Repo.instance.uploadMedia(File(x.path), folder: 'books');
      if (mounted) setState(() => _coverUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Photo upload failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _chooseCover() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
    if (src != null) await _pickCover(src);
  }

  Widget _coverPicker() {
    final img = mediaImage(_coverUrl);
    return Row(
      children: [
        GestureDetector(
          onTap: _uploading ? null : _chooseCover,
          child: Container(
            width: 72,
            height: 96,
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppColors.rSm),
              border: Border.all(color: AppColors.border),
              image: img == null
                  ? null
                  : DecorationImage(image: img, fit: BoxFit.cover),
            ),
            child: _uploading
                ? Center(
                    child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.primary)))
                : img == null
                    ? Icon(Icons.add_a_photo_rounded,
                        color: AppColors.inkFaint)
                    : null,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Book photo',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                      color: AppColors.ink)),
              Text('Optional — the cover, for easy finding',
                  style: GoogleFonts.lexend(
                      fontSize: 12, color: AppColors.inkSoft)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: _uploading ? null : _chooseCover,
                  icon: const Icon(Icons.upload_rounded, size: 18),
                  label: Text(_coverUrl == null ? 'Add photo' : 'Change'),
                ),
                if (_coverUrl != null)
                  TextButton(
                    onPressed: () => setState(() => _coverUrl = null),
                    style: TextButton.styleFrom(
                        foregroundColor: AppColors.danger),
                    child: const Text('Remove'),
                  ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _author = TextEditingController(text: e?.author ?? '');
    _isbn = TextEditingController(text: e?.isbn ?? '');
    _category = (e?.category ?? '').trim().isEmpty ? 'General' : e!.category;
    Repo.instance.bookCategories().then((c) {
      if (mounted) setState(() => _categories = c);
    });
    _copies = TextEditingController(text: (e?.totalCopies ?? 1).toString());
    _accent = e?.accent ?? _accents.first;
    _coverUrl = e?.coverUrl;
  }

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    _isbn.dispose();
    _copies.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a title')));
      return;
    }
    final copies = int.tryParse(_copies.text.trim()) ?? 1;
    setState(() => _saving = true);
    try {
      if (_isEdit) {
        final old = widget.existing!;
        final delta = copies - old.totalCopies;
        final updated = old.copyWith(
          title: _title.text.trim(),
          author: _author.text.trim(),
          isbn: _isbn.text.trim(),
          category: _category,
          totalCopies: copies,
          availableCopies: (old.availableCopies + delta).clamp(0, copies),
          accent: _accent,
          coverUrl: _coverUrl,
          clearCover: _coverUrl == null,
        );
        await Repo.instance.updateBook(updated);
      } else {
        final b = Repo.instance.newBook(
          title: _title.text.trim(),
          author: _author.text.trim(),
          isbn: _isbn.text.trim(),
          category: _category,
          copies: copies,
          accent: _accent,
          coverUrl: _coverUrl,
        );
        await Repo.instance.addBook(b);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.scaffold,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(4)),
                ),
              ),
              Text(_isEdit ? 'Edit Book' : 'Add Book',
                  style: GoogleFonts.lexend(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 18),
              _coverPicker(),
              const SizedBox(height: 16),
              _field('Title', _title, icon: Icons.menu_book_rounded),
              const SizedBox(height: 12),
              _field('Author', _author, icon: Icons.person_rounded),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _isbnField()),
                  const SizedBox(width: 12),
                  SizedBox(
                      width: 84,
                      child: _field('Stock', _copies,
                          keyboard: TextInputType.number,
                          formatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ])),
                ],
              ),
              const SizedBox(height: 12),
              _categoryField(),
              const SizedBox(height: 16),
              Text('Cover colour',
                  style: GoogleFonts.lexend(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                      color: AppColors.ink)),
              const SizedBox(height: 10),
              Row(
                children: _accents.map((c) {
                  final sel = c.toARGB32() == _accent.toARGB32();
                  return GestureDetector(
                    onTap: () => setState(() => _accent = c),
                    child: Container(
                      width: 36,
                      height: 36,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: c,
                        borderRadius: BorderRadius.circular(AppColors.rMd),
                        border: Border.all(
                            color: sel ? AppColors.ink : Colors.transparent,
                            width: 2),
                      ),
                      child: sel
                          ? const Icon(Icons.check_rounded,
                              color: Colors.white, size: 18)
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Colors.white))
                    : Text(_isEdit ? 'Save Changes' : 'Add Book'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _createKey = '\u0000create';

  Future<void> _pickCategory() async {
    final picked = await showSearchablePicker<String>(
      context,
      title: 'Select category',
      items: [_createKey, ..._categories],
      label: (c) => c == _createKey ? '+ Create Category' : c,
      searchHint: 'Search category',
    );
    if (picked == null) return;
    if (picked == _createKey) {
      await _createCategory();
    } else {
      setState(() => _category = picked);
    }
  }

  Future<void> _createCategory() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppColors.rLg)),
        title: Text('Create Category',
            style: GoogleFonts.lexend(fontWeight: FontWeight.w800)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration:
              const InputDecoration(hintText: 'e.g. UPSC, Fiction, Novels'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(minimumSize: const Size(88, 44)),
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Create')),
        ],
      ),
    );
    ctrl.dispose();
    final n = (name ?? '').trim();
    if (n.isEmpty) return;
    try {
      await Repo.instance.addBookCategory(n);
    } catch (_) {
      // Table missing: the category still works on this book.
    }
    final list = await Repo.instance.bookCategories();
    if (!mounted) return;
    setState(() {
      _categories = list.contains(n) ? list : [...list, n];
      _category = n;
    });
  }

  Widget _categoryField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Category',
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
                color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        PickerField(
          hint: 'Select category',
          value: _category,
          onTap: _pickCategory,
        ),
      ],
    );
  }

  Future<void> _scanIsbn() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScanScreen(title: 'Scan ISBN')),
    );
    if (code != null) setState(() => _isbn.text = code);
  }

  Widget _isbnField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('ISBN',
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
                color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        TextField(
          controller: _isbn,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
            suffixIcon: GestureDetector(
              onTap: _scanIsbn,
              child: Container(
                margin: const EdgeInsets.all(6),
                width: 40,
                decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(AppColors.rSm)),
                child: const Icon(Icons.qr_code_scanner_rounded,
                    color: Colors.white, size: 20),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _field(String label, TextEditingController c,
      {IconData? icon,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
                color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        TextField(
          controller: c,
          keyboardType: keyboard,
          inputFormatters: formatters,
          decoration: InputDecoration(
            prefixIcon: icon != null ? Icon(icon, size: 20) : null,
          ),
        ),
      ],
    );
  }
}
