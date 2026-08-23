import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/extras_repo.dart';
import '../../models/extras.dart';
import '../../theme/app_colors.dart';
import '../../widgets/common.dart';

class _TodayData {
  final List<TodayEntry> followUps;
  final List<TodayEntry> birthdays;
  final List<TodayEntry> anniversaries;
  const _TodayData({
    this.followUps = const [],
    this.birthdays = const [],
    this.anniversaries = const [],
  });
}

/// Who the library should reach out to today: follow-ups that are due,
/// birthdays, and marriage anniversaries — each with a one-tap call or
/// WhatsApp, and a message already written.
class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  late Future<_TodayData> _future;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_TodayData> _load() async {
    final repo = ExtrasRepo.instance;
    return _TodayData(
      followUps: await repo.followUps(),
      birthdays: await repo.birthdays(),
      anniversaries: await repo.anniversaries(),
    );
  }

  void _reload() => setState(() => _future = _load());

  // ---- reaching out ----------------------------------------------------
  String _messageFor(TodayEntry e) {
    switch (e.kind) {
      case TodayKind.birthday:
        return 'Happy birthday, ${e.name}! Wishing you a wonderful year '
            'ahead from all of us at the library.';
      case TodayKind.anniversary:
        return 'Happy anniversary, ${e.name}! Warm wishes from all of us at '
            'the library.';
      case TodayKind.followUp:
        return 'Hello ${e.name}, a gentle reminder from the library'
            '${e.detail.startsWith('Due') ? ' — ${e.detail.toLowerCase()} is pending.' : '.'}';
    }
  }

  Future<void> _call(String phone) async {
    final digits = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return _toast('No phone number saved.');
    if (!await launchUrl(Uri.parse('tel:$digits'))) {
      _toast('Could not start the call.');
    }
  }

  Future<void> _whatsapp(TodayEntry e) async {
    final digits = e.phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return _toast('No phone number saved.');
    final to = digits.length == 10 ? '91$digits' : digits;
    final uri = Uri.parse(
        'https://wa.me/$to?text=${Uri.encodeComponent(_messageFor(e))}');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _toast('Could not open WhatsApp.');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.scaffold,
      appBar: AppBar(
        title: const Text('Today'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _reload,
          ),
        ],
      ),
      body: FutureBuilder<_TodayData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Center(
                child: CircularProgressIndicator(color: AppColors.primary));
          }
          final d = snap.data ?? const _TodayData();
          final lists = [d.followUps, d.birthdays, d.anniversaries];
          final current = lists[_tab];

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
            children: [
              Text(DateFormat('EEEE, d MMMM yyyy').format(DateTime.now()),
                  style: GoogleFonts.lexend(
                      fontSize: 13, color: AppColors.inkSoft)),
              const SizedBox(height: 14),
              FilterTabs(
                tabs: [
                  'Follow-ups (${d.followUps.length})',
                  'Birthdays (${d.birthdays.length})',
                  'Anniversaries (${d.anniversaries.length})',
                ],
                selected: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              const SizedBox(height: 16),
              if (current.isEmpty)
                EmptyState(
                  icon: _emptyIcon(),
                  title: _emptyTitle(),
                  subtitle: _emptySubtitle(),
                )
              else
                ...current.map(_row),
            ],
          );
        },
      ),
    );
  }

  IconData _emptyIcon() => switch (_tab) {
        0 => Icons.task_alt_rounded,
        1 => Icons.cake_rounded,
        _ => Icons.favorite_rounded,
      };

  String _emptyTitle() => switch (_tab) {
        0 => 'Nothing to follow up',
        1 => 'No birthdays today',
        _ => 'No anniversaries today',
      };

  String _emptySubtitle() => switch (_tab) {
        0 =>
          'Members with a due reminder set for today, and enquiries marked '
              'for follow-up, will appear here.',
        1 => 'Add a date of birth on a member to see their birthday here.',
        _ =>
          'Add a marriage anniversary on a member to see it here.',
      };

  Widget _row(TodayEntry e) {
    final (icon, color, bg) = switch (e.kind) {
      TodayKind.birthday => (
          Icons.cake_rounded,
          AppColors.warning,
          AppColors.warningBg
        ),
      TodayKind.anniversary => (
          Icons.favorite_rounded,
          AppColors.danger,
          AppColors.dangerBg
        ),
      TodayKind.followUp => (
          Icons.phone_in_talk_rounded,
          AppColors.info,
          AppColors.infoBg
        ),
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PremiumCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                Avatar(name: e.name, url: e.photoUrl, radius: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink)),
                      const SizedBox(height: 2),
                      Text(
                          [
                            if (e.detail.isNotEmpty) e.detail,
                            if (e.phone.isNotEmpty) e.phone,
                          ].join('  •  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.lexend(
                              fontSize: 12, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(AppColors.rSm)),
                  child: Icon(icon, size: 17, color: color),
                ),
                if (e.years != null && e.years! > 0) ...[
                  const SizedBox(width: 8),
                  Text('${e.years}',
                      style: GoogleFonts.lexend(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: color)),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _call(e.phone),
                    icon: const Icon(Icons.call_rounded, size: 16),
                    label: const Text('Call'),
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 10)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _whatsapp(e),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.chat_rounded,
                        size: 16, color: Colors.white),
                    label: Text('WhatsApp',
                        style: GoogleFonts.lexend(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontSize: 13)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
