import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../models/extras.dart';
import '../theme/app_colors.dart';
import 'extras_repo.dart';
import 'repo.dart';

/// Where tapping a notification should take the admin.
enum NoticeTarget {
  overdueFees,
  pendingFees,
  expiring,
  overdueBooks,
  requests,
  today,
}

class AppNotice {
  final IconData icon;
  final Color color;
  final Color bg;
  final String title;
  final String body;
  final NoticeTarget target;
  final int priority; // lower shows first

  const AppNotice({
    required this.icon,
    required this.color,
    required this.bg,
    required this.title,
    required this.body,
    required this.target,
    this.priority = 5,
  });
}

/// Builds the admin's notification list from live data — overdue fees,
/// memberships expiring / expired, overdue books, member requests, and
/// today's birthdays & follow-ups. Nothing is stored; it is always current.
class NotificationsRepo {
  NotificationsRepo._();
  static final instance = NotificationsRepo._();

  final _rupee =
      NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  /// Notices the admin has already opened the panel for, keyed by
  /// title+body. Used only for the unread badge.
  final Set<String> _seen = {};

  static String _key(AppNotice n) => '${n.title}|${n.body}';

  void markAllSeen(List<AppNotice> list) => _seen.addAll(list.map(_key));

  int unreadCount(List<AppNotice> list) =>
      list.where((n) => !_seen.contains(_key(n))).length;

  Future<List<AppNotice>> load() async {
    final out = <AppNotice>[];
    Future<T?> safe<T>(Future<T> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    final pays = await safe(Repo.instance.payments()) ?? const <Payment>[];
    final overdue = pays.where((p) => p.status == PaymentStatus.overdue);
    if (overdue.isNotEmpty) {
      final amt = overdue.fold<double>(0, (s, p) => s + p.amount);
      final names = overdue.map((p) => p.memberName).toSet();
      out.add(AppNotice(
        icon: Icons.warning_amber_rounded,
        color: AppColors.danger,
        bg: AppColors.dangerBg,
        title: 'Overdue fees: ${_rupee.format(amt)}',
        body: '${names.length} member(s): ${names.take(3).join(', ')}'
            '${names.length > 3 ? '…' : ''}',
        target: NoticeTarget.overdueFees,
        priority: 0,
      ));
    }
    final pending = pays.where((p) => p.status == PaymentStatus.pending);
    if (pending.isNotEmpty) {
      final amt = pending.fold<double>(0, (s, p) => s + p.amount);
      out.add(AppNotice(
        icon: Icons.schedule_rounded,
        color: AppColors.warning,
        bg: AppColors.warningBg,
        title: 'Pending fees: ${_rupee.format(amt)}',
        body: '${pending.length} payment(s) waiting to be collected',
        target: NoticeTarget.pendingFees,
        priority: 3,
      ));
    }

    final expiring = await safe(Repo.instance.expiringSoon(days: 3)) ??
        const <Member>[];
    final expired = expiring.where((m) => m.expiresAt!.isBefore(DateTime.now()));
    final soon = expiring.where((m) => !m.expiresAt!.isBefore(DateTime.now()));
    if (expired.isNotEmpty) {
      out.add(AppNotice(
        icon: Icons.event_busy_rounded,
        color: AppColors.danger,
        bg: AppColors.dangerBg,
        title: '${expired.length} membership(s) expired',
        body: expired.take(3).map((m) => m.name).join(', '),
        target: NoticeTarget.expiring,
        priority: 1,
      ));
    }
    if (soon.isNotEmpty) {
      out.add(AppNotice(
        icon: Icons.timelapse_rounded,
        color: AppColors.warning,
        bg: AppColors.warningBg,
        title: '${soon.length} membership(s) expiring in 3 days',
        body: soon.take(3).map((m) => m.name).join(', '),
        target: NoticeTarget.expiring,
        priority: 2,
      ));
    }

    final loans = await safe(Repo.instance.overdueLoans()) ?? const <Loan>[];
    if (loans.isNotEmpty) {
      out.add(AppNotice(
        icon: Icons.menu_book_rounded,
        color: AppColors.danger,
        bg: AppColors.dangerBg,
        title: '${loans.length} book(s) overdue',
        body: loans
            .take(3)
            .map((l) => '${l.bookTitle} — ${l.memberName}')
            .join('\n'),
        target: NoticeTarget.overdueBooks,
        priority: 2,
      ));
    }

    final reqs = await safe(
            ExtrasRepo.instance.paymentRequests(pendingOnly: true)) ??
        const <PaymentRequest>[];
    if (reqs.isNotEmpty) {
      out.add(AppNotice(
        icon: Icons.mark_email_unread_rounded,
        color: AppColors.info,
        bg: AppColors.infoBg,
        title: '${reqs.length} new member request(s)',
        body: reqs.take(3).map((r) => r.memberName).join(', '),
        target: NoticeTarget.requests,
        priority: 1,
      ));
    }

    final bdays = await safe(ExtrasRepo.instance.birthdays()) ??
        const <TodayEntry>[];
    final follow = await safe(ExtrasRepo.instance.followUps()) ??
        const <TodayEntry>[];
    if (bdays.isNotEmpty || follow.isNotEmpty) {
      out.add(AppNotice(
        icon: Icons.today_rounded,
        color: AppColors.success,
        bg: AppColors.successBg,
        title: 'Today: ${bdays.length} birthday(s), ${follow.length} follow-up(s)',
        body: [...bdays, ...follow].take(3).map((e) => e.name).join(', '),
        target: NoticeTarget.today,
        priority: 4,
      ));
    }

    out.sort((a, b) => a.priority.compareTo(b.priority));
    return out;
  }
}
