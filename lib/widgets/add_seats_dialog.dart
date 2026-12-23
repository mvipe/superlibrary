import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/repo.dart';
import '../services/supabase_service.dart';
import '../theme/app_colors.dart';

/// "Add New Seat" — lets the owner add one or many seats at once
/// (e.g. 5 new seats → seats 31–35 appear in Seat Management).
/// Returns the new total seat count, or null if cancelled.
Future<int?> showAddSeatsDialog(BuildContext context) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppColors.rXl))),
    builder: (_) => const _AddSeatsSheet(),
  );
}

class _AddSeatsSheet extends StatefulWidget {
  const _AddSeatsSheet();

  @override
  State<_AddSeatsSheet> createState() => _AddSeatsSheetState();
}

class _AddSeatsSheetState extends State<_AddSeatsSheet> {
  final _count = TextEditingController(text: '1');
  bool _saving = false;

  int get _current =>
      SupabaseService.instance.library?.effectiveTotalSeats ?? 30;
  int get _limit => SupabaseService.instance.library?.seatLimit ?? 50;
  int get _available =>
      _limit == -1 ? 500 : (_limit - _current).clamp(0, _limit);
  int get _n => int.tryParse(_count.text.trim()) ?? 0;

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  void _bumpCount(int by) {
    final max = _limit == -1 ? 500 : _available.clamp(1, 500);
    final next = (_n + by).clamp(1, max);
    setState(() => _count.text = '$next');
  }

  Future<void> _save() async {
    final lib = SupabaseService.instance.library;
    if (lib == null) return;
    if (_n <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter how many seats to add')));
      return;
    }
    if (_limit != -1 && _n > _available) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Only $_available seat${_available == 1 ? '' : 's'} can be added. '
              'Your $_limit-seat plan limit is fixed.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final total =
          _limit == -1 ? _current + _n : (_current + _n).clamp(0, _limit);
      if (total == _current) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_limit == -1
                ? 'Enter how many seats to add'
                : 'Your plan allows a maximum of $_limit seats')));
        setState(() => _saving = false);
        return;
      }
      await SupabaseService.instance
          .updateLibrary(lib.copyWith(totalSeats: total));
      Repo.revision.value++;
      if (!mounted) return;
      Navigator.pop(context, total);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not add seats: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final from = _current + 1;
    final to = _current + (_n <= 0 ? 0 : _n);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 14, 20, MediaQuery.of(context).viewInsets.bottom + 24),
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
          Text('Add New Seats',
              style: GoogleFonts.lexend(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.ink)),
          const SizedBox(height: 4),
          Text('You have $_current seats now.',
              style:
                  GoogleFonts.lexend(fontSize: 13, color: AppColors.inkSoft)),
          if (_limit != -1)
            Text('Your plan allows up to $_limit seats.',
                style:
                    GoogleFonts.lexend(fontSize: 12, color: AppColors.inkSoft)),
          const SizedBox(height: 18),
          Text('How many seats to add?',
              style: GoogleFonts.lexend(
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                  color: AppColors.ink)),
          const SizedBox(height: 8),
          Row(
            children: [
              _stepBtn(Icons.remove_rounded, () => _bumpCount(-1)),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _count,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(3),
                  ],
                  onChanged: (_) => setState(() {}),
                  style: GoogleFonts.lexend(
                      fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              _stepBtn(Icons.add_rounded, () => _bumpCount(1)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [5, 10, 20, 50].map((n) {
              return ActionChip(
                label: Text('+$n'),
                onPressed: () => setState(() => _count.text = '$n'),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          if (_n > 0)
            Text(
                _n == 1
                    ? 'Seat S-$from will be added. Total: ${_current + _n}'
                    : 'Seats S-$from to S-$to will be added. Total: ${_current + _n}',
                style: GoogleFonts.lexend(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary)),
          const SizedBox(height: 20),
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
                  : Text(_n > 1 ? 'Add $_n Seats' : 'Add Seat'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepBtn(IconData icon, VoidCallback onTap) => Material(
        color: AppColors.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppColors.rMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppColors.rMd),
          onTap: onTap,
          child: SizedBox(
            width: 52,
            height: 52,
            child: Icon(icon, color: AppColors.primary),
          ),
        ),
      );
}
