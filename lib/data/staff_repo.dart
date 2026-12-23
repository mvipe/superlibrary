import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../models/staff.dart';
import 'repo.dart';

/// Staff Management data. Rows belong to the OWNER (owner_id = auth.uid())
/// and cover any of the owner's branches through `library_ids`.
///
/// A staff member logs in on the normal login screen with their own phone +
/// OTP. Right after sign-in the app calls the `staff_claim` RPC, which links
/// that phone to the staff row and returns it — from then on RLS lets them
/// read/write only the branches listed on their row.
class StaffRepo {
  StaffRepo._();
  static final instance = StaffRepo._();

  bool get live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;

  final List<Staff> _local = [];

  static String phone10(String p) {
    final d = p.replaceAll(RegExp(r'[^0-9]'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  Future<List<Staff>> staff() async {
    if (!live) return List.of(_local);
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return const [];
    final rows = await _c
        .from('staff')
        .select()
        .eq('owner_id', uid)
        .order('created_at', ascending: true);
    return (rows as List).map((e) => Staff.fromMap(e)).toList();
  }

  /// Throws a readable [Exception] when the phone is already used.
  Future<void> save(Staff s, {bool isNew = false}) async {
    final p = phone10(s.phone);
    final all = await staff();
    if (all.any((x) => x.id != s.id && phone10(x.phone) == p)) {
      throw Exception('A staff member with mobile $p already exists.');
    }
    final row = s.copyWith(phone: p);
    if (!live) {
      if (isNew) {
        _local.add(Staff(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: row.name,
          phone: row.phone,
          email: row.email,
          role: row.role,
          permissions: row.permissions,
          libraryIds: row.libraryIds,
          active: row.active,
          createdAt: DateTime.now(),
        ));
      } else {
        final i = _local.indexWhere((x) => x.id == s.id);
        if (i != -1) _local[i] = row;
      }
      Repo.revision.value++;
      return;
    }
    if (isNew) {
      await _c.from('staff').insert({
        ...row.toMap(),
        'owner_id': _c.auth.currentUser?.id,
      });
    } else {
      await _c.from('staff').update(row.toMap()).eq('id', s.id);
    }
    Repo.revision.value++;
  }

  Future<void> delete(String id) async {
    if (!live) {
      _local.removeWhere((x) => x.id == id);
    } else {
      await _c.from('staff').delete().eq('id', id);
    }
    Repo.revision.value++;
  }

  /// After an OTP sign-in: is this phone a staff member of some library?
  /// Returns the (active) staff profile, or null for an owner / unknown.
  /// Never throws — if the staff SQL has not been run yet it just returns
  /// null and the app behaves exactly as before.
  Future<Staff?> claim() async {
    if (!live) return null;
    try {
      final res = await _c.rpc('staff_claim');
      if (res is Map && res['id'] != null) {
        final s = Staff.fromMap(res.cast<String, dynamic>());
        return s.active ? s : null;
      }
    } catch (_) {}
    return null;
  }
}
