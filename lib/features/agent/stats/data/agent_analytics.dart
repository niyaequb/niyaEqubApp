import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/init/dio_network.dart';
import 'package:niya_equb/core/init/network_constant.dart';
import 'package:niya_equb/core/service/dio_error_handler.dart';

/// The period an agent is looking at: this month, last 3 months, all time,
/// or a custom date range.
class AgentPeriod {
  final String key; // month | 3months | all | custom
  final DateTime? from;
  final DateTime? to;

  const AgentPeriod._(this.key, [this.from, this.to]);

  static const month = AgentPeriod._('month');
  static const threeMonths = AgentPeriod._('3months');
  static const all = AgentPeriod._('all');

  factory AgentPeriod.custom(DateTime from, DateTime to) =>
      AgentPeriod._('custom', from, to);

  String get label {
    switch (key) {
      case '3months':
        return 'ag_period_3months'.tr;
      case 'all':
        return 'ag_period_all'.tr;
      case 'custom':
        return '${shortDate(from)} – ${shortDate(to)}';
      default:
        return 'ag_period_month'.tr;
    }
  }

  Map<String, dynamic> get query => {
        'period': key,
        if (key == 'custom' && from != null) 'from': _ymd(from!),
        if (key == 'custom' && to != null) 'to': _ymd(to!),
      };

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is AgentPeriod &&
      other.key == key &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(key, from, to);
}

String shortDate(DateTime? d) {
  if (d == null) return '';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final l = d.toLocal();
  return '${months[l.month - 1]} ${l.day}, ${l.year}';
}

double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
Map<String, dynamic> _m(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> _l(dynamic v) => v is List
    ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : <Map<String, dynamic>>[];

class AgentBreakdown {
  final String key;
  final double amount;
  final int count;
  const AgentBreakdown(this.key, this.amount, this.count);
}

class AgentSeriesPoint {
  final String label;
  final double earned;
  final int members;
  final double paid;
  const AgentSeriesPoint(this.label, this.earned, this.members, this.paid);
}

class AgentAnalytics {
  final String rangeLabel;

  // all-time
  final double totalEarned;
  final double pending;
  final double approved;
  final double paidDirect;
  final double paidRequests;
  final double paidOut;
  final double requestedPending;
  final double balance;
  final int membersTotal;
  final int membersInEqub;

  // period
  final double periodEarned;
  final int periodCommissions;
  final int periodMembers;
  final int periodMembersInEqub;
  final double periodPaidOut;
  final double periodPaidByRequest;
  final double periodPaidDirect;

  final List<AgentBreakdown> byStatus;
  final List<AgentBreakdown> bySource;
  final List<AgentSeriesPoint> series;
  final List<Map<String, dynamic>> commissions;
  final List<Map<String, dynamic>> members;
  final List<Map<String, dynamic>> payouts;
  final List<Map<String, dynamic>> requestsPending;

  const AgentAnalytics({
    required this.rangeLabel,
    required this.totalEarned,
    required this.pending,
    required this.approved,
    required this.paidDirect,
    required this.paidRequests,
    required this.paidOut,
    required this.requestedPending,
    required this.balance,
    required this.membersTotal,
    required this.membersInEqub,
    required this.periodEarned,
    required this.periodCommissions,
    required this.periodMembers,
    required this.periodMembersInEqub,
    required this.periodPaidOut,
    required this.periodPaidByRequest,
    required this.periodPaidDirect,
    required this.byStatus,
    required this.bySource,
    required this.series,
    required this.commissions,
    required this.members,
    required this.payouts,
    required this.requestsPending,
  });

  factory AgentAnalytics.fromJson(Map<String, dynamic> raw) {
    final data = raw['data'] is Map ? _m(raw['data']) : raw;
    final t = _m(data['totals']);
    final p = _m(data['period']);
    final r = _m(data['range']);

    List<AgentBreakdown> breakdown(dynamic v) => _l(v)
        .map((e) => AgentBreakdown('${e['key']}', _d(e['amount']), _i(e['count'])))
        .toList();

    return AgentAnalytics(
      rangeLabel: '${r['label'] ?? ''}',
      totalEarned: _d(t['total_earned']),
      pending: _d(t['pending']),
      approved: _d(t['approved']),
      paidDirect: _d(t['paid_direct']),
      paidRequests: _d(t['paid_requests']),
      paidOut: _d(t['paid_out']),
      requestedPending: _d(t['requested_pending']),
      balance: _d(t['balance']),
      membersTotal: _i(t['members_total']),
      membersInEqub: _i(t['members_in_equb']),
      periodEarned: _d(p['earned']),
      periodCommissions: _i(p['commissions_count']),
      periodMembers: _i(p['members_new']),
      periodMembersInEqub: _i(p['members_new_in_equb']),
      periodPaidOut: _d(p['paid_out']),
      periodPaidByRequest: _d(p['paid_by_request']),
      periodPaidDirect: _d(p['paid_direct']),
      byStatus: breakdown(data['by_status']),
      bySource: breakdown(data['by_source']),
      series: _l(data['series'])
          .map((e) => AgentSeriesPoint(
                '${e['label'] ?? ''}',
                _d(e['earned']),
                _i(e['members']),
                _d(e['paid']),
              ))
          .toList(),
      commissions: _l(data['commissions']),
      members: _l(data['members']),
      payouts: _l(data['payouts']),
      requestsPending: _l(data['requests_pending']),
    );
  }
}

class AgentAnalyticsRepository {
  final Dio dio;

  AgentAnalyticsRepository({Dio? dio}) : dio = dio ?? DioNetwork.appAPI;

  /// Throws a readable message (String) on failure.
  Future<AgentAnalytics> fetch(AgentPeriod period) async {
    try {
      final res = await dio.get(
        AgentEndpoints.analytics(),
        queryParameters: period.query,
      );
      final raw = res.data;
      if (raw is! Map) throw 'Unknown error';
      return AgentAnalytics.fromJson(Map<String, dynamic>.from(raw));
    } on DioException catch (e) {
      throw handleDioError(e);
    }
  }
}
