import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../data/extras_repo.dart';
import '../data/member_repo.dart';
import '../data/repo.dart';
import '../models/extras.dart';
import '../theme/app_colors.dart';

/// The banner across the top of the dashboard and the member home screen.
///
/// It shows the library's own slides first, then the built-in SuperLibrary
/// ones — whichever of the two the library has switched on under
/// Manage Slider. A library that has uploaded nothing still gets a good
/// looking banner, because the built-in slides are drawn as gradient cards
/// rather than loaded from anywhere.
class SliderBanner extends StatefulWidget {
  /// True on the member side (reads through the member's own session),
  /// false on the admin dashboard.
  final bool forMember;

  /// Width : height of the banner.
  final double aspect;

  /// How long each slide stays before the next one slides in.
  final Duration interval;

  const SliderBanner({
    super.key,
    this.forMember = false,
    this.aspect = 16 / 7,
    this.interval = const Duration(seconds: 5),
  });

  @override
  State<SliderBanner> createState() => _SliderBannerState();
}

class _SliderBannerState extends State<SliderBanner> {
  final _controller = PageController();
  Timer? _timer;

  List<SliderItem> _items = const [];
  int _page = 0;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
    if (!widget.forMember) Repo.revision.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    if (!widget.forMember) Repo.revision.removeListener(_onDataChanged);
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    SliderConfig config;
    try {
      config = widget.forMember
          ? await MemberRepo.instance.sliderConfig()
          : await ExtrasRepo.instance.sliderConfig();
    } catch (_) {
      config = const SliderConfig();
    }
    if (!mounted) return;
    setState(() {
      _items = config.items;
      _loaded = true;
      if (_page >= _items.length) _page = 0;
    });
    _restartTimer();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (_items.length < 2) return;
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_page + 1) % _items.length;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return AspectRatio(
        aspectRatio: widget.aspect,
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.divider,
            borderRadius: BorderRadius.circular(AppColors.rLg),
          ),
        ),
      );
    }
    if (_items.isEmpty) return const SizedBox.shrink();

    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppColors.rLg),
          child: AspectRatio(
            aspectRatio: widget.aspect,
            child: PageView.builder(
              controller: _controller,
              itemCount: _items.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (context, i) => _SlideView(item: _items[i]),
            ),
          ),
        ),
        if (_items.length > 1) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
              _items.length,
              (i) => AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _page ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _page ? AppColors.primary : AppColors.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// One slide. An uploaded image gets a dark scrim so the text stays readable
/// whatever the photo looks like; a built-in slide gets its gradient and a
/// large watermark icon.
class _SlideView extends StatelessWidget {
  final SliderItem item;
  const _SlideView({required this.item});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (item.isImage)
          Image.network(
            item.imageUrl,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _gradient(),
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : Container(color: AppColors.divider),
          )
        else
          _gradient(),

        // Watermark, built-in slides only.
        if (!item.isImage)
          Positioned(
            right: -14,
            bottom: -18,
            child: Icon(item.icon,
                size: 122, color: Colors.white.withValues(alpha: 0.13)),
          ),

        // Readability scrim.
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: item.isImage ? 0.30 : 0.05),
                Colors.black.withValues(alpha: item.isImage ? 0.62 : 0.18),
              ],
            ),
          ),
        ),

        if (item.name.isNotEmpty || item.heading.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.name.isNotEmpty)
                    Text(item.name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          shadows: const [
                            Shadow(blurRadius: 12, color: Colors.black38)
                          ],
                        )),
                  if (item.heading.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(item.heading,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.lexend(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                          color: Colors.white.withValues(alpha: 0.95),
                          shadows: const [
                            Shadow(blurRadius: 10, color: Colors.black38)
                          ],
                        )),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _gradient() => Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: item.gradient,
          ),
        ),
      );
}
