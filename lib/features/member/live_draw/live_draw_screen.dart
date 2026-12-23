import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/init/dio_network.dart';
import 'package:niya_equb/core/init/network_constant.dart';

// ===========================================================================
// Data
// ===========================================================================

class LiveSlice {
  final int id;
  final String label;
  final String short;
  final int seats;
  final double start;
  final double end;
  final double chance;
  final Color color;
  final bool mine;

  const LiveSlice({
    required this.id,
    required this.label,
    required this.short,
    required this.seats,
    required this.start,
    required this.end,
    required this.chance,
    required this.color,
    required this.mine,
  });

  factory LiveSlice.fromJson(Map<String, dynamic> j) => LiveSlice(
        id: _int(j['id']),
        label: '${j['label'] ?? ''}',
        short: '${j['short'] ?? ''}',
        seats: _int(j['seats'], 1),
        start: _dbl(j['start']),
        end: _dbl(j['end']),
        chance: _dbl(j['chance']),
        color: _hex('${j['color'] ?? ''}'),
        mine: j['mine'] == true,
      );
}

class LiveSpin {
  final int groupId;
  final String label;
  final bool mine;
  final double stop;
  final int durationMs;
  final int startsAtMs;
  final int index;
  final int total;

  const LiveSpin({
    required this.groupId,
    required this.label,
    required this.mine,
    required this.stop,
    required this.durationMs,
    required this.startsAtMs,
    required this.index,
    required this.total,
  });

  String get key => '$startsAtMs:$groupId';

  factory LiveSpin.fromJson(Map<String, dynamic> j) => LiveSpin(
        groupId: _int(j['group_id']),
        label: '${j['label'] ?? ''}',
        mine: j['mine'] == true,
        stop: _dbl(j['stop']),
        durationMs: _int(j['duration_ms'], 7000),
        startsAtMs: _int(j['starts_at_ms']),
        index: _int(j['index']),
        total: _int(j['total'], 1),
      );
}

class LiveWinner {
  final int groupId;
  final String label;
  final int seats;
  final bool mine;

  const LiveWinner({
    required this.groupId,
    required this.label,
    required this.seats,
    required this.mine,
  });

  factory LiveWinner.fromJson(Map<String, dynamic> j) => LiveWinner(
        groupId: _int(j['group_id']),
        label: '${j['label'] ?? ''}',
        seats: _int(j['seats'], 1),
        mine: j['mine'] == true,
      );
}

class LiveDrawState {
  final int id;
  final int seq;
  final bool isLive;
  final String equbName;
  final int? round;
  final String phase;
  final int? target;
  final List<LiveSlice> slices;
  final LiveSpin? spin;
  final List<LiveWinner> winners;
  final bool iWon;
  final int viewers;
  final int serverNowMs;

  const LiveDrawState({
    required this.id,
    required this.seq,
    required this.isLive,
    required this.equbName,
    required this.round,
    required this.phase,
    required this.target,
    required this.slices,
    required this.spin,
    required this.winners,
    required this.iWon,
    required this.viewers,
    required this.serverNowMs,
  });

  LiveSlice? get mySlice {
    for (final s in slices) {
      if (s.mine) return s;
    }
    return null;
  }

  factory LiveDrawState.fromJson(Map<String, dynamic> j) => LiveDrawState(
        id: _int(j['id']),
        seq: _int(j['seq']),
        isLive: j['status'] == 'live',
        equbName: '${j['equb_name'] ?? 'Equb'}',
        round: j['round_number'] == null ? null : _int(j['round_number']),
        phase: '${j['phase'] ?? 'waiting'}',
        target: j['target'] == null ? null : _int(j['target']),
        slices: ((j['slices'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => LiveSlice.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        spin: j['spin'] is Map
            ? LiveSpin.fromJson(Map<String, dynamic>.from(j['spin'] as Map))
            : null,
        winners: ((j['winners'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => LiveWinner.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        iWon: j['i_won'] == true,
        viewers: _int(j['viewers']),
        serverNowMs: _int(j['server_now_ms']),
      );
}

int _int(dynamic v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback);
double _dbl(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
Color _hex(String hex) {
  final h = hex.replaceAll('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return v == null ? const Color(0xFF8C1C35) : Color(v);
}

/// Small client for the two live-draw endpoints.
class LiveDrawApi {
  static Dio get _dio => DioNetwork.appAPI;

  /// Live draws the member can watch now: `[{id, equb_name, phase, viewers}]`.
  static Future<List<Map<String, dynamic>>> active() async {
    try {
      final res = await _dio
          .get(MemberEndpoints.liveDrawsActive())
          .timeout(const Duration(seconds: 8));
      final data = res.data is Map ? (res.data as Map)['data'] : null;
      return (data as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<LiveDrawState?> fetch(int id) async {
    final res = await _dio
        .get(MemberEndpoints.liveDraw(id))
        .timeout(const Duration(seconds: 6));
    final data = res.data is Map ? (res.data as Map)['data'] : null;
    return data is Map ? LiveDrawState.fromJson(Map<String, dynamic>.from(data)) : null;
  }
}

// ===========================================================================
// Screen
// ===========================================================================

/// The live draw, as members watch it.
///
/// The host runs the draw on the admin Live Draw page with "Activate live" on.
/// This screen asks the server about once a second and turns the same wheel:
/// a spin is scheduled a couple of seconds ahead on the server's clock, and
/// the phone corrects for the difference between its own clock and the
/// server's, so every phone and the host's screen start and stop together.
/// The winner is decided by the server before the wheel moves; the wheel
/// only shows it.
class LiveDrawScreen extends StatefulWidget {
  static const String routeName = '/live-draw';

  final int sessionId;

  const LiveDrawScreen({super.key, required this.sessionId});

  @override
  State<LiveDrawScreen> createState() => _LiveDrawScreenState();
}

class _LiveDrawScreenState extends State<LiveDrawScreen>
    with SingleTickerProviderStateMixin {
  static const _bg1 = Color(0xFF14050B);
  static const _bg2 = Color(0xFF3A0B1C);
  static const _gold = Color(0xFFF5B301);
  static const _gold2 = Color(0xFFFFD866);

  LiveDrawState? _state;
  String? _error;
  Timer? _poll;
  bool _fetching = false;

  /// server clock − phone clock, from the best (fastest) round trip so far.
  int _offsetMs = 0;
  int _bestRtt = 1 << 30;

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  final ValueNotifier<double> _rotation = ValueNotifier(0);
  final ValueNotifier<int> _bulbs = ValueNotifier(0);

  // The spin being shown.
  String? _handledSpin;
  int? _spinStartLocal;
  int _spinDuration = 7000;
  double _spinFrom = 0;
  double _spinDelta = 0;
  LiveSpin? _activeSpin;

  // Winner reveal.
  LiveSpin? _revealed;
  final List<_Confetti> _confetti = [];
  final ValueNotifier<int> _confettiTick = ValueNotifier(0);

  int get _nowLocal => DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ticker.dispose();
    _rotation.dispose();
    _bulbs.dispose();
    _confettiTick.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_fetching || !mounted) return;
    _fetching = true;
    final t0 = _nowLocal;
    try {
      final s = await LiveDrawApi.fetch(widget.sessionId);
      final t1 = _nowLocal;
      if (!mounted || s == null) return;

      final rtt = t1 - t0;
      if (rtt <= _bestRtt + 40) {
        _bestRtt = math.min(_bestRtt, rtt);
        _offsetMs = s.serverNowMs - (t0 + rtt ~/ 2);
      }

      final previous = _state;
      setState(() {
        _state = s;
        _error = null;
      });
      _applySpin(s);

      // Ended: one more look at the results is enough.
      if (!s.isLive && previous?.isLive != false) {
        _poll?.cancel();
        _poll = Timer.periodic(const Duration(seconds: 10), (_) => _load());
      }
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 404) {
        _poll?.cancel();
        setState(() => _error = 'This live draw is not available.'.tr);
      }
    } catch (_) {
      // A missed poll is just the next poll's job.
    } finally {
      _fetching = false;
    }
  }

  /// Start (or catch up with) a spin the first time it is seen.
  void _applySpin(LiveDrawState s) {
    final spin = s.spin;
    if (spin == null || spin.key == _handledSpin) return;
    _handledSpin = spin.key;

    final full = math.pi * 2;
    // The point `stop` of the wheel ends under the pointer at the top.
    final current = _rotation.value;
    final wanted = -spin.stop * full;
    var delta = (wanted - current) % full;
    if (delta < 0) delta += full;
    delta += full * 6;

    final startLocal = spin.startsAtMs - _offsetMs;
    final end = startLocal + spin.durationMs;

    if (_nowLocal >= end) {
      // Joined after it finished: land on the result straight away.
      _rotation.value = current + delta;
      _activeSpin = null;
      _spinStartLocal = null;
      if (_nowLocal - end < 60000) _reveal(spin, celebrate: false);
      return;
    }

    _revealed = null;
    _activeSpin = spin;
    _spinStartLocal = startLocal;
    _spinDuration = spin.durationMs;
    _spinFrom = current;
    _spinDelta = delta;
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;

    final start = _spinStartLocal;
    if (start != null && _activeSpin != null) {
      final t = (_nowLocal - start) / _spinDuration;
      if (t < 0) {
        _rotation.value += 0.6 * dt; // gentle turn until the shared start
      } else if (t < 1) {
        final eased = 1 - math.pow(1 - t, 4).toDouble();
        _rotation.value = _spinFrom + _spinDelta * eased;
        _bulbs.value = elapsed.inMilliseconds ~/ 90; // fast chase while spinning
      } else {
        _rotation.value = _spinFrom + _spinDelta;
        final done = _activeSpin!;
        _activeSpin = null;
        _spinStartLocal = null;
        _reveal(done, celebrate: true);
      }
    } else {
      final phase = _state?.phase;
      final speed = phase == 'drawing' ? 2.2 : (phase == 'waiting' ? 0.12 : 0.0);
      if (speed > 0 && (_state?.isLive ?? false)) _rotation.value += speed * dt;
      _bulbs.value = elapsed.inMilliseconds ~/ (phase == 'drawing' ? 150 : 600);
    }

    if (_confetti.isNotEmpty) {
      for (final c in _confetti) {
        c.step(dt);
      }
      _confetti.removeWhere((c) => c.y > 1.3);
      _confettiTick.value++;
    }
  }

  void _reveal(LiveSpin spin, {required bool celebrate}) {
    if (!mounted) return;
    setState(() => _revealed = spin);
    if (celebrate) {
      final rnd = math.Random();
      final colors = [_gold, _gold2, Colors.white, const Color(0xFFE11D48), const Color(0xFF22C55E)];
      final count = spin.mine ? 160 : 70;
      for (var i = 0; i < count; i++) {
        _confetti.add(_Confetti(
          x: 0.5 + (rnd.nextDouble() - 0.5) * 0.2,
          y: 0.35,
          vx: (rnd.nextDouble() - 0.5) * 1.4,
          vy: -rnd.nextDouble() * 1.4 - 0.4,
          size: 5 + rnd.nextDouble() * 6,
          spin: rnd.nextDouble() * 6,
          color: colors[rnd.nextInt(colors.length)],
        ));
      }
    }
  }

  // ---------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------

  String _statusText(LiveDrawState s) {
    if (!s.isLive) return 'The live draw has ended'.tr;
    if (_activeSpin != null) {
      final sp = _activeSpin!;
      return sp.total > 1
          ? '${'Spinning for winner'.tr} ${sp.index + 1} / ${sp.total}'
          : 'Spinning…'.tr;
    }
    if (_revealed != null) {
      return '${_revealed!.label}${_revealed!.mine ? ' (${'You'.tr})' : ''} ${'won!'.tr}';
    }
    switch (s.phase) {
      case 'drawing':
        return 'Drawing the winners…'.tr;
      case 'revealed':
        return 'Winner revealed'.tr;
      default:
        return 'Waiting for the host to spin…'.tr;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;

    return Scaffold(
      backgroundColor: _bg1,
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.4),
            radius: 1.2,
            colors: [_bg2, _bg1],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _topBar(s),
                  Expanded(
                    child: _error != null
                        ? _message(Icons.portable_wifi_off_rounded, _error!)
                        : s == null
                            ? const Center(child: CircularProgressIndicator(color: _gold))
                            : _body(s),
                  ),
                ],
              ),
              // Confetti over everything.
              IgnorePointer(
                child: ValueListenableBuilder<int>(
                  valueListenable: _confettiTick,
                  builder: (_, _, _) => CustomPaint(
                    size: Size.infinite,
                    painter: _ConfettiPainter(List.of(_confetti)),
                  ),
                ),
              ),
              if (_revealed != null && s != null) _winnerCard(s, _revealed!),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(LiveDrawState? s) {
    final live = s?.isLive ?? true;
    return Padding(
      padding: EdgeInsets.fromLTRB(4.w, 4.h, 14.w, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white),
          ),
          Expanded(
            child: Text(
              'Live Draw'.tr,
              style: TextStyle(color: Colors.white, fontSize: 17.sp, fontWeight: FontWeight.w800),
            ),
          ),
          if (s != null && live) ...[
            Icon(Icons.visibility_rounded, size: 15.sp, color: Colors.white60),
            SizedBox(width: 4.w),
            Text('${s.viewers}',
                style: TextStyle(color: Colors.white70, fontSize: 12.sp, fontWeight: FontWeight.w700)),
            SizedBox(width: 10.w),
          ],
          _LivePill(live: live),
        ],
      ),
    );
  }

  Widget _message(IconData icon, String text) => Center(
        child: Padding(
          padding: EdgeInsets.all(32.r),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48.sp, color: Colors.white38),
              SizedBox(height: 12.h),
              Text(text,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 14.sp)),
            ],
          ),
        ),
      );

  Widget _body(LiveDrawState s) {
    final width = MediaQuery.sizeOf(context).width;
    final wheelSize = math.min(width - 40.w, 380.0);
    final mine = s.mySlice;

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 6.h, 16.w, 28.h),
      children: [
        Center(
          child: Text(
            s.equbName,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 20.sp,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.3,
            ),
          ),
        ),
        SizedBox(height: 8.h),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8.w,
          children: [
            if (s.round != null) _chip('${'Round'.tr} ${s.round}'),
            _chip('${s.slices.length} ${'on the wheel'.tr}'),
            if (s.target != null) _chip('${s.target} ${'winning members'.tr}'),
          ],
        ),
        SizedBox(height: 14.h),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(
            _statusText(s),
            key: ValueKey(_statusText(s)),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _gold2,
              fontSize: 15.sp,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        SizedBox(height: 14.h),

        // ---- The wheel -------------------------------------------------
        Center(
          child: SizedBox(
            width: wheelSize,
            height: wheelSize + 18,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Positioned(
                  top: 18,
                  child: SizedBox(
                    width: wheelSize,
                    height: wheelSize,
                    child: s.slices.isEmpty
                        ? _emptyWheel()
                        : CustomPaint(
                            painter: _WheelPainter(
                              slices: s.slices,
                              rotation: _rotation,
                              bulbs: _bulbs,
                              highlight: _revealed?.groupId,
                            ),
                          ),
                  ),
                ),
                // Pointer
                const _Pointer(),
              ],
            ),
          ),
        ),
        SizedBox(height: 18.h),

        // ---- Your place ------------------------------------------------
        _yourPlace(s, mine),

        if (s.winners.isNotEmpty) ...[
          SizedBox(height: 16.h),
          _sectionTitle('Winners this round'.tr),
          SizedBox(height: 8.h),
          Wrap(
            spacing: 8.w,
            runSpacing: 8.h,
            children: [
              for (final w in s.winners)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: w.mine
                          ? [_gold2, _gold]
                          : [Colors.white.withValues(alpha: 0.12), Colors.white.withValues(alpha: 0.06)],
                    ),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _gold.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    '🏆 ${w.label}${w.mine ? ' (${'You'.tr})' : ''}',
                    style: TextStyle(
                      color: w.mine ? const Color(0xFF2B1600) : Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5.sp,
                    ),
                  ),
                ),
            ],
          ),
        ],

        if (s.slices.isNotEmpty) ...[
          SizedBox(height: 18.h),
          _sectionTitle('On the wheel'.tr),
          SizedBox(height: 8.h),
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16.r),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              children: [
                for (final sl in [...s.slices]..sort((a, b) => b.chance.compareTo(a.chance)))
                  _participantRow(sl),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _emptyWheel() => Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: _gold, width: 10),
          color: Colors.white.withValues(alpha: 0.04),
        ),
        child: Center(
          child: Text(
            'The host is setting up the wheel…'.tr,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 13.sp),
          ),
        ),
      );

  Widget _chip(String text) => Container(
        padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 4.h),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Text(text,
            style: TextStyle(color: Colors.white70, fontSize: 11.sp, fontWeight: FontWeight.w700)),
      );

  Widget _sectionTitle(String t) => Text(
        t.toUpperCase(),
        style: TextStyle(
          color: Colors.white54,
          fontSize: 11.sp,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
        ),
      );

  Widget _yourPlace(LiveDrawState s, LiveSlice? mine) {
    final won = s.iWon;
    final title = won
        ? 'You won this round!'.tr
        : mine != null
            ? '${'Your place'.tr}: ${mine.label}'
            : 'You are not on this wheel'.tr;
    final sub = won
        ? 'Congratulations — the payout will follow.'.tr
        : mine != null
            ? '${'Your chance this spin'.tr}: ${mine.chance.toStringAsFixed(1)}%'
            : 'Your place has already won, or is held back this round.'.tr;

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: won || mine != null
              ? [_gold.withValues(alpha: 0.22), _gold.withValues(alpha: 0.06)]
              : [Colors.white.withValues(alpha: 0.07), Colors.white.withValues(alpha: 0.03)],
        ),
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: (won || mine != null ? _gold : Colors.white).withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Container(
            width: 44.r,
            height: 44.r,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: mine?.color ?? Colors.white12,
              border: Border.all(color: _gold2, width: 2),
            ),
            child: Center(
              child: Text(
                won ? '🏆' : (mine != null ? mine.short : '–'),
                style: TextStyle(color: Colors.white, fontSize: 16.sp, fontWeight: FontWeight.w900),
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(color: Colors.white, fontSize: 14.sp, fontWeight: FontWeight.w800)),
                SizedBox(height: 3.h),
                Text(sub, style: TextStyle(color: Colors.white70, fontSize: 12.sp)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _participantRow(LiveSlice sl) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
      decoration: BoxDecoration(
        color: sl.mine ? _gold.withValues(alpha: 0.12) : null,
        border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
      ),
      child: Row(
        children: [
          Container(
            width: 12.r,
            height: 12.r,
            decoration: BoxDecoration(color: sl.color, borderRadius: BorderRadius.circular(4.r)),
          ),
          SizedBox(width: 10.w),
          Expanded(
            child: Text(
              sl.seats > 1 ? '${sl.label} · ${sl.seats} ${'members'.tr}' : sl.label,
              style: TextStyle(
                color: Colors.white,
                fontSize: 13.sp,
                fontWeight: sl.mine ? FontWeight.w900 : FontWeight.w600,
              ),
            ),
          ),
          if (sl.mine)
            Container(
              margin: EdgeInsets.only(right: 8.w),
              padding: EdgeInsets.symmetric(horizontal: 7.w, vertical: 2.h),
              decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(6.r)),
              child: Text('YOU'.tr,
                  style: TextStyle(color: const Color(0xFF2B1600), fontSize: 10.sp, fontWeight: FontWeight.w900)),
            ),
          SizedBox(
            width: 56.w,
            child: Text(
              '${sl.chance.toStringAsFixed(1)}%',
              textAlign: TextAlign.right,
              style: TextStyle(color: Colors.white70, fontSize: 12.sp, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _winnerCard(LiveDrawState s, LiveSpin w) {
    final mine = w.mine;
    return Positioned.fill(
      child: GestureDetector(
        onTap: () => setState(() => _revealed = null),
        child: Container(
          color: Colors.black.withValues(alpha: 0.55),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: 28.w),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.7, end: 1),
            duration: const Duration(milliseconds: 420),
            curve: Curves.elasticOut,
            builder: (_, v, child) => Transform.scale(scale: v, child: child),
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(22.w, 26.h, 22.w, 18.h),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: mine
                      ? [const Color(0xFF4A2A00), const Color(0xFF1E1000)]
                      : [const Color(0xFF2A0A16), const Color(0xFF14050B)],
                ),
                borderRadius: BorderRadius.circular(26.r),
                border: Border.all(color: _gold, width: 1.5),
                boxShadow: [BoxShadow(color: _gold.withValues(alpha: 0.35), blurRadius: 40)],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(mine ? '🎉' : '🏆', style: TextStyle(fontSize: 52.sp)),
                  SizedBox(height: 6.h),
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 4.h),
                    decoration: BoxDecoration(
                      color: _gold.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      w.total > 1 ? '${'WINNER'.tr} ${w.index + 1} / ${w.total}' : 'WINNER'.tr,
                      style: TextStyle(color: _gold2, fontSize: 11.sp, fontWeight: FontWeight.w900, letterSpacing: 1.5),
                    ),
                  ),
                  SizedBox(height: 12.h),
                  Text(
                    mine ? '${w.label} (${'You'.tr})' : w.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 26.sp, fontWeight: FontWeight.w900),
                  ),
                  SizedBox(height: 8.h),
                  Text(
                    mine
                        ? 'Congratulations! Your place won this draw.'.tr
                        : (s.mySlice != null
                            ? 'Not this time — your place is still in the next spins.'.tr
                            : 'Good luck next round!'.tr),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 13.5.sp, height: 1.4),
                  ),
                  SizedBox(height: 18.h),
                  SizedBox(
                    width: double.infinity,
                    height: 46.h,
                    child: ElevatedButton(
                      onPressed: () => setState(() => _revealed = null),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _gold,
                        foregroundColor: const Color(0xFF2B1600),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14.r)),
                        elevation: 0,
                      ),
                      child: Text(
                        s.isLive ? 'Keep watching'.tr : 'Close'.tr,
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14.sp),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// Pieces
// ===========================================================================

class _LivePill extends StatefulWidget {
  final bool live;
  const _LivePill({required this.live});

  @override
  State<_LivePill> createState() => _LivePillState();
}

class _LivePillState extends State<_LivePill> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.live) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 5.h),
        decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(999)),
        child: Text('ENDED'.tr,
            style: TextStyle(color: Colors.white70, fontSize: 11.sp, fontWeight: FontWeight.w900, letterSpacing: 1)),
      );
    }
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 5.h),
      decoration: BoxDecoration(
        color: const Color(0xFFDC2626),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [BoxShadow(color: const Color(0xFFDC2626).withValues(alpha: 0.5), blurRadius: 12)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween(begin: 1.0, end: 0.2).animate(_c),
            child: Container(
              width: 7.r,
              height: 7.r,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            ),
          ),
          SizedBox(width: 6.w),
          Text('LIVE',
              style: TextStyle(color: Colors.white, fontSize: 11.sp, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        ],
      ),
    );
  }
}

class _Pointer extends StatelessWidget {
  const _Pointer();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: const Size(34, 42), painter: _PointerPainter());
  }
}

class _PointerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, size.height)
      ..lineTo(0, 6)
      ..quadraticBezierTo(size.width / 2, -4, size.width, 6)
      ..close();
    canvas.drawShadow(path, Colors.black, 6, false);
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFE28A), Color(0xFFE09B00)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(path, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFF7A4E00));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _WheelPainter extends CustomPainter {
  final List<LiveSlice> slices;
  final ValueNotifier<double> rotation;
  final ValueNotifier<int> bulbs;
  final int? highlight;

  _WheelPainter({
    required this.slices,
    required this.rotation,
    required this.bulbs,
    required this.highlight,
  }) : super(repaint: Listenable.merge([rotation, bulbs]));

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2;
    final rim = math.max(10.0, size.width * 0.04);
    final r = outer - rim - 2;
    const full = math.pi * 2;

    // Rim
    canvas.drawCircle(
      c,
      outer - rim / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = rim
        ..shader = const SweepGradient(
          colors: [Color(0xFFFFE28A), Color(0xFFD99A00), Color(0xFFFFE28A), Color(0xFFB87900), Color(0xFFFFE28A)],
        ).createShader(Rect.fromCircle(center: c, radius: outer)),
    );

    // Bulbs
    const n = 24;
    for (var i = 0; i < n; i++) {
      final a = i / n * full;
      final p = c + Offset(math.cos(a), math.sin(a)) * (outer - rim / 2);
      final on = (i + bulbs.value) % 2 == 0;
      canvas.drawCircle(
        p,
        rim * 0.22,
        Paint()..color = on ? const Color(0xFFFFF7D6) : const Color(0xFF8A5A00),
      );
    }

    // Slices — angle 0 at the top, clockwise; the pointer is at the top.
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(rotation.value);

    for (final s in slices) {
      final a0 = -math.pi / 2 + s.start * full;
      final sweep = math.max(0.0001, (s.end - s.start) * full);
      final rect = Rect.fromCircle(center: Offset.zero, radius: r);
      final won = highlight == s.id;

      canvas.drawArc(
        rect,
        a0,
        sweep,
        true,
        Paint()
          ..shader = RadialGradient(
            colors: [Color.lerp(s.color, Colors.white, 0.18)!, s.color, Color.lerp(s.color, Colors.black, 0.25)!],
            stops: const [0.0, 0.65, 1.0],
          ).createShader(rect),
      );
      canvas.drawArc(rect, a0, sweep, true, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.black.withValues(alpha: 0.35));

      if (s.mine || won) {
        canvas.drawArc(
          rect.deflate(2),
          a0,
          sweep,
          true,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = won ? 5 : 3.5
            ..color = won ? Colors.white : const Color(0xFFFFD866),
        );
      }

      // Label along the slice.
      if (sweep > 0.12) {
        final mid = a0 + sweep / 2;
        canvas.save();
        canvas.rotate(mid);
        final text = s.mine ? '${s.short} • YOU' : s.short;
        final fs = math.max(9.0, math.min(size.width * 0.045, sweep * r * 0.35));
        final tp = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              color: Colors.white,
              fontSize: fs,
              fontWeight: FontWeight.w900,
              shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: r * 0.62);
        tp.paint(canvas, Offset(r * 0.92 - tp.width, -tp.height / 2));
        canvas.restore();
      }
    }
    canvas.restore();

    // Hub
    canvas.drawCircle(c, r * 0.17, Paint()..color = const Color(0xFF14050B));
    canvas.drawCircle(
      c,
      r * 0.17,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = const Color(0xFFF5B301),
    );
    final hub = TextPainter(
      text: TextSpan(
        text: 'NIYA',
        style: TextStyle(color: const Color(0xFFFFD866), fontWeight: FontWeight.w900, fontSize: r * 0.075, letterSpacing: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hub.paint(canvas, c - Offset(hub.width / 2, hub.height / 2));
  }

  @override
  bool shouldRepaint(covariant _WheelPainter old) =>
      old.slices != slices || old.highlight != highlight;
}

class _Confetti {
  double x, y, vx, vy, size, spin, angle = 0;
  final Color color;

  _Confetti({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.size,
    required this.spin,
    required this.color,
  });

  void step(double dt) {
    vy += 1.6 * dt;
    x += vx * dt * 0.6;
    y += vy * dt * 0.6;
    angle += spin * dt;
  }
}

class _ConfettiPainter extends CustomPainter {
  final List<_Confetti> parts;
  _ConfettiPainter(this.parts);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in parts) {
      canvas.save();
      canvas.translate(p.x * size.width, p.y * size.height);
      canvas.rotate(p.angle);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size / 2),
        Paint()..color = p.color,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter old) => true;
}
