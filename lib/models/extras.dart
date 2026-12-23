import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

DateTime? _date(dynamic v) {
  if (v == null) return null;
  if (v is DateTime) return v.isUtc ? v.toLocal() : v;
  final d = DateTime.tryParse(v.toString());
  if (d == null) return null;
  return d.isUtc ? d.toLocal() : d;
}

// =====================================================================
// Floor — a physical floor / hall, owning a range of seat numbers,
// its own capacity and the shifts that run on it.
// =====================================================================
class Floor {
  final String id;
  final String name;
  final int seatFrom;
  final int seatTo;
  final List<String> shifts;
  final String note;
  final int sortOrder;

  const Floor({
    required this.id,
    required this.name,
    this.seatFrom = 1,
    this.seatTo = 1,
    this.shifts = const [],
    this.note = '',
    this.sortOrder = 0,
  });

  int get capacity => seatTo >= seatFrom ? (seatTo - seatFrom + 1) : 0;

  bool holdsSeat(String seatNo) {
    final n = int.tryParse(seatNo.replaceAll(RegExp(r'[^0-9]'), ''));
    if (n == null) return false;
    return n >= seatFrom && n <= seatTo;
  }

  factory Floor.fromMap(Map<String, dynamic> m) => Floor(
        id: m['id'].toString(),
        name: m['name'] ?? '',
        seatFrom: (m['seat_from'] as num?)?.toInt() ?? 1,
        seatTo: (m['seat_to'] as num?)?.toInt() ?? 1,
        shifts: ((m['shifts'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        note: m['note'] ?? '',
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'name': name,
        'seat_from': seatFrom,
        'seat_to': seatTo,
        'shifts': shifts,
        'note': note,
        'sort_order': sortOrder,
      };

  Floor copyWith({
    String? name,
    int? seatFrom,
    int? seatTo,
    List<String>? shifts,
    String? note,
    int? sortOrder,
  }) =>
      Floor(
        id: id,
        name: name ?? this.name,
        seatFrom: seatFrom ?? this.seatFrom,
        seatTo: seatTo ?? this.seatTo,
        shifts: shifts ?? this.shifts,
        note: note ?? this.note,
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

/// How full one floor is right now, for one shift or across all of them.
class FloorLoad {
  final Floor floor;
  final int occupied;
  final Map<String, int> byShift;

  const FloorLoad({
    required this.floor,
    this.occupied = 0,
    this.byShift = const {},
  });

  int get free =>
      (floor.capacity - occupied).clamp(0, floor.capacity).toInt();

  double get fill => floor.capacity == 0
      ? 0
      : (occupied / floor.capacity).clamp(0, 1).toDouble();

  Color get color {
    if (fill >= 0.9) return AppColors.danger;
    if (fill >= 0.6) return AppColors.warning;
    return AppColors.success;
  }
}

// =====================================================================
// Slide — a banner on the member's home screen
// =====================================================================
class MemberSlide {
  final String id;
  final String imageUrl;
  final String title;
  final String subtitle;
  final String linkUrl;
  final bool active;
  final int sortOrder;

  const MemberSlide({
    required this.id,
    required this.imageUrl,
    this.title = '',
    this.subtitle = '',
    this.linkUrl = '',
    this.active = true,
    this.sortOrder = 0,
  });

  factory MemberSlide.fromMap(Map<String, dynamic> m) => MemberSlide(
        id: m['id'].toString(),
        imageUrl: m['image_url'] ?? '',
        title: m['title'] ?? '',
        subtitle: m['subtitle'] ?? '',
        linkUrl: m['link_url'] ?? '',
        active: m['active'] != false,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'image_url': imageUrl,
        'title': title,
        'subtitle': subtitle,
        'link_url': linkUrl,
        'active': active,
        'sort_order': sortOrder,
      };
}

// =====================================================================
// Payment request — a member saying "I want to pay my dues"
// =====================================================================
enum RequestStatus { pending, collected, cancelled }

extension RequestStatusX on RequestStatus {
  String get label => switch (this) {
        RequestStatus.pending => 'Pending',
        RequestStatus.collected => 'Collected',
        RequestStatus.cancelled => 'Cancelled',
      };
  Color get color => switch (this) {
        RequestStatus.pending => AppColors.warning,
        RequestStatus.collected => AppColors.success,
        RequestStatus.cancelled => AppColors.inkSoft,
      };
  Color get bg => switch (this) {
        RequestStatus.pending => AppColors.warningBg,
        RequestStatus.collected => AppColors.successBg,
        RequestStatus.cancelled => AppColors.divider,
      };
}

class PaymentRequest {
  final String id;
  final String? memberId;
  final String memberName;
  final String memberCode;
  final double amount;
  final String method;
  final String note;
  final RequestStatus status;
  final DateTime createdAt;

  const PaymentRequest({
    required this.id,
    this.memberId,
    this.memberName = '',
    this.memberCode = '',
    this.amount = 0,
    this.method = 'cash',
    this.note = '',
    this.status = RequestStatus.pending,
    required this.createdAt,
  });

  factory PaymentRequest.fromMap(Map<String, dynamic> m) => PaymentRequest(
        id: m['id'].toString(),
        memberId: m['member_id']?.toString(),
        memberName: m['member_name'] ?? '',
        memberCode: m['member_code'] ?? '',
        amount: (m['amount'] as num?)?.toDouble() ?? 0,
        method: m['method'] ?? 'cash',
        note: m['note'] ?? '',
        status: RequestStatus.values.firstWhere(
          (e) => e.name == (m['status'] ?? 'pending'),
          orElse: () => RequestStatus.pending,
        ),
        createdAt: _date(m['created_at']) ?? DateTime.now(),
      );
}

// =====================================================================
// Seat reservation — a member holding their seat for a day
// =====================================================================
class SeatReservation {
  final String id;
  final String? memberId;
  final String memberName;
  final String seatNo;
  final String shift;
  final DateTime forDate;
  final String status;

  const SeatReservation({
    required this.id,
    this.memberId,
    this.memberName = '',
    this.seatNo = '',
    this.shift = '',
    required this.forDate,
    this.status = 'held',
  });

  bool get isHeld => status == 'held';

  factory SeatReservation.fromMap(Map<String, dynamic> m) => SeatReservation(
        id: m['id'].toString(),
        memberId: m['member_id']?.toString(),
        memberName: m['member_name'] ?? '',
        seatNo: m['seat_no']?.toString() ?? '',
        shift: m['shift']?.toString() ?? '',
        forDate: _date(m['for_date']) ?? DateTime.now(),
        status: m['status'] ?? 'held',
      );
}

// =====================================================================
// One row on the admin's "Today" screen
// =====================================================================
enum TodayKind { followUp, birthday, anniversary }

class TodayEntry {
  final TodayKind kind;
  final String name;
  final String phone;
  final String detail;
  final String? photoUrl;
  final int? years;

  const TodayEntry({
    required this.kind,
    required this.name,
    this.phone = '',
    this.detail = '',
    this.photoUrl,
    this.years,
  });
}

// =====================================================================
// Slider — the banner at the top of the dashboard and the member home
// =====================================================================

/// One slide, whichever source it came from. A built-in slide has no image
/// and is drawn as a branded gradient card instead, so the app ships with a
/// good-looking slider before the library has uploaded anything.
class SliderItem {
  final String id;
  final String imageUrl;
  final String name;
  final String heading;
  final List<Color> gradient;
  final IconData icon;

  const SliderItem({
    this.id = '',
    this.imageUrl = '',
    this.name = '',
    this.heading = '',
    this.gradient = const [Color(0xFF5B6CFF), Color(0xFF8B5CF6)],
    this.icon = Icons.menu_book_rounded,
  });

  bool get isImage => imageUrl.isNotEmpty;

  factory SliderItem.fromSlide(MemberSlide s) => SliderItem(
        id: s.id,
        imageUrl: s.imageUrl,
        name: s.title,
        heading: s.subtitle,
      );
}

/// The four slides every SuperLibrary install starts with.
const List<SliderItem> kDefaultSliderItems = [
  SliderItem(
    id: 'default-1',
    name: 'SuperLibrary',
    heading: 'Run Your Library Like a Pro',
    gradient: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
    icon: Icons.workspace_premium_rounded,
  ),
  SliderItem(
    id: 'default-2',
    name: 'SuperLibrary',
    heading: "Your Library's Smartest Assistant",
    gradient: [Color(0xFF0EA5E9), Color(0xFF2563EB)],
    icon: Icons.auto_awesome_rounded,
  ),
  SliderItem(
    id: 'default-3',
    name: 'SuperLibrary',
    heading: 'One App. Endless Possibilities',
    gradient: [Color(0xFF059669), Color(0xFF0D9488)],
    icon: Icons.dashboard_customize_rounded,
  ),
  SliderItem(
    id: 'default-4',
    name: 'SuperLibrary',
    heading: 'The Future of Library Management',
    gradient: [Color(0xFFF97316), Color(0xFFEF4444)],
    icon: Icons.rocket_launch_rounded,
  ),
];

/// What the slider should show: the built-in slides, the library's own, or
/// both — and the library's own slides themselves.
class SliderConfig {
  final bool showDefault;
  final bool showCustom;
  final List<MemberSlide> custom;

  const SliderConfig({
    this.showDefault = true,
    this.showCustom = true,
    this.custom = const [],
  });

  /// Custom slides first — a library's own message should lead.
  List<SliderItem> get items => [
        if (showCustom)
          for (final s in custom)
            if (s.active) SliderItem.fromSlide(s),
        if (showDefault) ...kDefaultSliderItems,
      ];

  bool get isEmpty => items.isEmpty;

  SliderConfig copyWith({
    bool? showDefault,
    bool? showCustom,
    List<MemberSlide>? custom,
  }) =>
      SliderConfig(
        showDefault: showDefault ?? this.showDefault,
        showCustom: showCustom ?? this.showCustom,
        custom: custom ?? this.custom,
      );
}
