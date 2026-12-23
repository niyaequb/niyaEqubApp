import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:niya_equb/core/init/failures.dart';
import 'package:niya_equb/core/init/network_constant.dart';
import 'package:niya_equb/core/service/dio_error_handler.dart';
import 'package:niya_equb/core/service/exceptions.dart';
import 'package:niya_equb/features/agent/dashboard/data/repository/agent_dashboard_repository.dart';
import 'package:niya_equb/features/auth/models/user.dart';
import 'package:niya_equb/features/auth/repository/auth_repository.dart';

typedef ResultFuture<T> = Future<Either<Failure, T>>;

/// The agent's payout bank account.
class AgentBank {
  final String? bankName;
  final String? accountNumber;
  final String? accountHolderName;

  const AgentBank({this.bankName, this.accountNumber, this.accountHolderName});

  factory AgentBank.fromJson(Map<String, dynamic> json) => AgentBank(
        bankName: json['bank_name']?.toString(),
        accountNumber: json['account_number']?.toString(),
        accountHolderName: json['account_holder_name']?.toString(),
      );

  bool get isComplete =>
      (bankName?.trim().isNotEmpty ?? false) &&
      (accountNumber?.trim().isNotEmpty ?? false) &&
      (accountHolderName?.trim().isNotEmpty ?? false);

  /// "•••• 4821" so the full number is not on screen all the time.
  String get maskedAccount {
    final n = (accountNumber ?? '').replaceAll(RegExp(r'\s'), '');
    if (n.length <= 4) return n;
    return '•••• ${n.substring(n.length - 4)}';
  }
}

class AgentPayoutRepository {
  final Dio dio;
  final AgentDashboardRepository dashboardRepository;
  final AuthRepository authRepository;

  AgentPayoutRepository({
    required this.dio,
    required this.dashboardRepository,
    required this.authRepository,
  });

  /// Fetches dashboard data (for pending amount)
  ResultFuture<AgentDashboardData> fetchDashboard() async {
    return dashboardRepository.fetchDashboard();
  }

  /// Fetches current user profile to check bank info
  ResultFuture<UserModel> fetchProfile() async {
    return authRepository.me();
  }

  /// Returns true if user has bank info (provider, account number, holder name)
  bool hasBankInfo(UserModel user) {
    return (user.bankName?.trim().isNotEmpty == true) &&
        (user.accountNumber?.trim().isNotEmpty == true) &&
        (user.accountHolderName?.trim().isNotEmpty == true);
  }

  /// The agent's saved bank account (GET agent/profile).
  ResultFuture<AgentBank> fetchBank() async {
    try {
      final res = await dio.get(AgentEndpoints.profile());
      final raw = res.data;
      final data = raw is Map && raw['data'] is Map
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : <String, dynamic>{};
      return Right(AgentBank.fromJson(data));
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }

  /// Saves the agent's bank account (POST agent/profile).
  ResultFuture<AgentBank> saveBank(AgentBank bank) async {
    try {
      final res = await dio.post(
        AgentEndpoints.profile(),
        data: {
          'bank_name': bank.bankName?.trim(),
          'account_number': bank.accountNumber?.replaceAll(RegExp(r'\s'), ''),
          'account_holder_name': bank.accountHolderName?.trim(),
        },
      );
      final raw = res.data;
      final data = raw is Map && raw['data'] is Map
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : <String, dynamic>{};
      return Right(AgentBank.fromJson(data));
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }

  /// Fetches list of payments from api/agent/payments
  /// [status] filters by: pending, completed, failed, cancelled. Null = all.
  ResultFuture<List<AgentPayment>> fetchPayments({String? status}) async {
    try {
      final queryParams = <String, dynamic>{'per_page': 100};
      if (status != null && status.isNotEmpty && status != 'all') {
        queryParams['status'] = status;
      }
      final result = await dio.get(
        AgentEndpoints.payments(),
        queryParameters: queryParams,
      );
      if (result.data == null) {
        throw ServerException("Unknown Error", result.statusCode);
      }
      final raw = result.data;
      List<dynamic> list = [];
      if (raw is List) {
        list = raw;
      } else if (raw is Map && raw['data'] is List) {
        list = raw['data'] as List;
      } else if (raw is Map && raw['payments'] is List) {
        list = raw['payments'] as List;
      }
      final payments = list
          .whereType<Map>()
          .map((e) => AgentPayment.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return Right(payments);
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }

  /// Requests a withdrawal via POST api/agent/payments.
  ResultFuture<AgentPayment?> requestPayment(double amount, {String? note}) async {
    try {
      final res = await dio.post(
        AgentEndpoints.payments(),
        data: {
          'amount': amount,
          if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
        },
      );
      final raw = res.data;
      final payment = raw is Map && raw['payment'] is Map
          ? AgentPayment.fromJson(Map<String, dynamic>.from(raw['payment'] as Map))
          : null;
      return Right(payment);
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }

  /// Cancels a request that is still waiting.
  ResultFuture<void> cancelPayment(int id) async {
    try {
      await dio.post(AgentEndpoints.cancelPayment(id));
      return const Right(null);
    } on DioException catch (e) {
      return Left(ServerFailure(handleDioError(e), e.response?.statusCode));
    } catch (e) {
      return Left(ServerFailure(e.toString(), null));
    }
  }
}

class AgentPayment {
  final int? id;
  final String? agentId;
  final String? reference;
  final double? amount;
  final String? bankName;
  final String? accountNumber;
  final String? accountHolderName;
  final String? status;
  final String? note;
  final String? adminNote;
  final String? transactionReference;
  final String? paidAt;
  final String? cancelledAt;
  final String? createdAt;
  final String? updatedAt;

  const AgentPayment({
    this.id,
    this.agentId,
    this.reference,
    this.amount,
    this.bankName,
    this.accountNumber,
    this.accountHolderName,
    this.status,
    this.note,
    this.adminNote,
    this.transactionReference,
    this.paidAt,
    this.cancelledAt,
    this.createdAt,
    this.updatedAt,
  });

  bool get isPending => (status ?? '').toLowerCase() == 'pending';

  factory AgentPayment.fromJson(Map<String, dynamic> json) {
    double? parseDouble(dynamic v) {
      if (v == null) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString());
    }

    String? s(String key) {
      final v = json[key]?.toString();
      return (v == null || v.isEmpty) ? null : v;
    }

    return AgentPayment(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? ''),
      agentId: s('agent_id'),
      reference: s('reference'),
      amount: parseDouble(json['amount']),
      bankName: s('bank_name'),
      accountNumber: s('account_number'),
      accountHolderName: s('account_holder_name'),
      status: s('status'),
      note: s('note'),
      adminNote: s('admin_note'),
      transactionReference: s('transaction_reference'),
      paidAt: s('paid_at'),
      cancelledAt: s('cancelled_at'),
      createdAt: s('created_at'),
      updatedAt: s('updated_at'),
    );
  }
}
