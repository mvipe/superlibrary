import 'package:flutter_test/flutter_test.dart';
import 'package:super_library/data/repo.dart';
import 'package:super_library/models/models.dart';

void main() {
  test('partial advance without an expiry is retained as plan credit', () {
    final member = Member(
      id: 'member-1',
      memberCode: 'M001',
      name: 'Test Member',
      email: '',
      phone: '',
      status: MemberStatus.active,
      plan: 'Morning',
      dueAmount: -150,
    );

    final summary = Repo.summarize(
      member,
      600,
      const [],
      now: DateTime(2026, 12, 20),
    );

    expect(summary.monthlyFee, 600);
    expect(summary.state, FeeState.advance);
    expect(summary.advance, 150);
    expect(summary.paidTill, isNull);
  });

  test('monthly fee is calculated only from the member selected plans', () {
    final member = Member(
      id: 'member-2',
      memberCode: 'M002',
      name: 'Test Member',
      email: '',
      phone: '',
      status: MemberStatus.active,
      plan: 'Morning',
    );
    const shifts = [
      Shift(
        id: 'morning',
        name: 'Morning',
        startTime: '06:00 AM',
        endTime: '12:00 PM',
        fee: 600,
      ),
      Shift(
        id: 'evening',
        name: 'Evening',
        startTime: '12:00 PM',
        endTime: '06:00 PM',
        fee: 400,
      ),
    ];

    expect(Repo.monthlyFeeFor(member, shifts), 600);
  });
}
