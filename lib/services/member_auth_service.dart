import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';
import '../data/repo.dart';

/// The result of looking a member up by their ID + mobile, before any OTP is
/// sent. Returned by [MemberAuthService.lookup].
class MemberLookup {
  final String memberId;
  final String memberName;
  final String memberStatus;
  final String libraryId;
  final String libraryName;

  const MemberLookup({
    required this.memberId,
    required this.memberName,
    required this.memberStatus,
    required this.libraryId,
    required this.libraryName,
  });

  factory MemberLookup.fromMap(Map<String, dynamic> m) => MemberLookup(
        memberId: m['member_id']?.toString() ?? '',
        memberName: m['member_name']?.toString() ?? '',
        memberStatus: m['member_status']?.toString() ?? 'active',
        libraryId: m['library_id']?.toString() ?? '',
        libraryName: m['library_name']?.toString() ?? '',
      );
}

/// A new student joining a library with its public join code.
class JoinRequest {
  final String code;
  final String name;
  final String libraryName;
  const JoinRequest(
      {required this.code, required this.name, required this.libraryName});
}

/// One membership held by this phone number. A student who studies at two
/// libraries on SuperLibrary has two of these, and switches between them.
class MemberMembership {
  final String memberId;
  final String memberCode;
  final String memberName;
  final String memberStatus;
  final String libraryId;
  final String libraryName;
  final double dueAmount;
  final DateTime? expiresAt;
  final String plan;

  const MemberMembership({
    required this.memberId,
    required this.libraryId,
    this.memberCode = '',
    this.memberName = '',
    this.memberStatus = 'active',
    this.libraryName = '',
    this.dueAmount = 0,
    this.expiresAt,
    this.plan = '',
  });

  factory MemberMembership.fromMap(Map<String, dynamic> m) => MemberMembership(
        memberId: m['member_id']?.toString() ?? '',
        memberCode: m['member_code']?.toString() ?? '',
        memberName: m['member_name']?.toString() ?? '',
        memberStatus: m['member_status']?.toString() ?? 'active',
        libraryId: m['library_id']?.toString() ?? '',
        libraryName: m['library_name']?.toString() ?? '',
        dueAmount: (m['due_amount'] as num?)?.toDouble() ?? 0,
        expiresAt: m['expires_at'] == null
            ? null
            : DateTime.tryParse(m['expires_at'].toString())?.toLocal(),
        plan: m['plan']?.toString() ?? '',
      );

  MemberSession toSession(String phone) => MemberSession(
        memberId: memberId,
        memberCode: memberCode,
        memberName: memberName,
        libraryId: libraryId,
        libraryName: libraryName,
        phone: phone,
      );
}

/// The membership the app is currently showing.
class MemberSession {
  final String memberId;
  final String memberCode;
  final String memberName;
  final String libraryId;
  final String libraryName;
  final String phone;

  const MemberSession({
    required this.memberId,
    required this.memberCode,
    required this.memberName,
    required this.libraryId,
    required this.libraryName,
    required this.phone,
  });
}

/// Member-side authentication.
///
/// A member signs in with their member ID (the code on their card) plus the
/// mobile the library has on file, verified by the same MSG91 OTP the admin
/// login uses.
///
/// The member's Supabase identity is deliberately separate from the admin
/// one: the admin bridge builds `u<digits>@domain`, the member bridge builds
/// `m<digits>@domain`. So one person can run their own library AND study at
/// another with the same number.
///
/// One phone can hold several memberships. Signing in claims every one of
/// them; the app opens on the one whose member ID was typed, and the rest are
/// available from the switcher.
class MemberAuthService {
  MemberAuthService._();
  static final instance = MemberAuthService._();

  static const _kMemberId = 'member_id';
  static const _kMemberCode = 'member_code';
  static const _kMemberName = 'member_name';
  static const _kLibraryId = 'member_library_id';
  static const _kLibraryName = 'member_library_name';
  static const _kPhone = 'member_phone';

  MemberSession? _session;
  MemberSession? get session => _session;
  bool get isSignedIn => _session != null;

  List<MemberMembership> _memberships = const [];
  List<MemberMembership> get memberships => List.unmodifiable(_memberships);
  bool get hasMultiple => _memberships.length > 1;

  /// Bumped whenever the active membership changes, so every member screen
  /// can rebuild against the new library.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  bool get _live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;

  String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

  String _emailFor(String phone) =>
      'm${_digits(phone)}@${SupabaseConfig.emailDomain}';

  String _passwordFor(String phone) =>
      'SLM_${SupabaseConfig.authSalt}_${_digits(phone)}!7';

  // -------------------------------------------------------------------
  // Step 1 — does this member ID + mobile actually exist?
  // -------------------------------------------------------------------
  Future<MemberLookup?> lookup(String memberCode, String phone) async {
    final code = memberCode.trim();
    if (code.isEmpty) return null;

    if (!_live) {
      final members = await Repo.instance.members();
      final want = _digits(phone);
      for (final m in members) {
        final phoneOk = want.isEmpty ||
            _digits(m.phone).endsWith(want) ||
            want.endsWith(_digits(m.phone));
        if (m.memberCode.toUpperCase() == code.toUpperCase() && phoneOk) {
          return MemberLookup(
            memberId: m.id,
            memberName: m.name,
            memberStatus: m.status.name,
            libraryId: 'preview',
            libraryName: 'Demo Library',
          );
        }
      }
      return null;
    }

    final rows = await _c.rpc('member_lookup', params: {
      'p_code': code,
      'p_phone': phone,
    });
    final list = (rows as List?) ?? const [];
    if (list.isEmpty) return null;
    return MemberLookup.fromMap((list.first as Map).cast<String, dynamic>());
  }

  // -------------------------------------------------------------------
  // New student: which library does this join code belong to?
  // -------------------------------------------------------------------
  /// Returns the library name for [code], or null when no library has it.
  Future<String?> libraryForJoinCode(String code) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty) return null;
    if (!_live) return 'Demo Library';
    final rows =
        await _c.rpc('library_by_join_code', params: {'p_code': c});
    final list = (rows as List?) ?? const [];
    if (list.isEmpty) return null;
    return (list.first as Map)['library_name']?.toString();
  }

  /// The OTP is verified: create the member at that library (or re-use the
  /// one already on this number) and open it.
  Future<MemberSession> selfJoin({
    required String phone,
    required JoinRequest join,
  }) async {
    if (!_live) {
      final s = MemberSession(
        memberId: 'preview-${_digits(phone)}',
        memberCode: 'NEW',
        memberName: join.name,
        libraryId: 'preview',
        libraryName: join.libraryName,
        phone: phone,
      );
      _session = s;
      _memberships = const [];
      await _persist(s);
      revision.value++;
      return s;
    }
    await _bridgeSignIn(phone);
    final res = await _c.rpc('member_self_join', params: {
      'p_code': join.code.trim().toUpperCase(),
      'p_name': join.name.trim(),
      'p_phone': phone,
    });
    final m = (res as Map).cast<String, dynamic>();
    if (m['ok'] != true) {
      throw Exception(m['message'] ?? 'Could not join the library');
    }
    try {
      await _c.rpc('member_claim_all', params: {'p_phone': phone});
    } catch (_) {/* already claimed by member_self_join */}
    await loadMemberships();
    final id = m['member_id']?.toString() ?? '';
    final match = _memberships.where((x) => x.memberId == id);
    final s = match.isNotEmpty
        ? match.first.toSession(phone)
        : MemberSession(
            memberId: id,
            memberCode: m['member_code']?.toString() ?? '',
            memberName: m['member_name']?.toString() ?? join.name,
            libraryId: m['library_id']?.toString() ?? '',
            libraryName: m['library_name']?.toString() ?? join.libraryName,
            phone: phone,
          );
    _session = s;
    await _persist(s);
    revision.value++;
    return s;
  }

  /// MSG91-verified phone → Supabase member session (m<digits>@domain).
  Future<void> _bridgeSignIn(String phone) async {
    final email = _emailFor(phone);
    final password = _passwordFor(phone);
    try {
      await _c.auth.signInWithPassword(email: email, password: password);
    } on AuthException {
      await _c.auth.signUp(email: email, password: password);
      if (_c.auth.currentSession == null) {
        await _c.auth.signInWithPassword(email: email, password: password);
      }
    }
    if (_c.auth.currentSession == null) {
      throw Exception(
          'No Supabase session was created. In Supabase go to '
          'Authentication → Providers → Email and turn OFF "Confirm email", '
          'then try again.');
    }
  }

  // -------------------------------------------------------------------
  // Step 2 — the OTP is verified. Create the session, claim every
  // membership on this phone, and open the one they asked for.
  // -------------------------------------------------------------------
  Future<MemberSession> signInWithVerifiedPhone({
    required String phone,
    required String memberCode,
    required MemberLookup found,
  }) async {
    if (_live) {
      final email = _emailFor(phone);
      final password = _passwordFor(phone);
      try {
        await _c.auth.signInWithPassword(email: email, password: password);
      } on AuthException {
        await _c.auth.signUp(email: email, password: password);
        if (_c.auth.currentSession == null) {
          await _c.auth.signInWithPassword(email: email, password: password);
        }
      }
      if (_c.auth.currentSession == null) {
        throw Exception(
            'No Supabase session was created. In Supabase go to '
            'Authentication → Providers → Email and turn OFF "Confirm email", '
            'then try again.');
      }

      // Bind every membership carrying this (OTP-verified) number to this
      // user, so row-level security recognises them at each library.
      await _c.rpc('member_claim_all', params: {'p_phone': phone});
      await loadMemberships();
    } else {
      // Preview mode: start from a clean list so a previous sign-in in the
      // same run cannot leak into this one.
      _memberships = const [];
    }

    final wanted = memberCode.trim().toUpperCase();
    MemberSession chosen;
    if (_memberships.isEmpty) {
      chosen = MemberSession(
        memberId: found.memberId,
        memberCode: wanted,
        memberName: found.memberName,
        libraryId: found.libraryId,
        libraryName: found.libraryName,
        phone: phone,
      );
    } else {
      final match = _memberships.where(
          (m) => m.memberCode.trim().toUpperCase() == wanted);
      final pick = match.isNotEmpty
          ? match.first
          : _memberships.firstWhere(
              (m) => m.memberId == found.memberId,
              orElse: () => _memberships.first,
            );
      chosen = pick.toSession(phone);
    }

    _session = chosen;
    await _persist(chosen);
    revision.value++;
    return chosen;
  }

  // -------------------------------------------------------------------
  // Memberships
  // -------------------------------------------------------------------
  Future<List<MemberMembership>> loadMemberships() async {
    if (!_live) {
      final s = _session;
      _memberships = s == null
          ? const []
          : [
              MemberMembership(
                memberId: s.memberId,
                memberCode: s.memberCode,
                memberName: s.memberName,
                libraryId: s.libraryId,
                libraryName: s.libraryName,
              )
            ];
      return _memberships;
    }
    try {
      final rows = await _c.rpc('member_memberships');
      _memberships = ((rows as List?) ?? const [])
          .map((e) =>
              MemberMembership.fromMap((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      // Part 5 of the schema not run yet — carry on with the one membership
      // we already know about.
      _memberships = const [];
    }
    return _memberships;
  }

  /// Opens a different library. Everything the member sees is scoped to the
  /// active membership, so the whole portal follows this one call.
  Future<void> switchTo(String memberId) async {
    final match = _memberships.where((m) => m.memberId == memberId);
    if (match.isEmpty) return;
    final s = match.first.toSession(_session?.phone ?? '');
    _session = s;
    await _persist(s);
    revision.value++;
  }

  Future<void> _persist(MemberSession s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMemberId, s.memberId);
    await prefs.setString(_kMemberCode, s.memberCode);
    await prefs.setString(_kMemberName, s.memberName);
    await prefs.setString(_kLibraryId, s.libraryId);
    await prefs.setString(_kLibraryName, s.libraryName);
    await prefs.setString(_kPhone, s.phone);
  }

  /// Restores a previously signed-in member on app start. Returns null when
  /// there is no member session (or the Supabase session has expired).
  Future<MemberSession?> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_kMemberId);
    if (id == null || id.isEmpty) return null;

    // In live mode a stored member is only valid while Supabase still has a
    // session for them — otherwise every query would fail under RLS.
    if (_live && _c.auth.currentSession == null) return null;

    _session = MemberSession(
      memberId: id,
      memberCode: prefs.getString(_kMemberCode) ?? '',
      memberName: prefs.getString(_kMemberName) ?? '',
      libraryId: prefs.getString(_kLibraryId) ?? '',
      libraryName: prefs.getString(_kLibraryName) ?? '',
      phone: prefs.getString(_kPhone) ?? '',
    );

    // Refresh the list so the switcher is right, and re-point at the stored
    // membership if it is still there.
    await loadMemberships();
    final still = _memberships.where((m) => m.memberId == id);
    if (still.isNotEmpty) {
      _session = still.first.toSession(_session!.phone);
      await _persist(_session!);
    }
    return _session;
  }

  Future<void> signOut() async {
    _session = null;
    _memberships = const [];
    final prefs = await SharedPreferences.getInstance();
    for (final k in [
      _kMemberId,
      _kMemberCode,
      _kMemberName,
      _kLibraryId,
      _kLibraryName,
      _kPhone,
    ]) {
      await prefs.remove(k);
    }
    if (_live) await _c.auth.signOut();
    revision.value++;
  }
}
