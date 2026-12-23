import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/features/agent/stats/data/agent_analytics.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';

/// One slice of a donut chart.
class ChartSegment {
  final String label;
  final double value;
  final Color color;
  final String valueText;

  const ChartSegment({
    required this.label,
    required this.value,
    required this.color,
    required this.valueText,
  });
}

/// Donut (pie) chart with a centre caption and a legend underneath.
/// Drawn with a CustomPainter, so it needs no chart package.
class AgentDonutChart extends StatelessWidget {
  final List<ChartSegment> segments;
  final String centerTitle;
  final String centerValue;

  const AgentDonutChart({
    super.key,
    required this.segments,
    required this.centerTitle,
    required this.centerValue,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final total = segments.fold<double>(0, (s, e) => s + e.value);

    return Column(
      children: [
        SizedBox(
          height: 190.r,
          width: 190.r,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(190.r),
                painter: _DonutPainter(
                  segments: segments,
                  emptyColor: (appColors.borderColor ?? Colors.grey)
                      .withValues(alpha: 0.6),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomText(
                    title: centerValue,
                    fontSize: 16.sp,
                    fontWeight: FontWeight.w800,
                    textColor: appColors.titleTextColor,
                  ),
                  CustomText(
                    title: centerTitle,
                    fontSize: 11.sp,
                    fontWeight: FontWeight.w500,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: 16.h),
        ...segments.map((s) {
          final pct = total > 0 ? (s.value / total * 100) : 0.0;
          return Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: Row(
              children: [
                Container(
                  width: 12.r,
                  height: 12.r,
                  decoration: BoxDecoration(
                    color: s.color,
                    borderRadius: BorderRadius.circular(3.r),
                  ),
                ),
                SizedBox(width: 10.w),
                Expanded(
                  child: CustomText(
                    title: s.label,
                    fontSize: 13.sp,
                    fontWeight: FontWeight.w600,
                    textColor: appColors.titleTextColor,
                  ),
                ),
                CustomText(
                  title: s.valueText,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                ),
                SizedBox(width: 8.w),
                SizedBox(
                  width: 46.w,
                  child: CustomText(
                    title: '${pct.toStringAsFixed(pct >= 10 || pct == 0 ? 0 : 1)}%',
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                    textColor: appColors.bodyTextSmallColor,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<ChartSegment> segments;
  final Color emptyColor;

  _DonutPainter({required this.segments, required this.emptyColor});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.16;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: (size.width - stroke) / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;

    final total = segments.fold<double>(0, (s, e) => s + e.value);
    if (total <= 0) {
      canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = emptyColor);
      return;
    }

    var start = -math.pi / 2;
    final nonZero = segments.where((s) => s.value > 0).length;
    final gap = nonZero > 1 ? 0.025 : 0.0;
    for (final s in segments) {
      if (s.value <= 0) continue;
      final sweep = (s.value / total) * math.pi * 2;
      canvas.drawArc(
        rect,
        start + gap / 2,
        math.max(0.001, sweep - gap),
        false,
        paint..color = s.color,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.segments != segments || old.emptyColor != emptyColor;
}

/// Simple vertical bar chart over time.
class AgentBarChart extends StatelessWidget {
  final List<String> labels;
  final List<double> values;
  final Color color;
  final String Function(double) format;

  const AgentBarChart({
    super.key,
    required this.labels,
    required this.values,
    required this.color,
    required this.format,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final maxV = values.isEmpty ? 0.0 : values.reduce(math.max);
    final peakIndex = maxV > 0 ? values.indexOf(maxV) : -1;
    final barWidth = values.length > 16 ? 8.w : (values.length > 8 ? 14.w : 22.w);
    // Show at most ~8 labels so they do not overlap.
    final step = math.max(1, (labels.length / 8).ceil());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (peakIndex >= 0)
          Padding(
            padding: EdgeInsets.only(bottom: 8.h),
            child: CustomText(
              title: '${'ag_peak'.tr}: ${format(maxV)} (${labels[peakIndex]})',
              fontSize: 11.sp,
              fontWeight: FontWeight.w600,
              textColor: appColors.bodyTextSmallColor,
            ),
          ),
        SizedBox(
          height: 150.h,
          child: values.isEmpty
              ? Center(
                  child: CustomText(
                    title: 'ag_no_data'.tr,
                    fontSize: 12.sp,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List.generate(values.length, (i) {
                      final v = values[i];
                      final h = maxV > 0 ? (v / maxV) * 120.h : 0.0;
                      return Padding(
                        padding: EdgeInsets.symmetric(horizontal: 3.w),
                        child: Tooltip(
                          message: '${labels[i]}: ${format(v)}',
                          triggerMode: TooltipTriggerMode.tap,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                width: barWidth,
                                height: math.max(v > 0 ? 3.h : 1.5.h, h),
                                decoration: BoxDecoration(
                                  color: v > 0
                                      ? (i == peakIndex
                                          ? color
                                          : color.withValues(alpha: 0.55))
                                      : (appColors.borderColor ?? Colors.grey),
                                  borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(4.r),
                                  ),
                                ),
                              ),
                              SizedBox(height: 6.h),
                              SizedBox(
                                width: math.max(barWidth, 22.w),
                                child: Text(
                                  i % step == 0 ? labels[i] : '',
                                  maxLines: 1,
                                  overflow: TextOverflow.clip,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 9.sp,
                                    color: appColors.bodyTextSmallColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Dropdown: This month / Last 3 months / All time / Custom range.
class AgentPeriodPicker extends StatelessWidget {
  final AgentPeriod value;
  final ValueChanged<AgentPeriod> onChanged;
  final bool dense;

  const AgentPeriodPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.dense = false,
  });

  Future<void> _pick(BuildContext context, String key) async {
    switch (key) {
      case 'month':
        onChanged(AgentPeriod.month);
        return;
      case '3months':
        onChanged(AgentPeriod.threeMonths);
        return;
      case 'all':
        onChanged(AgentPeriod.all);
        return;
      case 'custom':
        final now = DateTime.now();
        final range = await showDateRangePicker(
          context: context,
          firstDate: DateTime(now.year - 5),
          lastDate: now,
          initialDateRange: value.key == 'custom' &&
                  value.from != null &&
                  value.to != null
              ? DateTimeRange(start: value.from!, end: value.to!)
              : DateTimeRange(
                  start: now.subtract(const Duration(days: 30)),
                  end: now,
                ),
        );
        if (range != null) {
          onChanged(AgentPeriod.custom(range.start, range.end));
        }
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    PopupMenuItem<String> item(String key, String label, IconData icon) =>
        PopupMenuItem<String>(
          value: key,
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: value.key == key
                    ? appColors.primaryColor
                    : appColors.bodyTextSmallColor,
              ),
              const SizedBox(width: 10),
              Text(
                label,
                style: TextStyle(
                  fontWeight:
                      value.key == key ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        );

    return PopupMenuButton<String>(
      tooltip: 'ag_choose_period'.tr,
      onSelected: (k) => _pick(context, k),
      itemBuilder: (_) => [
        item('month', 'ag_period_month'.tr, Icons.today_rounded),
        item('3months', 'ag_period_3months'.tr, Icons.date_range_rounded),
        item('all', 'ag_period_all'.tr, Icons.all_inclusive_rounded),
        item('custom', 'ag_period_custom'.tr, Icons.edit_calendar_rounded),
      ],
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 10.w,
          vertical: dense ? 4.h : 7.h,
        ),
        decoration: BoxDecoration(
          color: appColors.primaryColor!.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_month_rounded,
              size: 15.sp,
              color: appColors.primaryColor,
            ),
            SizedBox(width: 5.w),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 170.w),
              child: Text(
                value.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w700,
                  color: appColors.primaryColor,
                ),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18.sp,
              color: appColors.primaryColor,
            ),
          ],
        ),
      ),
    );
  }
}
