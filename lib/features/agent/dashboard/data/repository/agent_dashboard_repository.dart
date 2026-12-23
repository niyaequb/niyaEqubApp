import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:niya_equb/core/init/failures.dart';
import 'package:niya_equb/core/init/network_constant.dart';
import 'package:niya_equb/core/service/dio_error_handler.dart';
import 'package:niya_equb/core/service/exceptions.dart';

typedef ResultFuture<T> = Future<Either<Failure, T>>;

class AgentDashboardRepository {
  final Dio dio;

  AgentDashboardRepository({required this.dio});

  /// Fetches agent dashboard data from api/agent/dashboard
  ResultFuture<AgentDashboardData> fetchDashboard() async {
    try {
      final result = await dio.get(AgentEndpoints.dashboard());
      if (result.data == null) {
        throw ServerException("Unknown Error", result.statusCode);
      }
      final raw = result.data;
      Map<String, dynamic> map = {};
      // Prefer extracting nested 'data' - API returns { "status", "data": { "referral_code", ... } }
      if (raw is Map && raw['data'] is Map) {
        map = Map<String, dynamic>.from(raw['data'] as Map);
      } else if (raw is Map && raw['dashboard'] is Map) {
        map = Map<String, dynamic>.from(raw['dashboard'] as Map);
      } else if (raw is Map<String, dynamic>) {
        map = raw;
      }
      return Right(AgentDashboardData.fromJson(map));
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }

  /// Adds a member via api/agent/members
  /// Body: { name, phone, email? }
  ResultFuture<void> addMember({
    required String name,
    required String phone,
    String? email,
  }) async {
    try {
      final body = <String, dynamic>{
        'full_name': name.trim(),
        'phone': '251${phone.trim()}',
      };
      if (email != null && email.trim().isNotEmpty) {
        body['email'] = email.trim();
      }
      await dio.post(AgentEndpoints.members(), data: body);
      return const Right(null);
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }
}

/// Agent dashboard data from api/agent/dashboard
/// Response: { "status": "success", "data": { "agent_id", "referral_code", "members_count",
///   "total_earned", "pending_amount", "balance", "approved_amount",
///   "payment_requests_pending_amount", "payment_requests_paid_amount" } }
/// One commission line on the dashboard.
class AgentRecentCommission {
  final String? memberName;
  final String? source;
  final double amount;
  final String? status;
  final DateTime? createdAt;

  const AgentRecentCommission({
    this.memberName,
    this.source,
    this.amount = 0,
    this.status,
    this.createdAt,
  });

  factory AgentRecentCommission.fromJson(Map<String, dynamic> json) {
    return AgentRecentCommission(
      memberName: json['member_name']?.toString(),
      source: json['source']?.toString(),
      amount: double.tryParse(json['amount']?.toString() ?? '') ?? 0,
      status: json['status']?.toString(),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
    );
  }
}

/// One recently registered member on the dashboard.
class AgentRecentMember {
  final String? fullName;
  final String? phone;
  final DateTime? registeredAt;

  const AgentRecentMember({this.fullName, this.phone, this.registeredAt});

  factory AgentRecentMember.fromJson(Map<String, dynamic> json) {
    return AgentRecentMember(
      fullName: json['full_name']?.toString(),
      phone: json['phone']?.toString(),
      registeredAt: DateTime.tryParse(json['registered_at']?.toString() ?? ''),
    );
  }
}

/// Money as "ETB 1,234.50": always two decimals, never rounded away.
String formatEtb(double? value) {
  final v = value ?? 0;
  final negative = v < 0;
  final parts = v.abs().toStringAsFixed(2).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return 'ETB ${negative ? '-' : ''}$whole.${parts[1]}';
}

class AgentDashboardData {
  final int? agentId;
  final String? name;
  final bool isActive;
  final int membersThisMonth;
  final double earnedThisMonth;
  final double paidAmount;
  final List<AgentRecentCommission> recentCommissions;
  final List<AgentRecentMember> recentMembers;
  final String? referralCode;
  final int? membersCount;
  final double? totalEarned;
  final double? pendingAmount;
  final double? balance;
  final double? approvedAmount;
  final double? paymentRequestsPendingAmount;
  final double? paymentRequestsPaidAmount;

  const AgentDashboardData({
    this.agentId,
    this.name,
    this.isActive = true,
    this.membersThisMonth = 0,
    this.earnedThisMonth = 0,
    this.paidAmount = 0,
    this.recentCommissions = const [],
    this.recentMembers = const [],
    this.referralCode,
    this.membersCount,
    this.totalEarned,
    this.pendingAmount,
    this.balance,
    this.approvedAmount,
    this.paymentRequestsPendingAmount,
    this.paymentRequestsPaidAmount,
  });

  factory AgentDashboardData.fromJson(Map<String, dynamic> json) {
    double? parseDouble(dynamic v) {
      if (v == null) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString());
    }

    int? parseInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString());
    }

    List<Map<String, dynamic>> listOf(dynamic v) => v is List
        ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [];

    return AgentDashboardData(
      agentId: parseInt(json['agent_id'] ?? json['agentId']),
      name: json['name']?.toString(),
      isActive: json['is_active'] == null
          ? true
          : (json['is_active'] == true || json['is_active'] == 1),
      membersThisMonth: parseInt(json['members_this_month']) ?? 0,
      earnedThisMonth: parseDouble(json['earned_this_month']) ?? 0,
      paidAmount: parseDouble(
            json['paid_amount'] ?? json['payment_requests_paid_amount'],
          ) ??
          0,
      recentCommissions: listOf(
        json['recent_commissions'],
      ).map(AgentRecentCommission.fromJson).toList(),
      recentMembers: listOf(
        json['recent_members'],
      ).map(AgentRecentMember.fromJson).toList(),
      referralCode:
          json['referral_code']?.toString() ?? json['referralCode']?.toString(),
      membersCount: parseInt(json['members_count'] ?? json['membersCount']),
      totalEarned: parseDouble(json['total_earned'] ?? json['totalEarned']),
      pendingAmount: parseDouble(
        json['pending_amount'] ?? json['pendingAmount'],
      ),
      balance: parseDouble(json['balance']),
      approvedAmount: parseDouble(
        json['approved_amount'] ?? json['approvedAmount'],
      ),
      paymentRequestsPendingAmount: parseDouble(
        json['payment_requests_pending_amount'] ??
            json['paymentRequestsPendingAmount'],
      ),
      paymentRequestsPaidAmount: parseDouble(
        json['payment_requests_paid_amount'] ??
            json['paymentRequestsPaidAmount'],
      ),
    );
  }

  String get totalCommissionFormatted {
    return formatEtb(totalEarned);
  }

  String get membersReferredFormatted {
    if (membersCount == null) return '0';
    return membersCount.toString();
  }

  String get pendingCommissionFormatted {
    return formatEtb(pendingAmount);
  }

  String get approvedAmountFormatted {
    return formatEtb(approvedAmount);
  }

  String get balanceFormatted {
    return formatEtb(balance);
  }

  String get paymentRequestsPendingAmountFormatted {
    return formatEtb(paymentRequestsPendingAmount);
  }

  String get paymentRequestsPaidAmountFormatted {
    return formatEtb(paymentRequestsPaidAmount);
  }

  /// Balance available for payout request (use balance for validation).
  double get availableBalance => balance ?? 0;

  String get earnedThisMonthFormatted => formatEtb(earnedThisMonth);

  // All amounts go through formatEtb(): two decimals and thousands
  // separators. The old formatter rounded to one decimal (or none) and
  // shortened to "1.2K", so 0.75 ETB showed as 0.8.
  String get paidAmountFormatted => formatEtb(paidAmount);
}
