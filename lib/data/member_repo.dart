import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../models/extras.dart';
import '../models/models.dart';
import '../services/member_auth_service.dart';
import '../services/razorpay_service.dart';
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
            : DateTime.tryParse(m['marked_at'].toString())?.toLocal(),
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
        // a negative due is credit (paid ahead), not money owed
        due: ((m['due'] as num?)?.toDouble() ?? 0)
            .clamp(0, double.infinity)
            .toDouble(),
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
  final String logoUrl;
  final String signatureUrl;
  final String signatoryLabel;

  const LibraryInfo({
    this.name = '',
    this.address = '',
    this.email = '',
    this.phone = '',
    this.timings = '',
    this.about = '',
    this.logoUrl = '',
    this.signatureUrl = '',
    this.signatoryLabel = '',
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
        .gte('marked_at', since.toUtc().toIso8601String())
        .order('marked_at', ascending: false);
    return (rows as List).map((e) => AttendanceEntry.fromMap(e)).toList();
  }

  /// Day-by-day history, including the days they were due but did not come.
  Future<List<AttendanceEntry>> myHistory({int days = 90}) async {
    final list = await myAttendance(days: days);
    Member? member;
    try {
      member = await me();
    } catch (_) {
      // Without the member's dates, show only the saved records.
    }
    return attendanceHistory(list, member, now: DateTime.now(), days: days);
  }

  /// Today's attendance record for this member, if there is one. A visit
  /// comes before an Absent / Leave mark.
  Future<AttendanceEntry?> today() async {
    final list = await myAttendance(days: 2);
    final now = DateTime.now();
    AttendanceEntry? other;
    for (final a in list) {
      if (a.markedAt.year == now.year &&
          a.markedAt.month == now.month &&
          a.markedAt.day == now.day) {
        if (a.attended) return a;
        other ??= a;
      }
    }
    return other;
  }

  /// Number of days present in the current calendar month.
  Future<int> presentDaysThisMonth() async {
    final list = await myAttendance(days: 40);
    final now = DateTime.now();
    final days = <int>{};
    for (final a in list) {
      if (a.attended &&
          a.markedAt.year == now.year &&
          a.markedAt.month == now.month) {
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
        await Repo.instance.checkOut(t.id);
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
      // '*' so newer columns (logo, signature) are picked up when present
      // and older databases without them still work.
      final Map<String, dynamic> row =
          await _c.from('libraries').select().eq('id', me.libraryId).single();
      return LibraryInfo(
        name: row['name']?.toString() ?? me.libraryName,
        address: row['address']?.toString() ?? '',
        email: row['admin_email']?.toString() ?? '',
        phone: row['admin_phone']?.toString() ?? '',
        timings: row['timings']?.toString() ?? '',
        about: row['about']?.toString() ?? '',
        logoUrl: row['logo_url']?.toString() ?? '',
        signatureUrl: row['signature_url']?.toString() ?? '',
        signatoryLabel: row['signatory_label']?.toString() ?? '',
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

  // -------------------------------------------------------------------
  // Profile photo — the member sets their own
  // -------------------------------------------------------------------
  Future<CheckInResult> updateMyPhoto(File file) async {
    final me = _s;
    if (me == null) {
      return const CheckInResult(
          ok: false, code: 'no_member', message: 'Please sign in again.');
    }
    if (!live) {
      return const CheckInResult(
          ok: true, code: 'ok', message: 'Photo updated (preview).');
    }
    try {
      final ext = file.path.contains('.')
          ? file.path.split('.').last.toLowerCase()
          : 'jpg';
      final path = '${me.libraryId}/photos/member_${me.memberId}_'
          '${DateTime.now().millisecondsSinceEpoch}.$ext';
      await _c.storage.from('member-media').upload(path, file);
      final url = _c.storage.from('member-media').getPublicUrl(path);
      final res = await _c.rpc('member_set_photo',
          params: {'p_url': url, 'p_member_id': me.memberId});
      if (res is Map && res['ok'] == true) {
        return const CheckInResult(
            ok: true, code: 'ok', message: 'Profile photo updated');
      }
      return CheckInResult(
          ok: false,
          code: 'error',
          message:
              res is Map ? '${res['message']}' : 'Could not save your photo.');
    } catch (e) {
      return CheckInResult(
          ok: false,
          code: 'error',
          message: 'Could not save your photo. Ask your library to update '
              'the app database (v8). ($e)');
    }
  }

  // -------------------------------------------------------------------
  // Buying / renewing a seat from the member app
  // -------------------------------------------------------------------
  Future<SeatMap> seatMap() async {
    if (!live) {
      final shifts = await Repo.instance.shifts();
      final allot = await Repo.instance.allSeatAllotments();
      final lib = await Repo.instance.librarySeatCount();
      return SeatMap(
        totalSeats: lib,
        online: true,
        shifts: shifts,
        taken: allot
            .map((a) => TakenSeat(a.seatNo, a.shift, a.memberId == _mid))
            .toList(),
      );
    }
    Future<Map<String, dynamic>> call() async {
      final res =
          await _c.rpc('member_seat_map', params: {'p_member_id': _mid});
      return (res as Map).cast<String, dynamic>();
    }

    String? why;
    try {
      var m = await call();
      if (m['ok'] != true) {
        // Usually a membership not yet linked to this login (older
        // sessions) — link every membership on this phone, then retry.
        final phone = _s?.phone ?? '';
        if (phone.isNotEmpty) {
          try {
            await _c.rpc('member_claim_all', params: {'p_phone': phone});
            m = await call();
          } catch (_) {}
        }
      }
      if (m['ok'] == true) return SeatMap.fromMap(m);
      why = m['message']?.toString();
    } on PostgrestException catch (e) {
      // member_seat_map missing = supabase_v7_fixes.sql not run yet.
      why = e.code == 'PGRST202' || e.message.contains('member_seat_map')
          ? 'Online booking is not set up yet — the library needs to run '
              'supabase_v7_fixes.sql.'
          : e.message;
    } catch (e) {
      why = e.toString();
    }

    // Fallback: build the screen from tables the member can read, so they
    // can still choose a plan and send a "pay at desk" request.
    try {
      final me = _s!;
      final shiftRows = await _c
          .from('shifts')
          .select()
          .eq('library_id', me.libraryId)
          .order('fee');
      final lib = await _c
          .from('libraries')
          .select('total_seats, plan')
          .eq('id', me.libraryId)
          .maybeSingle();
      final mine = await _c
          .from('seat_allotments')
          .select('seat_no, shift')
          .eq('member_id', me.memberId);
      final shifts = (shiftRows as List)
          .map((e) => Shift.fromMap((e as Map).cast<String, dynamic>()))
          .toList();
      if (shifts.isEmpty) throw Exception(why ?? 'No plans found');
      final rawSeats = (lib?['total_seats'] as num?)?.toInt() ?? 0;
      final plan = lib?['plan']?.toString() ?? 'trial';
      final limit = plan == 'professional'
          ? 150
          : plan == 'business'
              ? -1
              : 50;
      final seats = limit == -1 ? rawSeats : rawSeats.clamp(0, limit);
      return SeatMap(
        totalSeats: seats,
        online: false,
        shifts: shifts,
        taken: (mine as List)
            .map((e) => TakenSeat((e['seat_no'] as num?)?.toInt() ?? 0,
                e['shift']?.toString() ?? '', true))
            .toList(),
        seatsUnknown: true,
      );
    } catch (_) {
      throw Exception(why ?? 'Could not load seats');
    }
  }

  /// Pays for [shifts] × [months] (and optionally [seatNo]) online into the
  /// library owner's Razorpay. The server creates the order with the right
  /// amount and verifies Razorpay's signature before booking anything.
  Future<CheckInResult> buySeat({
    required List<String> shifts,
    required int months,
    int? seatNo,
  }) async {
    final me = _s;
    if (me == null) {
      return const CheckInResult(
          ok: false, code: 'no_member', message: 'Please sign in again.');
    }
    if (!live) {
      return const CheckInResult(
          ok: true, code: 'paid', message: 'Preview: seat booked.');
    }
    final fn = _c.functions;
    try {
      final order = await fn.invoke('payments', body: {
        'action': 'seat_order',
        'member_id': me.memberId,
        'shifts': shifts,
        'months': months,
        if (seatNo != null) 'seat_no': seatNo,
      });
      final o = (order.data as Map?)?.cast<String, dynamic>() ?? {};
      if (o['ok'] != true) {
        return CheckInResult(
            ok: false,
            code: 'error',
            message: o['message']?.toString() ?? 'Could not start payment.');
      }
      final pay = await RazorpayService.instance.checkout(
        amount: (o['amount'] as num).toDouble(),
        memberName: me.memberName,
        description:
            '${shifts.join(' + ')} • $months month${months == 1 ? '' : 's'}'
            '${seatNo != null ? ' • Seat $seatNo' : ''}',
        contact: me.phone,
        keyId: o['key_id']?.toString(),
        businessName: o['name']?.toString() ?? me.libraryName,
        orderId: o['order_id']?.toString(),
      );
      if (!pay.success) {
        return CheckInResult(
            ok: false,
            code: 'cancelled',
            message: pay.message ?? 'Payment cancelled');
      }
      final check = await fn.invoke('payments', body: {
        'action': 'seat_verify',
        'order_id': pay.orderId ?? o['order_id'],
        'payment_id': pay.paymentId,
        'signature': pay.signature,
      });
      final v = (check.data as Map?)?.cast<String, dynamic>() ?? {};
      return CheckInResult(
        ok: v['ok'] == true,
        code: v['status']?.toString() ?? 'error',
        message: v['message']?.toString() ??
            'Payment ${pay.paymentId} received — please show this at the desk.',
      );
    } on FunctionException catch (e) {
      final d = e.details;
      return CheckInResult(
        ok: false,
        code: 'error',
        message: d is Map && d['message'] != null
            ? d['message'].toString()
            : (e.status == 404
                ? 'Online booking is not set up for this library yet.'
                : 'Payment failed (${e.status}).'),
      );
    }
  }
}

/// A seat someone already holds, as the member app sees it (no names).
class TakenSeat {
  final int seatNo;
  final String shift;
  final bool mine;
  const TakenSeat(this.seatNo, this.shift, this.mine);
}

class SeatFloor {
  final String name;
  final int from;
  final int to;
  const SeatFloor(this.name, this.from, this.to);
}

/// Everything the Buy Seat screen needs.
class SeatMap {
  final int totalSeats;

  /// The library can take online payments end-to-end.
  final bool online;
  final List<Shift> shifts;
  final List<TakenSeat> taken;
  final List<SeatFloor> floors;

  /// True when other members' bookings could not be read (fallback mode):
  /// the seat picker is hidden and the library allots the seat.
  final bool seatsUnknown;

  const SeatMap({
    this.seatsUnknown = false,
    this.totalSeats = 0,
    this.online = false,
    this.shifts = const [],
    this.taken = const [],
    this.floors = const [],
  });

  factory SeatMap.fromMap(Map<String, dynamic> m) {
    final rawSeats = (m['total_seats'] as num?)?.toInt() ?? 0;
    final limit = (m['seat_limit'] as num?)?.toInt();
    final seats =
        limit == null || limit < 0 ? rawSeats : rawSeats.clamp(0, limit);
    return SeatMap(
      totalSeats: seats,
      online: m['online'] == true,
      shifts: ((m['shifts'] as List?) ?? const [])
          .map((e) => Shift.fromMap((e as Map).cast<String, dynamic>()))
          .toList(),
      taken: ((m['taken'] as List?) ?? const []).map((e) {
        final t = (e as Map).cast<String, dynamic>();
        return TakenSeat((t['seat_no'] as num?)?.toInt() ?? 0,
            t['shift']?.toString() ?? '', t['mine'] == true);
      }).toList(),
      floors: ((m['floors'] as List?) ?? const []).map((e) {
        final f = (e as Map).cast<String, dynamic>();
        return SeatFloor(
            f['name']?.toString() ?? '',
            (f['seat_from'] as num?)?.toInt() ?? 1,
            (f['seat_to'] as num?)?.toInt() ?? 1);
      }).toList(),
    );
  }

  /// Is [seat] free for every one of [shifts] (ignoring my own booking)?
  bool isFree(int seat, List<String> shifts) {
    final want = shifts.contains('Full Day') ? const ['Full Day'] : shifts;
    for (final t in taken) {
      if (t.seatNo != seat || t.mine) continue;
      for (final s in want) {
        if (seatShiftsConflict(t.shift, s)) return false;
      }
    }
    return true;
  }

  /// The seat I currently hold, if any.
  int? get mySeat {
    for (final t in taken) {
      if (t.mine) return t.seatNo;
    }
    return null;
  }
}
