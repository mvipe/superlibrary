import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/supabase_config.dart';
import '../models/models.dart';
import '../data/staff_repo.dart';
import 'access_control.dart';

enum AuthStage { login, onboarding, ready }

/// Auth + tenant (library) management.
///
/// Real mode: an MSG91-verified phone is bridged to a real Supabase
/// email/password session (deterministic credentials) so RLS works and data
/// persists per phone. Preview mode: state is kept in SharedPreferences so the
/// full login -> onboarding -> app flow is demonstrable with no backend.
class SupabaseService {
  SupabaseService._();
  static final instance = SupabaseService._();

  final List<Library> _libraries = [];
  List<Library> get libraries => List.unmodifiable(_libraries);
  Library? _library;
  Library? get library => _library;
  String? get libraryId => _library?.id;
  String _phone = '';

  static const _curLibKey = 'current_library_id';

  bool get _live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;

  static Future<void> init() async {
    if (!SupabaseConfig.isConfigured) return;
    await Supabase.initialize(
      url: SupabaseConfig.url,
      anonKey: SupabaseConfig.anonKey,
    );
  }

  // ---- deterministic credentials from phone ------------------------------
  String _emailFor(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    return 'u$digits@${SupabaseConfig.emailDomain}';
  }

  String _passwordFor(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    return 'SL_${SupabaseConfig.authSalt}_$digits!7';
  }

  String _genReferralCode() {
    final base =
        DateTime.now().microsecondsSinceEpoch.toRadixString(36).toUpperCase();
    return 'SL${base.substring(base.length - 6)}';
  }

  // ---- startup routing ---------------------------------------------------
  Future<AuthStage> bootstrap() async {
    if (_live) {
      if (_c.auth.currentSession == null) return AuthStage.login;
      await loadLibraries();
      if (_library == null) {
        // A staff member whose branches were all removed cannot onboard a
        // library of their own from a staff login.
        if (AccessControl.instance.isStaff) {
          await signOut();
          return AuthStage.login;
        }
        return AuthStage.onboarding;
      }
      return AuthStage.ready;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('local_signed_in') ?? false)) return AuthStage.login;
    _phone = prefs.getString('local_phone') ?? '';
    await loadLibraries();
    return _library == null ? AuthStage.onboarding : AuthStage.ready;
  }

  // ---- sign in (after MSG91 OTP verified) --------------------------------
  Future<void> signInWithVerifiedPhone(String phone) async {
    _phone = phone;
    if (!_live) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('local_signed_in', true);
      await prefs.setString('local_phone', phone);
      return;
    }
    final email = _emailFor(phone);
    final password = _passwordFor(phone);
    try {
      await _c.auth.signInWithPassword(email: email, password: password);
    } on AuthException {
      // First time for this phone -> create the account, then it is signed in.
      await _c.auth.signUp(email: email, password: password);
      if (_c.auth.currentSession == null) {
        await _c.auth.signInWithPassword(email: email, password: password);
      }
    }
    // A valid session is REQUIRED for RLS (owner_id = auth.uid()). If it is
    // still null, email confirmation is almost certainly ON in Supabase.
    if (_c.auth.currentSession == null) {
      throw Exception('No Supabase session was created. In Supabase go to '
          'Authentication → Providers → Email and turn OFF "Confirm email", '
          'then try again.');
    }
  }

  // ---- libraries (multi-branch tenants) ----------------------------------
  Future<List<Library>> loadLibraries() async {
    _libraries.clear();
    if (_live) {
      // Link this phone to a staff profile first (no-op for owners), so RLS
      // already shows the staff member's branches in the query below.
      final staff = await StaffRepo.instance.claim();
      final uid = _c.auth.currentUser?.id;
      final rows = await _c
          .from('libraries')
          .select()
          .order('created_at', ascending: true);
      final all = (rows as List).cast<Map<String, dynamic>>();
      final owned = all.where((r) => r['owner_id'] == uid).toList();
      if (owned.isNotEmpty || staff == null) {
        // Owner (or a brand-new admin): only their own libraries.
        AccessControl.instance.clear();
        _libraries.addAll(owned.map(Library.fromMap));
      } else {
        AccessControl.instance.setStaff(staff);
        _libraries.addAll(all
            .where((r) => staff.libraryIds.contains(r['id'].toString()))
            .map(Library.fromMap));
      }
    } else {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('local_libraries');
      if (raw != null) {
        final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
        _libraries.addAll(list.map(Library.fromMap));
      }
    }
    await _selectCurrent();
    return _libraries;
  }

  Future<void> _selectCurrent() async {
    if (_libraries.isEmpty) {
      _library = null;
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString(_curLibKey);
    _library = _libraries.firstWhere(
      (l) => l.id == savedId,
      orElse: () => _libraries.first,
    );
  }

  Future<void> switchLibrary(String id) async {
    final match = _libraries.where((l) => l.id == id);
    if (match.isEmpty) return;
    _library = match.first;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_curLibKey, id);
  }

  Future<void> _persistLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'local_libraries',
        jsonEncode(_libraries
            .map((l) => {
                  'id': l.id,
                  'name': l.name,
                  'admin_name': l.adminName,
                  'admin_phone': l.adminPhone,
                  'admin_email': l.adminEmail,
                  'total_seats': l.totalSeats,
                  'razorpay_key_id': l.razorpayKeyId,
                  'logo_url': l.logoUrl,
                })
            .toList()));
  }

  Future<Library> createLibrary({
    required String name,
    required String adminName,
    required String adminEmail,
    int totalSeats = 30,
  }) async {
    final trialSeatCount = totalSeats.clamp(0, 50);
    // New libraries start on a 14-day free trial with a unique referral code.
    final trialEnds = DateTime.now().add(const Duration(days: 14));
    final refCode = _genReferralCode();
    late Library lib;
    if (_live) {
      final row = await _c
          .from('libraries')
          .insert({
            'owner_id': _c.auth.currentUser?.id,
            'name': name,
            'admin_name': adminName,
            'admin_phone': _phone,
            'admin_email': adminEmail,
            'total_seats': trialSeatCount,
            'plan': 'trial',
            'plan_expires_at': trialEnds.toUtc().toIso8601String(),
            'referral_code': refCode,
          })
          .select()
          .single();
      lib = Library.fromMap(row);
    } else {
      lib = Library(
        id: 'local-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        adminName: adminName,
        adminPhone: _phone,
        adminEmail: adminEmail,
        totalSeats: trialSeatCount,
        plan: 'trial',
        planExpiresAt: trialEnds,
        referralCode: refCode,
      );
      _libraries.add(lib);
      await _persistLocal();
    }
    _libraries.removeWhere((l) => l.id == lib.id);
    _libraries.add(lib);
    await switchLibrary(lib.id);
    return lib;
  }

  Future<void> updateLibrary(Library lib) async {
    final capped = lib.copyWith(
      totalSeats: lib.seatLimit == -1
          ? lib.totalSeats
          : lib.totalSeats.clamp(0, lib.seatLimit),
    );
    if (_live) {
      await _c.from('libraries').update(capped.toMap()).eq('id', lib.id);
    }
    final i = _libraries.indexWhere((l) => l.id == capped.id);
    if (i != -1) _libraries[i] = capped;
    if (_library?.id == capped.id) _library = capped;
    if (!_live) await _persistLocal();
  }

  /// Re-reads the current library from the server (after a subscription
  /// payment, the plan is changed by the server, not by the app).
  Future<Library?> refreshLibrary() async {
    final lib = _library;
    if (lib == null || !_live) return lib;
    final row =
        await _c.from('libraries').select().eq('id', lib.id).maybeSingle();
    if (row == null) return lib;
    final fresh = Library.fromMap(row);
    final i = _libraries.indexWhere((l) => l.id == fresh.id);
    if (i != -1) _libraries[i] = fresh;
    _library = fresh;
    return fresh;
  }

  /// Saves the Library Profile (name, owner, email, address, timings,
  /// about) of the current library.
  Future<void> saveProfile({
    required String name,
    required String adminName,
    required String adminEmail,
    required String address,
    required String timings,
    required String about,
    String? signatoryLabel,
  }) async {
    final lib = _library;
    if (lib == null) return;
    if (_live) {
      await _c.from('libraries').update({
        'name': name,
        'admin_name': adminName,
        'admin_email': adminEmail,
        'address': address,
        'timings': timings,
        'about': about,
      }).eq('id', lib.id);
      if (signatoryLabel != null) {
        try {
          await _c
              .from('libraries')
              .update({'signatory_label': signatoryLabel}).eq('id', lib.id);
        } on PostgrestException {
          // signatory_label column missing — supabase_v10 not run yet.
        }
      }
    }
    final next = lib.copyWith(
        name: name,
        adminName: adminName,
        adminEmail: adminEmail,
        address: address,
        timings: timings,
        signatoryLabel: signatoryLabel);
    final i = _libraries.indexWhere((l) => l.id == lib.id);
    if (i != -1) _libraries[i] = next;
    _library = next;
    if (!_live) await _persistLocal();
  }

  /// Saves the library logo / branch photo URL ('' removes it). Defaults to
  /// the current library; Branch Management passes another branch's id.
  Future<void> setLogo(String url, {String? libraryId}) async {
    final lib = libraryId == null
        ? _library
        : _libraries.where((l) => l.id == libraryId).firstOrNull;
    if (lib == null) return;
    if (_live) {
      await _c
          .from('libraries')
          .update({'logo_url': url.isEmpty ? null : url}).eq('id', lib.id);
    }
    _replace(lib.copyWith(logoUrl: url));
    if (!_live) await _persistLocal();
  }

  void _replace(Library next) {
    final i = _libraries.indexWhere((l) => l.id == next.id);
    if (i != -1) _libraries[i] = next;
    if (_library?.id == next.id) _library = next;
  }

  /// Saves the owner's signature image ('' removes it) for the current
  /// library. It prints on every receipt, invoice and member bill.
  Future<void> setSignature(String url) async {
    final lib = _library;
    if (lib == null) return;
    if (_live) {
      await _c
          .from('libraries')
          .update({'signature_url': url.isEmpty ? null : url}).eq('id', lib.id);
    }
    _replace(lib.copyWith(signatureUrl: url));
  }

  /// Saves the owner's own Razorpay Key ID on the current library, so fee
  /// payments go straight into the owner's Razorpay account. Pass '' to
  /// disconnect.
  Future<void> setRazorpayKey(String keyId) async {
    final lib = _library;
    if (lib == null) return;
    final key = keyId.trim();
    if (_live) {
      await _c.from('libraries').update(
          {'razorpay_key_id': key.isEmpty ? null : key}).eq('id', lib.id);
    }
    _replace(lib.copyWith(razorpayKeyId: key));
    if (!_live) await _persistLocal();
  }

  Future<void> deleteLibrary(String id) async {
    if (_live) {
      await _c.from('libraries').delete().eq('id', id);
    }
    _libraries.removeWhere((l) => l.id == id);
    if (!_live) await _persistLocal();
    if (_library?.id == id) {
      _library = _libraries.isEmpty ? null : _libraries.first;
      if (_library != null) await switchLibrary(_library!.id);
    }
  }

  Future<void> signOut() async {
    _library = null;
    _libraries.clear();
    AccessControl.instance.clear();
    if (!_live) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('local_signed_in');
      return;
    }
    await _c.auth.signOut();
  }
}
