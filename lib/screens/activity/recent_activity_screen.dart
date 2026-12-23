import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../data/repo.dart';
import '../../models/models.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

/// Recent book issues / returns — moved off the dashboard into its own
/// screen (Dashboard ⋮ → Recent Activity, or the drawer).
class RecentActivityScreen extends StatefulWidget {
  const RecentActivityScreen({super.key});

  @override
  State<RecentActivityScreen> createState() => _RecentActivityScreenState();
}

class _RecentActivityScreenState extends State<RecentActivityScreen> {
  late Future<List<Transaction>> _future = _load();

  Future<List<Transaction>> _load() async {
    // warm the photo cache so every row shows the member's photo
    try {
      await Repo.instance.members();
    } catch (_) {}
    return Repo.instance.recentActivity(limit: 60);
  }

  String _timeAgo(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('d MMM').format(t);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(title: const Text('Recent Activity')),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async {
          setState(() => _future = _load());
          await _future;
        },
        child: FutureBuilder<List<Transaction>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return Center(
                  child: CircularProgressIndicator(color: AppColors.primary));
            }
            final acts = snap.data ?? const <Transaction>[];
            if (acts.isEmpty) {
              return ListView(children: const [
                SizedBox(height: 80),
                EmptyState(
                    icon: Icons.history_rounded,
                    title: 'No activity yet',
                    subtitle: 'Issue or return a book to see it here.'),
              ]);
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
              itemCount: acts.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, i) {
                final t = acts[i];
                return PremiumCard(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Avatar(
                          name: t.memberName,
                          url: Repo.instance.photoOf(t.memberId),
                          radius: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(t.bookTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.lexend(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14.5,
                                          color: AppColors.ink)),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                    t.isReturn
                                        ? Icons.south_west_rounded
                                        : Icons.north_east_rounded,
                                    size: 14,
                                    color: t.isReturn
                                        ? AppColors.success
                                        : AppColors.info),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                                '${t.isReturn ? 'Returned by' : 'Issued to'} ${t.memberName}',
                                style: GoogleFonts.lexend(
                                    fontSize: 12, color: AppColors.inkSoft)),
                          ],
                        ),
                      ),
                      Text(_timeAgo(t.time),
                          style: GoogleFonts.lexend(
                              fontSize: 11.5, color: AppColors.inkFaint)),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
