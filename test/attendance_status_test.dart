import 'package:flutter_test/flutter_test.dart';
import 'package:super_library/models/models.dart';

void main() {
  final markedAt = DateTime(2026, 12, 21, 9);

  test('absent and leave are not treated as check-outs', () {
    final absent = AttendanceEntry(
      id: 'absent',
      memberName: 'Member',
      markedAt: markedAt,
      state: AttendanceState.absent,
    );
    final leave = AttendanceEntry(
      id: 'leave',
      memberName: 'Member',
      markedAt: markedAt,
      state: AttendanceState.leave,
    );

    expect(absent.isCheckedOut, isFalse);
    expect(leave.isCheckedOut, isFalse);
    expect(AttendanceState.absent.label, 'Absent');
    expect(AttendanceState.leave.label, 'Leave');
  });

  test('checked-out records remain distinct from attendance status', () {
    final checkedOut = AttendanceEntry(
      id: 'checked-out',
      memberName: 'Member',
      markedAt: markedAt,
      state: AttendanceState.checkedOut,
      checkedOutAt: markedAt.add(const Duration(hours: 4)),
    );

    expect(checkedOut.isCheckedOut, isTrue);
    expect(checkedOut.isIn, isFalse);
  });

  test('check-out uses the database spelling both ways', () {
    expect(AttendanceState.checkedOut.dbValue, 'checked_out');
    final row = AttendanceEntry.fromMap({
      'id': '1',
      'member_name': 'Member',
      'marked_at': '2026-12-21T04:00:00Z',
      'state': 'checked_out',
    });
    expect(row.state, AttendanceState.checkedOut);
    expect(row.isIn, isFalse);
    expect(row.attended, isTrue);
  });

  test('history fills missed days only while the plan was running', () {
    final member = Member(
      id: 'm',
      memberCode: '1',
      name: 'Member',
      email: '',
      phone: '',
      status: MemberStatus.active,
      joinedAt: DateTime(2026, 12, 15),
      expiresAt: DateTime(2026, 12, 20),
    );
    AttendanceEntry on(int day, AttendanceState state) => AttendanceEntry(
        id: '$day-${state.name}',
        memberName: 'Member',
        markedAt: DateTime(2026, 12, day, 9),
        state: state);

    final history = attendanceHistory([
      on(18, AttendanceState.present),
      on(18, AttendanceState.leave), // ignored: they came that day
      on(17, AttendanceState.leave),
    ], member, now: DateTime(2026, 12, 23, 12));

    expect(history.map((a) => '${a.markedAt.day} ${a.state.name}').toList(), [
      '20 absent',
      '19 absent',
      '18 present',
      '17 leave',
      '16 absent',
      '15 absent',
    ]);
  });
}
