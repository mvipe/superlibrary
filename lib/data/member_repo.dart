import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../models/extras.dart';
import '../models/models.dart';
import '../services/member_auth_service.dart';
import 'repo.dart';

/// Outcome of a member scanning the library's attendance QR.
class CheckInResult {
  final bool ok;
  final String code; // marked | already | too_far | bad_qr | no_location | ...
  final String message;
  final int distanceM;
  final DateTime? markedAt;

  const CheckInResult({
    required this.ok,
    required this.code,
    required this.message,
    this.distanceM = 0,
    this.markedAt,
  });

  factory CheckInResult.fromMap(Map<String, dynamic> m) => CheckInResult(
        ok: m['ok'] == true,
        code: m['code']?.toString() ?? '',
        message: m['message']?.toString() ?? '',
        distanceM: (m['distance_m'] as num?)?.round() ?? 0,
        markedAt: m['marked_at'] == null
            ? null
            : DateTime.tryParse(m['marked_at'].toString()),
      );
}

/// The member's money at a glance, totalled on the server.
class MemberAccount {
  final double paid;
  final double pending;
  final double fines;
  final double due;
  final int invoiceCount;

  const MemberAccount({
    this.paid = 0,
    this.pending = 0,
    this.fines = 0,
    this.due = 0,
    this.invoiceCount = 0,
  });

  double get billed => paid + pending;

  factory MemberAccount.fromMap(Map<String, dynamic> m) => MemberAccount(
        paid: (m['paid'] as num?)?.toDouble() ?? 0,
        pending: (m['pending'] as num?)?.toDouble() ?? 0,
        fines: (m['fines'] as num?)?.toDouble() ?? 0,
        due: (m['due'] as num?)?.toDouble() ?? 0,
        invoiceCount: (m['invoice_count'] as num?)?.toInt() ?? 0,
      );
}

/// The library's own details, as they appear on the member's bill.
class LibraryInfo {
  final String name;
  final String address;
  final String email;
  final String phone;
  final String timings;
  final String about;

  const LibraryInfo({
    this.name = '',
    this.address = '',
    this.email = '',
    this.phone = '',
    this.timings = '',
    this.about = '',
  });

  bool get hasDetails =>
      address.isNotEmpty ||
      timings.isNotEmpty ||
      about.isNotEmpty ||
      phone.isNotEmpty ||
      email.isNotEmpty;
}

/// Where the member sits: seat number and the shift it is held for.
class MemberSeat {
  final String seatNo;
  final String shift;
  const MemberSeat({this.seatNo = '', this.shift = ''});

  bool get isEmpty => seatNo.isEmpty;
}

/// Everything the member portal reads. Every query is scoped to the signed-in
/// member — and enforced again by row-level security on the server, so a
/// patched app still cannot read anyone else's rows.
class MemberRepo {
  MemberRepo._();
  static final MemberRepo instance = MemberRepo._();

  bool get live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;
  MemberSession? get _s => MemberAuthService.instance.session;

  /// Which membership every server call is made for. A student who studies
  /// at two libraries has one of these per library; the app always names the
  /// one they are currently viewing.
  String? get _mid => _s?.memberId;

  // -------------------------------------------------------------------
  // Attendance
  // -------------------------------------------------------------------
  Future<List<AttendanceEntry>> myAttendance({int days = 90}) async {
    final me = _s;
    if (me == null) return const [];
    if (!live) {
      final all = await Repo.instance.attendance();
      return all.where((a) => a.memberId == me.memberId).toList();
    }
    final since = DateTime.now().subtract(Duration(days: days));
    final rows = await _c
        .from('attendance')
        .select()
        .eq('member_id', me.memberId)
        .gte('marked_at', since.toIso8601String())
        .order('marked_at', ascending: false);
    return (rows as List).map((e) => AttendanceEntry.fromMap(e)).toList();
  }

  /// Today's check-in for this member, if there is one.
  Future<AttendanceEntry?> today() async {
    final list = await myAttendance(days: 2);
    final now = DateTime.now();
    for (final a in list) {
      if (a.markedAt.year == now.year &&
          a.markedAt.month == now.month &&
          a.markedAt.day == now.day) {
        return a;
      }
    }
    return null;
  }

  /// Number of days present in the current calendar month.
  Future<int> presentDaysThisMonth() async {
    final list = await myAttendance(days: 40);
    final now = DateTime.now();
    final days = <int>{};
    for (final a in list) {
      if (a.markedAt.year == now.year && a.markedAt.month == now.month) {
        days.add(a.markedAt.day);
      }
    }
    return days.length;
  }

  /// Scans done. The QR text and the phone's coordinates go to the server,
  /// which re-checks both before writing anything.
  Future<CheckInResult> checkIn(String qr, {double? lat, double? lng}) async {
    if (!live) {
      // Preview mode: accept any SuperLibrary-shaped QR.
      if (!qr.startsWith('SLIB1:')) {
        return const CheckInResult(
            ok: false,
            code: 'bad_qr',
            message: 'That is not a SuperLibrary attendance QR code.');
      }
      final members = await Repo.instance.members();
      final me = members.where((m) => m.id == _s?.memberId);
      if (me.isNotEmpty) {
        await Repo.instance.markAttendance(me.first, AttendanceState.present);
      }
      return CheckInResult(
          ok: true,
          code: 'marked',
          message: 'Attendance marked. Have a good session!',
          markedAt: DateTime.now());
    }

    final res = await _c.rpc('member_check_in', params: {
      'p_qr': qr,
      'p_lat': lat,
      'p_lng': lng,
      'p_member_id': _mid,
    });
    if (res is Map) {
      return CheckInResult.fromMap(res.cast<String, dynamic>());
    }
    return const CheckInResult(
        ok: false, code: 'error', message: 'Could not mark attendance.');
  }

  Future<CheckInResult> checkOut() async {
    if (!live) {
      final t = await today();
      if (t != null) {
        await Repo.instance
            .updateAttendanceState(t.id, AttendanceState.absent);
      }
      return const CheckInResult(
          ok: true, code: 'out', message: 'Checked out. See you next time!');
    }
    final res = await _c.rpc('member_check_out', params: {'p_member_id': _mid});
    if (res is Map) return CheckInResult.fromMap(res.cast<String, dynamic>());
    return const CheckInResult(
        ok: false, code: 'error', message: 'Could not check out.');
  }

  // -------------------------------------------------------------------
  // Transactions (books issued / returned)
  // -------------------------------------------------------------------
  Future<List<Transaction>> myTransactions() async {
    final me = _s;
    if (me == null) return const [];
    if (!live) {
      final all = await Repo.instance.allTransactions();
      return all.where((t) => t.memberId == me.memberId).toList();
    }
    final rows = await _c
        .from('transactions')
        .select()
        .eq('member_id', me.memberId)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Transaction.fromMap(e)).toList();
  }

  /// Books still with the member: an issue with no later matching return.
  Future<List<Transaction>> myOpenLoans() async {
    final txns = await myTransactions();
    final returned = <String>{};
    final open = <Transaction>[];
    // Walk newest -> oldest so a return cancels the issue before it.
    for (final t in txns) {
      final key = t.bookId ?? t.bookTitle;
      if (t.isReturn) {
        returned.add(key);
      } else if (returned.contains(key)) {
        returned.remove(key);
      } else {
        open.add(t);
      }
    }
    return open;
  }

  // -------------------------------------------------------------------
  // Payments + invoices
  // -------------------------------------------------------------------
  Future<List<Payment>> myPayments() async {
    final me = _s;
    if (me == null) return const [];
    if (!live) {
      final all = await Repo.instance.payments();
      return all.where((p) => p.memberId == me.memberId).toList();
    }
    final rows = await _c
        .from('payments')
        .select()
        .eq('member_id', me.memberId)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Payment.fromMap(e)).toList();
  }

  Future<List<Invoice>> myInvoices() async {
    final me = _s;
    if (me == null) return const [];
    if (!live) return Repo.instance.invoices();
    // RLS already limits this to the member's own invoices (by member_id, or
    // by a phone match for invoices raised before the member portal existed).
    final rows =
        await _c.from('invoices').select().order('date', ascending: false);
    return (rows as List).map((e) => Invoice.fromMap(e)).toList();
  }

  /// The member's own row — for the profile header, plan and expiry.
  Future<Member?> me() async {
    final me = _s;
    if (me == null) return null;
    if (!live) {
      final all = await Repo.instance.members();
      final hit = all.where((m) => m.id == me.memberId);
      return hit.isEmpty ? null : hit.first;
    }
    final rows =
        await _c.from('members').select().eq('id', me.memberId).limit(1);
    final list = (rows as List);
    if (list.isEmpty) return null;
    return Member.fromMap((list.first as Map).cast<String, dynamic>());
  }

  // -------------------------------------------------------------------
  // Account summary, library details, seat
  // -------------------------------------------------------------------
  Future<MemberAccount> account() async {
    final me = _s;
    if (me == null) return const MemberAccount();

    if (!live) {
      final pays = await myPayments();
      double paid = 0, pending = 0, fines = 0;
      for (final p in pays) {
        if (p.status == PaymentStatus.paid) {
          paid += p.amount;
        } else {
          pending += p.amount;
        }
        if (p.type == PaymentType.fine) fines += p.amount;
      }
      final m = await this.me();
      return MemberAccount(
        paid: paid,
        pending: pending,
        fines: fines,
        due: m?.dueAmount ?? 0,
        invoiceCount: (await myInvoices()).length,
      );
    }

    final res =
        await _c.rpc('member_account_summary', params: {'p_member_id': _mid});
    if (res is Map && res['ok'] == true) {
      return MemberAccount.fromMap(res.cast<String, dynamic>());
    }
    return const MemberAccount();
  }

  Future<LibraryInfo> libraryInfo() async {
    final me = _s;
    if (me == null) return const LibraryInfo();
    if (!live) return LibraryInfo(name: me.libraryName);

    try {
      final row = await _c
          .from('libraries')
          .select('name, address, admin_email, admin_phone, timings, about')
          .eq('id', me.libraryId)
          .single();
      return LibraryInfo(
        name: row['name']?.toString() ?? me.libraryName,
        address: row['address']?.toString() ?? '',
        email: row['admin_email']?.toString() ?? '',
        phone: row['admin_phone']?.toString() ?? '',
        timings: row['timings']?.toString() ?? '',
        about: row['about']?.toString() ?? '',
      );
    } catch (_) {
      return LibraryInfo(name: me.libraryName);
    }
  }

  Future<MemberSeat> mySeat() async {
    final me = _s;
    if (me == null) return const MemberSeat();

    if (live) {
      try {
        final rows = await _c
            .from('seat_allotments')
            .select('seat_no, shift')
            .eq('member_id', me.memberId)
            .limit(1);
        final list = (rows as List);
        if (list.isNotEmpty) {
          final r = (list.first as Map).cast<String, dynamic>();
          return MemberSeat(
            seatNo: r['seat_no']?.toString() ?? '',
            shift: r['shift']?.toString() ?? '',
          );
        }
      } catch (_) {
        // fall through to the member's own seat_no
      }
    }

    final m = await this.me();
    return MemberSeat(seatNo: m?.seatNo ?? '');
  }

  // -------------------------------------------------------------------
  // Slides shown on the member's home screen
  // -------------------------------------------------------------------
  Future<List<MemberSlide>> slides() async {
    final me = _s;
    if (me == null || !live) return const [];
    try {
      final rows = await _c
          .from('member_slides')
          .select()
          .eq('library_id', me.libraryId)
          .eq('active', true)
          .order('sort_order', ascending: true);
      return (rows as List).map((e) => MemberSlide.fromMap(e)).toList();
    } catch (_) {
      // The slides table may not exist yet — the home screen just skips them.
      return const [];
    }
  }

  /// The floors of the member's library, so they can see which one their
  /// seat is on.
  Future<List<Floor>> floors() async {
    final me = _s;
    if (me == null || !live) return const [];
    try {
      final rows = await _c
          .from('floors')
          .select()
          .eq('library_id', me.libraryId)
          .order('sort_order', ascending: true);
      return (rows as List).map((e) => Floor.fromMap(e)).toList();
    } catch (_) {
      return const [];
    }
  }

  /// What the member's home banner should show — the library's own slides,
  /// the built-in ones, or both.
  Future<SliderConfig> sliderConfig() async {
    final me = _s;
    final custom = await slides();
    if (me == null || !live) return SliderConfig(custom: custom);
    try {
      final row = await _c
          .from('libraries')
          .select('slider_default, slider_custom')
          .eq('id', me.libraryId)
          .single();
      return SliderConfig(
        showDefault: row['slider_default'] != false,
        showCustom: row['slider_custom'] != false,
        custom: custom,
      );
    } catch (_) {
      return SliderConfig(custom: custom);
    }
  }

  // -------------------------------------------------------------------
  // Holding a seat for the day
  // -------------------------------------------------------------------
  Future<SeatReservation?> myReservation({DateTime? date}) async {
    final me = _s;
    if (me == null || !live) return null;
    final d = date ?? DateTime.now();
    final key = '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    try {
      final rows = await _c
          .from('seat_reservations')
          .select()
          .eq('member_id', me.memberId)
          .eq('for_date', key)
          .eq('status', 'held')
          .limit(1);
      final list = (rows as List);
      if (list.isEmpty) return null;
      return SeatReservation.fromMap(
          (list.first as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  Future<CheckInResult> reserveSeat({DateTime? date}) async {
    if (!live) {
      return const CheckInResult(
          ok: true, code: 'held', message: 'Seat held for you.');
    }
    final res = await _c.rpc('member_reserve_seat', params: {
      'p_member_id': _mid,
      if (date != null)
        'p_date': '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
    });
    if (res is Map) return CheckInResult.fromMap(res.cast<String, dynamic>());
    return const CheckInResult(
        ok: false, code: 'error', message: 'Could not hold your seat.');
  }

  Future<CheckInResult> releaseSeat({DateTime? date}) async {
    if (!live) {
      return const CheckInResult(
          ok: true, code: 'released', message: 'Seat released.');
    }
    final res = await _c.rpc('member_release_seat', params: {
      'p_member_id': _mid,
      if (date != null)
        'p_date': '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
    });
    if (res is Map) return CheckInResult.fromMap(res.cast<String, dynamic>());
    return const CheckInResult(
        ok: false, code: 'error', message: 'Could not release your seat.');
  }

  // -------------------------------------------------------------------
  // Asking the library to collect a due
  // -------------------------------------------------------------------
  Future<PaymentRequest?> myOpenPaymentRequest() async {
    final me = _s;
    if (me == null || !live) return null;
    try {
      final rows = await _c
          .from('payment_requests')
          .select()
          .eq('member_id', me.memberId)
          .eq('status', 'pending')
          .order('created_at', ascending: false)
          .limit(1);
      final list = (rows as List);
      if (list.isEmpty) return null;
      return PaymentRequest.fromMap(
          (list.first as Map).cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  Future<CheckInResult> requestPayment({
    double? amount,
    String method = 'cash',
    String? note,
  }) async {
    if (!live) {
      return const CheckInResult(
          ok: true,
          code: 'sent',
          message: 'Request sent. The library will collect it from you.');
    }
    final res = await _c.rpc('member_request_payment', params: {
      'p_amount': amount,
      'p_method': method,
      'p_note': note,
      'p_member_id': _mid,
    });
    if (res is Map) return CheckInResult.fromMap(res.cast<String, dynamic>());
    return const CheckInResult(
        ok: false, code: 'error', message: 'Could not send your request.');
  }
}
