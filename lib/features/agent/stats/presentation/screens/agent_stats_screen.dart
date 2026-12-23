import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/features/agent/dashboard/data/repository/agent_dashboard_repository.dart'
    show formatEtb;
import 'package:niya_equb/features/agent/members/presentation/screens/agent_members_screen.dart';
import 'package:niya_equb/features/agent/stats/data/agent_analytics.dart';
import 'package:niya_equb/features/agent/stats/presentation/widgets/agent_charts.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:url_launcher/url_launcher.dart';

enum AgentStatType { earned, members, balance, paid }

/// Detail page behind each dashboard card: a period dropdown, a headline
/// figure, pie and bar charts, and the list of records behind the numbers.
///
/// Pops with 'withdraw' when the agent taps Withdraw on the Balance page, so
/// the dashboard can switch to the Payout tab.
class AgentStatsScreen extends StatefulWidget {
  final AgentStatType type;
  final AgentPeriod initialPeriod;

  const AgentStatsScreen({
    super.key,
    required this.type,
    this.initialPeriod = AgentPeriod.month,
  });

  @override
  State<AgentStatsScreen> createState() => _AgentStatsScreenState();
}

class _AgentStatsScreenState extends State<AgentStatsScreen> {
  final _repo = AgentAnalyticsRepository();
  late AgentPeriod _period;
  AgentAnalytics? _data;
  String? _error;
  bool _loading = true;

  static const _blue = Color(0xFF2F6FED);
  static const _purple = Color(0xFF7C4DFF);

  @override
  void initState() {
    super.initState();
    // Balance is an all-time figure, so it starts on "All time".
    _period = widget.type == AgentStatType.balance
        ? AgentPeriod.all
        : widget.initialPeriod;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _repo.fetch(_period);
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String get _title => switch (widget.type) {
        AgentStatType.earned => 'total_earned'.tr,
        AgentStatType.members => 'members_referred'.tr,
        AgentStatType.balance => 'balance'.tr,
        AgentStatType.paid => 'ag_paid_out'.tr,
      };

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Scaffold(
      backgroundColor: appColors.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(_title),
        actions: [
          if (widget.type == AgentStatType.members)
            IconButton(
              tooltip: 'ag_view_all_members'.tr,
              onPressed: () => Navigator.pushNamed(
                context,
                AgentMembersScreen.routeName,
              ),
              icon: const Icon(Icons.groups_rounded),
            ),
          IconButton(
            tooltip: 'retry'.tr,
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 32.h),
          children: [
            Row(
              children: [
                Expanded(
                  child: CustomText(
                    title: 'ag_showing'.tr,
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                ),
                AgentPeriodPicker(
                  value: _period,
                  onChanged: (p) {
                    setState(() => _period = p);
                    _load();
                  },
                ),
              ],
            ),
            SizedBox(height: 14.h),
            if (_loading && _data == null)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 80.h),
                child: Center(
                  child: CircularProgressIndicator(color: appColors.primaryColor),
                ),
              )
            else if (_error != null && _data == null)
              _ErrorBox(message: _error!, onRetry: _load)
            else if (_data != null) ...[
              if (_loading)
                Padding(
                  padding: EdgeInsets.only(bottom: 10.h),
                  child: LinearProgressIndicator(
                    color: appColors.primaryColor,
                    minHeight: 2,
                  ),
                ),
              ..._body(context, _data!),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, AgentAnalytics d) {
    final skin = niya(context);
    final primary = colors(context).primaryColor ?? const Color(0xFF8E1B32);

    switch (widget.type) {
      case AgentStatType.earned:
        final status = {for (final b in d.byStatus) b.key: b};
        final source = {for (final b in d.bySource) b.key: b};
        return [
          _Hero(
            label: 'ag_earned_in_period'.tr,
            value: formatEtb(d.periodEarned),
            sub: '${d.periodCommissions} ${'ag_commissions'.tr} · '
                '${'ag_all_time'.tr}: ${formatEtb(d.totalEarned)}',
            icon: Icons.monetization_on_rounded,
          ),
          _MiniRow(items: [
            _Mini('ag_status_pending'.tr, formatEtb(status['pending']?.amount ?? 0), skin.warning),
            _Mini('ag_status_approved'.tr, formatEtb(status['approved']?.amount ?? 0), _blue),
            _Mini('ag_status_paid'.tr, formatEtb(status['paid']?.amount ?? 0), skin.success),
          ]),
          _Card(
            title: 'ag_by_status'.tr,
            child: AgentDonutChart(
              centerTitle: 'ag_earned_in_period'.tr,
              centerValue: formatEtb(d.periodEarned),
              segments: [
                _seg('ag_status_pending'.tr, status['pending']?.amount ?? 0, skin.warning),
                _seg('ag_status_approved'.tr, status['approved']?.amount ?? 0, _blue),
                _seg('ag_status_paid'.tr, status['paid']?.amount ?? 0, skin.success),
              ],
            ),
          ),
          _Card(
            title: 'ag_by_source'.tr,
            child: AgentDonutChart(
              centerTitle: 'ag_commissions'.tr,
              centerValue: '${d.periodCommissions}',
              segments: [
                _seg('ag_src_signup'.tr, source['signup']?.amount ?? 0, _purple),
                _seg('ag_src_first_payment'.tr, source['first_payment']?.amount ?? 0, primary),
                _seg('ag_src_payment'.tr, source['payment']?.amount ?? 0, _blue),
              ],
            ),
          ),
          _Card(
            title: 'ag_over_time'.tr,
            child: AgentBarChart(
              labels: d.series.map((e) => e.label).toList(),
              values: d.series.map((e) => e.earned).toList(),
              color: primary,
              format: formatEtb,
            ),
          ),
          _Card(
            title: '${'ag_commissions'.tr} (${d.commissions.length})',
            child: d.commissions.isEmpty
                ? _Empty(text: 'ag_no_commissions'.tr)
                : Column(
                    children: d.commissions.map((c) => _CommissionTile(c: c)).toList(),
                  ),
          ),
        ];

      case AgentStatType.members:
        final notInEqub = (d.periodMembers - d.periodMembersInEqub).clamp(0, 1 << 30);
        return [
          _Hero(
            label: 'ag_new_members_in_period'.tr,
            value: '${d.periodMembers}',
            sub: '${'ag_total_members'.tr}: ${d.membersTotal} · '
                '${'ag_in_an_equb'.tr}: ${d.membersInEqub}',
            icon: Icons.people_rounded,
          ),
          _MiniRow(items: [
            _Mini('ag_total_members'.tr, '${d.membersTotal}', primary),
            _Mini('ag_in_an_equb'.tr, '${d.membersInEqub}', skin.success),
            _Mini('ag_not_in_equb'.tr, '${(d.membersTotal - d.membersInEqub).clamp(0, 1 << 30)}', skin.warning),
          ]),
          _Card(
            title: 'ag_member_activity'.tr,
            child: AgentDonutChart(
              centerTitle: 'ag_new_members'.tr,
              centerValue: '${d.periodMembers}',
              segments: [
                ChartSegment(
                  label: 'ag_in_an_equb'.tr,
                  value: d.periodMembersInEqub.toDouble(),
                  color: skin.success,
                  valueText: '${d.periodMembersInEqub}',
                ),
                ChartSegment(
                  label: 'ag_not_in_equb'.tr,
                  value: notInEqub.toDouble(),
                  color: skin.warning,
                  valueText: '$notInEqub',
                ),
              ],
            ),
          ),
          _Card(
            title: 'ag_over_time'.tr,
            child: AgentBarChart(
              labels: d.series.map((e) => e.label).toList(),
              values: d.series.map((e) => e.members.toDouble()).toList(),
              color: _blue,
              format: (v) => v.toStringAsFixed(0),
            ),
          ),
          _Card(
            title: '${'ag_my_members'.tr} (${d.members.length})',
            child: d.members.isEmpty
                ? _Empty(text: 'ag_no_members'.tr)
                : Column(
                    children: d.members.map((m) => _MemberTile(m: m)).toList(),
                  ),
          ),
        ];

      case AgentStatType.balance:
        return [
          _Hero(
            label: 'ag_available_balance'.tr,
            value: formatEtb(d.balance),
            sub: '${'ag_pending_approval'.tr}: ${formatEtb(d.pending)}',
            icon: Icons.account_balance_wallet_rounded,
            action: d.balance > 0
                ? FilledButton.icon(
                    onPressed: () => Navigator.pop(context, 'withdraw'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: primary,
                    ),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    label: Text('ag_withdraw'.tr),
                  )
                : null,
          ),
          _Card(
            title: 'ag_where_money_is'.tr,
            child: AgentDonutChart(
              centerTitle: 'total_earned'.tr,
              centerValue: formatEtb(d.totalEarned),
              segments: [
                _seg('ag_available_balance'.tr, d.balance, skin.success),
                _seg('ag_pending_approval'.tr, d.pending, skin.warning),
                _seg('ag_requested'.tr, d.requestedPending, _blue),
                _seg('ag_paid_out'.tr, d.paidOut, primary),
              ],
            ),
          ),
          _Card(
            title: 'ag_how_calculated'.tr,
            child: Column(
              children: [
                _Line('ag_approved_commission'.tr, formatEtb(d.approved)),
                _Line('− ${'ag_paid_by_request'.tr}', formatEtb(d.paidRequests)),
                _Line('− ${'ag_requested'.tr}', formatEtb(d.requestedPending)),
                const Divider(),
                _Line('= ${'ag_available_balance'.tr}', formatEtb(d.balance), bold: true),
              ],
            ),
          ),
          _Card(
            title: '${'ag_requested'.tr} (${d.requestsPending.length})',
            child: d.requestsPending.isEmpty
                ? _Empty(text: 'ag_no_pending_requests'.tr)
                : Column(
                    children: d.requestsPending
                        .map((r) => _SimpleTile(
                              icon: Icons.hourglass_top_rounded,
                              color: _blue,
                              title: formatEtb(_num(r['amount'])),
                              subtitle: shortDate(DateTime.tryParse('${r['created_at']}')),
                              trailing: 'ag_status_pending'.tr,
                            ))
                        .toList(),
                  ),
          ),
        ];

      case AgentStatType.paid:
        return [
          _Hero(
            label: 'ag_paid_in_period'.tr,
            value: formatEtb(d.periodPaidOut),
            sub: '${'ag_all_time'.tr}: ${formatEtb(d.paidOut)}',
            icon: Icons.check_circle_rounded,
          ),
          _MiniRow(items: [
            _Mini('ag_paid_by_request'.tr, formatEtb(d.periodPaidByRequest), _blue),
            _Mini('ag_paid_direct'.tr, formatEtb(d.periodPaidDirect), skin.success),
          ]),
          _Card(
            title: 'ag_by_method'.tr,
            child: AgentDonutChart(
              centerTitle: 'ag_paid_out'.tr,
              centerValue: formatEtb(d.periodPaidOut),
              segments: [
                _seg('ag_paid_by_request'.tr, d.periodPaidByRequest, _blue),
                _seg('ag_paid_direct'.tr, d.periodPaidDirect, skin.success),
              ],
            ),
          ),
          _Card(
            title: 'ag_over_time'.tr,
            child: AgentBarChart(
              labels: d.series.map((e) => e.label).toList(),
              values: d.series.map((e) => e.paid).toList(),
              color: skin.success,
              format: formatEtb,
            ),
          ),
          _Card(
            title: '${'ag_payout_history'.tr} (${d.payouts.length})',
            child: d.payouts.isEmpty
                ? _Empty(text: 'ag_no_payouts'.tr)
                : Column(
                    children: d.payouts.map((p) {
                      final done = '${p['status']}' == 'completed';
                      final failed = '${p['status']}' == 'failed';
                      return _SimpleTile(
                        icon: p['type'] == 'commission'
                            ? Icons.payments_rounded
                            : Icons.account_balance_rounded,
                        color: done ? skin.success : (failed ? skin.danger : skin.warning),
                        title: formatEtb(_num(p['amount'])),
                        subtitle: '${p['title'] ?? ''} · ${shortDate(DateTime.tryParse('${p['date']}'))}',
                        trailing: done
                            ? 'ag_status_paid'.tr
                            : (failed ? 'filter_failed'.tr : 'ag_status_pending'.tr),
                      );
                    }).toList(),
                  ),
          ),
        ];
    }
  }

  static double _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;

  static ChartSegment _seg(String label, double v, Color c) =>
      ChartSegment(label: label, value: v, color: c, valueText: formatEtb(v));
}

// ---------------------------------------------------------------------------
// Building blocks
// ---------------------------------------------------------------------------

class _Hero extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Widget? action;

  const _Hero({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final primary = colors(context).primaryColor ?? const Color(0xFF8E1B32);
    return Container(
      margin: EdgeInsets.only(bottom: 12.h),
      padding: EdgeInsets.all(18.r),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20.r),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [primary, Color.lerp(primary, Colors.black, 0.35)!],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: Colors.white70, size: 18.sp),
              SizedBox(width: 6.w),
              Expanded(
                child: CustomText(
                  title: label,
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w600,
                  textColor: Colors.white70,
                ),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: value,
            fontSize: 28.sp,
            fontWeight: FontWeight.w800,
            textColor: Colors.white,
          ),
          SizedBox(height: 4.h),
          CustomText(
            title: sub,
            fontSize: 12.sp,
            fontWeight: FontWeight.w500,
            textColor: Colors.white70,
          ),
          if (action != null) ...[
            SizedBox(height: 14.h),
            action!,
          ],
        ],
      ),
    );
  }
}

class _Mini {
  final String label;
  final String value;
  final Color color;
  const _Mini(this.label, this.value, this.color);
}

class _MiniRow extends StatelessWidget {
  final List<_Mini> items;
  const _MiniRow({required this.items});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Padding(
      padding: EdgeInsets.only(bottom: 12.h),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) SizedBox(width: 8.w),
            Expanded(
              child: Container(
                padding: EdgeInsets.all(10.r),
                decoration: BoxDecoration(
                  color: appColors.accentColor,
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border(
                    left: BorderSide(color: items[i].color, width: 3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomText(
                      title: items[i].value,
                      fontSize: 13.sp,
                      fontWeight: FontWeight.w800,
                      textColor: appColors.titleTextColor,
                      maxLines: 1,
                      textOverflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2.h),
                    CustomText(
                      title: items[i].label,
                      fontSize: 10.sp,
                      fontWeight: FontWeight.w500,
                      textColor: appColors.bodyTextSmallColor,
                      maxLines: 1,
                      textOverflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String title;
  final Widget child;
  const _Card({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Container(
      margin: EdgeInsets.only(bottom: 12.h),
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(18.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CustomText(
            title: title,
            fontSize: 15.sp,
            fontWeight: FontWeight.w800,
            textColor: appColors.titleTextColor,
          ),
          SizedBox(height: 14.h),
          child,
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  const _Line(this.label, this.value, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5.h),
      child: Row(
        children: [
          Expanded(
            child: CustomText(
              title: label,
              fontSize: 13.sp,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
              textColor: appColors.titleTextColor,
            ),
          ),
          CustomText(
            title: value,
            fontSize: 13.sp,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            textColor: appColors.titleTextColor,
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 12.h),
      child: Center(
        child: CustomText(
          title: text,
          fontSize: 13.sp,
          textColor: colors(context).bodyTextSmallColor,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorBox({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 40.h),
      child: Column(
        children: [
          Icon(Icons.error_outline_rounded, size: 40.sp, color: niya(context).danger),
          SizedBox(height: 10.h),
          CustomText(
            title: message,
            fontSize: 13.sp,
            textColor: colors(context).bodyTextSmallColor,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: 12.h),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: Text('retry'.tr),
          ),
        ],
      ),
    );
  }
}

class _SimpleTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String trailing;

  const _SimpleTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 7.h),
      child: Row(
        children: [
          Container(
            height: 36.r,
            width: 36.r,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10.r),
            ),
            child: Icon(icon, color: color, size: 18.sp),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: title,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                ),
                CustomText(
                  title: subtitle,
                  fontSize: 11.sp,
                  textColor: appColors.bodyTextSmallColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          CustomText(
            title: trailing,
            fontSize: 11.sp,
            fontWeight: FontWeight.w700,
            textColor: color,
          ),
        ],
      ),
    );
  }
}

class _CommissionTile extends StatelessWidget {
  final Map<String, dynamic> c;
  const _CommissionTile({required this.c});

  @override
  Widget build(BuildContext context) {
    final skin = niya(context);
    final status = '${c['status']}';
    final color = switch (status) {
      'paid' => skin.success,
      'approved' => const Color(0xFF2F6FED),
      _ => skin.warning,
    };
    final source = switch ('${c['source']}') {
      'signup' => 'ag_src_signup'.tr,
      'first_payment' => 'ag_src_first_payment'.tr,
      'payment' => 'ag_src_payment'.tr,
      final s => s,
    };
    final amount = c['amount'] is num
        ? (c['amount'] as num).toDouble()
        : double.tryParse('${c['amount']}') ?? 0;

    return _SimpleTile(
      icon: Icons.payments_rounded,
      color: color,
      title: '${c['member_name'] ?? '—'} · +${formatEtb(amount)}',
      subtitle: '$source · ${shortDate(DateTime.tryParse('${c['created_at']}'))}',
      trailing: switch (status) {
        'paid' => 'ag_status_paid'.tr,
        'approved' => 'ag_status_approved'.tr,
        _ => 'ag_status_pending'.tr,
      },
    );
  }
}

class _MemberTile extends StatelessWidget {
  final Map<String, dynamic> m;
  const _MemberTile({required this.m});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);
    final name = '${m['full_name'] ?? '—'}';
    final phone = m['phone']?.toString();
    final equbs = m['active_equbs'] is num ? (m['active_equbs'] as num).toInt() : 0;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6.h),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18.r,
            backgroundColor: appColors.primaryColor!.withValues(alpha: 0.14),
            child: Text(
              name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
              style: TextStyle(
                color: appColors.primaryColor,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: name,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
                CustomText(
                  title: '${phone ?? ''} · ${shortDate(DateTime.tryParse('${m['registered_at']}'))}',
                  fontSize: 11.sp,
                  textColor: appColors.bodyTextSmallColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
                CustomText(
                  title: equbs > 0 ? '$equbs ${'ag_active_equbs'.tr}' : 'ag_not_in_equb'.tr,
                  fontSize: 10.sp,
                  fontWeight: FontWeight.w700,
                  textColor: equbs > 0 ? skin.success : skin.warning,
                ),
              ],
            ),
          ),
          if (phone != null && phone.trim().isNotEmpty)
            IconButton(
              tooltip: 'ag_call'.tr,
              icon: Icon(Icons.call_rounded, color: skin.success),
              onPressed: () async {
                try {
                  await launchUrl(Uri(scheme: 'tel', path: phone.trim()));
                } catch (_) {}
              },
            ),
        ],
      ),
    );
  }
}
