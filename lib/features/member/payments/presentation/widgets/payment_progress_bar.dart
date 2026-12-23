import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/features/member/packages/data/repository/ekub_packages_repository.dart';
import 'package:niya_equb/features/member/payments/logic/payment_calculator.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';

/// Where one Equb place stands on payments, worked out from what the server
/// already sends with every membership (`payment_schedule`, `payments`).
///
/// Shown on the home cards, on the Group Equb list and inside both detail
/// screens, so a member can see how far along they are — and whether they
/// are behind — without opening anything.
class PaymentProgress {
  final int totalRounds;
  final int paidRounds;
  final int overdueRounds;
  final bool dueToday;
  final int confirming;
  final double paidAmount;
  final double overdueAmount;
  final double totalAmount;
  final DateTime? nextDue;

  const PaymentProgress({
    required this.totalRounds,
    required this.paidRounds,
    required this.overdueRounds,
    required this.dueToday,
    required this.confirming,
    required this.paidAmount,
    required this.overdueAmount,
    required this.totalAmount,
    required this.nextDue,
  });

  double get paidShare =>
      totalRounds > 0 ? (paidRounds / totalRounds).clamp(0.0, 1.0).toDouble() : 0.0;
  double get overdueShare => totalRounds > 0
      ? (overdueRounds / totalRounds).clamp(0.0, 1.0 - paidShare).toDouble()
      : 0.0;
  int get percent => (paidShare * 100).round();
  bool get isComplete => totalRounds > 0 && paidRounds >= totalRounds;
  bool get hasData => totalRounds > 0 || totalAmount > 0;

  static PaymentProgress? of(EqubMembership m) {
    final amount = m.contributionAmount ?? 0.0;
    final schedule = m.paymentSchedule ?? const <EqubPaymentSchedule>[];
    final today = PaymentCalculator.dayKey(DateTime.now().toIso8601String())!;

    final confirming = (m.payments ?? const <EqubPayment>[])
        .where((p) => p.isPending)
        .length;

    if (schedule.isEmpty) {
      final total = m.expectedTotalAmount ?? 0.0;
      final paid = m.contributedAmount ?? 0.0;
      if (total <= 0 && paid <= 0) return null;
      final rounds = amount > 0 ? (total / amount).round() : 0;
      final paidRounds = amount > 0 ? (paid / amount).floor() : 0;
      return PaymentProgress(
        totalRounds: rounds,
        paidRounds: paidRounds,
        overdueRounds: 0,
        dueToday: false,
        confirming: confirming,
        paidAmount: paid,
        overdueAmount: 0.0,
        totalAmount: total,
        nextDue: null,
      );
    }

    var paid = 0;
    var overdue = 0;
    var dueToday = false;
    DateTime? next;

    for (final round in schedule) {
      if (round.status == 'paid') {
        paid++;
        continue;
      }
      final key = PaymentCalculator.dayKey(round.expectedDate);
      if (key == null) continue;
      final cmp = key.compareTo(today);
      if (cmp < 0) {
        overdue++;
      } else {
        if (cmp == 0) dueToday = true;
        next ??= DateTime.tryParse(key);
      }
    }

    final roundAmount = schedule.first.amount ?? amount;

    return PaymentProgress(
      totalRounds: schedule.length,
      paidRounds: paid,
      overdueRounds: overdue,
      dueToday: dueToday,
      confirming: confirming,
      paidAmount: m.contributedAmount ?? paid * roundAmount,
      overdueAmount: overdue * roundAmount,
      totalAmount: m.expectedTotalAmount ?? schedule.length * roundAmount,
      nextDue: next,
    );
  }
}

String _birr(double v) => '${NumberFormat('#,##0').format(v)} ETB';

/// The bar itself: paid in green, overdue in red, the rest still to come.
///
/// [compact] is the one-line version for list cards; the full version adds
/// the amounts and the next due date underneath.
class PaymentProgressBar extends StatelessWidget {
  final EqubMembership membership;
  final bool compact;

  const PaymentProgressBar({
    super.key,
    required this.membership,
    this.compact = true,
  });

  @override
  Widget build(BuildContext context) {
    final progress = PaymentProgress.of(membership);
    if (progress == null || !progress.hasData) return const SizedBox.shrink();
    return PaymentProgressView(progress: progress, compact: compact);
  }
}

class PaymentProgressView extends StatelessWidget {
  final PaymentProgress progress;
  final bool compact;

  const PaymentProgressView({
    super.key,
    required this.progress,
    this.compact = true,
  });

  @override
  Widget build(BuildContext context) {
    final skin = niya(context);
    final p = progress;

    final (statusText, statusColor, statusIcon) = switch (p) {
      _ when p.isComplete => (
          'All paid'.tr,
          skin.success,
          Icons.verified_rounded,
        ),
      _ when p.overdueRounds > 0 => (
          '${p.overdueRounds} ${'overdue'.tr} · ${_birr(p.overdueAmount)}',
          skin.danger,
          Icons.error_outline_rounded,
        ),
      _ when p.dueToday => (
          'Due today'.tr,
          skin.warning,
          Icons.schedule_rounded,
        ),
      _ => ('Up to date'.tr, skin.success, Icons.check_circle_outline_rounded),
    };

    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(6.r),
      child: SizedBox(
        height: compact ? 7.h : 10.h,
        child: LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            return Stack(
              children: [
                Container(color: skin.line.withValues(alpha: 0.55)),
                // Overdue sits right after what is paid, so the red is the
                // gap between where the member is and where they should be.
                Positioned(
                  left: w * p.paidShare,
                  top: 0,
                  bottom: 0,
                  width: w * p.overdueShare,
                  child: Container(color: skin.danger.withValues(alpha: 0.85)),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: w * p.paidShare,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          skin.success.withValues(alpha: 0.85),
                          skin.success,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    final roundsText = p.totalRounds > 0
        ? '${p.paidRounds}/${p.totalRounds} ${'rounds'.tr}'
        : _birr(p.paidAmount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(statusIcon, size: 13.sp, color: statusColor),
            SizedBox(width: 4.w),
            Expanded(
              child: Text(
                statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: statusColor,
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '$roundsText · ${p.percent}%',
              style: TextStyle(
                color: skin.inkSoft,
                fontSize: 11.sp,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        SizedBox(height: 6.h),
        bar,
        if (!compact) ...[
          SizedBox(height: 8.h),
          Wrap(
            spacing: 12.w,
            runSpacing: 4.h,
            children: [
              _Meta(
                dot: skin.success,
                text: '${'Paid'.tr}: ${_birr(p.paidAmount)}',
              ),
              if (p.totalAmount > 0)
                _Meta(
                  dot: skin.line,
                  text:
                      '${'Left'.tr}: ${_birr((p.totalAmount - p.paidAmount).clamp(0.0, double.infinity).toDouble())}',
                ),
              if (p.nextDue != null && !p.isComplete)
                _Meta(
                  dot: skin.accent,
                  text:
                      '${'Next'.tr}: ${DateFormat('MMM d').format(p.nextDue!)}',
                ),
              if (p.confirming > 0)
                _Meta(
                  dot: skin.warning,
                  text: '${p.confirming} ${'confirming'.tr}',
                ),
            ],
          ),
        ] else if (p.confirming > 0) ...[
          SizedBox(height: 4.h),
          Text(
            '${p.confirming} ${'payment(s) being confirmed by the bank'.tr}',
            style: TextStyle(
              color: skin.warning,
              fontSize: 10.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

class _Meta extends StatelessWidget {
  final Color dot;
  final String text;

  const _Meta({required this.dot, required this.text});

  @override
  Widget build(BuildContext context) {
    final skin = niya(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7.r,
          height: 7.r,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        SizedBox(width: 4.w),
        Text(
          text,
          style: TextStyle(
            color: skin.inkSoft,
            fontSize: 10.5.sp,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// The bar for an Equb known only by its id — the Group Equb list and the
/// Group Equb detail screen, whose payloads do not carry the member's own
/// schedule.
///
/// Reads the member's memberships once (cached copy first, then one network
/// fetch shared by every card on the screen) and shows the place in this
/// Equb. Shows nothing if the member has no place here yet.
class GroupPaymentBar extends StatefulWidget {
  final int groupId;
  final bool compact;

  /// When set, the bar is drawn in its own card under this title — and the
  /// card disappears entirely when the member has no place here.
  final String? cardTitle;

  const GroupPaymentBar({
    super.key,
    required this.groupId,
    this.compact = true,
    this.cardTitle,
  });

  /// Call after a payment so the next build fetches fresh numbers.
  static void invalidate() => _GroupPaymentBarState._shared = null;

  @override
  State<GroupPaymentBar> createState() => _GroupPaymentBarState();
}

class _GroupPaymentBarState extends State<GroupPaymentBar> {
  static Future<List<EqubMembership>>? _shared;
  static DateTime? _fetchedAt;

  List<EqubMembership>? _memberships;

  static Future<List<EqubMembership>> _load() {
    final fresh = _fetchedAt != null &&
        DateTime.now().difference(_fetchedAt!) < const Duration(seconds: 30);
    if (_shared != null && fresh) return _shared!;

    _fetchedAt = DateTime.now();
    final repo = sl<EkubPackagesRepository>();
    return _shared = repo.fetchEqubMemberships().then(
          (r) => r.fold<List<EqubMembership>>(
            (_) => repo.cachedEqubMemberships() ?? const <EqubMembership>[],
            (l) => l,
          ),
        );
  }

  @override
  void initState() {
    super.initState();
    try {
      _memberships = sl<EkubPackagesRepository>().cachedEqubMemberships();
    } catch (_) {}
    unawaited(_load().then((list) {
      if (mounted) setState(() => _memberships = list);
    }).catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final mine = (_memberships ?? const <EqubMembership>[])
        .where((m) => m.equbGroupId == widget.groupId)
        .toList();
    if (mine.isEmpty) return const SizedBox.shrink();

    // The member's own place first; a held place only if that is all there is.
    final own = mine.firstWhere(
      (m) => !m.isResponsibilitySeat,
      orElse: () => mine.first,
    );

    final bar = PaymentProgressBar(membership: own, compact: widget.compact);
    final title = widget.cardTitle;
    if (title == null) return bar;
    if (PaymentProgress.of(own)?.hasData != true) return const SizedBox.shrink();

    final skin = niya(context);
    return Container(
      margin: EdgeInsets.only(bottom: 14.h),
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: skin.paper,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: skin.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: skin.ink,
              fontSize: 13.sp,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 10.h),
          bar,
        ],
      ),
    );
  }
}
