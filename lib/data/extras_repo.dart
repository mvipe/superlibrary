import 'dart:io';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_config.dart';
import '../models/extras.dart';
import '../models/models.dart';
import '../services/supabase_service.dart';
import 'repo.dart';

/// Admin-side data for the features that sit alongside the member portal:
/// floors, the slides members see, the requests they send in, and the
/// "who do I call today" lists.
class ExtrasRepo {
  ExtrasRepo._();
  static final ExtrasRepo instance = ExtrasRepo._();

  bool get live => SupabaseConfig.isConfigured;
  SupabaseClient get _c => Supabase.instance.client;
  String get _lib => SupabaseService.instance.libraryId ?? '';

  String _id() => DateTime.now().microsecondsSinceEpoch.toString();

  // in-memory store for preview mode
  final List<Floor> _floors = [];
  final List<MemberSlide> _slides = [];
  final List<PaymentRequest> _requests = [];
  final List<SeatReservation> _reservations = [];

  // =====================================================================
  // FLOORS
  // =====================================================================
  Future<List<Floor>> floors() async {
    if (!live) {
      final list = List.of(_floors);
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return list;
    }
    final rows = await _c
        .from('floors')
        .select()
        .eq('library_id', _lib)
        .order('sort_order', ascending: true);
    return (rows as List).map((e) => Floor.fromMap(e)).toList();
  }

  Future<void> saveFloor(Floor f, {bool isNew = false}) async {
    if (!live) {
      if (isNew) {
        _floors.add(Floor(
          id: _id(),
          name: f.name,
          seatFrom: f.seatFrom,
          seatTo: f.seatTo,
          shifts: f.shifts,
          note: f.note,
          sortOrder: f.sortOrder,
        ));
      } else {
        final i = _floors.indexWhere((x) => x.id == f.id);
        if (i != -1) _floors[i] = f;
      }
      Repo.revision.value++;
      return;
    }
    if (isNew) {
      await _c.from('floors').insert({...f.toMap(), 'library_id': _lib});
    } else {
      await _c.from('floors').update(f.toMap()).eq('id', f.id);
    }
    Repo.revision.value++;
  }

  Future<void> deleteFloor(String id) async {
    if (!live) {
      _floors.removeWhere((f) => f.id == id);
    } else {
      await _c.from('floors').delete().eq('id', id);
    }
    Repo.revision.value++;
  }

  /// How full every floor is, overall and per shift, from the live seat
  /// allotments.
  Future<List<FloorLoad>> floorLoads() async {
    final list = await floors();
    final allot = await Repo.instance.allSeatAllotments();

    return list.map((f) {
      var occupied = 0;
      final byShift = <String, int>{};
      for (final a in allot) {
        if (!f.holdsSeat(a.seatNo.toString())) continue;
        occupied++;
        byShift[a.shift] = (byShift[a.shift] ?? 0) + 1;
      }
      return FloorLoad(floor: f, occupied: occupied, byShift: byShift);
    }).toList();
  }

  // =====================================================================
  // SLIDES
  // =====================================================================
  Future<List<MemberSlide>> slides({bool activeOnly = false}) async {
    if (!live) {
      final list = _slides.where((s) => !activeOnly || s.active).toList();
      list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return list;
    }
    var q = _c.from('member_slides').select().eq('library_id', _lib);
    if (activeOnly) q = q.eq('active', true);
    final rows = await q.order('sort_order', ascending: true);
    return (rows as List).map((e) => MemberSlide.fromMap(e)).toList();
  }

  Future<String?> uploadSlideImage(File file) =>
      Repo.instance.uploadMedia(file, folder: 'slides');

  Future<void> saveSlide(MemberSlide s, {bool isNew = false}) async {
    if (!live) {
      if (isNew) {
        _slides.add(MemberSlide(
          id: _id(),
          imageUrl: s.imageUrl,
          title: s.title,
          subtitle: s.subtitle,
          linkUrl: s.linkUrl,
          active: s.active,
          sortOrder: s.sortOrder,
        ));
      } else {
        final i = _slides.indexWhere((x) => x.id == s.id);
        if (i != -1) _slides[i] = s;
      }
      Repo.revision.value++;
      return;
    }
    if (isNew) {
      await _c.from('member_slides').insert({...s.toMap(), 'library_id': _lib});
    } else {
      await _c.from('member_slides').update(s.toMap()).eq('id', s.id);
    }
    Repo.revision.value++;
  }

  Future<void> deleteSlide(String id) async {
    if (!live) {
      _slides.removeWhere((s) => s.id == id);
    } else {
      await _c.from('member_slides').delete().eq('id', id);
    }
    Repo.revision.value++;
  }

  // =====================================================================
  // MEMBER REQUESTS
  // =====================================================================
  Future<List<PaymentRequest>> paymentRequests({bool pendingOnly = false}) async {
    if (!live) {
      return _requests
          .where((r) => !pendingOnly || r.status == RequestStatus.pending)
          .toList();
    }
    var q = _c.from('payment_requests').select().eq('library_id', _lib);
    if (pendingOnly) q = q.eq('status', 'pending');
    final rows = await q.order('created_at', ascending: false);
    return (rows as List).map((e) => PaymentRequest.fromMap(e)).toList();
  }

  /// Marks a request collected: records the payment, knocks the amount off
  /// the member's dues, and closes the request. One atomic-ish action so the
  /// admin does not have to remember three separate steps.
  Future<void> collectRequest(PaymentRequest r) async {
    if (!live) {
      final i = _requests.indexWhere((x) => x.id == r.id);
      if (i != -1) {
        _requests[i] = PaymentRequest(
          id: r.id,
          memberId: r.memberId,
          memberName: r.memberName,
          memberCode: r.memberCode,
          amount: r.amount,
          method: r.method,
          note: r.note,
          status: RequestStatus.collected,
          createdAt: r.createdAt,
        );
      }
      Repo.revision.value++;
      return;
    }

    // Settle through the same path as Collect Fee, so the member's pending /
    // overdue dues are cleared instead of a duplicate "paid" row being added
    // next to an untouched pending one.
    final match = r.memberId == null
        ? const <Member>[]
        : (await Repo.instance.members())
            .where((m) => m.id == r.memberId)
            .toList();
    if (match.isNotEmpty) {
      await Repo.instance.collectPayment(
          member: match.first, amount: r.amount, method: r.method);
      await _c.from('payment_requests').update({
        'status': 'collected',
        'settled_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', r.id);
      Repo.revision.value++;
      return;
    }

    await _c.from('payments').insert({
      'library_id': _lib,
      'member_id': r.memberId,
      'member_name': r.memberName,
      'member_code': r.memberCode,
      'type': 'membership',
      'amount': r.amount,
      'status': 'paid',
      'method': r.method,
      'paid_at': DateTime.now().toUtc().toIso8601String(),
    });

    if (r.memberId != null) {
      final rows = await _c
          .from('members')
          .select('due_amount')
          .eq('id', r.memberId!)
          .limit(1);
      final list = (rows as List);
      final current = list.isEmpty
          ? 0.0
          : ((list.first as Map)['due_amount'] as num?)?.toDouble() ?? 0.0;
      final next = (current - r.amount) < 0 ? 0.0 : current - r.amount;
      await _c
          .from('members')
          .update({'due_amount': next}).eq('id', r.memberId!);
    }

    await _c.from('payment_requests').update({
      'status': 'collected',
      'settled_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', r.id);

    Repo.revision.value++;
  }

  Future<void> cancelRequest(String id) async {
    if (!live) {
      final i = _requests.indexWhere((x) => x.id == id);
      if (i != -1) {
        final r = _requests[i];
        _requests[i] = PaymentRequest(
          id: r.id,
          memberId: r.memberId,
          memberName: r.memberName,
          memberCode: r.memberCode,
          amount: r.amount,
          method: r.method,
          note: r.note,
          status: RequestStatus.cancelled,
          createdAt: r.createdAt,
        );
      }
    } else {
      await _c
          .from('payment_requests')
          .update({'status': 'cancelled'}).eq('id', id);
    }
    Repo.revision.value++;
  }

  // =====================================================================
  // SEAT RESERVATIONS
  // =====================================================================
  Future<List<SeatReservation>> reservations({DateTime? date}) async {
    final d = date ?? DateTime.now();
    final key =
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    if (!live) {
      return _reservations
          .where((r) =>
              r.forDate.year == d.year &&
              r.forDate.month == d.month &&
              r.forDate.day == d.day)
          .toList();
    }
    final rows = await _c
        .from('seat_reservations')
        .select()
        .eq('library_id', _lib)
        .eq('for_date', key)
        .eq('status', 'held')
        .order('created_at', ascending: false);
    return (rows as List).map((e) => SeatReservation.fromMap(e)).toList();
  }

  Future<void> releaseReservation(String id) async {
    if (!live) {
      _reservations.removeWhere((r) => r.id == id);
    } else {
      await _c
          .from('seat_reservations')
          .update({'status': 'released'}).eq('id', id);
    }
    Repo.revision.value++;
  }

  // =====================================================================
  // TODAY — who to call
  // =====================================================================
  bool _sameDayOfYear(DateTime? d, DateTime now) =>
      d != null && d.month == now.month && d.day == now.day;

  Future<List<TodayEntry>> birthdays({DateTime? on}) async {
    final now = on ?? DateTime.now();
    final members = await Repo.instance.members();
    return members
        .where((m) => _sameDayOfYear(m.dob, now))
        .map((m) => TodayEntry(
              kind: TodayKind.birthday,
              name: m.name,
              phone: m.phone,
              photoUrl: m.photoUrl,
              detail: m.memberCode,
              years: m.dob == null ? null : now.year - m.dob!.year,
            ))
        .toList();
  }

  Future<List<TodayEntry>> anniversaries({DateTime? on}) async {
    final now = on ?? DateTime.now();
    final members = await Repo.instance.members();
    return members
        .where((m) => _sameDayOfYear(m.marriageAnniversary, now))
        .map((m) => TodayEntry(
              kind: TodayKind.anniversary,
              name: m.name,
              phone: m.phone,
              photoUrl: m.photoUrl,
              detail: m.memberCode,
              years: m.marriageAnniversary == null
                  ? null
                  : now.year - m.marriageAnniversary!.year,
            ))
        .toList();
  }

  /// Follow-ups due today: members whose due reminder has arrived (or has
  /// passed), plus every enquiry the admin flagged for follow-up.
  Future<List<TodayEntry>> followUps({DateTime? on}) async {
    final now = on ?? DateTime.now();
    final endOfDay = DateTime(now.year, now.month, now.day, 23, 59, 59);

    final members = await Repo.instance.members();
    final out = <TodayEntry>[];

    for (final m in members) {
      final r = m.dueReminder;
      if (r == null) continue;
      if (r.isAfter(endOfDay)) continue;
      out.add(TodayEntry(
        kind: TodayKind.followUp,
        name: m.name,
        phone: m.phone,
        photoUrl: m.photoUrl,
        detail: m.dueAmount > 0
            ? 'Due ₹${m.dueAmount.toStringAsFixed(0)}'
            : 'Reminder set',
      ));
    }

    final enquiries = await Repo.instance.enquiries();
    for (final e in enquiries) {
      if (e.status != EnquiryStatus.followUp) continue;
      out.add(TodayEntry(
        kind: TodayKind.followUp,
        name: e.name,
        phone: e.phone,
        detail: e.note.isEmpty ? 'Enquiry follow-up' : e.note,
      ));
    }

    return out;
  }

  // =====================================================================
  // SLIDER (dashboard + member home)
  // =====================================================================
  bool _defaultOn = true;
  bool _customOn = true;

  Future<SliderConfig> sliderConfig() async {
    final custom = await slides();
    if (!live) {
      return SliderConfig(
          showDefault: _defaultOn, showCustom: _customOn, custom: custom);
    }
    try {
      final row = await _c
          .from('libraries')
          .select('slider_default, slider_custom')
          .eq('id', _lib)
          .single();
      return SliderConfig(
        showDefault: row['slider_default'] != false,
        showCustom: row['slider_custom'] != false,
        custom: custom,
      );
    } catch (_) {
      // Columns not added yet — fall back to showing everything.
      return SliderConfig(custom: custom);
    }
  }

  Future<void> setSliderToggles({bool? showDefault, bool? showCustom}) async {
    if (!live) {
      if (showDefault != null) _defaultOn = showDefault;
      if (showCustom != null) _customOn = showCustom;
      Repo.revision.value++;
      return;
    }
    final patch = <String, dynamic>{
      if (showDefault != null) 'slider_default': showDefault,
      if (showCustom != null) 'slider_custom': showCustom,
    };
    if (patch.isEmpty) return;
    await _c.from('libraries').update(patch).eq('id', _lib);
    Repo.revision.value++;
  }
}

/// Convenience so screens can rebuild after any write.
ValueNotifier<int> get repoRevision => Repo.revision;
