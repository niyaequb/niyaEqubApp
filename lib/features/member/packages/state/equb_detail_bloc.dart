import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:niya_equb/shared/presentation/widgets/bank_picker.dart';
import 'package:niya_equb/core/init/failures.dart';
import 'package:niya_equb/core/util/logger.dart';
import 'package:niya_equb/features/member/packages/data/repository/ekub_packages_repository.dart';
import 'package:niya_equb/features/member/packages/state/equb_detail_event.dart';
import 'package:niya_equb/features/member/packages/state/equb_detail_state.dart';
import 'package:niya_equb/core/service/shared_preference_service.dart';
import 'package:niya_equb/features/member/payments/logic/payment_calculator.dart';

class EqubDetailBloc extends Bloc<EqubDetailEvent, EqubDetailState> {
  final EkubPackagesRepository repository;

  // Persistent flags to catch events during loading
  bool _isDrawing = false;
  String? _winnerName;
  List<String> _candidates = [];
  Timer? _drawTimer;

  /// Where confirming the member's last payment stands. Carried onto every
  /// [EqubDetailSuccess] this bloc emits, so a reload in the middle of a watch
  /// (pull to refresh, a push notification) does not drop the banner.
  SettlementWatch _settlement = SettlementWatch.none;

  /// Bumped by every new watch, so an older one still waiting stops instead
  /// of reporting on a payment the member has since moved on from.
  int _watchId = 0;

  /// The wait before each read while confirming a payment. The server asks
  /// the bank AFTER it has answered a read, so each read carries the bank's
  /// answer to the one before. About a minute in all, front-loaded: a payment
  /// the member has just finished is usually decided in the first few reads.
  static const List<Duration> _watchSchedule = [
    Duration(seconds: 2),
    Duration(seconds: 3),
    Duration(seconds: 4),
    Duration(seconds: 5),
    Duration(seconds: 6),
    Duration(seconds: 8),
    Duration(seconds: 10),
    Duration(seconds: 12),
    Duration(seconds: 15),
  ];

  EqubDetailBloc({required this.repository}) : super(EqubDetailInitial()) {
    on<EqubDetailLoadEvent>(_onLoad);
    on<EqubDetailInitiatePaymentEvent>(_onInitiatePayment);
    on<EqubDetailInitiateBatchPaymentEvent>(_onInitiateBatchPayment);
    on<EqubDetailDrawStartedEvent>(_onDrawStarted);
    on<EqubDetailDrawCompletedEvent>(_onDrawCompleted);
    on<EqubDetailDrawTimeoutEvent>(_onDrawTimeout);
    on<EqubDetailLeaveEvent>(_onLeave);

    // Confirming a payment after the member comes back from paying. The Equb
    // screen has always sent these events, but no handler was ever committed
    // for them, so a payment never showed "Confirming your payment" and the
    // screen did not refresh on its own afterwards.
    //
    // Phone app only, deliberately. The mini app (web, inside the Dashen
    // SuperApp) is built from this same file, and it keeps exactly the
    // behaviour it has today until it is deliberately given this too: remove
    // the kIsWeb check, re-sync and test it in the SuperApp first.
    if (!kIsWeb) {
      on<EqubDetailAwaitSettlementEvent>(_onAwaitSettlement);
      on<EqubDetailSettlementSeenEvent>(_onSettlementSeen);
    }
  }

  Future<void> _onLeave(
    EqubDetailLeaveEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    emit(EqubDetailLeaveLoading());
    final result = await repository.leaveEqub(event.membershipId);
    result.fold(
      (failure) => emit(EqubDetailLeaveFailure(failure)),
      (r) => emit(EqubDetailLeaveSuccess(pending: r.pending, message: r.message)),
    );
  }

  Future<void> _onLoad(
    EqubDetailLoadEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    logger('EqubDetailBloc: Loading data (silent: ${event.isSilent})');
    if (!event.isSilent) {
      emit(EqubDetailLoading());
    }

    final detailFuture = repository.fetchEqubGroupDetail(event.groupId);
    final activeDataFuture = PreferencesService.getActiveDraw(event.groupId);

    final detailResult = await detailFuture;
    final activeData = await activeDataFuture;

    detailResult.fold((failure) => emit(EqubDetailFailure(failure)), (group) {
      // Extract payments and draws from the first membership
      final membership =
          (group.memberships != null && group.memberships!.isNotEmpty)
          ? group.memberships!.first
          : null;

      final payments = membership?.payments ?? <EqubPayment>[];

      // Calculate schedule
      List<PaymentScheduleItem> schedule = [];
      if (membership?.paymentSchedule != null &&
          membership!.paymentSchedule!.isNotEmpty) {
        final rounds = membership.paymentSchedule!;

        // WHICH ROUNDS ARE PAID is decided here, by the same rule the Pay
        // button and the server's double-payment guard use: a contribution
        // counts for the round on its own date, and only one dated for no
        // round fills the earliest still open (PaymentCalculator
        // .paidRoundIndexes). It is not read off each round's `status`.
        //
        // The server used to mark the first N rounds paid for N contributions,
        // in order. For a member who had paid the 9th and the 11th, that
        // coloured the 9th and 10th green and left the 11th open — so the Pay
        // button offered the 11th, the payment check refused it as already
        // paid, and the 10th, which really was open, could never be reached.
        // Deciding it here keeps the calendar and the Pay button on one rule
        // whatever version of the server answers.
        final paidRounds = PaymentCalculator.paidRoundIndexes(
          roundDates: [for (final e in rounds) e.expectedDate],
          payments: payments,
        );

        schedule = rounds.asMap().entries.map((entry) {
          final e = entry.value;
          final date = DateTime.tryParse(e.expectedDate ?? '');
          final now = DateTime.now();
          PaymentScheduleStatus status = PaymentScheduleStatus.pending;

          if (paidRounds.contains(entry.key)) {
            status = PaymentScheduleStatus.paid;
          } else if (date != null) {
            final dateYMD = DateTime(date.year, date.month, date.day);
            final nowYMD = DateTime(now.year, now.month, now.day);
            if (dateYMD.isBefore(nowYMD)) {
              status = PaymentScheduleStatus.unpaid;
            } else if (dateYMD.isAfter(nowYMD)) {
              status = PaymentScheduleStatus.future;
            }
          }

          return PaymentScheduleItem(
            index: e.round ?? 0,
            dueDate: date ?? DateTime.now(),
            amount: e.amount ?? 0.0,
            status: status,
          );
        }).toList();
      } else if (group.equbStartDate != null && group.birrPerDay != null) {
        // Fallback to manual calculation if API doesn't provide schedule
        DateTime? startDate;
        if (group.equbStartDate != null && group.equbStartDate!.length >= 10) {
          startDate = DateTime.parse(group.equbStartDate!.substring(0, 10));
        }

        DateTime? endDate;
        if (group.equbEndDate != null && group.equbEndDate!.length >= 10) {
          endDate = DateTime.parse(group.equbEndDate!.substring(0, 10));
        }
        // default frequency to 1 if not parsed correctly
        final freq = int.tryParse(
          group.contributionFrequencyDays ??
              group.package?.contributionFrequencyDays ??
              '1',
        );

        if (startDate != null) {
          schedule = PaymentCalculator.generateSchedule(
            startDate: startDate,
            endDate: endDate,
            frequencyDays: freq,
            amount: group.birrPerDay!.toDouble(),
            payments: payments,
          );
        }
      }

      // Handling draws
      final draws = <EqubDraw>[];
      if (group.memberships != null) {
        for (final m in group.memberships!) {
          if (m.drawInfo != null) {
            draws.add(m.drawInfo!);
          }
        }
      }

      bool isCurrentlyDrawing = _isDrawing;
      List<String> currentCandidates = _candidates;
      if (activeData != null) {
        isCurrentlyDrawing = true;
        currentCandidates = activeData['candidates'] as List<String>;
        // Sync internal tracking state to prevent resets on transient UI actions
        _isDrawing = true;
        _candidates = currentCandidates;

        // Start safety timer for manual navigation based on remaining time
        final startTime = activeData['time'] as DateTime;
        final elapsed = DateTime.now().toUtc().difference(startTime);
        final remaining = const Duration(minutes: 1) - elapsed;

        if (remaining.inSeconds > 0) {
          _drawTimer?.cancel();
          _drawTimer = Timer(remaining, () {
            add(const EqubDetailDrawTimeoutEvent());
          });
          logger(
            "EqubDetailBloc: Started draw timer for manual navigation. Remaining: ${remaining.inSeconds}s",
          );
        }
      }

      emit(
        EqubDetailSuccess(
          groupId: event.groupId,
          group: group,
          payments: payments,
          draws: draws,
          schedule: schedule,
          isDrawing: isCurrentlyDrawing,
          winnerName: _winnerName,
          candidates: currentCandidates,
          // Always none on web, where no watch runs: see the constructor.
          settlement: _settlement,
        ),
      );
    });
  }

  Future<void> _onInitiatePayment(
    EqubDetailInitiatePaymentEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    emit(EqubDetailPaymentLoading());

    final provider = await _resolveProvider(event.provider, event, emit);
    if (provider == null) return;

    final result = await repository.initiateEqubPayment(
      membershipId: event.membershipId,
      amount: event.amount,
      paymentDate: event.paymentDate,
      provider: provider,
    );

    result.fold(
      (failure) => emit(EqubDetailPaymentFailure(failure)),
      (session) => emit(EqubDetailPaymentSuccess(session)),
    );
  }

  /// Settles every place the member pays for in one charge.
  ///
  /// No amount is sent: the server prices each place from its own membership,
  /// so the total shown on the confirmation screen and the total actually
  /// charged come from the same source and cannot drift apart.
  Future<void> _onInitiateBatchPayment(
    EqubDetailInitiateBatchPaymentEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    emit(EqubDetailPaymentLoading());

    final provider = await _resolveProvider(event.provider, event, emit);
    if (provider == null) return;

    final result = await repository.initiateBatchEqubPayment(
      membershipIds: event.membershipIds,
      paymentDate: event.paymentDate,
      paymentDates: event.paymentDates,
      provider: provider,
    );

    result.fold(
      (failure) => emit(EqubDetailPaymentFailure(failure)),
      (session) => emit(EqubDetailPaymentSuccess(session)),
    );
  }

  /// Decide which bank this payment goes through.
  ///
  /// Returns null when the caller must stop — either because something has
  /// already been emitted explaining why, or because the member is being asked
  /// to choose and will re-dispatch the same event with their answer.
  ///
  /// The client never holds a list of banks of its own. Asking the server on
  /// each attempt is what lets a bank be added or withdrawn without an app
  /// release.
  Future<String?> _resolveProvider(
    String? chosen,
    EqubDetailEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    if (chosen != null && chosen.isNotEmpty) return chosen;

    final result = await repository.fetchPaymentProviders();

    return result.fold(
      (failure) {
        emit(EqubDetailPaymentFailure(failure));
        return null;
      },
      (banks) {
        // A provider whose slug is empty cannot be paid through. The slug IS
        // the `payment_method` the server validates against, so offering one
        // guarantees a rejection — and it arrives AFTER the member has picked
        // a date and committed to paying, as a flat "the selected payment
        // method is invalid" they can do nothing about.
        //
        // PaymentClientConfig.fromJson degrades a missing slug to '' rather
        // than failing, which is the right call for parsing and the wrong one
        // for offering. Filtered here, where the list stops being data and
        // becomes a choice.
        banks = banks
            .where((bank) => bank.slug.trim().isNotEmpty)
            .toList(growable: false);

        // Phone app: only the banks that are live on the phone (EthSwitch for
        // now; the rest are still in testing), and the member is always asked,
        // because the sheet also offers the Dashen SuperApp. The mini app is
        // unchanged — phoneLiveBanks() returns its list as it is.
        if (!kIsWeb) {
          banks = phoneLiveBanks(banks);
          emit(EqubDetailPaymentChooseBank(banks, event));
          return null;
        }

        if (banks.isEmpty) {
          // No bank is configured, so there is nothing to charge through. Said
          // plainly rather than left as an empty picker the member cannot act
          // on.
          // Not const: ServerFailure has no const constructor.
          emit(
            EqubDetailPaymentFailure(
              ServerFailure('no_payment_banks_available', null),
            ),
          );
          return null;
        }

        if (banks.length == 1) return banks.first.slug;

        // More than one: the member chooses. The event travels with the state
        // so the second attempt is byte-for-byte the one they confirmed.
        emit(EqubDetailPaymentChooseBank(banks, event));
        return null;
      },
    );
  }

  void _onDrawStarted(
    EqubDetailDrawStartedEvent event,
    Emitter<EqubDetailState> emit,
  ) {
    logger(
      "EqubDetailBloc: Handling DrawStartedEvent. Current state type: ${state.runtimeType}",
    );
    _isDrawing = true;
    _winnerName = null;
    _candidates = event.candidates;

    // Start a 1-minute safety timer
    _drawTimer?.cancel();
    _drawTimer = Timer(const Duration(minutes: 1), () {
      add(const EqubDetailDrawTimeoutEvent());
    });

    if (state is EqubDetailSuccess) {
      logger(
        "EqubDetailBloc: Setting isDrawing to true and passing ${event.candidates.length} candidates",
      );
      emit(
        (state as EqubDetailSuccess).copyWith(
          isDrawing: true,
          winnerName: null,
          candidates: event.candidates,
        ),
      );
    } else {
      logger(
        "EqubDetailBloc: Cache DrawStarted flag and ${event.candidates.length} candidates (State is ${state.runtimeType})",
      );
    }
  }

  Future<void> _onDrawCompleted(
    EqubDetailDrawCompletedEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    logger(
      "EqubDetailBloc: Handling DrawCompletedEvent for ${event.winnerName}. Current state type: ${state.runtimeType}",
    );
    _isDrawing = false;
    _winnerName = event.winnerName;

    // Cancel safety timer
    _drawTimer?.cancel();
    _drawTimer = null;

    // Clear persistence when draw completes
    if (state is EqubDetailSuccess) {
      await PreferencesService.clearActiveDraw(
        (state as EqubDetailSuccess).group.id!,
      );
    }

    if (state is EqubDetailSuccess) {
      final currentState = state as EqubDetailSuccess;
      logger(
        "EqubDetailBloc: Setting isDrawing to false and winnerName to ${event.winnerName}",
      );
      emit(
        currentState.copyWith(isDrawing: false, winnerName: event.winnerName),
      );

      // Auto-refresh data after a long delay to show the "Won" status definitively from server
      logger("EqubDetailBloc: Refreshing data in 10 seconds...");
      await Future.delayed(const Duration(seconds: 10));

      // Clear persistence after refresh
      _winnerName = null;
      add(EqubDetailLoadEvent(currentState.group.id!, isSilent: true));
    } else {
      logger(
        "EqubDetailBloc: Cache DrawCompleted flag (Winner: ${event.winnerName})",
      );
    }
  }

  Future<void> _onDrawTimeout(
    EqubDetailDrawTimeoutEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    logger(
      "EqubDetailBloc: Draw safety timeout reached (1 minute). Resetting state and refreshing...",
    );
    _isDrawing = false;
    _candidates = [];
    _drawTimer = null;

    if (state is EqubDetailSuccess) {
      final currentState = (state as EqubDetailSuccess);
      emit(currentState.copyWith(isDrawing: false));
      // Clear persistence as well
      await PreferencesService.clearActiveDraw(currentState.group.id!);
      add(EqubDetailLoadEvent(currentState.group.id!, isSilent: true));
    }
  }

  /// Watch for the bank to decide a payment the member has just made.
  ///
  /// Puts the "Confirming your payment" banner up straight away, then re-reads
  /// the Equb on [_watchSchedule] until the contribution behind
  /// [EqubDetailAwaitSettlementEvent.reference] is paid or declined. Each read
  /// also makes the server ask the bank (EthSwitch or Dashen) about it.
  ///
  /// Ends in one of:
  ///   confirmed     the bank confirmed it; the screen says so once
  ///   failed        the bank declined it; the screen says so once
  ///   stillPending  no answer within the watch; the server keeps asking on
  ///                 its own and the row updates when it lands
  ///   none          the same, when the event asked to stay quiet
  ///
  /// A silent watch ([EqubDetailAwaitSettlementEvent.silent]) shows no banner
  /// and ends in confirmed or none: the member hears only good news.
  Future<void> _onAwaitSettlement(
    EqubDetailAwaitSettlementEvent event,
    Emitter<EqubDetailState> emit,
  ) async {
    final watch = ++_watchId;
    final reference = event.reference.trim();

    // A reload rather than a copyWith: right after a payment the state is a
    // payment state, not the Equb, and this puts the Equb back with the
    // banner up in one step.
    _settlement = reference.isEmpty || event.silent
        ? SettlementWatch.none
        : SettlementWatch.confirming;
    await _onLoad(EqubDetailLoadEvent(event.groupId, isSilent: true), emit);

    if (reference.isEmpty || isClosed || watch != _watchId) return;

    // Already decided on the server: the usual case for a card payment, whose
    // in-app page closes only once the server has EthSwitch's answer. Said at
    // once rather than after the first wait.
    final loaded = state;
    if (loaded is EqubDetailSuccess) {
      final known = _outcomeFor(loaded.group, reference);
      if (known != null) {
        logger('EqubDetailBloc: payment $reference already settled as $known');
        _settlement = _toShow(known, event);
        emit(loaded.copyWith(settlement: _settlement));
        return;
      }
    }

    for (final wait in _watchSchedule) {
      await Future<void>.delayed(wait);
      if (isClosed || watch != _watchId) return;

      final result = await repository.fetchEqubGroupDetail(event.groupId);
      if (isClosed || watch != _watchId) return;

      final outcome = result.fold<SettlementWatch?>(
        (_) => null,
        (group) => _outcomeFor(group, reference),
      );

      if (outcome != null) {
        logger('EqubDetailBloc: payment $reference settled as $outcome');
        _settlement = _toShow(outcome, event);
        await _onLoad(EqubDetailLoadEvent(event.groupId, isSilent: true), emit);
        return;
      }
    }

    if (isClosed || watch != _watchId) return;

    logger('EqubDetailBloc: payment $reference still unconfirmed after the watch');
    _settlement = event.quietIfUnresolved || event.silent
        ? SettlementWatch.none
        : SettlementWatch.stillPending;
    await _onLoad(EqubDetailLoadEvent(event.groupId, isSilent: true), emit);
  }

  /// What to tell the member about [outcome]. A silent watch speaks only to
  /// confirm a payment: a declined one there is a page the member closed.
  SettlementWatch _toShow(
    SettlementWatch outcome,
    EqubDetailAwaitSettlementEvent event,
  ) {
    if (event.silent && outcome != SettlementWatch.confirmed) {
      return SettlementWatch.none;
    }
    return outcome;
  }

  /// The screen has shown the outcome; put the watch back to rest.
  void _onSettlementSeen(
    EqubDetailSettlementSeenEvent event,
    Emitter<EqubDetailState> emit,
  ) {
    _settlement = SettlementWatch.none;

    final current = state;
    if (current is EqubDetailSuccess &&
        current.settlement != SettlementWatch.none) {
      emit(current.copyWith(settlement: SettlementWatch.none));
    }
  }

  /// Paid or declined, from the contribution rows behind one bank order, or
  /// null while the bank has not decided.
  ///
  /// A batch settles together, so one paid row means the order was paid; it
  /// counts as declined only when every row is.
  SettlementWatch? _outcomeFor(EqubGroup group, String reference) {
    final rows = [
      for (final membership in group.memberships ?? const <EqubMembership>[])
        for (final payment in membership.payments ?? const <EqubPayment>[])
          if (payment.belongsTo(reference)) payment,
    ];

    if (rows.isEmpty) return null;
    if (rows.any((payment) => payment.isPaid)) return SettlementWatch.confirmed;
    if (rows.every((payment) => payment.isFailed)) return SettlementWatch.failed;

    return null;
  }

  @override
  Future<void> close() {
    _drawTimer?.cancel();
    return super.close();
  }
}
