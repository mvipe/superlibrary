/// Staff Management — people the owner lets into the admin app, with a role
/// and a set of module permissions, across one or more branches.
library;

/// The modules a staff member can be given access to.
class StaffModule {
  static const members = 'members';
  static const books = 'books';
  static const issueReturn = 'issue_return';
  static const payments = 'payments';
  static const attendance = 'attendance';
  static const seats = 'seats';
  static const enquiry = 'enquiry';
  static const expenses = 'expenses';
  static const reports = 'reports';
  static const settings = 'settings';

  /// In display order.
  static const all = <String>[
    members,
    attendance,
    payments,
    books,
    issueReturn,
    seats,
    enquiry,
    expenses,
    reports,
    settings,
  ];

  static const _labels = <String, String>{
    members: 'Members',
    books: 'Books',
    issueReturn: 'Issue / Return',
    payments: 'Payments & Fees',
    attendance: 'Attendance',
    seats: 'Seats, Floors & Plans',
    enquiry: 'Enquiries',
    expenses: 'Expenses',
    reports: 'Reports',
    settings: 'Master settings (tax, SMS, invoices)',
  };

  static String labelOf(String m) => _labels[m] ?? m;
}

enum StaffRole { manager, receptionist, librarian, custom }

extension StaffRoleX on StaffRole {
  String get label => switch (this) {
        StaffRole.manager => 'Manager',
        StaffRole.receptionist => 'Receptionist',
        StaffRole.librarian => 'Librarian',
        StaffRole.custom => 'Custom',
      };

  String get blurb => switch (this) {
        StaffRole.manager => 'Everything except owner settings',
        StaffRole.receptionist => 'Members, attendance, fees, seats, enquiries',
        StaffRole.librarian => 'Books, issue / return, attendance',
        StaffRole.custom => 'Pick the modules yourself',
      };

  /// Permissions a role starts with (the owner can still tick / untick).
  List<String> get defaults => switch (this) {
        StaffRole.manager => List.of(StaffModule.all),
        StaffRole.receptionist => const [
            StaffModule.members,
            StaffModule.attendance,
            StaffModule.payments,
            StaffModule.seats,
            StaffModule.enquiry,
          ],
        StaffRole.librarian => const [
            StaffModule.books,
            StaffModule.issueReturn,
            StaffModule.attendance,
          ],
        StaffRole.custom => const [],
      };
}

class Staff {
  final String id;
  final String name;
  final String phone; // 10 digits, no +91
  final String email;
  final StaffRole role;
  final List<String> permissions;

  /// Branches (library ids) this person can work in.
  final List<String> libraryIds;
  final bool active;
  final DateTime? createdAt;

  /// Set once the person has logged in with their phone at least once.
  final bool hasLoggedIn;

  const Staff({
    required this.id,
    required this.name,
    required this.phone,
    this.email = '',
    this.role = StaffRole.receptionist,
    this.permissions = const [],
    this.libraryIds = const [],
    this.active = true,
    this.createdAt,
    this.hasLoggedIn = false,
  });

  factory Staff.fromMap(Map<String, dynamic> m) => Staff(
        id: m['id'].toString(),
        name: m['name'] ?? '',
        phone: (m['phone'] ?? '').toString(),
        email: m['email'] ?? '',
        role: StaffRole.values.firstWhere((r) => r.name == m['role'],
            orElse: () => StaffRole.custom),
        permissions: ((m['permissions'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        libraryIds: ((m['library_ids'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        active: m['active'] != false,
        createdAt: DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal(),
        hasLoggedIn: m['auth_user_id'] != null,
      );

  Map<String, dynamic> toMap() => {
        'name': name,
        'phone': phone,
        'email': email,
        'role': role.name,
        'permissions': permissions,
        'library_ids': libraryIds,
        'active': active,
      };

  Staff copyWith({
    String? name,
    String? phone,
    String? email,
    StaffRole? role,
    List<String>? permissions,
    List<String>? libraryIds,
    bool? active,
  }) =>
      Staff(
        id: id,
        name: name ?? this.name,
        phone: phone ?? this.phone,
        email: email ?? this.email,
        role: role ?? this.role,
        permissions: permissions ?? this.permissions,
        libraryIds: libraryIds ?? this.libraryIds,
        active: active ?? this.active,
        createdAt: createdAt,
        hasLoggedIn: hasLoggedIn,
      );
}
