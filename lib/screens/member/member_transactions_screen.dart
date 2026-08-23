import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/member_repo.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

class _TxnData {
  final List<Transaction> all;
  final List<Transaction> open;
  const _TxnData(this.all, this.open);
}

/// Books the member currently holds, followed by every issue / return on
/// their record.
class MemberTransactionsScreen extends StatefulWidget {
  /// True when the screen is pushed as its own route (from Home) rather than
  /// living inside the member shell's tab stack.
  final bool showAppBar;

  const MemberTransactionsScreen({super.key, this.showAppBar = false});

  @override
  State<MemberTransactionsScreen> createState() =>
      _MemberTransactionsScreenState();
}

class _MemberTransactionsScreenState extends State<MemberTransactionsScreen> {
  late Future<_TxnData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_TxnData> _load() async {
    final all = await MemberRepo.instance.myTransactions();
    final open = await MemberRepo.instance.myOpenLoans();
    return _TxnData(all, open);
  }

  void _reload() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    final body = _body();
    if (!widget.showAppBar) return body;
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('My Books')),
      body: body,
    );
  }

  Widget _body() {
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => _reload(),
      child: FutureBuilder<_TxnData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _TxnData([], []);
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            children: [
              if (d.open.isNotEmpty) ...[
                const SectionHeader(title: 'With you right now'),
                const SizedBox(height: 12),
                ...d.open.map((t) => _openLoanTile(t)),
                const SizedBox(height: 20),
              ],
              const SectionHeader(title: 'History'),
              const SizedBox(height: 12),
              if (d.all.isEmpty)
                const EmptyState(
                    icon: Icons.menu_book_rounded,
                    title: 'No book activity yet',
                    subtitle:
                        'Books issued to you by the library will appear here.')
              else
                ...d.all.map(_historyTile),
            ],
          );
        },
      ),
    );
  }

  Widget _openLoanTile(Transaction t) {
    final due = t.dueAt;
    final overdue = due != null && due.isBefore(DateTime.now());
    final daysLeft = due?.difference(DateTime.now()).inDays;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            TintedIcon(
                icon: Icons.menu_book_rounded,
                color: overdue ? AppColors.danger : AppColors.primary,
                bg: overdue
                    ? AppColors.dangerBg
                    : AppColors.primary.withValues(alpha: 0.10),
                box: 42,
                size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.bookTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 3),
                  Text(
                      due == null
                          ? 'Issued ${DateFormat('d MMM yyyy').format(t.time)}'
                          : overdue
                              ? 'Was due ${DateFormat('d MMM').format(due)} • ${-(daysLeft ?? 0)} days overdue'
                              : 'Due ${DateFormat('d MMM yyyy').format(due)} • $daysLeft days left',
                      style: GoogleFonts.lexend(
                          fontSize: 12,
                          fontWeight: overdue ? FontWeight.w600 : null,
                          color: overdue
                              ? AppColors.danger
                              : AppColors.inkSoft)),
                ],
              ),
            ),
            if (overdue)
              const StatusChip(
                  label: 'Overdue',
                  color: AppColors.danger,
                  bg: AppColors.dangerBg),
          ],
        ),
      ),
    );
  }

  Widget _historyTile(Transaction t) {
    final ret = t.isReturn;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PremiumCard(
        padding: const EdgeInsets.all(13),
        child: Row(
          children: [
            TintedIcon(
                icon: ret
                    ? Icons.assignment_turned_in_rounded
                    : Icons.outbox_rounded,
                color: ret ? AppColors.success : AppColors.info,
                bg: ret ? AppColors.successBg : AppColors.infoBg,
                box: 38,
                size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.bookTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.lexend(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(
                      '${ret ? 'Returned' : 'Issued'} • '
                      '${DateFormat('d MMM yyyy, h:mm a').format(t.time)}',
                      style: GoogleFonts.lexend(
                          fontSize: 12, color: AppColors.inkSoft)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
