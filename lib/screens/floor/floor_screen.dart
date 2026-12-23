import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/extras_repo.dart';
import '../../data/repo.dart';
import '../../models/extras.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// Floors / halls, each owning a range of seat numbers, its own capacity and
/// the shifts that run on it — with live occupancy read from the seat
/// allotments you already keep.
class FloorScreen extends StatefulWidget {
  const FloorScreen({super.key});

  @override
  State<FloorScreen> createState() => _FloorScreenState();
}

class _FloorScreenState extends State<FloorScreen> {
  late Future<List<FloorLoad>> _future;

  @override
  void initState() {
    super.initState();
    _future = ExtrasRepo.instance.floorLoads();
  }

  void _reload() =>
      setState(() => _future = ExtrasRepo.instance.floorLoads());

  Future<void> _edit({Floor? floor}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FloorForm(floor: floor),
    );
    if (saved == true) _reload();
  }

  Future<void> _delete(Floor f) async {
    final yes = await confirmDialog(
      context,
      title: 'Delete ${f.name}?',
      message: 'Seats stay exactly as they are — only the floor grouping is '
          'removed.',
    );
    if (yes != true) return;
    await ExtrasRepo.instance.deleteFloor(f.id);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Floor Management'),
        actions: [
          PillButton(
            icon: Icons.add_rounded,
            label: 'Add',
            onTap: () => _edit(),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: FutureBuilder<List<FloorLoad>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final list = snap.data ?? const <FloorLoad>[];
          if (list.isEmpty) {
            return const EmptyState(
                icon: Icons.layers_rounded,
                title: 'No floors yet',
                subtitle:
                    'Add a floor and give it a seat range — say Ground Floor, '
                    'seats 1 to 30 — and occupancy will show up here.');
          }

          final totalSeats =
              list.fold<int>(0, (s, f) => s + f.floor.capacity);
          final totalUsed = list.fold<int>(0, (s, f) => s + f.occupied);

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
            children: [
              _overall(totalSeats, totalUsed),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Floors'),
              const SizedBox(height: 12),
              ...list.map(_floorCard),
            ],
          );
        },
      ),
    );
  }

  Widget _overall(int seats, int used) {
    final free = (seats - used).clamp(0, seats).toInt();
    return Row(
      children: [
        _stat('$seats', 'Total seats', AppColors.info, AppColors.infoBg,
            Icons.event_seat_rounded),
        const SizedBox(width: 10),
        _stat('$used', 'Occupied', AppColors.warning, AppColors.warningBg,
            Icons.groups_rounded),
        const SizedBox(width: 10),
        _stat('$free', 'Free', AppColors.success, AppColors.successBg,
            Icons.chair_alt_rounded),
      ],
    );
  }

  Widget _stat(String value, String label, Color color, Color bg,
      IconData icon) {
    return Expanded(
      child: PremiumCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(AppColors.rSm)),
              child: Icon(icon, color: color, size: 17),
            ),
            const SizedBox(height: 10),
            Text(value,
                style: GoogleFonts.lexend(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: AppColors.ink)),
            Text(label,
                style: GoogleFonts.lexend(
                    fontSize: 11.5, color: AppColors.inkSoft)),
          ],
        ),
      ),
    );
  }

  Widget _floorCard(FloorLoad load) {
    final f = load.floor;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(16),
        onTap: () => _edit(floor: f),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TintedIcon(
                    icon: Icons.layers_rounded,
                    color: load.color,
                    bg: load.color.withValues(alpha: 0.12),
                    box: 42,
                    size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.name,
                          style: GoogleFonts.lexend(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text('Seats ${f.seatFrom}–${f.seatTo}  •  '
                          '${f.capacity} in total',
                          style: GoogleFonts.lexend(
                              fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 20, color: AppColors.danger),
                  onPressed: () => _delete(f),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: load.fill,
                minHeight: 8,
                backgroundColor: AppColors.divider,
                valueColor: AlwaysStoppedAnimation<Color>(load.color),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text('${load.occupied} occupied',
                    style: GoogleFonts.lexend(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: load.color)),
                const Spacer(),
                Text('${load.free} free',
                    style: GoogleFonts.lexend(
                        fontSize: 12, color: AppColors.inkSoft)),
              ],
            ),
            if (f.shifts.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Divider(color: AppColors.divider, height: 1),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: f.shifts.map((s) {
                  final n = load.byShift[s] ?? 0;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.cardAlt,
                      borderRadius: BorderRadius.circular(AppColors.rSm),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Text('$s  •  $n',
                        style: GoogleFonts.lexend(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink)),
                  );
                }).toList(),
              ),
            ],
            if (f.note.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(f.note,
                  style: GoogleFonts.lexend(
                      fontSize: 12, color: AppColors.inkFaint)),
            ],
          ],
        ),
      ),
    );
  }
}

// =====================================================================
// Add / edit a floor
// =====================================================================
class _FloorForm extends StatefulWidget {
  final Floor? floor;
  const _FloorForm({this.floor});

  @override
  State<_FloorForm> createState() => _FloorFormState();
}

class _FloorFormState extends State<_FloorForm> {
  late final _name =
      TextEditingController(text: widget.floor?.name ?? '');
  late final _from = TextEditingController(
      text: (widget.floor?.seatFrom ?? 1).toString());
  late final _to =
      TextEditingController(text: (widget.floor?.seatTo ?? 30).toString());
  late final _note =
      TextEditingController(text: widget.floor?.note ?? '');

  late final Set<String> _shifts = {...(widget.floor?.shifts ?? const <String>[])};
  List<Shift> _available = const [];
  bool _saving = false;

  bool get _isNew => widget.floor == null;

  @override
  void initState() {
    super.initState();
    Repo.instance.shifts().then((v) {
      if (mounted) setState(() => _available = v);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _from.dispose();
    _to.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final from = int.tryParse(_from.text.trim()) ?? 0;
    final to = int.tryParse(_to.text.trim()) ?? 0;

    if (name.isEmpty) return _toast('Give the floor a name.');
    if (from <= 0 || to <= 0) return _toast('Seat numbers must be above zero.');
    if (to < from) return _toast('The last seat cannot be before the first.');

    setState(() => _saving = true);
    final floor = Floor(
      id: widget.floor?.id ?? '',
      name: name,
      seatFrom: from,
      seatTo: to,
      shifts: _shifts.toList(),
      note: _note.text.trim(),
      sortOrder: widget.floor?.sortOrder ?? from,
    );
    try {
      await ExtrasRepo.instance.saveFloor(floor, isNew: _isNew);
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
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                      color: AppColors.border,
                      borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 18),
              Text(_isNew ? 'Add a floor' : 'Edit floor',
                  style: GoogleFonts.lexend(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink)),
              const SizedBox(height: 18),
              _label('Floor name'),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                    hintText: 'Ground Floor / Reading Hall'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('First seat'),
                        TextField(
                          controller: _from,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration: const InputDecoration(hintText: '1'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _label('Last seat'),
                        TextField(
                          controller: _to,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration: const InputDecoration(hintText: '30'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _label('Shifts running on this floor'),
              if (_available.isEmpty)
                Text('No shifts set up yet. Add them under Shift Management.',
                    style: GoogleFonts.lexend(
                        fontSize: 12, color: AppColors.inkFaint))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _available.map((s) {
                    final on = _shifts.contains(s.name);
                    return InkWell(
                      onTap: () => setState(() =>
                          on ? _shifts.remove(s.name) : _shifts.add(s.name)),
                      borderRadius: BorderRadius.circular(AppColors.rSm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: on
                              ? AppColors.primary.withValues(alpha: 0.10)
                              : AppColors.cardAlt,
                          borderRadius: BorderRadius.circular(AppColors.rSm),
                          border: Border.all(
                              color: on
                                  ? AppColors.primary.withValues(alpha: 0.4)
                                  : AppColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                                on
                                    ? Icons.check_circle_rounded
                                    : Icons.circle_outlined,
                                size: 15,
                                color: on
                                    ? AppColors.primary
                                    : AppColors.inkFaint),
                            const SizedBox(width: 7),
                            Text(s.name,
                                style: GoogleFonts.lexend(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: on
                                        ? AppColors.primary
                                        : AppColors.ink)),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 16),
              _label('Note (optional)'),
              TextField(
                controller: _note,
                decoration:
                    const InputDecoration(hintText: 'AC hall, near entrance'),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: _saving
                    ? Center(
                        child: CircularProgressIndicator(
                            color: AppColors.primary))
                    : ElevatedButton(
                        onPressed: _save,
                        child: Text(_isNew ? 'Add floor' : 'Save changes'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: GoogleFonts.lexend(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: AppColors.ink)),
      );
}
