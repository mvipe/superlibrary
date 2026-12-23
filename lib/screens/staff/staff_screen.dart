import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/staff_repo.dart';
import '../../models/models.dart';
import '../../models/staff.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// Staff Management — the owner adds staff for any of their branches, picks
/// a role (Manager / Receptionist / Librarian / Custom), fine-tunes the
/// permissions, and can disable or delete them. Staff log in on the normal
/// login screen with their own mobile number + OTP.
class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key});

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  late Future<List<Staff>> _future;
  int _filter = 0; // 0 all, 1 active, 2 disabled

  List<Library> get _branches => SupabaseService.instance.libraries;

  @override
  void initState() {
    super.initState();
    _future = StaffRepo.instance.staff();
  }

  void _reload() => setState(() => _future = StaffRepo.instance.staff());

  Future<void> _edit({Staff? staff}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppColors.rXl))),
      builder: (_) => _StaffForm(existing: staff, branches: _branches),
    );
    if (saved == true) _reload();
  }

  Future<void> _toggle(Staff s) async {
    try {
      await StaffRepo.instance.save(s.copyWith(active: !s.active));
      _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${s.name} ${s.active ? 'disabled — cannot log in' : 'enabled'}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _delete(Staff s) async {
    final ok = await confirmDialog(context,
        title: 'Delete ${s.name}?',
        message: 'They will lose access to the app immediately.');
    if (ok != true) return;
    await StaffRepo.instance.delete(s.id);
    _reload();
  }

  String _branchNames(Staff s) {
    final names = _branches
        .where((b) => s.libraryIds.contains(b.id))
        .map((b) => b.name)
        .toList();
    if (names.isEmpty) return 'No branch';
    if (names.length == _branches.length && _branches.length > 1) {
      return 'All branches';
    }
    return names.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Staff Management'),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: PillButton(
                icon: Icons.person_add_alt_1_rounded,
                label: 'Add Staff',
                onTap: () => _edit()),
          ),
        ],
      ),
      body: FutureBuilder<List<Staff>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          if (snap.hasError) {
            return const EmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Staff table not found',
                subtitle: 'Run supabase_v6_testing_fixes.sql in the Supabase '
                    'SQL editor, then open this screen again.');
          }
          final all = snap.data ?? const <Staff>[];
          final list = switch (_filter) {
            1 => all.where((s) => s.active).toList(),
            2 => all.where((s) => !s.active).toList(),
            _ => all,
          };
          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () async => _reload(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 100),
              children: [
                Row(
                  children: [
                    _stat('${all.length}', 'Total', AppColors.info),
                    const SizedBox(width: 10),
                    _stat('${all.where((s) => s.active).length}', 'Active',
                        AppColors.success),
                    const SizedBox(width: 10),
                    _stat('${_branches.length}', 'Branches',
                        const Color(0xFF7C3AED)),
                  ],
                ),
                const SizedBox(height: 14),
                FilterTabs(
                    tabs: const ['All', 'Active', 'Disabled'],
                    selected: _filter,
                    onChanged: (i) => setState(() => _filter = i)),
                const SizedBox(height: 14),
                if (list.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: EmptyState(
                        icon: Icons.badge_rounded,
                        title: 'No staff yet',
                        subtitle: 'Add your receptionist, librarian or '
                            'manager. They log in with their own mobile '
                            'number and OTP.'),
                  )
                else
                  ...list.map(_tile),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _stat(String v, String label, Color c) => Expanded(
        child: PremiumCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                  width: 26,
                  height: 4,
                  decoration: BoxDecoration(
                      color: c, borderRadius: BorderRadius.circular(4))),
              const SizedBox(height: 8),
              Text(v,
                  style: GoogleFonts.lexend(
                      fontSize: 20, fontWeight: FontWeight.w800)),
              Text(label,
                  style: GoogleFonts.lexend(
                      fontSize: 11.5, color: AppColors.inkSoft)),
            ],
          ),
        ),
      );

  Widget _tile(Staff s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Opacity(
        opacity: s.active ? 1 : 0.55,
        child: PremiumCard(
          padding: const EdgeInsets.all(12),
          onTap: () => _edit(staff: s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Avatar(name: s.name, radius: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.lexend(
                                  fontWeight: FontWeight.w700, fontSize: 15)),
                        ),
                        const SizedBox(width: 6),
                        StatusChip(
                            label: s.role.label,
                            color: AppColors.primary,
                            bg: AppColors.primary.withValues(alpha: 0.1)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text('+91 ${s.phone}',
                        style: GoogleFonts.lexend(
                            fontSize: 12.5, color: AppColors.inkSoft)),
                    const SizedBox(height: 2),
                    Text(_branchNames(s),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                            fontSize: 12, color: AppColors.inkFaint)),
                    const SizedBox(height: 6),
                    Text(
                        '${s.permissions.length} permission(s)  •  '
                        '${!s.active ? 'Disabled' : s.hasLoggedIn ? 'Logged in' : 'Not logged in yet'}',
                        style: GoogleFonts.lexend(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: !s.active
                                ? AppColors.danger
                                : s.hasLoggedIn
                                    ? AppColors.success
                                    : AppColors.warning)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded,
                    size: 20, color: AppColors.inkFaint),
                onSelected: (v) {
                  if (v == 'edit') _edit(staff: s);
                  if (v == 'toggle') _toggle(s);
                  if (v == 'delete') _delete(s);
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(
                      value: 'toggle',
                      child: Text(s.active ? 'Disable login' : 'Enable login')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// Add / edit staff
// =====================================================================
class _StaffForm extends StatefulWidget {
  final Staff? existing;
  final List<Library> branches;
  const _StaffForm({this.existing, required this.branches});

  @override
  State<_StaffForm> createState() => _StaffFormState();
}

class _StaffFormState extends State<_StaffForm> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _phone =
      TextEditingController(text: widget.existing?.phone ?? '');
  late final _email =
      TextEditingController(text: widget.existing?.email ?? '');
  late StaffRole _role = widget.existing?.role ?? StaffRole.receptionist;
  late final Set<String> _perms = {
    ...(widget.existing?.permissions ?? StaffRole.receptionist.defaults)
  };
  late final Set<String> _libs = {
    ...(widget.existing?.libraryIds ??
        [
          if (SupabaseService.instance.libraryId != null)
            SupabaseService.instance.libraryId!
        ])
  };
  late bool _active = widget.existing?.active ?? true;
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _pickRole(StaffRole r) {
    setState(() {
      _role = r;
      if (r != StaffRole.custom) {
        _perms
          ..clear()
          ..addAll(r.defaults);
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    if (name.isEmpty) return _toast('Enter the staff name');
    if (phone.length != 10) return _toast('Enter a 10-digit mobile number');
    final owner = SupabaseService.instance.library?.adminPhone ?? '';
    if (StaffRepo.phone10(owner) == phone) {
      return _toast('That is your own (owner) number.');
    }
    if (_libs.isEmpty) return _toast('Select at least one branch');
    if (_perms.isEmpty) return _toast('Give at least one permission');

    setState(() => _saving = true);
    final s = Staff(
      id: widget.existing?.id ?? '',
      name: name,
      phone: phone,
      email: _email.text.trim(),
      role: _role,
      permissions: StaffModule.all.where(_perms.contains).toList(),
      libraryIds: _libs.toList(),
      active: _active,
    );
    try {
      await StaffRepo.instance.save(s, isNew: _isNew);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.9),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const SizedBox(height: 16),
                Text(_isNew ? 'Add Staff' : 'Edit Staff',
                    style: GoogleFonts.lexend(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink)),
                const SizedBox(height: 16),
                _label('Name'),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Full name'),
                ),
                const SizedBox(height: 12),
                _label('Mobile (used for login OTP)'),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  decoration: const InputDecoration(
                      hintText: '10-digit mobile', prefixText: '+91  '),
                ),
                const SizedBox(height: 12),
                _label('Email (optional)'),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(hintText: 'Email'),
                ),
                const SizedBox(height: 18),
                _label('Role'),
                ...StaffRole.values.map((r) {
                  final sel = r == _role;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppColors.rMd),
                      onTap: () => _pickRole(r),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: sel
                              ? AppColors.primary.withValues(alpha: 0.08)
                              : AppColors.card,
                          borderRadius: BorderRadius.circular(AppColors.rMd),
                          border: Border.all(
                              color:
                                  sel ? AppColors.primary : AppColors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(
                                sel
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_off_rounded,
                                size: 20,
                                color: sel
                                    ? AppColors.primary
                                    : AppColors.inkFaint),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(r.label,
                                      style: GoogleFonts.lexend(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14)),
                                  Text(r.blurb,
                                      style: GoogleFonts.lexend(
                                          fontSize: 11.5,
                                          color: AppColors.inkSoft)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 10),
                _label('Permissions'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: StaffModule.all.map((m) {
                    final on = _perms.contains(m);
                    return FilterChip(
                      label: Text(StaffModule.labelOf(m)),
                      selected: on,
                      onSelected: (v) => setState(() {
                        v ? _perms.add(m) : _perms.remove(m);
                        // Hand-editing the list makes it a custom role.
                        final d = _role.defaults.toSet();
                        if (_role != StaffRole.custom &&
                            !(d.length == _perms.length &&
                                d.containsAll(_perms))) {
                          _role = StaffRole.custom;
                        }
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                _label('Branches'),
                if (widget.branches.isEmpty)
                  Text('No branches yet.',
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkFaint))
                else
                  ...widget.branches.map((b) => CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: _libs.contains(b.id),
                        title: Text(b.name,
                            style: GoogleFonts.lexend(
                                fontWeight: FontWeight.w600, fontSize: 14)),
                        onChanged: (v) => setState(() =>
                            v == true ? _libs.add(b.id) : _libs.remove(b.id)),
                      )),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                  title: Text('Login enabled',
                      style: GoogleFonts.lexend(
                          fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text('Turn off to block this staff member',
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.2, color: Colors.white))
                        : Text(_isNew ? 'Add Staff' : 'Save Changes'),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                    'Staff log in on the normal login screen with this mobile '
                    'number + OTP. They only see the modules ticked above.',
                    style: GoogleFonts.lexend(
                        fontSize: 11.5,
                        height: 1.4,
                        color: AppColors.inkFaint)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: AppColors.ink)),
      );
}
