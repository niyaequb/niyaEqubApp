import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/features/member/live_draw/live_draw_screen.dart';

/// "LIVE DRAW NOW" on the home screen, while the host is running a live draw
/// for a wheel the member has a place on. Checks every 20 seconds; shows
/// nothing at all the rest of the time.
class LiveDrawBanner extends StatefulWidget {
  const LiveDrawBanner({super.key});

  @override
  State<LiveDrawBanner> createState() => _LiveDrawBannerState();
}

class _LiveDrawBannerState extends State<LiveDrawBanner>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  List<Map<String, dynamic>> _live = const [];
  Timer? _timer;

  /// Created in initState, never lazily. Lazily, it was first touched in
  /// dispose() whenever no live draw had been shown, and creating a ticker on
  /// a widget being torn down threw. dispose() then never finished, `mounted`
  /// stayed true, and the next 20-second check called setState on a dead
  /// widget: "_lifecycleState != _ElementLifecycle.defunct" (crash, 18 Dec).
  late final AnimationController _pulse;

  /// Set first thing in dispose(), so a check already in flight never
  /// touches this widget again.
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat();
    WidgetsBinding.instance.addObserver(this);
    _check();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Opening the app from the "Live draw is starting" notification.
    if (state == AppLifecycleState.resumed) _check();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    WidgetsBinding.instance.removeObserver(this);
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_disposed) return;

    List<Map<String, dynamic>> list;
    try {
      list = await LiveDrawApi.active();
    } catch (_) {
      // No network: keep what is shown and try again on the next tick.
      return;
    }

    if (_disposed || !mounted) return;
    setState(() => _live = list);
  }

  void _open(int id) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => LiveDrawScreen(sessionId: id)))
        .then((_) => _check());
  }

  @override
  Widget build(BuildContext context) {
    if (_live.isEmpty) return const SizedBox.shrink();
    final first = _live.first;
    final id = first['id'] is int ? first['id'] as int : int.tryParse('${first['id']}') ?? 0;
    final viewers = first['viewers'] ?? 0;
    final drawing = first['phase'] == 'drawing' || first['phase'] == 'spinning';

    return Padding(
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18.r),
          onTap: () => _open(id),
          child: Ink(
            padding: EdgeInsets.all(14.r),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18.r),
              gradient: const LinearGradient(
                colors: [Color(0xFF3A0B1C), Color(0xFF8C1C35)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border.all(color: const Color(0xFFF5B301).withValues(alpha: 0.6)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF8C1C35).withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                // Pulsing live dot over a small wheel glyph.
                SizedBox(
                  width: 46.r,
                  height: 46.r,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ScaleTransition(
                        scale: Tween(begin: 0.8, end: 1.35).animate(
                          CurvedAnimation(parent: _pulse, curve: Curves.easeOut),
                        ),
                        child: FadeTransition(
                          opacity: Tween(begin: 0.6, end: 0.0).animate(_pulse),
                          child: Container(
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 38.r,
                        height: 38.r,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFDC2626),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Icon(Icons.casino_rounded, color: Colors.white, size: 20.sp),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 12.w),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 2.h),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626),
                              borderRadius: BorderRadius.circular(5.r),
                            ),
                            child: Text(
                              'LIVE',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9.5.sp,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                          SizedBox(width: 6.w),
                          Flexible(
                            child: Text(
                              drawing ? 'The wheel is spinning!'.tr : 'Live draw now'.tr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: const Color(0xFFFFD866),
                                fontSize: 13.sp,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 4.h),
                      Text(
                        '${first['equb_name'] ?? 'Equb'} · $viewers ${'watching'.tr}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white70, fontSize: 11.5.sp),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5B301),
                    borderRadius: BorderRadius.circular(12.r),
                  ),
                  child: Text(
                    'Watch'.tr,
                    style: TextStyle(
                      color: const Color(0xFF2B1600),
                      fontSize: 12.5.sp,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
