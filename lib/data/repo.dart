import 'dart:io';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../models/models.dart';
import '../services/supabase_service.dart';
import '../theme/app_colors.dart';

/// Single data API for the whole app.
///
/// When Supabase is configured every call hits the database (scoped to the
/// signed-in admin's library). Otherwise it runs against a fully-mutable
/// in-memory store so the app is completely functional offline for preview.
class Repo {
  Repo._();
  static final Repo instance = Repo._();

  bool get live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;
  String get _lib => SupabaseService.instance.libraryId ?? '';

  String _id() => DateTime.now().microsecondsSinceEpoch.toString();

  /// Bumped after every write so kept-alive screens (e.g. the dashboard in the
  /// bottom-nav IndexedStack) can refresh their data. Screens listen to this
  /// and re-run their queries.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  void _bump() => revision.value++;

  // ---- in-memory store ---------------------------------------------------
  final List<Member> _members = _seedMembers();
  final List<Book> _books = _seedBooks();
  final List<Payment> _payments = _seedPayments();
  final List<AttendanceEntry> _attendance = _seedAttendance();
  final List<Transaction> _txns = _seedTxns();
  final List<Shift> _shifts = Shift.defaults().toList();
  final List<SeatAllotment> _allotments = [];
  final List<Enquiry> _enquiries = _seedEnquiries();
  final List<Expense> _expenses = _seedExpenses();
  final List<Tax> _taxes = _seedTaxes();
  final List<Referral> _referrals = [];
  final List<Invoice> _invoices = [];

  // =====================================================================
  // MEMBERS
  // =====================================================================
  /// Every member of the current library, newest first, with [Member.status]
  /// already resolved to the real-time status (a lapsed plan reads Expired,
  /// a renewed one reads Active again).
  /// memberId -> photo URL, refreshed every time members are loaded, so any
  /// list (payments, seats, issues, requests…) can show the member's photo.
  final Map<String, String> _photos = {};
  String? photoOf(String? memberId) =>
      memberId == null ? null : _photos[memberId];

  Future<List<Member>> members() async {
    List<Member> list;
    if (!live) {
      list = List.of(_members);
    } else {
      final rows = await _c
          .from('members')
          .select()
          .eq('library_id', _lib)
          .order('created_at', ascending: false);
      list = (rows as List).map((e) => Member.fromMap(e)).toList();
    }
    for (final m in list) {
      final u = (m.photoUrl ?? '').trim();
      if (u.isEmpty) {
        _photos.remove(m.id);
      } else {
        _photos[m.id] = u;
      }
    }
    return list
        .map((m) => m.effectiveStatus == m.status
            ? m
            : m.copyWith(status: m.effectiveStatus))
        .toList();
  }

  /// Active first, then Inactive, then Expired — keeping the incoming order
  /// (newest first) inside each group.
  static List<Member> sortByStatus(List<Member> list) {
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final r = a.value.statusRank.compareTo(b.value.statusRank);
        return r != 0 ? r : a.key.compareTo(b.key);
      });
    return indexed.map((e) => e.value).toList();
  }

  /// True when another member of this library already uses [code].
  Future<bool> memberCodeExists(String code, {String? exceptId}) async {
    final c = code.trim().toLowerCase();
    if (c.isEmpty) return false;
    final list = await members();
    return list.any(
        (m) => m.id != exceptId && m.memberCode.trim().toLowerCase() == c);
  }

  /// The shifts a member's seat is booked under: every plan they hold, or
  /// Full Day for a VIP (no plan) member. A Full Day plan covers every slot,
  /// so it is booked on its own.
  static List<String> seatShiftsFor(Member m) {
    final names = m.planNames;
    if (names.isEmpty || names.contains('Full Day')) return const ['Full Day'];
    return names;
  }

  /// First shift of [seatShiftsFor] — kept for older callers.
  static String seatShiftFor(Member m) => seatShiftsFor(m).first;

  /// Who already holds [seatNo] for a shift that clashes with [shift] — or
  /// null when the seat is free. [exceptMemberId] ignores the member being
  /// edited, so keeping your own seat is not a clash.
  Future<String?> seatHolder(int seatNo, String shift,
      {String? exceptMemberId}) async {
    final allot = await allSeatAllotments();
    for (final a in allot) {
      if (a.seatNo != seatNo || a.memberId == exceptMemberId) continue;
      if (seatShiftsConflict(a.shift, shift)) {
        return '${a.memberName} (${a.shift})';
      }
    }
    // Members saved with a seat number that never made it into the seat
    // chart (older data) still count.
    final list = await members();
    for (final m in list) {
      if (m.id == exceptMemberId) continue;
      if (m.status == MemberStatus.expired) continue;
      final n = int.tryParse((m.seatNo ?? '').trim());
      if (n != seatNo) continue;
      for (final other in seatShiftsFor(m)) {
        if (seatShiftsConflict(other, shift)) return '${m.name} ($other)';
      }
    }
    return null;
  }

  /// First member holding [seatNo] in a slot that clashes with any of
  /// [shifts], or null when the seat is free for all of them.
  Future<String?> seatHolderAny(int seatNo, List<String> shifts,
      {String? exceptMemberId}) async {
    for (final s in shifts) {
      final h = await seatHolder(seatNo, s, exceptMemberId: exceptMemberId);
      if (h != null) return h;
    }
    return null;
  }

  /// Makes the seat chart match the member: frees whatever seat they held
  /// and books [seatNo] for every one of [shifts]. A null / zero seat just
  /// frees it.
  Future<void> syncMemberSeat(Member m, int? seatNo, List<String> shifts) async {
    final want = shifts.contains('Full Day') ? const ['Full Day'] : shifts;
    final mine =
        (await allSeatAllotments()).where((a) => a.memberId == m.id).toList();
    bool keep(SeatAllotment a) => a.seatNo == seatNo && want.contains(a.shift);
    for (final a in mine) {
      if (!keep(a)) await _deleteAllotment(a.id);
    }
    if (seatNo != null && seatNo > 0) {
      for (final s in want) {
        if (mine.any((a) => a.seatNo == seatNo && a.shift == s)) continue;
        await allotSeat(seatNo, s, m, updateMember: false);
      }
    }
    _bump();
  }

  Future<String> nextMemberCode() async {
    final list = await members();
    // Highest numeric code + 1 (falls back to count-based).
    int maxN = 0;
    for (final m in list) {
      final n = int.tryParse(m.memberCode.replaceAll(RegExp(r'[^0-9]'), ''));
      if (n != null && n > maxN) maxN = n;
    }
    return '${maxN + 1}';
  }

  /// Inserts a member and returns it WITH its real id (a fresh DB UUID in live
  /// mode). Callers that need to link a seat/payment to the new member must use
  /// the returned object.
  Future<Member> addMember(Member m) async {
    if (!live) {
      _members.insert(0, m);
      _bump();
      return m;
    }
    final row = await _c
        .from('members')
        .insert({...m.toMap(), 'library_id': _lib})
        .select()
        .single();
    _bump();
    return Member.fromMap(row);
  }

  Future<void> updateMember(Member m) async {
    if (!live) {
      final i = _members.indexWhere((x) => x.id == m.id);
      if (i != -1) _members[i] = m;
    } else {
      await _c.from('members').update(m.toMap()).eq('id', m.id);
    }
    _bump();
  }

  Future<void> deleteMember(String id) async {
    if (!live) {
      _members.removeWhere((x) => x.id == id);
      _allotments.removeWhere((a) => a.memberId == id);
    } else {
      await _c.from('members').delete().eq('id', id);
    }
    _bump();
  }

  Member newMember({
    required String code,
    required String name,
    required String email,
    required String phone,
    required MemberStatus status,
    String? seatNo,
    String? plan,
    DateTime? expiresAt,
  }) =>
      Member(
        id: _id(),
        memberCode: code,
        name: name,
        email: email,
        phone: phone,
        status: status,
        seatNo: seatNo,
        plan: plan,
        joinedAt: DateTime.now(),
        expiresAt: expiresAt,
      );

  // =====================================================================
  // BOOKS
  // =====================================================================
  Future<List<Book>> books() async {
    if (!live) return List.of(_books);
    final rows = await _c
        .from('books')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Book.fromMap(e)).toList();
  }

  Future<void> addBook(Book b) async {
    if (!live) {
      _books.insert(0, b);
    } else {
      await _c.from('books').insert({...b.toMap(), 'library_id': _lib});
    }
    _bump();
  }

  Future<void> updateBook(Book b) async {
    if (!live) {
      final i = _books.indexWhere((x) => x.id == b.id);
      if (i != -1) _books[i] = b;
    } else {
      await _c.from('books').update(b.toMap()).eq('id', b.id);
    }
    _bump();
  }

  Future<void> deleteBook(String id) async {
    if (!live) {
      _books.removeWhere((x) => x.id == id);
    } else {
      await _c.from('books').delete().eq('id', id);
    }
    _bump();
  }

  // ---- book categories ---------------------------------------------------
  final List<String> _categories = [];

  /// Categories to offer in the book form: the ones the owner created plus
  /// any already used on a book. Works even before the categories table
  /// exists (then only the used ones are listed).
  Future<List<String>> bookCategories() async {
    final out = <String>{'General'};
    if (!live) {
      out.addAll(_categories);
    } else {
      try {
        final rows = await _c
            .from('book_categories')
            .select('name')
            .eq('library_id', _lib)
            .order('name', ascending: true);
        for (final r in rows as List) {
          final n = (r['name'] ?? '').toString().trim();
          if (n.isNotEmpty) out.add(n);
        }
      } catch (_) {
        // book_categories table not created yet — fall back silently.
      }
    }
    for (final b in await books()) {
      if (b.category.trim().isNotEmpty) out.add(b.category.trim());
    }
    final list = out.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  Future<void> addBookCategory(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    if (!live) {
      if (!_categories.any((c) => c.toLowerCase() == n.toLowerCase())) {
        _categories.add(n);
      }
    } else {
      final existing = await bookCategories();
      if (!existing.any((c) => c.toLowerCase() == n.toLowerCase())) {
        await _c
            .from('book_categories')
            .insert({'library_id': _lib, 'name': n});
      }
    }
    _bump();
  }

  Book newBook({
    required String title,
    required String author,
    required String isbn,
    required String category,
    required int copies,
    required Color accent,
    String? coverUrl,
  }) =>
      Book(
        id: _id(),
        title: title,
        author: author,
        isbn: isbn,
        category: category,
        totalCopies: copies,
        availableCopies: copies,
        coverUrl: coverUrl,
        accent: accent,
      );

  // =====================================================================
  // PAYMENTS
  // =====================================================================
  /// All payments, newest first. An unpaid fee has a due date:
  ///   * the member's "Due Amount Reminder" date, when the owner set one;
  ///   * otherwise the day their current plan ends (expiry date).
  /// It is **Pending** up to and including that day, and **Overdue** only
  /// after it has passed. With neither date it simply stays Pending.
  Future<List<Payment>> payments() async {
    List<Payment> list;
    final reminders = <String, DateTime?>{};
    final expiries = <String, DateTime?>{};
    if (!live) {
      list = List.of(_payments);
      for (final m in _members) {
        reminders[m.id] = m.dueReminder ?? m.expiresAt;
        expiries[m.id] = m.expiresAt;
      }
    } else {
      final rows = await _c
          .from('payments')
          .select()
          .eq('library_id', _lib)
          .order('created_at', ascending: false);
      list = (rows as List).map((e) => Payment.fromMap(e)).toList();
      if (list.isNotEmpty) {
        final mrows = await _c
            .from('members')
            .select('id, due_reminder, expires_at')
            .eq('library_id', _lib);
        for (final r in mrows as List) {
          final id = r['id'].toString();
          expiries[id] = parseDbDate(r['expires_at']);
          reminders[id] = parseDbDate(r['due_reminder']) ?? expiries[id];
        }
      }
    }
    if (_photos.isEmpty && list.isNotEmpty) {
      try {
        await members();
      } catch (_) {}
    }
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);
    return list.map((p) {
      final photo = photoOf(p.memberId);
      if (photo != null && p.photoUrl == null) p = p.copyWith(photoUrl: photo);
      if (p.status != PaymentStatus.pending) return p;
      final due = reminders[p.memberId];
      if (due == null) return p;
      final dueDay = DateTime(due.year, due.month, due.day);
      return dueDay.isBefore(startOfToday)
          ? p.copyWith(status: PaymentStatus.overdue)
          : p;
    }).toList();
  }

  Future<void> updatePayment(Payment p) async {
    if (!live) {
      final i = _payments.indexWhere((x) => x.id == p.id);
      if (i != -1) _payments[i] = p;
    } else {
      await _c.from('payments').update({
        'amount': p.amount,
        // Overdue is worked out on read; the row itself stays pending/paid.
        'status': p.status == PaymentStatus.paid ? 'paid' : 'pending',
        'method': p.method,
        'paid_at': p.status == PaymentStatus.paid
            ? p.date.toUtc().toIso8601String()
            : null,
      }).eq('id', p.id);
    }
    _bump();
  }

  /// Unpaid (pending + overdue) fees of one member, oldest first.
  Future<List<Payment>> outstandingFor(String memberId) async {
    final list = (await payments())
        .where((p) => p.memberId == memberId && p.isOutstanding)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return list;
  }

  /// Collects [amount] from [member] (cash, UPI, Razorpay …).
  ///
  /// The money first clears the member's open dues, oldest first — a fully
  /// covered due flips to Paid, a partly covered one is split into a Paid
  /// part and a smaller Pending remainder. Anything left over is saved as a
  /// fresh Paid payment of [type]. The member's due amount is updated too, so
  /// the Pending / Overdue lists and the dashboard stay correct.
  Future<void> collectPayment({
    required Member member,
    required double amount,
    required String method,
    PaymentType type = PaymentType.membership,
    String note = '',
  }) async {
    var left = amount;
    final now = DateTime.now();
    if (type == PaymentType.membership) {
      for (final due in await outstandingFor(member.id)) {
        if (left <= 0) break;
        if (left >= due.amount) {
          await updatePayment(due.copyWith(
              status: PaymentStatus.paid, method: method, date: now));
          left -= due.amount;
        } else {
          await updatePayment(due.copyWith(
              amount: due.amount - left, status: PaymentStatus.pending));
          await addPayment(newPayment(
              member: member,
              type: due.type,
              amount: left,
              status: PaymentStatus.paid,
              method: method));
          left = 0;
        }
      }
    }
    final leftover = left;
    if (left > 0) {
      await addPayment(newPayment(
              member: member,
              type: type,
              amount: left,
              status: PaymentStatus.paid,
              method: method)
          .copyWith(note: note));
    }
    // Keep the member's stored due in step with what is still unpaid, and —
    // like a real library — let money paid beyond the dues buy months:
    // first any months used since the plan ended, then months ahead
    // (Advance). Whatever is less than a month stays as credit (stored as a
    // negative due) and is used automatically when the next month starts.
    final stillOwed = (await outstandingFor(member.id))
        .fold<double>(0, (s, p) => s + p.amount);
    final hit = (await members()).where((m) => m.id == member.id);
    if (hit.isEmpty) {
      _bump();
      return;
    }
    var fresh = hit.first;
    var credit = fresh.dueAmount < 0 ? -fresh.dueAmount : 0.0;
    if (type == PaymentType.membership && leftover > 0 && !fresh.isVip) {
      final fee = monthlyFeeFor(fresh, await shifts());
      if (fee > 0) {
        final pool = credit + leftover;
        final months = (pool / fee).floor();
        credit = pool - months * fee;
        if (months > 0) {
          // Months continue from where the plan ended (months used since
          // then are paid first). A member with no plan yet starts today.
          final exp = fresh.expiresAt;
          final base = exp ?? DateTime(now.year, now.month, now.day);
          final until = addMonths(base, months);
          fresh = fresh.copyWith(
            expiresAt: until,
            startDate: fresh.startDate ?? base,
            status: until.isAfter(now) ? MemberStatus.active : fresh.status,
          );
        }
      } else {
        credit = 0;
      }
    }
    final newDue = stillOwed - credit;
    if ((fresh.dueAmount - newDue).abs() > 0.009 ||
        fresh.expiresAt != hit.first.expiresAt) {
      await updateMember(fresh.copyWith(dueAmount: newDue));
    }
    _bump();
  }

  // =====================================================================
  // FEE ENGINE — Paid / Pending / Overdue / Advance, like a real library
  // =====================================================================
  static DateTime addMonths(DateTime d, int n) =>
      DateTime(d.year, d.month + n, d.day, d.hour, d.minute);

  /// Monthly fee of every plan the member holds (Morning + Evening …).
  static double monthlyFeeFor(Member m, List<Shift> shifts) {
    if (m.isVip) return 0;
    final names = m.planNames;
    return shifts
        .where((s) => names.contains(s.name))
        .fold<double>(0, (t, s) => t + s.fee);
  }

  /// Works out where a member stands today. Nothing is written — the
  /// result moves on its own as the months pass: an Advance member becomes
  /// Paid when the next month arrives, a Paid member becomes Overdue the day
  /// the plan runs out unpaid, and every further month adds one more fee.
  static FeeSummary summarize(Member m, double fee, List<Payment> open,
      {DateTime? now}) {
    final t = now ?? DateTime.now();
    final rows = open.fold<double>(0, (s, p) => s + p.amount);
    final rowsOverdue = open.any((p) => p.status == PaymentStatus.overdue);
    var credit = m.dueAmount < 0 ? -m.dueAmount : 0.0;
    final paidTill = m.expiresAt;

    if (m.isVip) {
      return FeeSummary(
          state: rows > 0.5
              ? (rowsOverdue ? FeeState.overdue : FeeState.pending)
              : FeeState.paid,
          monthlyFee: 0,
          dues: rows,
          paidTill: null);
    }

    // Months used after the plan ran out (each started month = one fee).
    var accrued = 0.0;
    var monthsOwed = 0;
    // Only the library stops the fees: a member marked Inactive (left).
    // Everyone else keeps getting a monthly fee after the plan ends.
    final inactive = m.status == MemberStatus.inactive;
    if (fee > 0 && paidTill != null && !inactive && !paidTill.isAfter(t)) {
      while (!addMonths(paidTill, monthsOwed).isAfter(t)) {
        monthsOwed++;
      }
      final owed = monthsOwed * fee;
      accrued = owed > credit ? owed - credit : 0;
      credit = owed > credit ? 0 : credit - owed;
    }

    final dues = rows + accrued;
    if (dues > 0.5) {
      return FeeSummary(
        state: (rowsOverdue || accrued > 0) ? FeeState.overdue : FeeState.pending,
        monthlyFee: fee,
        dues: dues,
        accrued: accrued,
        monthsOwed: monthsOwed,
        paidTill: paidTill,
      );
    }
    if (paidTill == null) {
      return FeeSummary(
        state: fee > 0 && credit >= 1 ? FeeState.advance : FeeState.paid,
        monthlyFee: fee,
        paidTill: null,
        advance: credit,
      );
    }
    if (inactive) {
      return FeeSummary(
          state: FeeState.inactive, monthlyFee: fee, paidTill: paidTill);
    }

    // Covered until: plan end (+ whole months the credit still buys).
    var cover = paidTill;
    if (monthsOwed > 0) cover = addMonths(paidTill, monthsOwed);
    var extra = 0;
    if (fee > 0) {
      extra = (credit / fee).floor();
      cover = addMonths(cover, extra);
    }
    // The billing month running today (anchored on the plan's start day).
    // Anything paid past its end — even ₹1 of credit — is Advance.
    final anchor = m.startDate ?? m.joinedAt ?? paidTill;
    var cycleEnd = anchor;
    if (!anchor.isAfter(t)) {
      var k = 1;
      while (!addMonths(anchor, k).isAfter(t)) {
        k++;
      }
      cycleEnd = addMonths(anchor, k);
    }
    var ahead = 0;
    while (!addMonths(cycleEnd, ahead + 1).isAfter(cover)) {
      ahead++;
    }
    // Part of a month paid past the billing month (plan end not on the
    // anchor day), valued by days.
    final afterWhole = addMonths(cycleEnd, ahead);
    var partial = 0.0;
    if (fee > 0 && cover.isAfter(afterWhole)) {
      final next = addMonths(afterWhole, 1);
      partial = fee *
          cover.difference(afterWhole).inHours /
          next.difference(afterWhole).inHours;
    }
    final leftover = fee > 0 ? credit - extra * fee : credit;
    final advance = ahead * fee + partial + leftover;
    return FeeSummary(
      state: advance >= 1 ? FeeState.advance : FeeState.paid,
      monthlyFee: fee,
      paidTill: cover,
      monthsAhead: ahead,
      advance: advance,
    );
  }

  /// Fee position of every member, keyed by member id.
  Future<Map<String, FeeSummary>> feeSummaries() async {
    final r = await Future.wait([members(), payments(), shifts()]);
    final mem = r[0] as List<Member>;
    final pays = r[1] as List<Payment>;
    final sh = r[2] as List<Shift>;
    final open = <String, List<Payment>>{};
    for (final p in pays) {
      if (p.status != PaymentStatus.paid && p.memberId != null) {
        (open[p.memberId!] ??= []).add(p);
      }
    }
    return {
      for (final m in mem)
        m.id: summarize(m, monthlyFeeFor(m, sh), open[m.id] ?? const []),
    };
  }

  /// Payments with the Advance mark: the latest paid membership fee of every
  /// member who is currently paid ahead.
  Future<List<Payment>> paymentsMarked() async {
    final r = await Future.wait([payments(), feeSummaries()]);
    final pays = r[0] as List<Payment>;
    final sums = r[1] as Map<String, FeeSummary>;
    final latest = <String, String>{};
    for (final p in pays) {
      // list is newest first
      if (p.status == PaymentStatus.paid &&
          p.type == PaymentType.membership &&
          p.memberId != null &&
          !latest.containsKey(p.memberId)) {
        latest[p.memberId!] = p.id;
      }
    }
    return [
      for (final p in pays)
        (p.memberId != null &&
                latest[p.memberId] == p.id &&
                sums[p.memberId]?.state == FeeState.advance)
            ? p.copyWith(isAdvance: true)
            : p,
    ];
  }

  Future<void> addPayment(Payment p) async {
    if (!live) {
      _payments.insert(0, p);
    } else {
      final row = {...p.toMap(), 'library_id': _lib};
      if (p.note.trim().isNotEmpty) row['note'] = p.note.trim();
      try {
        await _c.from('payments').insert(row);
      } on PostgrestException {
        // note column missing (supabase_v11 not run) — save without it
        row.remove('note');
        await _c.from('payments').insert(row);
      }
    }
    _bump();
  }

  Payment newPayment({
    required Member member,
    required PaymentType type,
    required double amount,
    required PaymentStatus status,
    required String method,
  }) =>
      Payment(
        id: _id(),
        memberId: member.id,
        memberName: member.name,
        memberCode: member.memberCode,
        type: type,
        amount: amount,
        status: status,
        method: method,
        date: DateTime.now(),
      );

  // =====================================================================
  // ATTENDANCE
  // =====================================================================
  /// Today's attendance.
  Future<List<AttendanceEntry>> attendance() => attendanceOn(DateTime.now());

  /// Attendance rows for one calendar [day], latest check-in first.
  Future<List<AttendanceEntry>> attendanceOn(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    if (!live) {
      return _attendance
          .where((a) => !a.markedAt.isBefore(start) && a.markedAt.isBefore(end))
          .toList()
        ..sort((a, b) => b.markedAt.compareTo(a.markedAt));
    }
    final rows = await _c
        .from('attendance')
        .select()
        .eq('library_id', _lib)
        .gte('marked_at', start.toUtc().toIso8601String())
        .lt('marked_at', end.toUtc().toIso8601String())
        .order('marked_at', ascending: false);
    return (rows as List).map((e) => AttendanceEntry.fromMap(e)).toList();
  }

  /// Checks [m] in. Returns false (and writes nothing) when they are already
  /// inside the library today. A member marked Absent or Leave earlier today
  /// has that mark turned into the check-in.
  Future<bool> markAttendance(Member m, AttendanceState state) async {
    if (state == AttendanceState.present) {
      final today = (await attendance()).where((a) => a.memberId == m.id);
      if (today.any((a) => a.isIn)) return false;
      if (today.isNotEmpty && !today.any((a) => a.attended)) {
        return setAttendanceStatus(m, AttendanceState.present);
      }
    }
    final entry = AttendanceEntry(
      id: _id(),
      memberId: m.id,
      memberName: m.name,
      markedAt: DateTime.now(),
      state: state,
    );
    if (!live) {
      _attendance.insert(0, entry);
    } else {
      await _c.from('attendance').insert({...entry.toMap(), 'library_id': _lib});
    }
    _bump();
    return true;
  }

  /// Sets the member's attendance for [day] (today by default). Existing
  /// records for that day are updated instead of duplicated. [at] is the
  /// check-in time when marking someone Present.
  Future<bool> setAttendanceStatus(
    Member m,
    AttendanceState state, {
    DateTime? day,
    DateTime? at,
  }) async {
    if (!{
      AttendanceState.present,
      AttendanceState.absent,
      AttendanceState.leave,
    }.contains(state)) {
      throw ArgumentError.value(state, 'state', 'Not a daily attendance status');
    }

    final now = DateTime.now();
    final picked = day ?? now;
    final date = DateTime(picked.year, picked.month, picked.day);
    final isToday = date == DateTime(now.year, now.month, now.day);
    final rows = (await attendanceOn(date))
        .where((a) => a.memberId == m.id)
        .toList();

    if (state == AttendanceState.present) {
      if (rows.any((a) => a.attended)) return false;
      final checkIn = at ?? (isToday ? now : date);
      if (rows.isEmpty) {
        await _insertStatus(m, state, checkIn);
      } else {
        await _changeStatus(rows.first, state, checkIn);
      }
    } else if (rows.isEmpty) {
      await _insertStatus(m, state, date);
    } else {
      final stale =
          rows.where((a) => a.state != state || a.isCheckedOut).toList();
      if (stale.isEmpty) return false;
      for (final a in stale) {
        await _changeStatus(a, state, a.markedAt);
      }
    }
    _bump();
    return true;
  }

  Future<void> _insertStatus(
      Member m, AttendanceState state, DateTime markedAt) async {
    final entry = AttendanceEntry(
      id: _id(),
      memberId: m.id,
      memberName: m.name,
      markedAt: markedAt,
      state: state,
    );
    if (!live) {
      _attendance.insert(0, entry);
    } else {
      await _c.from('attendance').insert({...entry.toMap(), 'library_id': _lib});
    }
  }

  Future<void> _changeStatus(
      AttendanceEntry old, AttendanceState state, DateTime markedAt) async {
    if (!live) {
      final i = _attendance.indexWhere((a) => a.id == old.id);
      if (i == -1) return;
      _attendance[i] = AttendanceEntry(
        id: old.id,
        memberId: old.memberId,
        memberName: old.memberName,
        markedAt: markedAt,
        state: state,
        photoUrl: old.photoUrl,
      );
      return;
    }
    await _c.from('attendance').update({
      'state': state.dbValue,
      'marked_at': markedAt.toUtc().toIso8601String(),
      'checked_out_at': null,
    }).eq('id', old.id);
  }

  /// Updates an attendance row's state — used to "check out" a present member.
  Future<void> updateAttendanceState(String id, AttendanceState state) async {
    if (!live) {
      final i = _attendance.indexWhere((a) => a.id == id);
      if (i != -1) {
        final a = _attendance[i];
        _attendance[i] = AttendanceEntry(
          id: a.id,
          memberId: a.memberId,
          memberName: a.memberName,
          markedAt: a.markedAt,
          state: state,
          photoUrl: a.photoUrl,
          checkedOutAt:
              state == AttendanceState.checkedOut ? DateTime.now() : null,
        );
      }
    } else {
      final patch = <String, dynamic>{'state': state.dbValue};
      if (state == AttendanceState.checkedOut) {
        patch['checked_out_at'] = DateTime.now().toUtc().toIso8601String();
      }
      try {
        await _c.from('attendance').update(patch).eq('id', id);
      } on PostgrestException {
        if (state != AttendanceState.checkedOut) rethrow;
        // Database without the 'checked_out' status yet (v13 SQL not run):
        // save it the older way, which still reads back as a check-out.
        await _c
            .from('attendance')
            .update({...patch, 'state': 'absent'}).eq('id', id);
      }
    }
    _bump();
  }

  /// Checks a member out (keeps the check-in row, stamps the time).
  Future<void> checkOut(String attendanceId) =>
      updateAttendanceState(attendanceId, AttendanceState.checkedOut);

  // =====================================================================
  // TRANSACTIONS / ISSUE-RETURN
  // =====================================================================
  Future<List<Transaction>> recentActivity({int limit = 8}) async {
    if (!live) return _txns.take(limit).toList();
    final rows = await _c
        .from('transactions')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List).map((e) => Transaction.fromMap(e)).toList();
  }

  Future<void> issueBook(Book b, Member m, {int loanDays = 14}) async {
    final txn = Transaction(
      id: _id(),
      bookId: b.id,
      memberId: m.id,
      bookTitle: b.title,
      memberName: m.name,
      isReturn: false,
      time: DateTime.now(),
      dueAt: DateTime.now().add(Duration(days: loanDays)),
    );
    final updated =
        b.copyWith(availableCopies: (b.availableCopies - 1).clamp(0, b.totalCopies));
    if (!live) {
      _txns.insert(0, txn);
      final i = _books.indexWhere((x) => x.id == b.id);
      if (i != -1) _books[i] = updated;
      _bump();
      return;
    }
    await _c.from('transactions').insert({...txn.toMap(), 'library_id': _lib});
    await updateBook(updated);
  }

  Future<void> returnBook(Book b, Member m) async {
    final txn = Transaction(
      id: _id(),
      bookId: b.id,
      memberId: m.id,
      bookTitle: b.title,
      memberName: m.name,
      isReturn: true,
      time: DateTime.now(),
    );
    final updated = b.copyWith(
        availableCopies: (b.availableCopies + 1).clamp(0, b.totalCopies));
    if (!live) {
      _txns.insert(0, txn);
      final i = _books.indexWhere((x) => x.id == b.id);
      if (i != -1) _books[i] = updated;
      _bump();
      return;
    }
    await _c.from('transactions').insert({...txn.toMap(), 'library_id': _lib});
    await updateBook(updated);
  }

  Future<List<Transaction>> monthTransactions() async {
    if (!live) return List.of(_txns);
    final start = DateTime(DateTime.now().year, DateTime.now().month, 1);
    final rows = await _c
        .from('transactions')
        .select()
        .eq('library_id', _lib)
        .gte('created_at', start.toUtc().toIso8601String())
        .order('created_at');
    return (rows as List).map((e) => Transaction.fromMap(e)).toList();
  }

  Future<List<Transaction>> allTransactions() async {
    if (!live) return List.of(_txns);
    final rows = await _c
        .from('transactions')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Transaction.fromMap(e)).toList();
  }

  Future<List<Transaction>> returnedTransactions() async {
    final all = await allTransactions();
    return all.where((t) => t.isReturn).toList()
      ..sort((a, b) => b.time.compareTo(a.time));
  }

  /// Currently-issued books (issues with no matching return yet), matched in
  /// FIFO order per (book, member).
  Future<List<Loan>> activeLoans() async {
    final all = await allTransactions();
    all.sort((a, b) => a.time.compareTo(b.time)); // oldest first
    final open = <String, List<Transaction>>{};
    for (final t in all) {
      final key = '${t.bookId}|${t.memberId}';
      open.putIfAbsent(key, () => []);
      if (t.isReturn) {
        if (open[key]!.isNotEmpty) open[key]!.removeAt(0);
      } else {
        open[key]!.add(t);
      }
    }
    final loans = <Loan>[];
    for (final list in open.values) {
      for (final t in list) {
        loans.add(Loan(
          bookId: t.bookId ?? '',
          bookTitle: t.bookTitle,
          memberId: t.memberId ?? '',
          memberName: t.memberName,
          issuedAt: t.time,
          dueAt: t.dueAt,
        ));
      }
    }
    loans.sort((a, b) => a.issuedAt.compareTo(b.issuedAt));
    return loans;
  }

  Future<List<Loan>> overdueLoans() async {
    final loans = await activeLoans();
    return loans.where((l) => l.isOverdue).toList();
  }

  /// Returns a book from an active [Loan] (adds a return txn + frees a copy).
  Future<void> returnLoan(Loan loan) async {
    final list = await books();
    final book = list.where((b) => b.id == loan.bookId).toList();
    final member = Member(
      id: loan.memberId,
      memberCode: '',
      name: loan.memberName,
      email: '',
      phone: '',
      status: MemberStatus.active,
    );
    if (book.isNotEmpty) {
      await returnBook(book.first, member);
    } else {
      // Book was deleted — still record the return so the loan clears.
      final txn = Transaction(
        id: _id(),
        bookId: loan.bookId,
        memberId: loan.memberId,
        bookTitle: loan.bookTitle,
        memberName: loan.memberName,
        isReturn: true,
        time: DateTime.now(),
      );
      if (!live) {
        _txns.insert(0, txn);
      } else {
        await _c
            .from('transactions')
            .insert({...txn.toMap(), 'library_id': _lib});
      }
      _bump();
    }
  }

  /// Issued vs returned counts bucketed across the last 7 days (for the chart).
  Future<ChartSeries> issueReturnSeries({int days = 7}) async {
    final txns = await monthTransactions();
    final now = DateTime.now();
    final issued = List<double>.filled(days, 0);
    final returned = List<double>.filled(days, 0);
    for (final t in txns) {
      final ago = now.difference(t.time).inDays;
      if (ago < 0 || ago >= days) continue;
      final idx = days - 1 - ago;
      if (t.isReturn) {
        returned[idx] += 1;
      } else {
        issued[idx] += 1;
      }
    }
    return ChartSeries(issued: issued, returned: returned);
  }

  // =====================================================================
  // SHIFTS
  // =====================================================================
  /// Number of seats in the current library (preview helper).
  Future<int> librarySeatCount() async =>
      SupabaseService.instance.library?.totalSeats ?? 30;

  Future<List<Shift>> shifts() async {
    if (!live) return List.of(_shifts);
    var rows = await _c
        .from('shifts')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: true);
    if ((rows as List).isEmpty) {
      final payload = Shift.defaults()
          .map((s) => {...s.toMap(), 'library_id': _lib})
          .toList();
      await _c.from('shifts').insert(payload);
      rows = await _c
          .from('shifts')
          .select()
          .eq('library_id', _lib)
          .order('created_at', ascending: true);
    }
    return (rows as List).map((e) => Shift.fromMap(e)).toList();
  }

  Future<void> saveShift(Shift s, {bool isNew = false}) async {
    if (!live) {
      final i = _shifts.indexWhere((x) => x.id == s.id);
      if (i != -1) {
        _shifts[i] = s;
      } else {
        _shifts.add(s);
      }
    } else if (isNew) {
      await _c.from('shifts').insert({...s.toMap(), 'library_id': _lib});
    } else {
      await _c.from('shifts').update(s.toMap()).eq('id', s.id);
    }
    _bump();
  }

  Future<void> deleteShift(String id) async {
    if (!live) {
      _shifts.removeWhere((x) => x.id == id);
    } else {
      await _c.from('shifts').delete().eq('id', id);
    }
    _bump();
  }

  Shift newShift({
    required String name,
    required String startTime,
    required String endTime,
    required double fee,
  }) =>
      Shift(
          id: _id(),
          name: name,
          startTime: startTime,
          endTime: endTime,
          fee: fee);

  // =====================================================================
  // SEATS / ALLOTMENTS
  // =====================================================================
  Future<List<SeatAllotment>> allotments(String shift) async {
    if (!live) {
      return _allotments.where((a) => a.shift == shift).toList();
    }
    final rows = await _c
        .from('seat_allotments')
        .select()
        .eq('library_id', _lib)
        .eq('shift', shift);
    return (rows as List).map((e) => SeatAllotment.fromMap(e)).toList();
  }

  /// Every seat allotment for the current library, across all shifts. Needed to
  /// check Full-Day vs shift conflicts.
  Future<List<SeatAllotment>> allSeatAllotments() async {
    if (!live) return List.of(_allotments);
    final rows =
        await _c.from('seat_allotments').select().eq('library_id', _lib);
    return (rows as List).map((e) => SeatAllotment.fromMap(e)).toList();
  }

  Future<void> allotSeat(int seatNo, String shift, Member m,
      {bool updateMember = true}) async {
    // Block if the seat is already taken by a conflicting shift (Full Day vs
    // any slot, or the same slot).
    final existing = await allSeatAllotments();
    final clash = existing.any(
        (a) => a.seatNo == seatNo && seatShiftsConflict(a.shift, shift));
    if (clash) {
      throw Exception('Seat $seatNo is not available for $shift.');
    }
    // One member = one seat per time slot. Full Day covers every slot.
    final own = existing.where(
        (a) => a.memberId == m.id && seatShiftsConflict(a.shift, shift));
    if (own.isNotEmpty) {
      final o = own.first;
      throw Exception('${m.name} already has seat ${o.seatNo} for ${o.shift}. '
          'Free that seat first, or pick a different time slot.');
    }
    final a = SeatAllotment(
      id: _id(),
      seatNo: seatNo,
      shift: shift,
      memberId: m.id,
      memberName: m.name,
    );
    if (!live) {
      _allotments.add(a);
    } else {
      await _c
          .from('seat_allotments')
          .insert({...a.toMap(), 'library_id': _lib});
    }
    // Allotting from the seat chart also writes the seat onto the member, so
    // the member profile and the chart never disagree.
    if (updateMember && m.seatNo != '$seatNo') {
      await _setMemberSeat(m.id, '$seatNo');
    }
    _bump();
  }

  Future<void> freeSeat(String allotmentId) async {
    final match =
        (await allSeatAllotments()).where((a) => a.id == allotmentId).toList();
    await _deleteAllotment(allotmentId);
    if (match.isNotEmpty) {
      final a = match.first;
      final mem = (await members()).where((m) => m.id == a.memberId);
      if (mem.isNotEmpty && mem.first.seatNo == '${a.seatNo}') {
        await _setMemberSeat(a.memberId, '');
      }
    }
    _bump();
  }

  Future<void> _deleteAllotment(String id) async {
    if (!live) {
      _allotments.removeWhere((a) => a.id == id);
    } else {
      await _c.from('seat_allotments').delete().eq('id', id);
    }
  }

  Future<void> _setMemberSeat(String memberId, String seat) async {
    if (!live) {
      final i = _members.indexWhere((x) => x.id == memberId);
      if (i != -1) {
        final old = _members[i];
        _members[i] = Member.fromMap({
          ...old.toMap(),
          'id': old.id,
          'seat_no': seat,
        });
      }
    } else {
      await _c.from('members').update({'seat_no': seat}).eq('id', memberId);
    }
  }

  // =====================================================================
  // ENQUIRIES
  // =====================================================================
  Future<List<Enquiry>> enquiries() async {
    if (!live) return List.of(_enquiries);
    final rows = await _c
        .from('enquiries')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Enquiry.fromMap(e)).toList();
  }

  Future<void> saveEnquiry(Enquiry e, {bool isNew = false}) async {
    if (!live) {
      final i = _enquiries.indexWhere((x) => x.id == e.id);
      if (i != -1) {
        _enquiries[i] = e;
      } else {
        _enquiries.insert(0, e);
      }
    } else if (isNew) {
      await _c.from('enquiries').insert({...e.toMap(), 'library_id': _lib});
    } else {
      await _c.from('enquiries').update(e.toMap()).eq('id', e.id);
    }
    _bump();
  }

  Future<void> deleteEnquiry(String id) async {
    if (!live) {
      _enquiries.removeWhere((x) => x.id == id);
    } else {
      await _c.from('enquiries').delete().eq('id', id);
    }
    _bump();
  }

  Enquiry newEnquiry({
    required String name,
    required String phone,
    required String note,
    required EnquiryStatus status,
  }) =>
      Enquiry(
        id: _id(),
        name: name,
        phone: phone,
        note: note,
        status: status,
        createdAt: DateTime.now(),
      );

  // =====================================================================
  // EXPENSES
  // =====================================================================
  Future<List<Expense>> expenses() async {
    if (!live) return List.of(_expenses);
    final rows = await _c
        .from('expenses')
        .select()
        .eq('library_id', _lib)
        .order('spent_on', ascending: false);
    return (rows as List).map((e) => Expense.fromMap(e)).toList();
  }

  Future<void> saveExpense(Expense e, {bool isNew = false}) async {
    if (!live) {
      final i = _expenses.indexWhere((x) => x.id == e.id);
      if (i != -1) {
        _expenses[i] = e;
      } else {
        _expenses.insert(0, e);
      }
    } else if (isNew) {
      await _c.from('expenses').insert({...e.toMap(), 'library_id': _lib});
    } else {
      await _c.from('expenses').update(e.toMap()).eq('id', e.id);
    }
    _bump();
  }

  Future<void> deleteExpense(String id) async {
    if (!live) {
      _expenses.removeWhere((x) => x.id == id);
    } else {
      await _c.from('expenses').delete().eq('id', id);
    }
    _bump();
  }

  Expense newExpense({
    required String title,
    required double amount,
    required String note,
    required DateTime spentOn,
  }) =>
      Expense(
          id: _id(), title: title, amount: amount, note: note, spentOn: spentOn);

  // =====================================================================
  // TAXES
  // =====================================================================
  Future<List<Tax>> taxes() async {
    if (!live) return List.of(_taxes);
    final rows = await _c
        .from('taxes')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Tax.fromMap(e)).toList();
  }

  Future<void> saveTax(Tax t, {bool isNew = false}) async {
    if (!live) {
      final i = _taxes.indexWhere((x) => x.id == t.id);
      if (i != -1) {
        _taxes[i] = t;
      } else {
        _taxes.insert(0, t);
      }
    } else if (isNew) {
      await _c.from('taxes').insert({...t.toMap(), 'library_id': _lib});
    } else {
      await _c.from('taxes').update(t.toMap()).eq('id', t.id);
    }
    _bump();
  }

  Future<void> deleteTax(String id) async {
    if (!live) {
      _taxes.removeWhere((x) => x.id == id);
    } else {
      await _c.from('taxes').delete().eq('id', id);
    }
    _bump();
  }

  Tax newTax({required String name, required double percent}) =>
      Tax(id: _id(), name: name, percent: percent);

  // =====================================================================
  // INVOICES
  // =====================================================================
  Future<List<Invoice>> invoices() async {
    if (!live) return List.of(_invoices);
    final rows = await _c
        .from('invoices')
        .select()
        .eq('library_id', _lib)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Invoice.fromMap(e)).toList();
  }

  Future<String> nextInvoiceNo() async {
    final list = await invoices();
    return 'INV-${(list.length + 1).toString().padLeft(4, '0')}';
  }

  Future<void> saveInvoice(Invoice inv, {bool isNew = false}) async {
    if (!live) {
      final i = _invoices.indexWhere((x) => x.id == inv.id);
      if (i != -1) {
        _invoices[i] = inv;
      } else {
        _invoices.insert(0, inv);
      }
    } else if (isNew) {
      await _c.from('invoices').insert({...inv.toMap(), 'library_id': _lib});
    } else {
      await _c.from('invoices').update(inv.toMap()).eq('id', inv.id);
    }
    _bump();
  }

  Future<void> deleteInvoice(String id) async {
    if (!live) {
      _invoices.removeWhere((x) => x.id == id);
    } else {
      await _c.from('invoices').delete().eq('id', id);
    }
    _bump();
  }

  Invoice newInvoice({
    required String invoiceNo,
    required String billTo,
    required String phone,
    required DateTime date,
    required List<InvoiceItem> items,
    required double taxPercent,
    required String notes,
  }) =>
      Invoice(
        id: _id(),
        invoiceNo: invoiceNo,
        billTo: billTo,
        phone: phone,
        date: date,
        items: items,
        taxPercent: taxPercent,
        notes: notes,
      );

  // =====================================================================
  // STORAGE (member photo / documents)
  // =====================================================================
  static const _bucket = 'member-media';

  /// Uploads [file] to Supabase Storage and returns its public URL. In preview
  /// mode (no backend) it just returns the local file path so the image still
  /// displays.
  Future<String?> uploadMedia(File file, {String folder = 'misc'}) async {
    if (!live) return file.path;
    final ext = file.path.contains('.') ? file.path.split('.').last : 'jpg';
    final path =
        '$_lib/$folder/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await _c.storage.from(_bucket).upload(path, file);
    return _c.storage.from(_bucket).getPublicUrl(path);
  }

  // =====================================================================
  // REFERRALS
  // =====================================================================
  /// Records that [referredLib] signed up using someone's [referrerCode].
  Future<void> addReferral({
    required String referrerCode,
    required Library referredLib,
  }) async {
    final code = referrerCode.trim().toUpperCase();
    if (code.isEmpty) return;
    final ref = Referral(
      id: _id(),
      referrerCode: code,
      referredLibraryId: referredLib.id,
      referredName: referredLib.name,
      reward: 200,
      status: 'pending',
      createdAt: DateTime.now(),
    );
    if (!live) {
      _referrals.add(ref);
      return;
    }
    await _c.from('referrals').insert(ref.toMap());
  }

  /// Referrals where [myCode] is the referrer (for the Refer & Earn stats).
  Future<List<Referral>> myReferrals(String myCode) async {
    final code = myCode.trim().toUpperCase();
    if (!live) {
      return _referrals.where((r) => r.referrerCode == code).toList();
    }
    final rows = await _c
        .from('referrals')
        .select()
        .eq('referrer_code', code)
        .order('created_at', ascending: false);
    return (rows as List).map((e) => Referral.fromMap(e)).toList();
  }

  /// Marks a pending referral as credited once the referred library subscribes.
  Future<void> creditReferralFor(String referredLibraryId) async {
    if (!live) {
      for (var i = 0; i < _referrals.length; i++) {
        if (_referrals[i].referredLibraryId == referredLibraryId &&
            _referrals[i].status == 'pending') {
          final r = _referrals[i];
          _referrals[i] = Referral(
            id: r.id,
            referrerCode: r.referrerCode,
            referredLibraryId: r.referredLibraryId,
            referredName: r.referredName,
            reward: r.reward,
            status: 'credited',
            createdAt: r.createdAt,
          );
        }
      }
      return;
    }
    await _c
        .from('referrals')
        .update({'status': 'credited'})
        .eq('referred_library_id', referredLibraryId)
        .eq('status', 'pending');
  }

  // =====================================================================
  // MEMBERSHIP EXPIRY
  // =====================================================================
  /// Members whose membership expires within [days] (includes already-expired),
  /// soonest first.
  /// Calendar days from today until [m]'s plan ends (0 = today).
  static int daysToExpiry(Member m) {
    final n = DateTime.now();
    final e = m.expiresAt!;
    return DateTime(e.year, e.month, e.day)
        .difference(DateTime(n.year, n.month, n.day))
        .inDays;
  }

  /// Members whose plan ends today or within the next [days] days.
  /// Already-expired, inactive and VIP members are left out.
  Future<List<Member>> expiringSoon({int days = 3}) async {
    final all = await members();
    final list = all.where((m) {
      if (m.expiresAt == null || m.isVip) return false;
      if (m.status == MemberStatus.inactive) return false;
      final d = daysToExpiry(m);
      return d >= 0 && d <= days;
    }).toList()
      ..sort((a, b) => a.expiresAt!.compareTo(b.expiresAt!));
    return list;
  }

  /// Outstanding dues (pending + overdue) per member id.
  Future<Map<String, double>> duesByMember() async {
    final pays = await payments();
    final map = <String, double>{};
    for (final p in pays) {
      if (p.status != PaymentStatus.paid && p.memberId != null) {
        map[p.memberId!] = (map[p.memberId!] ?? 0) + p.amount;
      }
    }
    return map;
  }

  // =====================================================================
  // AGGREGATES
  // =====================================================================
  Future<DashboardData> dashboard() async {
    final results = await Future.wait([
      members(),
      recentActivity(),
      attendance(),
      activeLoans(),
      returnedTransactions(),
      payments(),
      expenses().catchError((_) => <Expense>[]),
    ]);
    final mem = results[0] as List<Member>;
    final acts = results[1] as List<Transaction>;
    final att = results[2] as List<AttendanceEntry>;
    final loans = results[3] as List<Loan>;
    final returned = results[4] as List<Transaction>;
    final pays = results[5] as List<Payment>;
    final exps = results[6] as List<Expense>;
    final now = DateTime.now();
    bool isToday(DateTime d) =>
        d.year == now.year && d.month == now.month && d.day == now.day;
    bool isThisMonth(DateTime d) => d.year == now.year && d.month == now.month;
    double paidWhere(bool Function(DateTime) f) => pays
        .where((p) => p.status == PaymentStatus.paid && f(p.date))
        .fold<double>(0, (s, p) => s + p.amount);
    double spentWhere(bool Function(DateTime) f) => exps
        .where((e) => f(e.spentOn))
        .fold<double>(0, (s, e) => s + e.amount);
    // Dues per member from the fee engine (fee rows + months used after the
    // plan ran out).
    final sums = await feeSummaries();
    final pend = sums.values.where((f) => f.state == FeeState.pending);
    final over = sums.values.where((f) => f.state == FeeState.overdue);

    return DashboardData(
      pendingFees: pend.fold<double>(0, (s, f) => s + f.dues),
      pendingCount: pend.length,
      overdueFees: over.fold<double>(0, (s, f) => s + f.dues),
      overdueCount: over.length,
      advanceFees:
          sums.values.fold<double>(0, (s, f) => s + f.advance),
      advanceCount:
          sums.values.where((f) => f.state == FeeState.advance).length,
      todayIncome: paidWhere(isToday),
      todayExpense: spentWhere(isToday),
      monthIncome: paidWhere(isThisMonth),
      monthExpense: spentWhere(isThisMonth),
      liveMembers: att.where((a) => a.isIn).length,
      totalMembers: mem.length,
      activeMemberships:
          mem.where((m) => m.status == MemberStatus.active).length,
      booksIssued: loans.length,
      booksReturned: returned.length,
      overdueBooks: loans.where((l) => l.isOverdue).length,
      recent: acts,
    );
  }

  Future<ReportData> reports() async {
    final results = await Future.wait([members(), books(), payments()]);
    final mem = results[0] as List<Member>;
    final bks = results[1] as List<Book>;
    final pays = results[2] as List<Payment>;
    final fine = pays
        .where((p) => p.type == PaymentType.fine && p.status == PaymentStatus.paid)
        .fold<double>(0, (s, p) => s + p.amount);
    return ReportData(
      booksIssued: bks.fold(0, (s, b) => s + (b.totalCopies - b.availableCopies)),
      booksReturned:
          bks.fold(0, (s, b) => s + b.availableCopies).clamp(0, 100000),
      newMembers: mem.length,
      fineCollected: fine,
      topBooks: (bks.toList()
            ..sort((a, b) => (b.totalCopies - b.availableCopies)
                .compareTo(a.totalCopies - a.availableCopies)))
          .take(3)
          .toList(),
    );
  }

  Future<PaymentTotals> paymentTotals() async {
    final pays = await payments();
    double collection = 0, fineP = 0, pending = 0;
    for (final p in pays) {
      if (p.status == PaymentStatus.paid) {
        collection += p.amount;
        if (p.type == PaymentType.fine) fineP += p.amount;
      } else {
        pending += p.amount;
      }
    }
    return PaymentTotals(collection: collection, fine: fineP, pending: pending);
  }
}

// ---- aggregate value types -------------------------------------------
class DashboardData {
  final int liveMembers,
      totalMembers,
      activeMemberships,
      booksIssued,
      booksReturned,
      overdueBooks;
  final List<Transaction> recent;
  final double pendingFees, overdueFees;
  final int pendingCount, overdueCount;
  /// Daily profit = fees collected today − expenses spent today.
  final double todayIncome, todayExpense, monthIncome, monthExpense;
  final double advanceFees;
  final int advanceCount;
  double get todayProfit => todayIncome - todayExpense;
  double get monthProfit => monthIncome - monthExpense;
  DashboardData({
    this.advanceFees = 0,
    this.advanceCount = 0,
    this.todayIncome = 0,
    this.todayExpense = 0,
    this.monthIncome = 0,
    this.monthExpense = 0,
    this.pendingFees = 0,
    this.overdueFees = 0,
    this.pendingCount = 0,
    this.overdueCount = 0,
    required this.liveMembers,
    required this.totalMembers,
    required this.activeMemberships,
    required this.booksIssued,
    required this.booksReturned,
    required this.overdueBooks,
    required this.recent,
  });
}

class ReportData {
  final int booksIssued, booksReturned, newMembers;
  final double fineCollected;
  final List<Book> topBooks;
  ReportData({
    required this.booksIssued,
    required this.booksReturned,
    required this.newMembers,
    required this.fineCollected,
    required this.topBooks,
  });
}

class PaymentTotals {
  final double collection, fine, pending;
  PaymentTotals(
      {required this.collection, required this.fine, required this.pending});
}

class ChartSeries {
  final List<double> issued, returned;
  ChartSeries({required this.issued, required this.returned});
}

// ---- seed data (in-memory preview mode) ------------------------------
List<Member> _seedMembers() => [
      Member(
          id: '1',
          memberCode: 'M00125',
          name: 'Rohit Sharma',
          email: 'rohit@gmail.com',
          phone: '+91 98765 43210',
          status: MemberStatus.active,
          joinedAt: DateTime(2026, 1, 12)),
      Member(
          id: '2',
          memberCode: 'M00126',
          name: 'Priya Singh',
          email: 'priya@gmail.com',
          phone: '+91 98765 43211',
          status: MemberStatus.active,
          joinedAt: DateTime(2026, 2, 3)),
      Member(
          id: '3',
          memberCode: 'M00127',
          name: 'Aman Verma',
          email: 'aman@gmail.com',
          phone: '+91 98765 43212',
          status: MemberStatus.active,
          joinedAt: DateTime(2026, 2, 20)),
      Member(
          id: '4',
          memberCode: 'M00128',
          name: 'Neha Patel',
          email: 'neha@gmail.com',
          phone: '+91 98765 43213',
          status: MemberStatus.expired,
          joinedAt: DateTime(2025, 11, 1)),
      Member(
          id: '5',
          memberCode: 'M00129',
          name: 'Vikram Joshi',
          email: 'vikram@gmail.com',
          phone: '+91 98765 43214',
          status: MemberStatus.active,
          joinedAt: DateTime(2026, 3, 5)),
      Member(
          id: '6',
          memberCode: 'M00130',
          name: 'Sneha Reddy',
          email: 'sneha@gmail.com',
          phone: '+91 98765 43215',
          status: MemberStatus.inactive,
          joinedAt: DateTime(2026, 1, 28)),
    ];

List<Book> _seedBooks() => const [
      Book(
          id: '1',
          title: 'The Alchemist',
          author: 'Paulo Coelho',
          isbn: '9780062315007',
          category: 'Fiction',
          totalCopies: 14,
          availableCopies: 12,
          accent: Color(0xFFE8622A)),
      Book(
          id: '2',
          title: 'Atomic Habits',
          author: 'James Clear',
          isbn: '9781847941831',
          category: 'Self-Help',
          totalCopies: 8,
          availableCopies: 5,
          accent: Color(0xFF2FB6A6)),
      Book(
          id: '3',
          title: 'Rich Dad Poor Dad',
          author: 'Robert Kiyosaki',
          isbn: '9781612680194',
          category: 'Finance',
          totalCopies: 10,
          availableCopies: 8,
          accent: Color(0xFF7C3AED)),
      Book(
          id: '4',
          title: 'Think and Grow Rich',
          author: 'Napoleon Hill',
          isbn: '9781585424334',
          category: 'Finance',
          totalCopies: 6,
          availableCopies: 0,
          accent: Color(0xFFEF4444)),
      Book(
          id: '5',
          title: 'The 5 AM Club',
          author: 'Robin Sharma',
          isbn: '9780358051084',
          category: 'Self-Help',
          totalCopies: 9,
          availableCopies: 7,
          accent: Color(0xFFF59E0B)),
    ];

List<Payment> _seedPayments() => [
      Payment(
          id: '1',
          memberName: 'Rohit Sharma',
          memberCode: 'M00125',
          type: PaymentType.membership,
          amount: 500,
          status: PaymentStatus.paid,
          date: DateTime(2026, 4, 21)),
      Payment(
          id: '2',
          memberName: 'Priya Singh',
          memberCode: 'M00126',
          type: PaymentType.fine,
          amount: 150,
          status: PaymentStatus.paid,
          date: DateTime(2026, 4, 21)),
      Payment(
          id: '3',
          memberName: 'Aman Verma',
          memberCode: 'M00127',
          type: PaymentType.membership,
          amount: 500,
          status: PaymentStatus.pending,
          date: DateTime(2026, 4, 20)),
      Payment(
          id: '4',
          memberName: 'Vikram Joshi',
          memberCode: 'M00129',
          type: PaymentType.fine,
          amount: 300,
          status: PaymentStatus.overdue,
          date: DateTime(2026, 4, 19)),
      Payment(
          id: '5',
          memberName: 'Sneha Reddy',
          memberCode: 'M00130',
          type: PaymentType.membership,
          amount: 500,
          status: PaymentStatus.paid,
          date: DateTime(2026, 4, 18)),
    ];

List<AttendanceEntry> _seedAttendance() => [
      AttendanceEntry(
          id: '1',
          memberName: 'Rohit Sharma',
          markedAt: DateTime.now().subtract(const Duration(minutes: 12)),
          state: AttendanceState.present),
      AttendanceEntry(
          id: '2',
          memberName: 'Priya Singh',
          markedAt: DateTime.now().subtract(const Duration(minutes: 24)),
          state: AttendanceState.present),
      AttendanceEntry(
          id: '3',
          memberName: 'Aman Verma',
          markedAt: DateTime.now().subtract(const Duration(minutes: 40)),
          state: AttendanceState.absent),
      AttendanceEntry(
          id: '4',
          memberName: 'Neha Patel',
          markedAt: DateTime.now().subtract(const Duration(minutes: 55)),
          state: AttendanceState.present),
    ];

List<Transaction> _seedTxns() => [
      Transaction(
          id: '1',
          bookTitle: 'The Alchemist',
          memberName: 'Rohit Sharma',
          isReturn: false,
          time: DateTime.now().subtract(const Duration(minutes: 2))),
      Transaction(
          id: '2',
          bookTitle: 'Atomic Habits',
          memberName: 'Priya Singh',
          isReturn: true,
          time: DateTime.now().subtract(const Duration(minutes: 15))),
      Transaction(
          id: '3',
          bookTitle: 'Rich Dad Poor Dad',
          memberName: 'Aman Verma',
          isReturn: false,
          time: DateTime.now().subtract(const Duration(minutes: 42))),
    ];

List<Enquiry> _seedEnquiries() => [
      Enquiry(
          id: 'e1',
          name: 'Karan Mehta',
          phone: '+91 90000 11111',
          note: 'Wants morning shift, asked about fees.',
          status: EnquiryStatus.fresh,
          createdAt: DateTime.now().subtract(const Duration(hours: 3))),
      Enquiry(
          id: 'e2',
          name: 'Divya Nair',
          phone: '+91 90000 22222',
          note: 'Will visit again tomorrow with documents.',
          status: EnquiryStatus.followUp,
          createdAt: DateTime.now().subtract(const Duration(days: 1))),
      Enquiry(
          id: 'e3',
          name: 'Sahil Khan',
          phone: '+91 90000 33333',
          note: 'Joined full-day plan.',
          status: EnquiryStatus.converted,
          createdAt: DateTime.now().subtract(const Duration(days: 2))),
    ];

List<Expense> _seedExpenses() => [
      Expense(
          id: 'x1',
          title: 'Electricity Bill',
          amount: 1600,
          note: 'Monthly power bill',
          spentOn: DateTime.now().subtract(const Duration(days: 2))),
      Expense(
          id: 'x2',
          title: 'Stationery',
          amount: 300,
          note: 'Registers and pens',
          spentOn: DateTime.now().subtract(const Duration(days: 5))),
    ];

List<Tax> _seedTaxes() => const [
      Tax(id: 't1', name: 'GST', percent: 18),
      Tax(id: 't2', name: 'Service Charge', percent: 5),
    ];

// ---- fee engine types -------------------------------------------------
enum FeeState { paid, pending, overdue, advance, inactive }

extension FeeStateX on FeeState {
  String get label => switch (this) {
        FeeState.paid => 'Paid',
        FeeState.pending => 'Pending',
        FeeState.overdue => 'Overdue',
        FeeState.advance => 'Advance',
        FeeState.inactive => 'Left',
      };
  Color get color => switch (this) {
        FeeState.paid => AppColors.success,
        FeeState.pending => AppColors.warning,
        FeeState.overdue => AppColors.danger,
        FeeState.advance => AppColors.info,
        FeeState.inactive => AppColors.inkSoft,
      };
  Color get bg => switch (this) {
        FeeState.paid => AppColors.successBg,
        FeeState.pending => AppColors.warningBg,
        FeeState.overdue => AppColors.dangerBg,
        FeeState.advance => AppColors.infoBg,
        FeeState.inactive => AppColors.divider,
      };
  /// Pending Dues tab = anyone who owes money now.
  bool get owes => this == FeeState.pending || this == FeeState.overdue;
}

class FeeSummary {
  final FeeState state;
  final double monthlyFee;

  /// Money owed right now (fee rows + months used after the plan ended).
  final double dues;
  final double accrued;
  final int monthsOwed;

  /// Plan is paid up to here (including whole months bought by credit).
  final DateTime? paidTill;

  /// Paid ahead: whole months beyond the current one, and their value
  /// (+ any credit smaller than a month).
  final int monthsAhead;
  final double advance;

  const FeeSummary({
    required this.state,
    required this.monthlyFee,
    this.dues = 0,
    this.accrued = 0,
    this.monthsOwed = 0,
    this.paidTill,
    this.monthsAhead = 0,
    this.advance = 0,
  });
}
