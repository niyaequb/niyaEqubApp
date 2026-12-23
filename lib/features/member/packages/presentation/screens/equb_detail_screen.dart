import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:niya_equb/features/member/payments/presentation/widgets/payment_progress_bar.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/config/app_color.dart';
import 'package:niya_equb/core/service/payments/dashen_superapp.dart';
import 'package:niya_equb/core/service/payments/payment_bridge.dart';
import 'package:niya_equb/core/service/payments/web_checkout_bridge.dart';
import 'package:niya_equb/features/member/packages/data/repository/ekub_packages_repository.dart';
import 'package:niya_equb/features/member/packages/state/equb_detail_bloc.dart';
import 'package:niya_equb/features/member/packages/state/equb_detail_event.dart';
import 'package:niya_equb/features/member/packages/state/equb_detail_state.dart';
import 'package:niya_equb/shared/presentation/screens/payment_webview_screen.dart';
import 'package:niya_equb/shared/presentation/screens/terms_screen.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';
import 'package:niya_equb/shared/presentation/widgets/bank_picker.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/core/util/logger.dart';
import 'package:niya_equb/features/member/payments/logic/payment_calculator.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:niya_equb/core/service/notification_service.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/core/service/shared_preference_service.dart';
import 'package:niya_equb/core/util/package_names.dart';

class EqubDetailScreen extends StatefulWidget {
  final int groupId;
  final int? initialTab;
  final String? drawType;
  final String? winnerName;
  final List<String>? candidates;
  final DateTime? drawTime;

  /// A payment to carry on confirming as soon as the screen opens.
  ///
  /// Set when the app comes back from the bank app by way of a full page
  /// reload, which is what the Dashen SuperApp does: everything in memory is
  /// gone, including the watch the screen had started, and this is how it is
  /// picked up again. See PreferencesService.takePaymentReturn().
  final String? awaitReference;

  /// See EqubDetailAwaitSettlementEvent.quietIfUnresolved.
  final bool awaitQuietly;
  static const String routeName = '/equb-detail';

  const EqubDetailScreen({
    super.key,
    required this.groupId,
    this.initialTab,
    this.drawType,
    this.winnerName,
    this.candidates,
    this.drawTime,
    this.awaitReference,
    this.awaitQuietly = false,
  });

  @override
  State<EqubDetailScreen> createState() => _EqubDetailScreenState();
}

class _EqubDetailScreenState extends State<EqubDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  StreamSubscription<RemoteMessage>? _notificationSubscription;

  void _applyInitialDrawState() {
    if (widget.drawType == 'equb_draw_started') {
      if (widget.drawTime != null) {
        final diff = DateTime.now().difference(widget.drawTime!);
        if (diff.inSeconds > 60) {
          logger("EqubDetailScreen: Passed draw state is too old (${diff.inSeconds}s). Ignoring.");
          return;
        }
      }
      context.read<EqubDetailBloc>().add(
            EqubDetailDrawStartedEvent(candidates: widget.candidates ?? []),
          );
      if (_tabController.index != 2) {
        _tabController.animateTo(2);
      }
    } else if (widget.drawType == 'equb_draw_completed') {
      context.read<EqubDetailBloc>().add(
            EqubDetailDrawCompletedEvent(
              winnerName: widget.winnerName ?? 'Someone',
            ),
          );
      if (_tabController.index != 2) {
        _tabController.animateTo(2);
      }
    }
  }

  @override
  void didUpdateWidget(EqubDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.drawType != oldWidget.drawType ||
        widget.winnerName != oldWidget.winnerName ||
        widget.candidates != oldWidget.candidates) {
      _applyInitialDrawState();
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab ?? 0,
    );

    context.read<EqubDetailBloc>().add(EqubDetailLoadEvent(widget.groupId));
    _applyInitialDrawState();

    // Card payments (phone only): find out now whether this phone pays by
    // card, so Pay goes straight to the checkout without waiting on the
    // server. Does nothing on web.
    CardCheckout.prefetch(
      context.read<EqubDetailBloc>().repository.fetchPaymentProviders,
    );

    final resume = widget.awaitReference;
    if (resume != null && resume.isNotEmpty) {
      context.read<EqubDetailBloc>().add(
        EqubDetailAwaitSettlementEvent(
          groupId: widget.groupId,
          reference: resume,
          quietIfUnresolved: widget.awaitQuietly,
        ),
      );
    }

    _notificationSubscription = sl<NotificationService>().messageStream.listen((
      message,
    ) {
      final msgGroupId = message.data['equb_group_id'];
      if (msgGroupId?.toString() == widget.groupId.toString()) {
        final type = message.data['type'];
        if (type == 'equb_draw_started') {
          final rawNames = message.data['member_names'];
          List<String> candidates = [];
          
          if (rawNames is List) {
            candidates = rawNames.map((e) => e.toString()).toList();
          } else if (rawNames is String) {
            try {
              final decoded = jsonDecode(rawNames);
              if (decoded is List) {
                candidates = decoded.map((e) => e.toString()).toList();
              }
            } catch (_) {}
          }

          context.read<EqubDetailBloc>().add(
                EqubDetailDrawStartedEvent(candidates: candidates),
              );
          if (_tabController.index != 2) {
            _tabController.animateTo(2);
          }
        } else if (type == 'equb_draw_completed') {
          final winnerName =
              message.data['winner_name'] ??
              message.data['winner_membership_id'] ??
              'Someone';
          context.read<EqubDetailBloc>().add(
            EqubDetailDrawCompletedEvent(winnerName: winnerName),
          );
          if (_tabController.index != 2) {
            _tabController.animateTo(2);
          }
        }
      }
    });
  }

  @override
  void dispose() {
    _notificationSubscription?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  /// Tells the member how confirming their payment ended, once.
  ///
  /// Every message says only what the bank has actually said. "Still
  /// confirming" is not dressed up as a failure: the server keeps asking the
  /// bank on its own schedule and the contribution updates when it lands.
  void _announceSettlement(BuildContext context, SettlementWatch settlement) {
    String? message;
    Color background = const Color(0xFF2B2728);

    if (settlement == SettlementWatch.confirmed) {
      message = 'payment_confirmed'.tr;
      background = NiyaPalette.success;
    } else if (settlement == SettlementWatch.failed) {
      message = 'payment_bank_declined'.tr;
      background = NiyaPalette.danger;
    } else if (settlement == SettlementWatch.stillPending) {
      message = 'payment_still_confirming'.tr;
    }

    if (message == null) return;

    Get.rawSnackbar(
      message: message,
      backgroundColor: background,
      duration: const Duration(seconds: 5),
    );
    context.read<EqubDetailBloc>().add(const EqubDetailSettlementSeenEvent());
  }

  /// A card payment on the phone (EthSwitch).
  ///
  /// EthSwitch's page opens in the app's own payment screen, and the member
  /// comes straight back here: the screen closes itself the moment EthSwitch
  /// sends them back, and this screen then says what the bank decided. Never
  /// reached on web, where isWebCheckout() is always false.
  Future<void> _payByCard(PaymentSession session) async {
    final bloc = context.read<EqubDetailBloc>();
    final repository = bloc.repository;
    final ids = session.paymentIds;
    final theme = Theme.of(context);

    // What is being paid, for the payment screen's bar: "ETB 315.00".
    final order = session.orderPayload;
    final amount = double.tryParse(order['amount']?.toString() ?? '');
    final currency = order['currency']?.toString() ?? 'ETB';
    final shownAmount = amount == null
        ? ''
        : '$currency ${NumberFormat('#,##0.00').format(amount)}';

    final end = await CardCheckoutFlow.run(
      orderPayload: order,
      color: theme.appBarTheme.backgroundColor ?? NiyaPalette.maroon,
      texts: CardCheckoutTexts(
        title: 'payment_secure_title'.tr,
        subtitle: 'payment_secure_subtitle'.tr,
        amount: shownAmount,
        confirming: 'payment_confirming_banner'.tr,
        leaveTitle: 'payment_leave_title'.tr,
        leaveBody: 'payment_leave_body'.tr,
        leave: 'payment_leave'.tr,
        stay: 'payment_stay'.tr,
        back: 'payment_back'.tr,
        loadFailed: 'payment_page_failed'.tr,
        retry: 'payment_try_again'.tr,
      ),
      // The backstop: should the server learn the answer some other way, the
      // page is closed for the member. Reading the contribution is also what
      // makes the server ask EthSwitch.
      checkSettled: ids.isEmpty
          ? null
          : () async {
              final status = await repository.contributionStatus(ids.first);
              return status != null && status != 'pending';
            },
    );

    // Back in the app, so the breadcrumb has done its job.
    PreferencesService.clearPaymentReturn();

    if (!mounted || bloc.isClosed) return;
    SystemChannels.textInput.invokeMethod('TextInput.hide');

    switch (end) {
      case CardCheckoutEnd.decided:
        // EthSwitch has decided. The watch says which, usually at once: the
        // server asked EthSwitch before the page could close.
        bloc.add(
          EqubDetailAwaitSettlementEvent(
            groupId: widget.groupId,
            reference: session.reference,
          ),
        );
      case CardCheckoutEnd.closed:
        // Left without paying, almost always. Watched silently all the same:
        // had the payment gone through just before the page closed, the
        // member is told the moment the bank confirms it, and nothing is said
        // otherwise.
        bloc.add(
          EqubDetailAwaitSettlementEvent(
            groupId: widget.groupId,
            reference: session.reference,
            quietIfUnresolved: true,
            silent: true,
          ),
        );
      case CardCheckoutEnd.failed:
        bloc.add(EqubDetailLoadEvent(widget.groupId, isSilent: true));
        Get.rawSnackbar(
          message: 'payment_page_failed'.tr,
          backgroundColor: NiyaPalette.danger,
          duration: const Duration(seconds: 4),
        );
    }
  }

  /// A Hijra Bank payment on the phone (USSD push).
  ///
  /// The server has already asked Hijra to send a PIN prompt to the payer's
  /// phone. Nothing is paid here: this only shows "check your phone" and asks
  /// the server every few seconds how the contribution stands, which is also
  /// what makes the server ask Hijra. When the server has the answer the sheet
  /// closes and the watch below says whether the bank took the payment.
  ///
  /// A member who closes it early is watched silently, exactly like a card
  /// page closed early: approving the prompt afterwards is still picked up.
  Future<void> _payByUssdPush(PaymentSession session) async {
    final bloc = context.read<EqubDetailBloc>();
    final repository = bloc.repository;
    final ids = session.paymentIds;
    final order = session.orderPayload;

    final phone = order['phone']?.toString() ?? '';
    final amount = double.tryParse(order['amount']?.toString() ?? '');
    final currency = order['currency']?.toString() ?? 'ETB';
    final shownAmount = amount == null
        ? ''
        : '$currency ${NumberFormat('#,##0.00').format(amount)}';
    final waitSeconds =
        int.tryParse(order['expires_in_seconds']?.toString() ?? '') ?? 600;

    final navigator = Navigator.of(context, rootNavigator: true);
    final deadline = DateTime.now().add(Duration(seconds: waitSeconds + 60));
    var open = true;
    var decided = false;
    var asking = false;
    Timer? poll;

    void closeSheet() {
      if (!open) return;
      open = false;
      if (navigator.mounted && navigator.canPop()) navigator.pop();
    }

    if (ids.isNotEmpty) {
      poll = Timer.periodic(const Duration(seconds: 4), (_) async {
        if (!open || asking) return;
        if (DateTime.now().isAfter(deadline)) {
          closeSheet();
          return;
        }
        asking = true;
        try {
          final status = await repository.contributionStatus(ids.first);
          if (status != null && status != 'pending') {
            decided = true;
            closeSheet();
          }
        } catch (e) {
          logger('UssdPush: settlement check failed: $e');
        } finally {
          asking = false;
        }
      });
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text('ussd_push_title'.tr, textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.phonelink_ring_rounded,
                size: 48.r,
                color: NiyaPalette.maroon,
              ),
              SizedBox(height: 16.h),
              Text(
                'ussd_push_body'.trParams({
                  'phone': phone,
                  'amount': shownAmount,
                }),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 20.h),
              const LinearProgressIndicator(),
              SizedBox(height: 8.h),
              Text(
                'ussd_push_waiting'.tr,
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: closeSheet,
              child: Text('ussd_push_close'.tr),
            ),
          ],
        ),
      ),
    );

    open = false;
    poll?.cancel();

    // Back on the Equb screen, so the breadcrumb has done its job.
    PreferencesService.clearPaymentReturn();

    if (!mounted || bloc.isClosed) return;

    bloc.add(
      EqubDetailAwaitSettlementEvent(
        groupId: widget.groupId,
        reference: session.reference,
        quietIfUnresolved: !decided,
        silent: !decided,
      ),
    );
  }

  /// A CBE Mobile Banking payment on the phone (bill reference).
  ///
  /// The server has opened a 10-digit code for this contribution. Nothing is
  /// paid here: the member opens the CBE app, chooses Pay for -> Niya and
  /// enters the code, and CBE tells the server. This shows the code and asks
  /// the server every few seconds how the contribution stands; when CBE has
  /// paid it the sheet closes and the watch below says so.
  ///
  /// A member who closes it to pay later is watched silently: paying the code
  /// afterwards is still picked up, and the row updates on its own.
  Future<void> _payByBillReference(PaymentSession session) async {
    final bloc = context.read<EqubDetailBloc>();
    final repository = bloc.repository;
    final ids = session.paymentIds;
    final order = session.orderPayload;

    final code = (order['reference'] ?? session.reference).toString();
    final amount = double.tryParse(order['amount']?.toString() ?? '');
    final currency = order['currency']?.toString() ?? 'ETB';
    final shownAmount = amount == null
        ? ''
        : '$currency ${NumberFormat('#,##0.00').format(amount)}';
    final validHours =
        ((int.tryParse(order['expires_in_seconds']?.toString() ?? '') ??
                    86400) /
                3600)
            .round();

    final navigator = Navigator.of(context, rootNavigator: true);
    var open = true;
    var decided = false;
    var asking = false;
    Timer? poll;

    void closeSheet() {
      if (!open) return;
      open = false;
      if (navigator.mounted && navigator.canPop()) navigator.pop();
    }

    if (ids.isNotEmpty) {
      poll = Timer.periodic(const Duration(seconds: 5), (_) async {
        if (!open || asking) return;
        asking = true;
        try {
          final status = await repository.contributionStatus(ids.first);
          if (status != null && status != 'pending') {
            decided = true;
            closeSheet();
          }
        } catch (e) {
          logger('CbePay: settlement check failed: $e');
        } finally {
          asking = false;
        }
      });
    }

    // CBE's purple, and the green a copied code turns.
    const cbePurple = Color(0xFF5B2C83);
    const copiedGreen = Color(0xFF1E9E5A);
    var copied = false;

    Widget step(BuildContext ctx, String number, String text) => Padding(
      padding: EdgeInsets.only(bottom: 10.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24.r,
            height: 24.r,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: cbePurple,
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.sp,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 2.h),
              child: Text(
                text,
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                  fontSize: 13.5.sp,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) => PopScope(
        canPop: false,
        child: StatefulBuilder(
          builder: (ctx, setLocal) {
            final theme = Theme.of(ctx);
            final isDark = theme.brightness == Brightness.dark;
            final muted = theme.textTheme.bodySmall?.color?.withValues(
              alpha: 0.75,
            );

            return Dialog(
              insetPadding: EdgeInsets.symmetric(
                horizontal: 22.w,
                vertical: 24.h,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24.r),
              ),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header: CBE's logo, the title and the amount.
                    Container(
                      padding: EdgeInsets.fromLTRB(20.w, 22.h, 20.w, 18.h),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            cbePurple.withValues(alpha: isDark ? 0.30 : 0.10),
                            cbePurple.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 68.r,
                            height: 68.r,
                            padding: EdgeInsets.all(6.r),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(18.r),
                              boxShadow: [
                                BoxShadow(
                                  color: cbePurple.withValues(alpha: 0.18),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Image.asset(
                              'assets/images/banks/cbe.png',
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(
                                  'CBE',
                                  style: TextStyle(
                                    color: cbePurple,
                                    fontSize: 18.sp,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: 14.h),
                          Text(
                            _trOr('cbe_pay_title', 'Pay with CBE Mobile Banking'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 19.sp,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (shownAmount.isNotEmpty) ...[
                            SizedBox(height: 10.h),
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 14.w,
                                vertical: 6.h,
                              ),
                              decoration: BoxDecoration(
                                color: cbePurple.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                shownAmount,
                                style: TextStyle(
                                  color: isDark ? Colors.white : cbePurple,
                                  fontSize: 16.sp,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    Padding(
                      padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 8.h),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _trOr('cbe_pay_code_label', 'Your payment code'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: muted,
                            ),
                          ),
                          SizedBox(height: 8.h),

                          // The code. Tapping copies it and turns the box
                          // green with a tick, so the member can see it took.
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14.r),
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: code));
                                HapticFeedback.lightImpact();
                                setLocal(() => copied = true);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut,
                                padding: EdgeInsets.symmetric(
                                  horizontal: 14.w,
                                  vertical: 14.h,
                                ),
                                decoration: BoxDecoration(
                                  color: copied
                                      ? copiedGreen.withValues(alpha: 0.12)
                                      : (isDark
                                            ? Colors.white.withValues(alpha: 0.06)
                                            : const Color(0xFFF3F3F5)),
                                  borderRadius: BorderRadius.circular(14.r),
                                  border: Border.all(
                                    width: 1.5,
                                    color: copied
                                        ? copiedGreen
                                        : (isDark
                                              ? Colors.white24
                                              : const Color(0xFFDADADF)),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          code,
                                          style: TextStyle(
                                            fontSize: 27.sp,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 2.5,
                                            color: copied ? copiedGreen : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: 10.w),
                                    Icon(
                                      Icons.copy_rounded,
                                      size: 20.sp,
                                      color: copied ? copiedGreen : muted,
                                    ),
                                    AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 250),
                                      transitionBuilder: (child, animation) =>
                                          ScaleTransition(
                                            scale: animation,
                                            child: child,
                                          ),
                                      child: copied
                                          ? Padding(
                                              key: const ValueKey('copied'),
                                              padding: EdgeInsets.only(
                                                left: 6.w,
                                              ),
                                              child: Icon(
                                                Icons.check_circle_rounded,
                                                size: 20.sp,
                                                color: copiedGreen,
                                              ),
                                            )
                                          : const SizedBox.shrink(
                                              key: ValueKey('idle'),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: 6.h),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            child: Text(
                              copied
                                  ? _trOr('cbe_pay_copied', 'Code copied')
                                  : _trOr('cbe_pay_tap_copy', 'Tap the code to copy it'),
                              key: ValueKey(copied),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: copied ? copiedGreen : muted,
                                fontWeight: copied
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          SizedBox(height: 16.h),

                          // How to pay.
                          Container(
                            padding: EdgeInsets.fromLTRB(14.w, 14.h, 14.w, 4.h),
                            decoration: BoxDecoration(
                              color: cbePurple.withValues(
                                alpha: isDark ? 0.16 : 0.05,
                              ),
                              borderRadius: BorderRadius.circular(14.r),
                            ),
                            child: Column(
                              children: [
                                step(ctx, '1', _trOr('cbe_pay_step1', 'Open the CBE Mobile Banking app.')),
                                step(ctx, '2', _trOr('cbe_pay_step2', 'Go to Pay for, then choose Niya.')),
                                step(
                                  ctx,
                                  '3',
                                  _trOr(
                                    'cbe_pay_step3',
                                    'Enter the code above, check the amount, and pay.',
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: 10.h),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.schedule_rounded, size: 14.sp, color: muted),
                              SizedBox(width: 6.w),
                              Flexible(
                                child: Text(
                                  _trOr(
                                    'cbe_pay_valid',
                                    'Valid for @hours hours. You can close this and pay later.',
                                  ).replaceAll('@hours', '$validHours'),
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 16.h),

                          // Waiting for CBE.
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 14.r,
                                height: 14.r,
                                child: const CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: cbePurple,
                                ),
                              ),
                              SizedBox(width: 10.w),
                              Flexible(
                                child: Text(
                                  _trOr(
                                    'cbe_pay_waiting',
                                    'Waiting for CBE to confirm your payment…',
                                  ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 16.h),
                          SizedBox(
                            height: 46.h,
                            child: OutlinedButton(
                              onPressed: closeSheet,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: isDark ? Colors.white : cbePurple,
                                side: BorderSide(
                                  color: cbePurple.withValues(alpha: 0.5),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12.r),
                                ),
                              ),
                              child: Text(
                                _trOr('cbe_pay_close', 'Close'),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          SizedBox(height: 8.h),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );

    open = false;
    poll?.cancel();

    // Back on the Equb screen, so the breadcrumb has done its job.
    PreferencesService.clearPaymentReturn();

    if (!mounted || bloc.isClosed) return;

    bloc.add(
      EqubDetailAwaitSettlementEvent(
        groupId: widget.groupId,
        reference: session.reference,
        quietIfUnresolved: !decided,
        silent: !decided,
      ),
    );
  }

  /// Opens the Dashen SuperApp (or its store page when it is not installed)
  /// and reloads this Equb once the member is back, so a payment made there
  /// shows without a manual refresh.
  Future<void> _openDashenSuperApp(EqubDetailBloc bloc) async {
    final opened = await DashenSuperApp.openOrInstall();

    if (!opened) {
      Get.rawSnackbar(
        message: _trOr(
          'dashen_open_failed',
          'Could not open the Dashen SuperApp. Please open it yourself.',
        ),
        backgroundColor: NiyaPalette.danger,
      );
      return;
    }

    late final AppLifecycleListener listener;
    listener = AppLifecycleListener(
      onResume: () {
        listener.dispose();
        if (!bloc.isClosed) {
          bloc.add(EqubDetailLoadEvent(widget.groupId, isSilent: true));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BlocListener<EqubDetailBloc, EqubDetailState>(
      listenWhen: (previous, current) =>
          current is EqubDetailPaymentSuccess ||
          current is EqubDetailPaymentChooseBank ||
          current is EqubDetailPaymentFailure ||
          current is EqubDetailLeaveSuccess ||
          current is EqubDetailLeaveFailure ||
          (current is EqubDetailSuccess &&
              (previous is! EqubDetailSuccess ||
                  previous.isDrawing != current.isDrawing ||
                  previous.settlement != current.settlement)),
      listener: (context, state) {
        logger('EqubDetailScreen Listener: state index = ${state.runtimeType}');

        if (state is EqubDetailSuccess) {
          _announceSettlement(context, state.settlement);
        }

        if (state is EqubDetailSuccess && state.isDrawing) {
          logger(
            'EqubDetailScreen Listener: Draw detected. Switching to Draw tab.',
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_tabController.index != 2) {
              _tabController.animateTo(2);
            }
          });
        }

        if (state is EqubDetailPaymentSuccess) {
          logger(
            'EqubDetailScreen Listener: Payment Success. Closing dialog...',
          );
          // Close the confirmation dialog FIRST
          Navigator.of(context).pop();

          logger('EqubDetailScreen Listener: Presenting the bank order...');

          // If the bank app reloads this page on the way back, which the
          // Dashen SuperApp does, everything in memory is gone. This is what
          // lets the app come back to this Equb and carry on confirming the
          // payment rather than dropping the member on the home screen.
          PreferencesService.savePaymentReturn(
            groupId: widget.groupId,
            reference: state.session.reference,
          );

          // A Hijra Bank payment (USSD push, phone only): the bank sends a PIN
          // prompt to the member's phone, and this screen waits for the answer.
          // Never true on web.
          if (isUssdPush(state.session.client)) {
            unawaited(_payByUssdPush(state.session));
            return;
          }

          // CBE Mobile Banking (bill reference, phone only): show the member
          // the code to pay in the CBE app, and wait for CBE. Never true on web.
          if (isBillReference(state.session.client)) {
            unawaited(_payByBillReference(state.session));
            return;
          }

          // A card payment (EthSwitch, phone only) has a payment screen of its
          // own and comes back here by itself. Never true on web.
          if (isWebCheckout(state.session.client)) {
            unawaited(_payByCard(state.session));
            return;
          }

          Get.to(
            () => PaymentWebViewScreen(
              session: state.session,
              userType: PaymentUserType.member,
              title: 'equb_payment',
            ),
          )?.then((result) {
            logger(
              'EqubDetailScreen Listener: Returned from WebView with result = $result',
            );
            if (context.mounted) {
              SystemChannels.textInput.invokeMethod('TextInput.hide');
              FocusManager.instance.primaryFocus?.unfocus();
            }

            // Back in the app, so the breadcrumb has done its job.
            PreferencesService.clearPaymentReturn();

            if (result != true && context.mounted) {
              // Cancelled or backed out. The attempt still exists on the
              // server and may yet complete, so show its current state once,
              // quietly — without claiming anything about it.
              context.read<EqubDetailBloc>().add(
                EqubDetailLoadEvent(widget.groupId, isSilent: true),
              );
            }

            if (result == true) {
              if (context.mounted) {
                // Watch, not read once. The server asks the bank after it
                // answers a read, so a single immediate read could only ever
                // show this payment as unconfirmed — which is what Dashen's QA
                // saw as a paid contribution missing from History, progress
                // stuck at 0% and no draw eligibility.
                context.read<EqubDetailBloc>().add(
                  EqubDetailAwaitSettlementEvent(
                    groupId: widget.groupId,
                    reference: state.session.reference,
                  ),
                );
                // NOT "Payment successful", and deliberately not green.
                //
                // Nothing at this point knows whether any money moved.
                // Popping true from PaymentWebViewScreen means "go and re-read
                // this contribution from the server" — that screen's own
                // docblock says exactly that — and on a phone the ONLY route
                // here is the member pressing "I've paid, check now", which is
                // a self-assertion with no bank involved at all.
                //
                // The old message told them the opposite of the truth, and the
                // schedule directly beneath it went on showing the
                // contribution as unpaid, because that reads server status.
                // The screen contradicted itself in the same frame.
                //
                // This is the one line in the client that was deciding a
                // contribution had settled. Settlement is the server's to
                // declare, once the bank has confirmed it.
                Get.rawSnackbar(
                  message: "payment_checking".tr,
                  backgroundColor: const Color(0xFF2B2728),
                  duration: const Duration(seconds: 4),
                );
              }
            }
          });
        } else if (state is EqubDetailPaymentChooseBank) {
          // More than one bank is live. Ask, then re-dispatch the event the
          // bloc handed back — not a rebuilt one, so the second attempt covers
          // exactly the places and date the member confirmed.
          //
          // The confirmation dialog is deliberately left open: the member is
          // still mid-decision, and closing it would drop them back to the
          // Equb screen if they dismissed the bank sheet.
          logger(
            'EqubDetailScreen Listener: ${state.banks.length} banks available, asking.',
          );

          final bloc = context.read<EqubDetailBloc>();

          pickPaymentBank(
            context,
            state.banks,
            // Phone app: the Dashen SuperApp is offered below the banks.
            offerDashenSuperApp: !kIsWeb,
          ).then((bank) {
            if (bank == null) return;

            // Dashen SuperApp: no order is created here. Close the
            // confirmation and open the SuperApp, where Niya runs as a mini
            // app and the member pays. The Equb reloads when they come back.
            if (isDashenSuperAppOption(bank)) {
              if (context.mounted) Navigator.of(context).pop();
              unawaited(_openDashenSuperApp(bloc));
              return;
            }

            final pending = state.pendingEvent;
            if (pending is EqubDetailInitiateBatchPaymentEvent) {
              bloc.add(pending.withProvider(bank.slug));
            } else if (pending is EqubDetailInitiatePaymentEvent) {
              bloc.add(pending.withProvider(bank.slug));
            }
          });
        } else if (state is EqubDetailPaymentFailure) {
          logger(
            'EqubDetailScreen Listener: Payment Failure. Closing dialog...',
          );
          // Close the confirmation dialog FIRST
          Navigator.of(context).pop();

          logger(
            'EqubDetailScreen Listener: Payment Failure: ${state.failure.errorMessage}',
          );
          Get.rawSnackbar(
            message: state.failure.errorMessage,
            backgroundColor: NiyaPalette.danger,
          );
        } else if (state is EqubDetailLeaveSuccess && state.pending) {
          // A leave request was sent. Close the dialog and stay on this Equb,
          // which now shows "pending" instead of Pay and the calendar.
          Get.back();
          context.read<EqubDetailBloc>().add(
            EqubDetailLoadEvent(widget.groupId, isSilent: true),
          );
          Get.rawSnackbar(
            message: state.message?.isNotEmpty == true
                ? state.message!
                : _trOr('leave_request_sent', 'Your request to leave has been sent for approval.'),
            backgroundColor: NiyaPalette.success,
            duration: const Duration(seconds: 5),
          );
        } else if (state is EqubDetailLeaveSuccess) {
          // Close confirmation dialog
          Get.back();
          // Close EqubDetailScreen
          Get.back();
          
          Get.rawSnackbar(
            message: "Successfully left the Equb group",
            backgroundColor: NiyaPalette.success,
          );
        } else if (state is EqubDetailLeaveFailure) {
          // Close the dialog so user can see error on screen
          Get.back();
          Get.rawSnackbar(
            message: state.failure.errorMessage,
            backgroundColor: NiyaPalette.danger,
          );
        }
      },
      child: Scaffold(
        backgroundColor: appColors.scaffoldBackgroundColor,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(
              Icons.arrow_back_rounded,
              color: Colors.white,
              size: 24.sp,
            ),
            onPressed: () => Navigator.of(context).pop(),
          ),
          centerTitle: true,
          title: CustomText(
            title: 'group_detail'.tr,
            fontSize: 18.sp,
            textColor: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        body: BlocBuilder<EqubDetailBloc, EqubDetailState>(
          buildWhen: (previous, current) =>
              current is EqubDetailLoading ||
              current is EqubDetailSuccess ||
              current is EqubDetailFailure,
          builder: (context, state) {
            if (state is EqubDetailLoading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state is EqubDetailFailure) {
              return Center(
                child: CustomText(title: state.failure.errorMessage),
              );
            }
            if (state is EqubDetailSuccess) {
              // Ensure we are showing data for the requested group
              if (state.groupId != widget.groupId) {
                return const Center(child: CircularProgressIndicator());
              }
              return NestedScrollView(
                headerSliverBuilder: (context, innerBoxIsScrolled) {
                  return [
                    SliverToBoxAdapter(
                      child: _buildHeader(state, appColors, isDark),
                    ),
                    if (state.settlement == SettlementWatch.confirming)
                      const SliverToBoxAdapter(child: _ConfirmingBanner()),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _SliverAppBarDelegate(
                        TabBar(
                          controller: _tabController,
                          labelColor: appColors.primaryColor,
                          unselectedLabelColor: appColors.bodyTextSmallColor,
                          indicatorColor: appColors.primaryColor,
                          indicatorWeight: 3,
                          tabs: [
                            Tab(text: 'payment'.tr),
                            Tab(text: 'history'.tr),
                            Tab(text: 'draw'.tr),
                            // The Equb's terms, to read again at any time.
                            Tab(text: 'pkg_terms_tab'.tr),
                          ],
                        ),
                        backgroundColor: appColors.scaffoldBackgroundColor,
                      ),
                    ),
                  ];
                },
                body: TabBarView(
                  controller: _tabController,
                  children: [
                    // While a leave request waits for an admin there is
                    // nothing to pay: the calendar gives way to the request.
                    if (state.group.myMembership?.isLeavePending == true)
                      _LeavePendingPanel(
                        request: state.group.myMembership!.leaveRequest!,
                      )
                    else
                      _PaymentTab(
                        group: state.group,
                        payments: state.payments,
                        schedule: state.schedule,
                      ),
                    _HistoryTab(payments: state.payments),
                    _DrawTab(
                      draws: state.draws,
                      places: state.group.myPlaces,
                    ),
                    _TermsTab(group: state.group),
                  ],
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
        bottomNavigationBar: BlocBuilder<EqubDetailBloc, EqubDetailState>(
          builder: (context, state) {
            if (state is! EqubDetailSuccess) return const SizedBox.shrink();

            final membership = state.group.myMembership;
            if (membership == null) return const SizedBox.shrink();

            // Leave request waiting for an admin: no Pay, no Leave — just
            // where it stands.
            if (membership.isLeavePending) {
              return SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 16.h),
                  child: _LeavePendingBar(request: membership.leaveRequest!),
                ),
              );
            }

            // Whether leaving is allowed. The server decides when it has an
            // opinion; see EqubMembership.canLeaveEqub for the fallback.
            //
            // This used to be `contributedAmount <= 0`, which never looked at
            // whether the member had won. Someone who took the pot in round 1
            // before their own contribution was reconciled had a zero
            // contributed amount, saw the Leave button, and could walk out
            // holding everyone else's money. A member who has NOT won keeps
            // the button exactly as before.
            final canLeave = membership.canLeaveEqub;
            final blockReason = membership.exitBlockReason;

            // Shown to a member who has won and still owes rounds. Not an
            // error — they are mid-obligation, and the amount is the point.
            final showObligation =
                membership.hasReceivedPayout && (membership.remainingAmount ?? 0) > 0;

            // The next instalment that can actually be paid. Overdue first,
            // then today's, then the soonest upcoming one — so the button
            // always settles whatever is most urgent.
            final payable = _nextPayable(state.schedule);

            if (payable == null && !canLeave && !showObligation) {
              return const SizedBox.shrink();
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 16.h),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (membership.leaveRequest?.isRejected == true) ...[
                      _LeaveRejectedNote(note: membership.leaveRequest!.adminNote),
                      SizedBox(height: 10.h),
                    ],
                    if (showObligation) ...[
                      _WinnerObligationBanner(
                        remaining: membership.remainingAmount ?? 0,
                        reason: blockReason,
                      ),
                      SizedBox(height: 10.h),
                    ],
                    if (payable != null)
                      RoundedButton(
                        label: _payLabel(payable, state.group, state.schedule),
                        height: 52.h,
                        borderRadius: 14.r,
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w800,
                        backgroundColor: appColors.buttonColor,
                        foregroundColor: Colors.white,
                        icon: Icon(
                          Icons.account_balance_wallet_rounded,
                          color: Colors.white,
                          size: 18.sp,
                        ),
                        onPressed: () => _showPaymentConfirmationDialog(
                          context,
                          payable.dueDate,
                          state.group,
                          appColors,
                          state.schedule,
                        ),
                      ),
                    if (payable != null && canLeave) SizedBox(height: 10.h),
                    if (canLeave)
                      TextButton(
                        onPressed: () =>
                            _showLeaveConfirmation(context, membership),
                        style: TextButton.styleFrom(
                          minimumSize: Size(double.infinity, 46.h),
                          padding: EdgeInsets.symmetric(vertical: 12.h),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12.r),
                          ),
                          backgroundColor: niya(context).danger.withValues(
                            alpha: 0.1,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.exit_to_app_rounded,
                              color: niya(context).danger,
                              size: 18.sp,
                            ),
                            SizedBox(width: 8.w),
                            CustomText(
                              title: "leave_equb_group".tr,
                              fontSize: 14.sp,
                              fontWeight: FontWeight.w700,
                              textColor: niya(context).danger,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(EqubDetailSuccess state, AppColors appColors, bool isDark) {
    final group = state.group;
    final membership = group.myMembership;
    // Never a day that has gone by. See EqubMembership.upcomingDrawDate.
    final nextDraw = membership?.upcomingDrawDate;

    return Container(
      padding: EdgeInsets.symmetric(horizontal: 16.r, vertical: 14.r),
      margin: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(20.r),
        border: Border.all(
          color: (appColors.borderColor ?? Colors.grey).withValues(alpha: 0.5),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: CustomText(
                        title: planDisplayName(
                          name: group.name,
                          packageName: group.package?.name,
                          frequencyDays: group.contributionFrequencyDays,
                        ),
                        fontSize: 17.sp,
                        fontWeight: FontWeight.w800,
                        textColor: appColors.titleTextColor,
                        maxLines: 1,
                      ),
                    ),
                    SizedBox(height: 4.h),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 8.w,
                        vertical: 3.h,
                      ),
                      decoration: BoxDecoration(
                        color: (appColors.primaryColor ?? AppStaticColor.primary)
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10.r),
                      ),
                      child: CustomText(
                        title:
                            '${group.birrPerDay?.toStringAsFixed(0)} ETB • ${group.frequencyLabel?.tr}',
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w600,
                        textColor: appColors.primaryColor,
                      ),
                    ),
                    if (nextDraw != null) ...[
                      SizedBox(height: 10.h),
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
                        decoration: BoxDecoration(
                          color: (appColors.primaryColor ?? AppStaticColor.primary)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12.r),
                          border: Border.all(
                            color: (appColors.primaryColor ?? AppStaticColor.primary)
                                .withValues(alpha: 0.3),
                            width: 0.5,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.event_available_rounded,
                              size: 16.sp,
                              color: appColors.primaryColor,
                            ),
                            SizedBox(width: 6.w),
                            // Flexible, and the date scaled down rather than
                            // clipped on a narrow phone.
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CustomText(
                                    title: "next_draw".tr.toUpperCase(),
                                    fontSize: 8.sp,
                                    fontWeight: FontWeight.w800,
                                    textColor: appColors.primaryColor?.withValues(alpha: 0.7),
                                    letterSpacing: 0.5,
                                  ),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: CustomText(
                                      title: DateFormat('MMMM dd, yyyy').format(nextDraw),
                                      fontSize: 12.sp,
                                      fontWeight: FontWeight.w700,
                                      textColor: appColors.primaryColor,
                                      maxLines: 1,
                                    ),
                                  ),
                                  CustomText(
                                    title: _relativeDay(nextDraw),
                                    fontSize: 10.sp,
                                    fontWeight: FontWeight.w600,
                                    textColor: appColors.primaryColor?.withValues(alpha: 0.8),
                                    maxLines: 1,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (membership != null) ...[
            SizedBox(height: 16.h),
            _buildProgressSection(group, appColors),
            // Rounds paid, overdue and next due for the member's own place —
            // the same bar the home card shows.
            SizedBox(height: 14.h),
            PaymentProgressBar(membership: membership, compact: false),
          ],
        ],
      ),
    );
  }

  /// Progress across everything the member pays for here.
  ///
  /// Summed over every place rather than read off their own membership: a
  /// member carrying two places has paid twice as much and owes twice as much,
  /// and a bar built from one place would report them further along than they
  /// are.
  Widget _buildProgressSection(
    EqubGroup group,
    AppColors appColors,
  ) {
    var contributed = 0.0;
    var expected = 0.0;

    for (final place in group.myPlaces) {
      contributed += place.contributedAmount ?? 0.0;
      expected += place.expectedTotalAmount ?? 0.0;
    }

    final progress = expected > 0 ? (contributed / expected).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: 'amount_contributed'.tr,
                  fontSize: 11.sp,
                  textColor: appColors.bodyTextSmallColor,
                  fontWeight: FontWeight.w500,
                ),
                SizedBox(height: 2.h),
                CustomText(
                  title: '${contributed.toStringAsFixed(0)} ETB',
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w800,
                  textColor: appColors.titleTextColor,
                ),
              ],
            ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 4.h),
              decoration: BoxDecoration(
                color: (appColors.primaryColor ?? AppStaticColor.primary)
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20.r),
              ),
              child: CustomText(
                title: '${(progress * 100).toStringAsFixed(0)}%',
                fontSize: 12.sp,
                fontWeight: FontWeight.w900,
                textColor: appColors.primaryColor,
              ),
            ),
          ],
        ),
        SizedBox(height: 12.h),
        Stack(
          children: [
            Container(
              height: 8.h,
              width: double.infinity,
              decoration: BoxDecoration(
                color: appColors.primaryColor!.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(4.r),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 800),
              curve: Curves.easeOutCubic,
              height: 8.h,
              width: (MediaQuery.of(context).size.width - 56.w) * progress,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    appColors.primaryColor!,
                    appColors.primaryColor!.withValues(alpha: 0.7),
                  ],
                ),
                borderRadius: BorderRadius.circular(4.r),
                boxShadow: [
                  BoxShadow(
                    color: appColors.primaryColor!.withValues(alpha: 0.3),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: 12.h),

      ],
    );
  }

  /// The instalment the Pay Now button should settle.
  ///
  /// Overdue beats today's, which beats the soonest upcoming one, so the
  /// button always clears the most pressing debt first.
  PaymentScheduleItem? _nextPayable(List<PaymentScheduleItem> schedule) {
    final open = schedule
        .where(
          (s) =>
              s.status == PaymentScheduleStatus.unpaid ||
              s.status == PaymentScheduleStatus.pending ||
              s.status == PaymentScheduleStatus.future,
        )
        .toList()
      ..sort((a, b) => a.dueDate.compareTo(b.dueDate));

    if (open.isEmpty) return null;

    return open.firstWhere(
      (s) => s.status == PaymentScheduleStatus.unpaid,
      orElse: () => open.firstWhere(
        (s) => s.status == PaymentScheduleStatus.pending,
        orElse: () => open.first,
      ),
    );
  }

  /// "Pay Now · 140,000 ETB", or plain "Pay Now" if the amount is unknown.
  ///
  /// The figure is the member's whole bill for the round: their own
  /// contribution plus one for every place they hold under "My Responsibility
  /// People". Quoting their own share alone was the bug — the button promised
  /// one amount and checkout asked for another.
  String _payLabel(
    PaymentScheduleItem item,
    EqubGroup group,
    List<PaymentScheduleItem> schedule,
  ) {
    // The same figure the confirmation dialog charges: the round the payment
    // will really settle (an older one still owed goes first — see
    // _roundToCharge), and only the places that still owe it. See
    // _roundStillOwed.
    final owed = _roundStillOwed(
      group,
      _roundToCharge(group, schedule, item.dueDate),
    );
    final amount = owed.total > 0
        ? owed.total
        : (group.birrPerDay?.toDouble() ?? 0);

    if (amount <= 0) return 'pay_now'.tr;

    final formatted = NumberFormat('#,###').format(amount);
    return '${'pay_now'.tr}  •  $formatted ETB';
  }

  /// Leaving is destructive and cannot be undone, so it asks the member to
  /// type a confirmation phrase rather than tap a red button by reflex.
  ///
  /// The phrase follows the app language — an Amharic user types the Amharic
  /// words, an Afaan Oromoo user types theirs — so nobody is asked to copy
  /// characters off an English keyboard they aren't using.
  void _showLeaveConfirmation(BuildContext context, EqubMembership membership) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => BlocProvider.value(
        value: context.read<EqubDetailBloc>(),
        child: _LeaveConfirmationDialog(
          membershipId: membership.id!,
          needsApproval: membership.leaveNeedsApproval,
          preview: membership.leavePreview,
        ),
      ),
    );
  }
}

/// Tells a member who has won why this Equb cannot be left, and what is left
/// to pay.
///
/// Deliberately framed as an obligation rather than a refusal. The member is
/// not being punished — they have received the pot, and the remaining rounds
/// are what everyone else is still owed. Hiding the Leave button with no
/// explanation reads as a broken app; this reads as the rule it is.
class _WinnerObligationBanner extends StatelessWidget {
  final double remaining;
  final String? reason;

  const _WinnerObligationBanner({required this.remaining, this.reason});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final formatted = NumberFormat('#,##0').format(remaining);
    // Amber that is readable on white and on black alike; the old brown
    // title was 2.4:1 on a dark card.
    final warning = niya(context).warning;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.emoji_events_rounded,
            size: 18.sp,
            color: warning,
          ),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: 'winner_obligation_title'.tr,
                  fontSize: 12.5.sp,
                  fontWeight: FontWeight.w800,
                  textColor: warning,
                ),
                SizedBox(height: 3.h),
                CustomText(
                  title: reason?.isNotEmpty == true
                      ? reason!
                      : 'winner_obligation_body'.trParams({
                          'amount': '$formatted ETB',
                        }),
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w500,
                  textColor: appColors.bodyTextColor,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LeaveConfirmationDialog extends StatefulWidget {
  final int membershipId;

  /// Money has been paid in, so this sends a request for an admin to approve
  /// rather than leaving at once.
  final bool needsApproval;

  /// Paid, company fee and refund, as the server works them out.
  final LeavePreview? preview;

  const _LeaveConfirmationDialog({
    required this.membershipId,
    this.needsApproval = false,
    this.preview,
  });

  @override
  State<_LeaveConfirmationDialog> createState() =>
      _LeaveConfirmationDialogState();
}

class _LeaveConfirmationDialogState extends State<_LeaveConfirmationDialog> {
  final TextEditingController _controller = TextEditingController();

  /// What the member has to type, in the language they are using.
  late final String _phrase = 'leave_confirm_phrase'.tr;

  bool _matches = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      // Forgiving on case and stray spaces — the point is deliberate intent,
      // not a typing test.
      final typed = _controller.text.trim().toLowerCase();
      final target = _phrase.trim().toLowerCase();
      final next = typed == target;
      if (next != _matches) setState(() => _matches = next);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Dialog(
      backgroundColor: appColors.accentColor,
      insetPadding: EdgeInsets.symmetric(horizontal: 24.w),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24.r),
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.all(24.r),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: EdgeInsets.all(16.r),
                decoration: BoxDecoration(
                  color: niya(context).danger.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: niya(context).danger,
                  size: 32.sp,
                ),
              ),
              SizedBox(height: 20.h),
              CustomText(
                title: "leave_confirmation_title".tr,
                fontSize: 18.sp,
                fontWeight: FontWeight.w800,
                textAlign: TextAlign.center,
                textColor: appColors.titleTextColor,
              ),
              SizedBox(height: 12.h),
              CustomText(
                title: widget.needsApproval
                    ? _trOr(
                        'leave_request_message',
                        'Your request goes to Niya for approval. Until it is approved this Equb shows as pending, and you will not be asked to pay.',
                      )
                    : "leave_confirmation_message".tr,
                fontSize: 14.sp,
                fontWeight: FontWeight.w500,
                textAlign: TextAlign.center,
                textColor: appColors.bodyTextSmallColor,
              ),
              if (widget.needsApproval && widget.preview != null) ...[
                SizedBox(height: 16.h),
                _RefundBreakdown(preview: widget.preview!),
              ],
              SizedBox(height: 20.h),

              // The phrase, shown as something to copy rather than as prose.
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
                decoration: BoxDecoration(
                  color: niya(context).danger.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12.r),
                  border: Border.all(
                    color: niya(context).danger.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  children: [
                    CustomText(
                      title: "leave_type_to_confirm".tr,
                      fontSize: 12.sp,
                      fontWeight: FontWeight.w600,
                      textAlign: TextAlign.center,
                      textColor: appColors.bodyTextSmallColor,
                    ),
                    SizedBox(height: 6.h),
                    CustomText(
                      title: _phrase,
                      fontSize: 16.sp,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                      textAlign: TextAlign.center,
                      textColor: niya(context).danger,
                    ),
                  ],
                ),
              ),
              SizedBox(height: 12.h),

              TextField(
                controller: _controller,
                autocorrect: false,
                enableSuggestions: false,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w700,
                  color: appColors.titleTextColor,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _phrase,
                  hintStyle: TextStyle(
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w500,
                    color: appColors.bodyTextSmallColor?.withValues(alpha: 0.5),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14.w,
                    vertical: 14.h,
                  ),
                  suffixIcon: _matches
                      ? Icon(
                          Icons.check_circle_rounded,
                          color: niya(context).success,
                          size: 20.sp,
                        )
                      : null,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.r),
                    borderSide: BorderSide(
                      color: appColors.borderColor ?? Colors.grey,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.r),
                    borderSide: BorderSide(
                      color: _matches
                          ? niya(context).success
                          : niya(context).danger,
                      width: 1.5,
                    ),
                  ),
                ),
              ),

              SizedBox(height: 24.h),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.symmetric(vertical: 12.h),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12.r),
                        ),
                      ),
                      child: CustomText(
                        title: "cancel".tr,
                        fontSize: 14.sp,
                        fontWeight: FontWeight.w700,
                        textColor: appColors.bodyTextSmallColor,
                      ),
                    ),
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                    child: BlocBuilder<EqubDetailBloc, EqubDetailState>(
                      builder: (context, state) {
                        final isLoading = state is EqubDetailLeaveLoading;
                        return RoundedButton(
                          label: widget.needsApproval
                              ? _trOr('leave_send_request', 'Send request')
                              : "leave".tr,
                          submitting: isLoading,
                          // Stays inert until the phrase matches, so the
                          // action can't happen by reflex.
                          onPressed: (!_matches || isLoading)
                              ? null
                              : () {
                                  context.read<EqubDetailBloc>().add(
                                    EqubDetailLeaveEvent(widget.membershipId),
                                  );
                                },
                          backgroundColor: NiyaPalette.danger,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              NiyaPalette.danger.withValues(alpha: 0.25),
                          disabledForegroundColor:
                              Colors.white.withValues(alpha: 0.7),
                          borderRadius: 12.r,
                          height: 45.h,
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w700,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The payment calendar: every round of this Equb, coloured by its status.
///
/// Stateful because the month on screen belongs to the member. It used to be
/// worked out from today's date on every build, so any refresh of this screen
/// (the settlement watch re-reads the Equb every few seconds after a payment)
/// threw a member who had paged back to an earlier month straight back to
/// this one, which made the arrows look broken.
///
/// The month header is drawn here rather than by TableCalendar, for three
/// reasons: an arrow that cannot go any further now looks disabled instead of
/// silently doing nothing, there is room for a Today button, and the member's
/// start date can be shown and jumped to.
class _PaymentTab extends StatefulWidget {
  final EqubGroup group;
  final List<EqubPayment> payments;
  final List<PaymentScheduleItem> schedule;

  const _PaymentTab({
    required this.group,
    required this.payments,
    required this.schedule,
  });

  @override
  State<_PaymentTab> createState() => _PaymentTabState();
}

class _PaymentTabState extends State<_PaymentTab> {
  /// The month on screen. Null until the member first moves it, which means
  /// "today's month".
  DateTime? _focusedDay;

  EqubGroup get group => widget.group;
  List<PaymentScheduleItem> get schedule => widget.schedule;

  /// A calendar day the way TableCalendar keys its days: midnight UTC, built
  /// from the value's own year, month and day.
  static DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// The day an instant from the server falls on, as the member sees it.
  static DateTime _localDay(DateTime d) => _day(d.toLocal());

  /// The day a server date falls on, read the same way as the rounds: a
  /// timestamp is moved to the phone's timezone first, a bare date is taken
  /// as it is. Reading the two differently put the start flag one cell away
  /// from the first round on a phone behind the server's timezone.
  static DateTime? _serverDay(String? raw) {
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    if (parsed == null) return null;
    return raw!.length > 10 ? _localDay(parsed) : _day(parsed);
  }

  static bool _sameMonth(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month;

  static DateTime _clamp(DateTime d, DateTime first, DateTime last) =>
      d.isBefore(first) ? first : (d.isAfter(last) ? last : d);

  /// The days the calendar lets the member reach: from the earliest of the
  /// Equb's start, their join date, their first payment and their first round,
  /// to the latest of the Equb's end and their last round. Every round is
  /// always reachable, including when the Equb's own dates disagree with it.
  ({DateTime first, DateTime last}) _range(DateTime today) {
    var first = _serverDay(group.equbStartDate) ?? today;
    var last =
        _serverDay(group.equbEndDate) ?? today.add(const Duration(days: 365));

    final known = <DateTime>[
      if (_serverDay(group.myMembership?.joinDate) case final joined?) joined,
      for (final p in widget.payments)
        if (_serverDay(p.paymentDate) case final paidOn?) paidOn,
      for (final s in schedule) _localDay(s.dueDate),
    ];

    for (final d in known) {
      if (d.isBefore(first)) first = d;
      if (d.isAfter(last)) last = d;
    }

    if (last.isBefore(first)) last = first;
    return (first: first, last: last);
  }

  /// The member's first day in this Equb: the day they joined, else their
  /// first round, else the Equb's own start date.
  DateTime? _startDay() {
    final joined = _serverDay(group.myMembership?.joinDate);
    if (joined != null) return joined;

    DateTime? earliest;
    for (final s in schedule) {
      final d = _localDay(s.dueDate);
      if (earliest == null || d.isBefore(earliest)) earliest = d;
    }
    return earliest ?? _serverDay(group.equbStartDate);
  }

  void _showMonth(DateTime day, DateTime first, DateTime last) {
    setState(() => _focusedDay = _clamp(_day(day), first, last));
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = appColors.primaryColor ?? AppStaticColor.primary;
    final border = appColors.borderColor ?? Colors.grey;

    final today = _day(DateTime.now());
    final range = _range(today);
    final focused = _clamp(_focusedDay ?? today, range.first, range.last);
    final start = _startDay();

    // One lookup per day rather than a search of the whole schedule for each
    // of the forty-odd cells on every build.
    final byDay = <DateTime, PaymentScheduleItem>{
      for (final s in schedule) _localDay(s.dueDate): s,
    };

    final paidRounds =
        schedule.where((s) => s.status == PaymentScheduleStatus.paid).length;
    final overdueRounds =
        schedule.where((s) => s.status == PaymentScheduleStatus.unpaid).length;
    final upcoming = schedule
        .where(
          (s) =>
              s.status != PaymentScheduleStatus.paid &&
              !_localDay(s.dueDate).isBefore(today),
        )
        .toList()
      ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
    final nextDue = upcoming.isEmpty ? null : _localDay(upcoming.first.dueDate);

    Widget dayCell(DateTime day) {
      final key = _day(day);
      final marker = _buildDayMarker(
        day,
        status: byDay[key]?.status,
        isToday: key == today,
        appColors: appColors,
        isDark: isDark,
      );

      if (start == null || key != start) return marker;

      // The member's first day, flagged so it can be found at a glance.
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: marker),
          Positioned(
            top: 1,
            right: 1,
            child: Icon(Icons.flag_rounded, size: 13.r, color: appColors.bodyTextSmallColor ?? _startColor),
          ),
        ],
      );
    }

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(16.r, 16.r, 16.r, 28.r),
      child: Container(
        padding: EdgeInsets.fromLTRB(12.r, 12.r, 12.r, 14.r),
        decoration: BoxDecoration(
          color: appColors.accentColor,
          borderRadius: BorderRadius.circular(22.r),
          border: Border.all(color: border.withValues(alpha: 0.5)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _monthHeader(appColors, primary, focused, today, range),
            if (start != null) ...[
              SizedBox(height: 2.h),
              _startLine(appColors, start, range),
            ],
            if (schedule.isNotEmpty) ...[
              SizedBox(height: 10.h),
              _summary(
                appColors,
                paid: paidRounds,
                total: schedule.length,
                overdue: overdueRounds,
                nextDue: nextDue,
              ),
            ],
            SizedBox(height: 8.h),
            Divider(height: 1, color: border.withValues(alpha: 0.4)),
            SizedBox(height: 6.h),
            TableCalendar(
              // TableCalendar numbers its pages from firstDay and does not
              // renumber them when firstDay moves to another month (an older
              // payment arriving, say), which would leave the grid on a
              // different month from the header. A new key rebuilds it.
              key: ValueKey(
                'calendar-${range.first.year}-${range.first.month}-'
                '${range.last.year}-${range.last.month}',
              ),
              headerVisible: false,
              availableGestures: AvailableGestures.horizontalSwipe,
              firstDay: range.first,
              lastDay: range.last,
              focusedDay: focused,
              calendarFormat: CalendarFormat.month,
              startingDayOfWeek: StartingDayOfWeek.monday,
              rowHeight: 46,
              daysOfWeekHeight: 26,
              daysOfWeekStyle: DaysOfWeekStyle(
                weekdayStyle: TextStyle(
                  color: appColors.bodyTextSmallColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 11.sp,
                ),
                weekendStyle: TextStyle(
                  color: niya(context).danger.withValues(alpha: 0.85),
                  fontWeight: FontWeight.w700,
                  fontSize: 11.sp,
                ),
              ),
              calendarStyle: CalendarStyle(
                outsideDaysVisible: false,
                defaultTextStyle: TextStyle(
                  color: appColors.titleTextColor,
                  fontWeight: FontWeight.w500,
                ),
                // Days before the member's start or after the Equb's end.
                disabledTextStyle: TextStyle(
                  color: (appColors.hintTextColor ?? Colors.grey)
                      .withValues(alpha: 0.45),
                ),
                // The builders below draw every enabled day.
                todayDecoration: const BoxDecoration(),
                selectedDecoration: const BoxDecoration(),
              ),
              // Keeps the header's month in step with a swipe, and keeps the
              // chosen month across rebuilds of this screen.
              onPageChanged: (day) => setState(() => _focusedDay = day),
              onDaySelected: (selectedDay, _) {
                final item = byDay[_day(selectedDay)];

                // Only a round that can still be paid opens checkout.
                if (item != null &&
                    (item.status == PaymentScheduleStatus.pending ||
                        item.status == PaymentScheduleStatus.unpaid ||
                        item.status == PaymentScheduleStatus.future)) {
                  // The round's own date, read the way the Pay Now button and
                  // the payment request read it. The cell can sit a day away
                  // from it on a phone in another timezone.
                  _showPaymentConfirmationDialog(
                    context,
                    item.dueDate,
                    group,
                    appColors,
                    schedule,
                  );
                }
              },
              calendarBuilders: CalendarBuilders(
                todayBuilder: (context, day, _) => dayCell(day),
                defaultBuilder: (context, day, _) => dayCell(day),
              ),
            ),
            SizedBox(height: 10.h),
            Divider(height: 1, color: border.withValues(alpha: 0.4)),
            SizedBox(height: 12.h),
            _buildLegend(appColors, showStart: start != null),
          ],
        ),
      ),
    );
  }

  static const Color _startColor = Color(0xFF5E5A5B);

  /// "September 2026", then Today and the two arrows.
  ///
  /// An arrow at the first or last month the member can reach is drawn
  /// disabled. Before, it looked the same as a working one and did nothing,
  /// which is exactly what was reported.
  Widget _monthHeader(
    AppColors appColors,
    Color primary,
    DateTime focused,
    DateTime today,
    ({DateTime first, DateTime last}) range,
  ) {
    final canGoBack = !_sameMonth(focused, range.first);
    final canGoForward = !_sameMonth(focused, range.last);
    final onTodaysMonth =
        _sameMonth(focused, _clamp(today, range.first, range.last));
    final disabled =
        (appColors.hintTextColor ?? Colors.grey).withValues(alpha: 0.35);

    // Plain InkWells rather than IconButtons, so the look does not depend on
    // whether the app theme is on Material 2 or 3.
    Widget arrow({
      required IconData icon,
      required String tooltip,
      required bool enabled,
      required VoidCallback onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onTap : null,
            customBorder: const CircleBorder(),
            child: Container(
              width: 34.r,
              height: 34.r,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: enabled
                    ? primary.withValues(alpha: 0.10)
                    : Colors.transparent,
              ),
              child: Icon(icon, size: 24.r, color: enabled ? primary : disabled),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        SizedBox(width: 4.w),
        Expanded(
          // Shrinks rather than wraps or clips on a narrow screen.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: CustomText(
              title: DateFormat.yMMMM().format(focused),
              fontSize: 16.sp,
              fontWeight: FontWeight.w800,
              textColor: appColors.titleTextColor,
              maxLines: 1,
            ),
          ),
        ),
        Tooltip(
          message: 'calendar_go_today'.tr,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => _showMonth(today, range.first, range.last),
              borderRadius: BorderRadius.circular(20.r),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
                decoration: BoxDecoration(
                  color: onTodaysMonth
                      ? Colors.transparent
                      : primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20.r),
                  border: Border.all(color: primary.withValues(alpha: 0.45)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.today_rounded, size: 15.r, color: primary),
                    SizedBox(width: 4.w),
                    CustomText(
                      title: 'today'.tr,
                      fontSize: 11.sp,
                      fontWeight: FontWeight.w700,
                      textColor: primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: 6.w),
        arrow(
          icon: Icons.chevron_left_rounded,
          tooltip: 'calendar_prev_month'.tr,
          enabled: canGoBack,
          onTap: () => _showMonth(
            DateTime.utc(focused.year, focused.month - 1, 1),
            range.first,
            range.last,
          ),
        ),
        SizedBox(width: 4.w),
        arrow(
          icon: Icons.chevron_right_rounded,
          tooltip: 'calendar_next_month'.tr,
          enabled: canGoForward,
          onTap: () => _showMonth(
            DateTime.utc(focused.year, focused.month + 1, 1),
            range.first,
            range.last,
          ),
        ),
      ],
    );
  }

  /// "Started Aug 17, 2026". Tapping it shows that month.
  Widget _startLine(
    AppColors appColors,
    DateTime start,
    ({DateTime first, DateTime last}) range,
  ) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _showMonth(start, range.first, range.last),
          borderRadius: BorderRadius.circular(8.r),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 4.w, vertical: 3.h),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.flag_rounded, size: 14.r, color: appColors.bodyTextSmallColor ?? _startColor),
                SizedBox(width: 4.w),
                CustomText(
                  title: 'calendar_started_on'.trParams({
                    'date': DateFormat('MMM d, yyyy').format(start),
                  }),
                  fontSize: 11.5.sp,
                  fontWeight: FontWeight.w600,
                  textColor: appColors.bodyTextSmallColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Where the member stands, in three facts: rounds paid, rounds overdue, and
  /// the next round due.
  Widget _summary(
    AppColors appColors, {
    required int paid,
    required int total,
    required int overdue,
    required DateTime? nextDue,
  }) {
    Widget chip(IconData icon, Color color, String label) {
      return Container(
        padding: EdgeInsets.symmetric(horizontal: 9.w, vertical: 5.h),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10.r),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.r, color: color),
            SizedBox(width: 5.w),
            CustomText(
              title: label,
              fontSize: 11.sp,
              fontWeight: FontWeight.w700,
              textColor: color,
            ),
          ],
        ),
      );
    }

    return Wrap(
      spacing: 6.w,
      runSpacing: 6.h,
      children: [
        chip(
          Icons.check_circle_rounded,
          niya(context).success,
          'calendar_rounds_paid'.trParams({'paid': '$paid', 'total': '$total'}),
        ),
        if (overdue > 0)
          chip(
            Icons.error_rounded,
            niya(context).danger,
            'calendar_overdue_count'.trParams({'n': '$overdue'}),
          ),
        if (nextDue != null)
          chip(
            Icons.schedule_rounded,
            appColors.primaryColor ?? AppStaticColor.primary,
            'calendar_next_due'.trParams({
              'date': DateFormat('MMM d').format(nextDue),
            }),
          ),
      ],
    );
  }

  Widget _buildDayMarker(
    DateTime day, {
    required PaymentScheduleStatus? status,
    required bool isToday,
    required AppColors appColors,
    required bool isDark,
  }) {
    final label = '${day.day}';

    Widget circle({
      Color? fill,
      Color? outline,
      double outlineWidth = 1,
      required Color text,
      FontWeight weight = FontWeight.w600,
      List<BoxShadow>? shadow,
    }) {
      return Container(
        margin: EdgeInsets.all(5.r),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: outline == null
              ? null
              : Border.all(color: outline, width: outlineWidth),
          boxShadow: shadow,
        ),
        child: Text(
          label,
          style: TextStyle(color: text, fontWeight: weight, fontSize: 13.sp),
        ),
      );
    }

    // Solid green carrying white: the old light-green gradient put the day
    // number at 2.4:1, too faint to read at a glance.
    if (status == PaymentScheduleStatus.paid) {
      return circle(
        fill: NiyaPalette.success,
        text: Colors.white,
        weight: FontWeight.w700,
        shadow: [
          BoxShadow(
            color: NiyaPalette.success.withValues(alpha: 0.25),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      );
    }

    if (status == PaymentScheduleStatus.unpaid) {
      final danger = niya(context).danger;
      return circle(
        fill: danger.withValues(alpha: 0.08),
        outline: danger.withValues(alpha: 0.55),
        text: danger,
      );
    }

    // Due today is solid maroon, so it never reads as overdue red. The fill
    // maroon, not the text one: the logo maroon all but vanishes on a dark
    // card, and white has to be readable inside the circle.
    if (status == PaymentScheduleStatus.pending || isToday) {
      final due = appColors.buttonColor ?? AppStaticColor.primary;
      return circle(
        fill: due,
        text: Colors.white,
        weight: FontWeight.w800,
        shadow: [
          BoxShadow(
            color: due.withValues(alpha: 0.3),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      );
    }

    if (status == PaymentScheduleStatus.future) {
      final color = isDark
          ? AppStaticColor.textSubDark
          : AppStaticColor.textSubLight;
      return circle(
        fill: color.withValues(alpha: 0.08),
        outline: color.withValues(alpha: 0.4),
        text: color,
        weight: FontWeight.w500,
      );
    }

    return Container(
      alignment: Alignment.center,
      child: Text(
        label,
        style: TextStyle(
          color: appColors.titleTextColor,
          fontWeight: FontWeight.w500,
          fontSize: 13.sp,
        ),
      ),
    );
  }

  Widget _buildLegend(AppColors appColors, {required bool showStart}) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 14.w,
      runSpacing: 8.h,
      children: [
        _legendItem(NiyaPalette.success, 'paid'.tr, appColors),
        _legendItem(niya(context).danger, 'overdue'.tr, appColors),
        _legendItem(
          appColors.buttonColor ?? AppStaticColor.primary,
          'due_today'.tr,
          appColors,
        ),
        _legendItem(
          appColors.bodyTextSmallColor ?? Colors.grey,
          'upcoming'.tr,
          appColors,
        ),
        if (showStart)
          _legendItem(
            appColors.bodyTextSmallColor ?? _startColor,
            'calendar_start'.tr,
            appColors,
            icon: Icons.flag_rounded,
          ),
      ],
    );
  }

  Widget _legendItem(
    Color color,
    String label,
    AppColors appColors, {
    IconData? icon,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null)
          Icon(icon, size: 13.r, color: color)
        else
          Container(
            width: 10.r,
            height: 10.r,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        SizedBox(width: 6.w),
        CustomText(
          title: label,
          fontSize: 12.sp,
          fontWeight: FontWeight.w600,
          textColor: appColors.bodyTextSmallColor,
        ),
      ],
    );
  }
}

/// "Today", "Tomorrow" or "in 6 days", for a day that is today or later.
///
/// Counted in whole calendar days on UTC dates, so a clock change can never
/// make tomorrow read as today.
String _relativeDay(DateTime day) {
  final now = DateTime.now();
  final days = DateTime.utc(day.year, day.month, day.day)
      .difference(DateTime.utc(now.year, now.month, now.day))
      .inDays;

  if (days <= 0) return 'today'.tr;
  if (days == 1) return 'draw_tomorrow'.tr;
  return 'draw_in_days'.trParams({'n': '$days'});
}

/// The places that still owe the round due on [day], and what they owe.
///
/// ONE definition, used by both the Pay button's label and the confirmation
/// dialog, so the amount on the button, the amount in the dialog and the
/// amount the server charges are always the same figure — including in a
/// part-paid round, where only the unpaid places are charged.
({List<EqubMembership> places, double total}) _roundStillOwed(
  EqubGroup group,
  DateTime day,
) {
  final dayKey = DateFormat('yyyy-MM-dd').format(day);
  final all = group.myPlaces.where((m) => m.id != null).toList(growable: false);
  final places = all
      .where((m) => !_placePaidFor(m, dayKey))
      .toList(growable: false);

  final total = places.length == all.length
      ? group.myRoundTotal
      : places.fold<double>(
          0,
          (sum, m) =>
              sum + (m.contributionAmount ?? (group.birrPerDay ?? 0).toDouble()),
        );

  return (places: places, total: total);
}

/// Whether [place] has already paid the round due on [dayKey] (`yyyy-MM-dd`).
bool _placePaidFor(EqubMembership place, String dayKey) =>
    _paidDays(place).contains(dayKey);

/// Every day (`yyyy-MM-dd`) [place] has already paid for.
///
/// A round's day is in here when PaymentCalculator.paidRoundIndexes counts that
/// round as paid: a contribution counts for the round on its own date, and
/// only one dated for no round at all fills the earliest round still open.
/// The calendar is coloured by exactly that rule (EqubDetailBloc), and so,
/// since the fix there, is the server's own schedule — so a day that looks
/// open on the calendar is a day this check lets the member pay.
///
/// Any other day a settled contribution was made for is in here as well,
/// because that is exactly what the server's double-payment guard compares:
/// it refuses a charge for a date that already has one.
///
/// Built once per place, rather than re-running the round matching for every
/// round of the schedule — a three-year daily Equb has over a thousand.
Set<String> _paidDays(EqubMembership place) {
  final payments = place.payments ?? const <EqubPayment>[];
  final rounds = place.paymentSchedule;
  final days = <String>{};

  if (rounds != null && rounds.isNotEmpty) {
    final dates = [for (final r in rounds) r.expectedDate];
    for (final i in PaymentCalculator.paidRoundIndexes(
      roundDates: dates,
      payments: payments,
    )) {
      final key = PaymentCalculator.dayKey(dates[i]);
      if (key != null) days.add(key);
    }
  }

  for (final p in payments) {
    if (!p.isPaid) continue;
    final key = PaymentCalculator.dayKey(p.paymentDate);
    if (key != null) days.add(key);
  }

  return days;
}

/// The rounds that have to be paid before any later one, oldest first:
/// every round from the member's first day up to and including today that
/// some place still owes.
///
/// Decided by what each place has actually paid (see _paidDays), and NOT
/// filtered by each round's `status`. That filter is what made the last round
/// of an Equb impossible to pay: a server that marked the first N rounds paid
/// for N contributions left the real open round marked "paid" — so it was
/// never offered — and offered a later round the payments already covered,
/// which this screen then refused as already paid. Every round the member
/// owes is now reachable whatever the server says each one's status is.
///
/// Read from the dates rather than from the status for the same reason a
/// screen left open past midnight still counts the round that has just
/// fallen due.
List<PaymentScheduleItem> _unpaidDueRounds(
  List<PaymentScheduleItem> schedule,
  EqubGroup group,
) {
  final today = _scheduleDayKey(DateTime.now());
  final paidByPlace = [
    for (final place in group.myPlaces)
      if (place.id != null) _paidDays(place),
  ];
  if (paidByPlace.isEmpty) return const [];

  return schedule.where((s) {
    final day = _scheduleDayKey(s.dueDate);
    return day.compareTo(today) <= 0 &&
        paidByPlace.any((paid) => !paid.contains(day));
  }).toList()
    ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
}

/// The round a payment asked for on [requested] will actually settle: the
/// oldest round that has fallen due and is still owed, if one is left
/// behind, otherwise [requested] itself.
///
/// The confirmation dialog redirects to it, and the Pay button's label is
/// priced from it, so the figure on the button is the figure charged.
DateTime _roundToCharge(
  EqubGroup group,
  List<PaymentScheduleItem> schedule,
  DateTime requested,
) {
  final behind = _unpaidDueRounds(schedule, group);
  return behind.isEmpty ? requested : behind.first.dueDate;
}

/// A schedule date as `yyyy-MM-dd`, read the same way the payment request
/// sends it.
String _scheduleDayKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

void _showPaymentConfirmationDialog(
  BuildContext context,
  DateTime requestedDay,
  EqubGroup group,
  AppColors appColors,
  List<PaymentScheduleItem> schedule,
) {
  // Days are paid in order. While any day from the member's first one up to
  // today is unpaid, the oldest of them is the one paid now, whichever day
  // was tapped; a day ahead can be chosen only once nothing is left behind.
  // The Pay Now button already picks the oldest; this also covers a tap on
  // the calendar.
  final behind = _unpaidDueRounds(schedule, group);
  var day = requestedDay;
  var redirected = false;
  if (behind.isNotEmpty) {
    final oldest = behind.first.dueDate;
    if (_scheduleDayKey(oldest) != _scheduleDayKey(requestedDay)) {
      day = oldest;
      redirected = true;
    }
  }

  // Every place this member is liable for in this Equb, not just their own —
  // minus any that have already paid this date.
  //
  // The server now refuses a charge for a round that is already paid (the
  // double-debit guard), and it is all-or-nothing for a batch. A round can be
  // part-paid: a place added after the member paid that date, or one paid on
  // its own by an older build. Sending every place would then be refused
  // every time, with no way to finish the round from the app. So only the
  // places that still owe are sent, and the total below is theirs.
  final all = group.myPlaces.where((m) => m.id != null).toList(growable: false);
  final owed = _roundStillOwed(group, day);
  final places = owed.places;

  if (all.isEmpty) {
    Get.rawSnackbar(
      message: "no_membership_found".tr,
      backgroundColor: NiyaPalette.warning,
    );
    return;
  }

  if (places.isEmpty) {
    Get.rawSnackbar(
      message: "round_already_paid".tr,
      backgroundColor: NiyaPalette.success,
    );
    return;
  }

  // The phone app has no bank to hand an order to: Equb payments are made
  // inside the Dashen SuperApp, where Niya runs as a mini app. So the member
  // is sent there, rather than this creating an order nothing on the phone
  // can pay. The mini app has a working bridge and carries on below.
  //
  // UNLESS the server offers this phone a card checkout (EthSwitch). Then the
  // phone takes the payment itself and carries on below as the mini app does:
  // the order is created, and the listener above opens EthSwitch's page in
  // the app's own payment screen. The Equb screen asks the server about this
  // as it opens (CardCheckout.prefetch), so the answer is normally already
  // here. Never reached on web, where supportedOnThisPlatform is true.
  String? cardSlug;

  if (!PaymentBridges.supportedOnThisPlatform) {
    final card = CardCheckout.offeredNow;

    if (card == null) {
      // Not known yet. Ask, then come back through here: refresh() always
      // leaves an answer cached, so this cannot loop.
      //
      // A spinner while asking, so a tap on Pay never looks like it did
      // nothing on a slow connection. Capped at 15 seconds: past that the
      // answer is treated as "no card checkout" and the Dashen sheet shows.
      final bloc = context.read<EqubDetailBloc>();
      final navigator = Navigator.of(context, rootNavigator: true);
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      CardCheckout.refresh(bloc.repository.fetchPaymentProviders)
          .timeout(const Duration(seconds: 15), onTimeout: CardCheckout.giveUp)
          .then((_) {
        if (navigator.canPop()) navigator.pop();
        if (context.mounted) {
          _showPaymentConfirmationDialog(
            context,
            requestedDay,
            group,
            appColors,
            schedule,
          );
        }
      });
      return;
    }

    cardSlug = card ? CardCheckout.cardSlug : null;
  }

  if (!PaymentBridges.supportedOnThisPlatform && cardSlug == null) {
    final bloc = context.read<EqubDetailBloc>();
    final current = bloc.state;
    final groupId = current is EqubDetailSuccess ? current.groupId : null;

    showDashenPaySheet(
      context,
      amount: owed.total,
      day: day,
      // A payment made in the SuperApp shows here as soon as they are back.
      onReturn: () {
        if (groupId != null && !bloc.isClosed) {
          bloc.add(EqubDetailLoadEvent(groupId, isSilent: true));
        }
      },
    );
    return;
  }

  // Paying by card: get the payment page's engine ready while the member
  // reads the confirmation, so the checkout opens without a pause.
  if (cardSlug != null) unawaited(CardCheckoutFlow.warmUp());

  final held = places.where((m) => m.isResponsibilitySeat).toList();
  final total = owed.total;
  final money = NumberFormat('#,##0');

  // SEVERAL DAYS IN ONE PAYMENT.
  //
  // The day above is always paid. Any other open day can be added — day 1,
  // day 2 and day 7, say — and the whole lot goes to the bank as one charge
  // (the server makes one contribution per place per day, tied together by
  // one reference). Only days on which exactly the same places still owe are
  // offered, so the total shown is the total charged.
  final mainKey = _scheduleDayKey(day);
  final placeIds = places.map((m) => m.id).toSet();
  final ordered = [...schedule]..sort((a, b) => a.dueDate.compareTo(b.dueDate));
  final extraDays = <DateTime>[];
  for (final s in ordered) {
    if (s.status == PaymentScheduleStatus.paid ||
        s.status == PaymentScheduleStatus.pending) {
      continue;
    }
    final key = _scheduleDayKey(s.dueDate);
    if (key.compareTo(mainKey) <= 0) continue;
    final o = _roundStillOwed(group, s.dueDate);
    if (o.places.length != places.length ||
        !o.places.every((m) => placeIds.contains(m.id))) {
      continue;
    }
    extraDays.add(s.dueDate);
    if (extraDays.length >= 30) break;
  }
  final behindKeys = {for (final r in behind) _scheduleDayKey(r.dueDate)};
  final selectedDays = <String>{mainKey};
  final roundsCtrl = TextEditingController(text: '1');

  showDialog(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setDialogState) {
      final dayCount = selectedDays.length;
      final grandTotal = total * dayCount;
      final sortedDays = selectedDays.toList()..sort();
      return BlocProvider.value(
        value: context.read<EqubDetailBloc>(),
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          // Narrow side margins: the day picker needs the width.
          insetPadding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 24.h),
          child: Container(
            padding: EdgeInsets.fromLTRB(14.w, 20.h, 14.w, 16.h),
            decoration: BoxDecoration(
              color: appColors.accentColor,
              borderRadius: BorderRadius.circular(32.r),
              border: Border.all(
                color: appColors.borderColor!.withValues(alpha: 0.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            // Scrolls on a small phone or with large text, now that the
            // date and the oldest-first note sit in it as well.
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomText(
                    title: 'payment_confirmation'.tr,
                    fontSize: 20.sp,
                    fontWeight: FontWeight.w900,
                    textColor: appColors.titleTextColor,
                  ),
                  SizedBox(height: 12.h),
                  CustomText(
                    title:
                        '${'confirm_payment_msg'.tr} ${money.format(grandTotal)} ETB?',
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w500,
                    textColor: appColors.bodyTextColor,
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: 14.h),

                  // The day this payment is for, always shown: after a tap on
                  // one date it may be an older one that has to go first.
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 12.w,
                      vertical: 6.h,
                    ),
                    decoration: BoxDecoration(
                      color: appColors.primaryColor!.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.event_rounded,
                          size: 15.sp,
                          color: appColors.primaryColor,
                        ),
                        SizedBox(width: 6.w),
                        Flexible(
                          child: CustomText(
                            title: dayCount > 1
                                ? '$dayCount ${'days'.tr}: ${sortedDays.map((k) => DateFormat('MMM d').format(DateTime.parse(k))).join(', ')}'
                                : 'pay_for_date'.trParams({
                                    'date': DateFormat('EEE, MMM d, yyyy').format(day),
                                  }),
                            fontSize: 13.sp,
                            fontWeight: FontWeight.w800,
                            textColor: appColors.titleTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (redirected) ...[
                    SizedBox(height: 12.h),
                    Container(
                      width: double.infinity,
                      padding: EdgeInsets.all(12.r),
                      decoration: BoxDecoration(
                        color: niya(ctx).warning.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14.r),
                        border: Border.all(
                          color: niya(ctx).warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18.sp,
                            color: niya(ctx).warning,
                          ),
                          SizedBox(width: 8.w),
                          Expanded(
                            child: CustomText(
                              title: 'pay_oldest_first'.trParams({
                                'n': '${behind.length}',
                              }),
                              fontSize: 12.sp,
                              fontWeight: FontWeight.w600,
                              textColor: appColors.bodyTextColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (extraDays.isNotEmpty) ...[
                    SizedBox(height: 16.h),
                    _MultiDayPicker(
                      mainDay: day,
                      extraDays: extraDays,
                      overdueKeys: behindKeys,
                      selected: selectedDays,
                      perDay: total,
                      roundsController: roundsCtrl,
                      onChanged: () => setDialogState(() {}),
                    ),
                  ],

                  // Itemised the moment more than one place is being settled.
                  // A member about to be charged double their own contribution
                  // is owed the reason on the same screen as the number.
                  if (held.isNotEmpty) ...[
                    SizedBox(height: 16.h),
                    Container(
                      width: double.infinity,
                      padding: EdgeInsets.symmetric(
                        horizontal: 14.w,
                        vertical: 12.h,
                      ),
                      decoration: BoxDecoration(
                        color: (appColors.primaryColor ?? AppStaticColor.primary)
                            .withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(14.r),
                        border: Border.all(
                          color: (appColors.primaryColor ??
                                  AppStaticColor.primary)
                              .withValues(alpha: 0.2),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final place in places)
                            Padding(
                              padding: EdgeInsets.only(bottom: 6.h),
                              child: Row(
                                children: [
                                  Icon(
                                    place.isResponsibilitySeat
                                        ? Icons.volunteer_activism_outlined
                                        : Icons.person_outline_rounded,
                                    size: 13.sp,
                                    color: place.isResponsibilitySeat
                                        ? appColors.primaryColor
                                        : appColors.bodyTextSmallColor,
                                  ),
                                  SizedBox(width: 8.w),
                                  Expanded(
                                    child: CustomText(
                                      // placeName is the member's own name on
                                      // their membership and the name they gave
                                      // on a held place, so both rows read
                                      // naturally without a new label.
                                      title: place.placeName,
                                      fontSize: 12.sp,
                                      fontWeight: FontWeight.w600,
                                      textColor: appColors.bodyTextColor,
                                      maxLines: 1,
                                      textOverflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  CustomText(
                                    title:
                                        '${money.format(place.contributionAmount ?? group.birrPerDay ?? 0)} ETB',
                                    fontSize: 12.sp,
                                    fontWeight: FontWeight.w700,
                                    textColor: appColors.titleTextColor,
                                  ),
                                ],
                              ),
                            ),
                          Divider(
                            height: 12.h,
                            color: (appColors.primaryColor ??
                                    AppStaticColor.primary)
                                .withValues(alpha: 0.2),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: CustomText(
                                  title: 'your_part_per_round'.tr,
                                  fontSize: 12.sp,
                                  fontWeight: FontWeight.w600,
                                  textColor: appColors.bodyTextSmallColor,
                                ),
                              ),
                              CustomText(
                                title: '${money.format(total)} ETB',
                                fontSize: 14.sp,
                                fontWeight: FontWeight.w900,
                                textColor: appColors.primaryColor,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],

                  SizedBox(height: 32.h),
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => Navigator.pop(ctx),
                          child: Container(
                            padding: EdgeInsets.symmetric(vertical: 14.h),
                            alignment: Alignment.center,
                            child: CustomText(
                              title: 'cancel'.tr,
                              fontSize: 15.sp,
                              fontWeight: FontWeight.w700,
                              textColor: appColors.bodyTextSmallColor,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: 12.w),
                      Expanded(
                        child: BlocBuilder<EqubDetailBloc, EqubDetailState>(
                          builder: (context, state) {
                            final isLoading = state is EqubDetailPaymentLoading;
                            return RoundedButton(
                              label: 'confirm'.tr,
                              onPressed: () {
                                final dateStr = DateFormat(
                                  'yyyy-MM-dd',
                                ).format(day);

                                // One checkout covering every place. The server
                                // prices each from its own membership, so the
                                // total above and the amount charged come from
                                // the same place and cannot drift apart.
                                context.read<EqubDetailBloc>().add(
                                  EqubDetailInitiateBatchPaymentEvent(
                                    membershipIds: places
                                        .map((m) => m.id!)
                                        .toList(growable: false),
                                    paymentDate: dateStr,
                                    // Several days in one charge when the
                                    // member ticked more than one.
                                    paymentDates:
                                        dayCount > 1 ? sortedDays : null,
                                    // The card checkout's bank when this is
                                    // a phone paying by card, so the bloc
                                    // need not fetch the bank list again.
                                    // Null on web, as it always was.
                                    //
                                    // Phone: left unset, so the bloc asks
                                    // the member — the sheet offers the
                                    // EthSwitch checkout and the Dashen
                                    // SuperApp side by side.
                                    provider: kIsWeb ? cardSlug : null,
                                  ),
                                );
                              },
                              submitting: isLoading,
                              backgroundColor: appColors.buttonColor,
                              foregroundColor: Colors.white,
                              fontSize: 15.sp,
                              height: 50.h,
                              borderRadius: 16.r,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
        },
      );
    },
  ).whenComplete(
    // After the closing animation, so the field is gone before its
    // controller is.
    () => Future<void>.delayed(const Duration(milliseconds: 500), roundsCtrl.dispose),
  );
}

/// "Pay more days at once" — inside the payment confirmation.
///
/// Two ways to choose, kept in step with each other:
///   * type (or step) HOW MANY days to pay: the oldest open days are taken in
///     order, starting with the day that has to be paid first;
///   * or tap individual days on the strip to add or drop them.
/// Overdue days are marked in red. The total underneath is what is charged.
class _MultiDayPicker extends StatelessWidget {
  final DateTime mainDay;
  final List<DateTime> extraDays;
  final Set<String> overdueKeys;
  final Set<String> selected;
  final double perDay;
  final TextEditingController roundsController;
  final VoidCallback onChanged;

  const _MultiDayPicker({
    required this.mainDay,
    required this.extraDays,
    required this.overdueKeys,
    required this.selected,
    required this.perDay,
    required this.roundsController,
    required this.onChanged,
  });

  int get _max => extraDays.length + 1;

  List<DateTime> get _allDays => [mainDay, ...extraDays];

  /// Select the first [n] open days, oldest first.
  void _takeFirst(int n, {bool syncField = true}) {
    final count = n.clamp(1, _max);
    selected
      ..clear()
      ..addAll(_allDays.take(count).map(_scheduleDayKey));
    if (syncField) _syncField();
    onChanged();
  }

  void _syncField() {
    final text = '${selected.length}';
    if (roundsController.text != text) {
      roundsController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
  }

  void _toggle(String key, bool locked) {
    if (locked) return;
    if (!selected.remove(key)) selected.add(key);
    _syncField();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final skin = niya(context);
    final money = NumberFormat('#,##0');
    final count = selected.length;
    final mainKey = _scheduleDayKey(mainDay);
    final overdueOpen = _allDays.where((d) => overdueKeys.contains(_scheduleDayKey(d))).length;

    Widget preset(String label, int n, {IconData? icon, Color? tint}) {
      final active = count == n &&
          _allDays.take(n).every((d) => selected.contains(_scheduleDayKey(d)));
      final color = tint ?? skin.accent;
      return InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => _takeFirst(n),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 7.h),
          decoration: BoxDecoration(
            color: active ? color : color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: active ? 1 : 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13.sp, color: active ? Colors.white : color),
                SizedBox(width: 4.w),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5.sp,
                  fontWeight: FontWeight.w700,
                  color: active ? Colors.white : color,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget stepButton(IconData icon, VoidCallback? onTap) => Material(
          color: skin.accent.withValues(alpha: onTap == null ? 0.05 : 0.12),
          borderRadius: BorderRadius.circular(12.r),
          child: InkWell(
            borderRadius: BorderRadius.circular(12.r),
            onTap: onTap,
            child: SizedBox(
              width: 42.r,
              height: 42.r,
              child: Icon(
                icon,
                size: 20.sp,
                color: onTap == null ? skin.inkFaint : skin.accent,
              ),
            ),
          ),
        );

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(12.w, 12.h, 12.w, 12.h),
      decoration: BoxDecoration(
        color: skin.paper,
        borderRadius: BorderRadius.circular(18.r),
        border: Border.all(color: skin.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: skin.isDark ? 0.25 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ---- Header -------------------------------------------------
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(7.r),
                decoration: BoxDecoration(
                  color: skin.accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10.r),
                ),
                child: Icon(Icons.event_repeat_rounded, size: 17.sp, color: skin.accent),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pay several days at once'.tr,
                      style: TextStyle(
                        fontSize: 13.5.sp,
                        fontWeight: FontWeight.w800,
                        color: skin.ink,
                      ),
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      '${'One payment covers every day you choose'.tr} · $_max ${'open'.tr}',
                      style: TextStyle(fontSize: 10.5.sp, color: skin.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: 14.h),

          // ---- How many days ------------------------------------------
          Text(
            'How many days?'.tr,
            style: TextStyle(fontSize: 11.sp, fontWeight: FontWeight.w700, color: skin.inkSoft),
          ),
          SizedBox(height: 6.h),
          Row(
            children: [
              stepButton(Icons.remove_rounded, count > 1 ? () => _takeFirst(count - 1) : null),
              SizedBox(width: 8.w),
              Expanded(
                child: SizedBox(
                  height: 42.r,
                  child: TextField(
                    controller: roundsController,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    style: TextStyle(
                      fontSize: 17.sp,
                      fontWeight: FontWeight.w900,
                      color: skin.ink,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 10.h),
                      suffixText: count == 1 ? 'day'.tr : 'days'.tr,
                      suffixStyle: TextStyle(fontSize: 11.sp, color: skin.inkSoft),
                      filled: true,
                      fillColor: skin.accent.withValues(alpha: 0.05),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        borderSide: BorderSide(color: skin.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        borderSide: BorderSide(color: skin.accent, width: 1.4),
                      ),
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v);
                      if (n == null || n < 1) return;
                      if (n > _max) {
                        _takeFirst(_max);
                        return;
                      }
                      _takeFirst(n, syncField: false);
                    },
                    onSubmitted: (_) => _syncField(),
                  ),
                ),
              ),
              SizedBox(width: 8.w),
              stepButton(Icons.add_rounded, count < _max ? () => _takeFirst(count + 1) : null),
            ],
          ),
          SizedBox(height: 10.h),

          // ---- Presets ------------------------------------------------
          Wrap(
            spacing: 6.w,
            runSpacing: 6.h,
            children: [
              if (overdueOpen > 1)
                preset('${'Overdue'.tr} ($overdueOpen)', overdueOpen,
                    icon: Icons.warning_amber_rounded, tint: skin.danger),
              if (_max >= 7) preset('1 ${'week'.tr}', 7),
              if (_max >= 14) preset('2 ${'weeks'.tr}', 14),
              if (_max >= 30) preset('30 ${'days'.tr}', 30),
              preset('${'All'.tr} ($_max)', _max, icon: Icons.done_all_rounded),
            ],
          ),
          SizedBox(height: 12.h),

          // ---- Day strip ----------------------------------------------
          SizedBox(
            height: 66.h,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _allDays.length,
              separatorBuilder: (_, _) => SizedBox(width: 6.w),
              itemBuilder: (context, i) {
                final d = _allDays[i];
                final key = _scheduleDayKey(d);
                final on = selected.contains(key);
                final locked = key == mainKey;
                final overdue = overdueKeys.contains(key);
                final base = overdue ? skin.danger : skin.accent;
                // Selected: red for an overdue day, green for any other.
                final fill = overdue ? skin.danger : skin.success;
                return GestureDetector(
                  onTap: () => _toggle(key, locked),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 50.w,
                    decoration: BoxDecoration(
                      color: on ? fill : skin.paper,
                      borderRadius: BorderRadius.circular(12.r),
                      border: Border.all(
                        color: on ? fill : base.withValues(alpha: overdue ? 0.5 : 0.25),
                        width: on ? 1.4 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          DateFormat('EEE').format(d).toUpperCase(),
                          style: TextStyle(
                            fontSize: 9.sp,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: on ? Colors.white70 : skin.inkSoft,
                          ),
                        ),
                        Text(
                          '${d.day}',
                          style: TextStyle(
                            fontSize: 17.sp,
                            fontWeight: FontWeight.w900,
                            color: on ? Colors.white : (overdue ? skin.danger : skin.ink),
                          ),
                        ),
                        Text(
                          locked ? 'FIRST'.tr : DateFormat('MMM').format(d),
                          style: TextStyle(
                            fontSize: 8.5.sp,
                            fontWeight: FontWeight.w700,
                            color: on ? Colors.white70 : skin.inkFaint,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SizedBox(height: 8.h),
          Row(
            children: [
              _LegendDot(color: skin.danger, label: 'Overdue'.tr),
              SizedBox(width: 12.w),
              _LegendDot(color: skin.success, label: 'Selected'.tr),
            ],
          ),

          // ---- Total --------------------------------------------------
          Container(
            margin: EdgeInsets.only(top: 12.h),
            padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
            decoration: BoxDecoration(
              color: skin.accent.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(12.r),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$count ${count == 1 ? 'day'.tr : 'days'.tr} × ${money.format(perDay)} ETB',
                    style: TextStyle(fontSize: 12.sp, fontWeight: FontWeight.w600, color: skin.inkSoft),
                  ),
                ),
                Text(
                  '${money.format(perDay * count)} ETB',
                  style: TextStyle(fontSize: 16.sp, fontWeight: FontWeight.w900, color: skin.accent),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8.r,
          height: 8.r,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3.r)),
        ),
        SizedBox(width: 4.w),
        Text(label, style: TextStyle(fontSize: 10.sp, color: niya(context).inkSoft)),
      ],
    );
  }
}

/// The Equb's terms, one tab away for as long as the member is in it.
class _TermsTab extends StatelessWidget {
  final EqubGroup group;

  const _TermsTab({required this.group});

  /// The group's own terms, or its package's when it has none.
  String? get _terms {
    final own = group.termsAndConditions?.trim();
    if (own != null && own.isNotEmpty) return own;
    final fromPackage = group.package?.termsContent?.trim();
    return fromPackage != null && fromPackage.isNotEmpty ? fromPackage : null;
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final terms = _terms;

    if (terms == null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24.r),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.description_rounded,
                size: 64.r,
                color: appColors.bodyTextSmallColor?.withValues(alpha: 0.5),
              ),
              SizedBox(height: 16.h),
              CustomText(
                title: 'no_terms_available'.tr,
                fontSize: 16.sp,
                fontWeight: FontWeight.w600,
                textColor: appColors.bodyTextSmallColor,
              ),
            ],
          ),
        ),
      );
    }

    final skin = niya(context);
    final accent = skin.accent;

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 24.h),
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => TermsScreen.open(
              context,
              terms: terms,
              subtitle: planDisplayName(
                name: group.name,
                packageName: group.package?.name,
                frequencyDays: group.contributionFrequencyDays,
              ),
            ),
            icon: Icon(Icons.open_in_full_rounded, size: 16.sp, color: accent),
            label: CustomText(
              title: 'terms_open_full'.tr,
              fontSize: 13.sp,
              fontWeight: FontWeight.w700,
              textColor: accent,
            ),
          ),
        ),
        SizedBox(height: 4.h),
        Container(
          padding: EdgeInsets.fromLTRB(16.w, 18.h, 16.w, 18.h),
          decoration: BoxDecoration(
            color: skin.paper,
            borderRadius: BorderRadius.circular(18.r),
            border: Border.all(color: skin.line),
          ),
          child: TermsContentView(
            text: terms,
            color: skin.ink,
          ),
        ),
      ],
    );
  }
}

class _HistoryTab extends StatelessWidget {
  final List<EqubPayment> payments;

  const _HistoryTab({required this.payments});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    if (payments.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24.r),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.payment_rounded,
                size: 64.r,
                color: appColors.bodyTextSmallColor?.withValues(alpha: 0.5),
              ),
              SizedBox(height: 16.h),
              CustomText(
                title: 'no_payments'.tr,
                fontSize: 16.sp,
                fontWeight: FontWeight.w600,
                textColor: appColors.bodyTextSmallColor,
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.all(20.r),
      itemCount: payments.length,
      separatorBuilder: (_, _) => SizedBox(height: 16.h),
      itemBuilder: (context, index) {
        final p = payments[index];
        final isPaid = p.isPaid;
        // Paid, declined by the bank, or still being confirmed. History now
        // carries all three (it used to receive paid rows only), so each
        // needs to read as what it is at a glance.
        final skin = niya(context);
        final Color tone = isPaid
            ? skin.success
            : (p.isFailed ? skin.danger : skin.warning);
        // When the member tried to pay, on the phone's own clock and time
        // zone: "Dec 18, 11:18 AM".
        final attempted = p.attemptedAt;
        final triedAt = attempted == null
            ? null
            : 'history_tried_at'.trParams({
                'time': DateFormat('MMM d, h:mm a').format(attempted),
              });

        return Container(
          padding: EdgeInsets.all(16.r),
          decoration: BoxDecoration(
            color: appColors.accentColor,
            borderRadius: BorderRadius.circular(24.r),
            border: Border.all(
              color: appColors.borderColor!.withValues(alpha: 0.5),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          Row(
            children: [
              Container(
                height: 52.r,
                width: 52.r,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16.r),
                ),
                child: Icon(
                  isPaid
                      ? Icons.check_circle_rounded
                      : (p.isFailed
                            ? Icons.cancel_rounded
                            : Icons.hourglass_top_rounded),
                  color: tone,
                  size: 26.r,
                ),
              ),
              SizedBox(width: 16.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomText(
                      title: '${p.amount?.toStringAsFixed(0)} ETB',
                      fontSize: 17.sp,
                      fontWeight: FontWeight.w800,
                      textColor: appColors.titleTextColor,
                    ),
                    SizedBox(height: 6.h),
                    CustomText(
                      title: p.paymentDate != null
                          ? DateFormat(
                              'MMM dd, yyyy',
                            ).format(DateTime.parse(p.paymentDate!))
                          : 'N/A',
                      fontSize: 12.sp,
                      textColor: appColors.bodyTextSmallColor,
                      fontWeight: FontWeight.w500,
                    ),
                    if (triedAt != null) ...[
                      SizedBox(height: 4.h),
                      Row(
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 12.sp,
                            color: appColors.bodyTextSmallColor,
                          ),
                          SizedBox(width: 4.w),
                          Flexible(
                            child: CustomText(
                              title: triedAt,
                              fontSize: 11.5.sp,
                              textColor: appColors.bodyTextSmallColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12.r),
                ),
                child: CustomText(
                  title: (p.status ?? 'pending').tr,
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w800,
                  textColor: tone,
                ),
              ),
            ],
          ),
          if (p.isPending && p.retryAt != null)
            _RetryCountdown(retryAt: p.retryAt!, startedAt: attempted),
            ],
          ),
        );
      },
    );
  }
}

/// Under a pending payment in History: how long until the member may try
/// again, counting down on the phone, then "You can try again now".
///
/// The time is the server's (retry_in_seconds, see EqubPaymentResource),
/// counted from when it arrived, so it is right whatever the phone's clock
/// says. Pay can still refuse for longer if the bank cannot be reached; it
/// then says how long itself.
class _RetryCountdown extends StatefulWidget {
  final DateTime retryAt;
  final DateTime? startedAt;

  const _RetryCountdown({required this.retryAt, this.startedAt});

  @override
  State<_RetryCountdown> createState() => _RetryCountdownState();
}

class _RetryCountdownState extends State<_RetryCountdown> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _startIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _RetryCountdown old) {
    super.didUpdateWidget(old);
    if (old.retryAt != widget.retryAt) _startIfNeeded();
  }

  void _startIfNeeded() {
    _tick?.cancel();
    _tick = null;
    if (_remaining() > Duration.zero) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_remaining() <= Duration.zero) {
          _tick?.cancel();
          _tick = null;
        }
        setState(() {});
      });
    }
  }

  Duration _remaining() {
    final left = widget.retryAt.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tick = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);
    final left = _remaining();
    final waiting = left > Duration.zero;
    final tone = waiting ? skin.warning : skin.success;

    // How much of the wait has passed, for the bar. From the attempt when it
    // is known, otherwise from a two-minute window.
    final start = widget.startedAt;
    final total = start != null && widget.retryAt.isAfter(start)
        ? widget.retryAt.difference(start)
        : const Duration(minutes: 2);
    final progress = total.inMilliseconds <= 0
        ? 1.0
        : (1 - left.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

    final mm = left.inMinutes.toString().padLeft(2, '0');
    final ss = (left.inSeconds % 60).toString().padLeft(2, '0');

    return Container(
      margin: EdgeInsets.only(top: 14.h),
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: tone.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                waiting ? Icons.timer_outlined : Icons.refresh_rounded,
                size: 18.sp,
                color: tone,
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: CustomText(
                  title: waiting
                      ? 'history_retry_in'.tr
                      : 'history_retry_now'.tr,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                ),
              ),
              if (waiting)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10.w,
                    vertical: 4.h,
                  ),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10.r),
                  ),
                  child: Text(
                    '$mm:$ss',
                    style: TextStyle(
                      color: tone,
                      fontSize: 16.sp,
                      fontWeight: FontWeight.w900,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
          if (waiting) ...[
            SizedBox(height: 10.h),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6.h,
                color: tone,
                backgroundColor: tone.withValues(alpha: 0.15),
              ),
            ),
          ],
          SizedBox(height: 8.h),
          CustomText(
            title: waiting
                ? 'history_retry_wait_hint'.tr
                : 'history_retry_now_hint'.tr,
            fontSize: 11.5.sp,
            maxLines: 3,
            fontWeight: FontWeight.w500,
            textColor: appColors.bodyTextSmallColor,
          ),
        ],
      ),
    );
  }
}

/// The Draw tab: two views, switched at the bottom — the group's members
/// (without names) and the draws.
class _DrawTab extends StatefulWidget {
  final List<EqubDraw> draws;
  final List<EqubMembership> places;

  const _DrawTab({required this.draws, this.places = const []});

  @override
  State<_DrawTab> createState() => _DrawTabState();
}

class _DrawTabState extends State<_DrawTab> {
  /// 0 = members, 1 = draws.
  int _view = 1;

  @override
  Widget build(BuildContext context) {
    final ownPlace = widget.places.where((p) => p.id != null).toList();

    return Column(
      children: [
        Expanded(
          child: _view == 0
              ? _MembersView(
                  membershipId: ownPlace.isEmpty ? null : ownPlace.first.id,
                )
              : _DrawsView(draws: widget.draws, places: widget.places),
        ),
        _DrawViewSwitch(
          selected: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
      ],
    );
  }
}

/// "Members | Draws" at the bottom of the Draw tab.
class _DrawViewSwitch extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onChanged;

  const _DrawViewSwitch({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);

    Widget option(int value, IconData icon, String label) {
      final on = value == selected;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: EdgeInsets.symmetric(vertical: 11.h),
            decoration: BoxDecoration(
              color: on ? AppStaticColor.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(12.r),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18.sp, color: on ? Colors.white : skin.inkSoft),
                SizedBox(width: 6.w),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w800,
                    color: on ? Colors.white : skin.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Container(
        margin: EdgeInsets.fromLTRB(16.w, 6.h, 16.w, 10.h),
        padding: EdgeInsets.all(4.r),
        decoration: BoxDecoration(
          color: appColors.accentColor,
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(color: skin.line),
        ),
        child: Row(
          children: [
            option(0, Icons.groups_rounded, _trOr('draw_view_members', 'Members')),
            SizedBox(width: 4.w),
            option(1, Icons.emoji_events_rounded, _trOr('draw_view_draws', 'Draws')),
          ],
        ),
      ),
    );
  }
}

/// The group's members as "Member 1", "Member 2 (You)"… — never names.
///
/// The server lists every seat the group was set up for, joined or not, so
/// nobody can tell from here how many people have actually joined.
class _MembersView extends StatefulWidget {
  final int? membershipId;

  const _MembersView({required this.membershipId});

  @override
  State<_MembersView> createState() => _MembersViewState();
}

class _MembersViewState extends State<_MembersView> {
  Future<dynamic>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final id = widget.membershipId;
    if (id == null) return;
    _future = context.read<EqubDetailBloc>().repository.fetchRoster(id);
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);

    if (widget.membershipId == null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24.r),
          child: CustomText(
            title: _trOr('members_not_joined', 'Join this Equb to see its members.'),
            fontSize: 13.sp,
            fontWeight: FontWeight.w500,
            textAlign: TextAlign.center,
            textColor: appColors.bodyTextSmallColor,
          ),
        ),
      );
    }

    return FutureBuilder<dynamic>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }

        final result = snap.data;
        EqubRoster? roster;
        String? error;
        result?.fold((f) => error = f.errorMessage, (r) => roster = r);

        if (roster == null) {
          return Center(
            child: Padding(
              padding: EdgeInsets.all(24.r),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomText(
                    title: error ?? _trOr('members_load_failed', 'Could not load the members.'),
                    fontSize: 13.sp,
                    fontWeight: FontWeight.w500,
                    textAlign: TextAlign.center,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                  SizedBox(height: 10.h),
                  TextButton(
                    onPressed: () => setState(_load),
                    child: Text('retry'.tr),
                  ),
                ],
              ),
            ),
          );
        }

        final seats = roster!.members;

        return RefreshIndicator(
          onRefresh: () async {
            setState(_load);
            await _future;
          },
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 16.h),
            itemCount: seats.length + 1,
            separatorBuilder: (_, _) => SizedBox(height: 10.h),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: EdgeInsets.only(bottom: 4.h),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 14.sp, color: skin.inkSoft),
                      SizedBox(width: 6.w),
                      Expanded(
                        child: CustomText(
                          title: _trOr(
                            'members_privacy_note',
                            'Members are numbered to protect everyone\'s privacy.',
                          ),
                          fontSize: 12.sp,
                          fontWeight: FontWeight.w500,
                          textColor: appColors.bodyTextSmallColor,
                        ),
                      ),
                      CustomText(
                        title: '${roster!.total} ${_trOr('members_count_suffix', 'members')}',
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w800,
                        textColor: appColors.titleTextColor,
                      ),
                    ],
                  ),
                );
              }

              final seat = seats[index - 1];
              final highlight = seat.isYou || seat.isYours;
              final label = '${_trOr('member_label', 'Member')} ${seat.position}';
              final suffix = seat.isYou
                  ? ' (${_trOr('you_label', 'You')})'
                  : seat.isYours
                      ? ' (${_trOr('yours_label', 'Yours')})'
                      : '';

              return Container(
                padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
                decoration: BoxDecoration(
                  color: highlight
                      ? AppStaticColor.primary.withValues(alpha: 0.08)
                      : appColors.accentColor,
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border.all(
                    color: highlight
                        ? AppStaticColor.primary.withValues(alpha: 0.45)
                        : skin.line,
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18.r,
                      backgroundColor: highlight
                          ? AppStaticColor.primary
                          : AppStaticColor.primary.withValues(alpha: 0.10),
                      child: Text(
                        '${seat.position}',
                        style: TextStyle(
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w900,
                          color: highlight ? Colors.white : AppStaticColor.primary,
                        ),
                      ),
                    ),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: CustomText(
                        title: '$label$suffix',
                        fontSize: 14.sp,
                        fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
                        textColor: appColors.titleTextColor,
                      ),
                    ),
                    Icon(
                      highlight ? Icons.person_rounded : Icons.person_outline_rounded,
                      size: 20.sp,
                      color: highlight ? AppStaticColor.primary : skin.inkSoft,
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _DrawsView extends StatelessWidget {
  final List<EqubDraw> draws;

  /// Every place the member holds in this Equb: their own, and any they pay
  /// for under "My Responsibility People". Each has its own draw status.
  final List<EqubMembership> places;

  const _DrawsView({required this.draws, this.places = const []});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return BlocBuilder<EqubDetailBloc, EqubDetailState>(
      buildWhen: (previous, current) => current is EqubDetailSuccess,
      builder: (context, state) {
        if (state is! EqubDetailSuccess) return const SizedBox.shrink();

        final isDrawing = state.isDrawing;
        final winnerNameReveal = state.winnerName;

        if (isDrawing || winnerNameReveal != null) {
          return _RealTimeDrawAnimation(
            isDrawing: isDrawing,
            winnerName: winnerNameReveal,
            candidates: state.candidates,
          );
        }

        if (draws.isEmpty) {
          // The member's standing in the draw comes first. This tab used to
          // show only past wins, so before a first win all it could ever say
          // was "You haven't won yet" — whether the member was fully paid up
          // and in the next draw or had never paid at all (Dashen QA, item 7).
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(20.r),
            children: [
              _DrawStatusSection(places: places),
              SizedBox(height: 18.h),
              Center(
                child: CustomText(
                  title: 'no_draws_yet'.tr,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w500,
                  textColor: appColors.bodyTextSmallColor,
                ),
              ),
            ],
          );
        }

        return ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(20.r),
          itemCount: draws.length + 1,
          separatorBuilder: (_, _) => SizedBox(height: 16.h),
          itemBuilder: (context, index) {
            if (index == 0) return _DrawStatusSection(places: places);
            final d = draws[index - 1];
            final winnerName = d.winnerMemberName ?? d.winner?['name'] ?? 'N/A';
            // ignore: unused_local_variable
            final initialAmount = d.winnerExpectedTotalAmount ?? 0.0;

            return Container(
              padding: EdgeInsets.all(20.r),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    AppStaticColor.primaryLight,
                    AppStaticColor.primaryDeep,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24.r),
                boxShadow: [
                  BoxShadow(
                    color: AppStaticColor.primary.withValues(alpha: 0.3),
                    blurRadius: 15,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -20,
                    top: -20,
                    child: Icon(
                      Icons.emoji_events_rounded,
                      size: 100.r,
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12.w,
                              vertical: 6.h,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(20.r),
                            ),
                            child: Text(
                              d.drawDate != null
                                  ? DateFormat(
                                      'EEEE, MMM dd, yyyy',
                                      Get.locale?.toString(),
                                    ).format(DateTime.parse(d.drawDate!))
                                  : '',
                              style: TextStyle(
                                fontSize: 12.sp,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 20.h),
                      Center(
                        child: Column(
                          children: [
                            Text(
                              'congratulations'.tr.toUpperCase(),
                              style: TextStyle(
                                fontSize: 16.sp,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.2,
                                color: Colors.white.withValues(alpha: 0.9),
                              ),
                            ),
                            SizedBox(height: 8.h),
                            Text(
                              winnerName,
                              style: TextStyle(
                                fontSize: 24.sp,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 24.h),
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 24.w,
                                vertical: 12.h,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20.r),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.1),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Text(
                                'you_won_umrah'.tr,
                                style: TextStyle(
                                  fontSize: 18.sp,
                                  fontWeight: FontWeight.w800,
                                  color: AppStaticColor.primary,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _RealTimeDrawAnimation extends StatefulWidget {
  final bool isDrawing;
  final String? winnerName;
  final List<String> candidates;

  const _RealTimeDrawAnimation({
    required this.isDrawing,
    required this.winnerName,
    required this.candidates,
  });

  @override
  State<_RealTimeDrawAnimation> createState() => _RealTimeDrawAnimationState();
}

class _RealTimeDrawAnimationState extends State<_RealTimeDrawAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  final List<String> _placeholderNames = [
    'Aman',
    'Betty',
    'Chala',
    'Dawit',
    'Elias',
    'Fana',
    'Gadisa',
    'Hawi',
    'Ibsa',
    'Jira',
  ];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..repeat();
  }

  @override
  void didUpdateWidget(_RealTimeDrawAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isDrawing && widget.winnerName != null) {
      // Slow down and stop
      _controller.duration = const Duration(seconds: 1);
      _controller.forward(from: _controller.value);
    } else if (widget.isDrawing && !oldWidget.isDrawing) {
      _controller.duration = const Duration(milliseconds: 200);
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(24.r),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          CustomText(
            title: widget.isDrawing ? 'draw_in_progress'.tr : 'winner_found'.tr,
            fontSize: 22.sp,
            fontWeight: FontWeight.bold,
            textColor: appColors.titleTextColor,
          ),
          SizedBox(height: 32.h),
          Container(
            height: 120.h,
            width: double.infinity,
            decoration: BoxDecoration(
              color: appColors.accentColor,
              borderRadius: BorderRadius.circular(24.r),
              border: Border.all(color: appColors.primaryColor!, width: 2),
              boxShadow: [
                BoxShadow(
                  color: appColors.primaryColor!.withValues(alpha: 0.3),
                  blurRadius: 20,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22.r),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _controller,
                    builder: (context, child) {
                      if (!widget.isDrawing && widget.winnerName != null) {
                        return Center(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0.0, end: 1.0),
                            duration: const Duration(seconds: 1),
                            curve: Curves.elasticOut,
                            builder: (context, value, child) {
                              return Transform.scale(
                                scale: value,
                                child: CustomText(
                                  title: widget.winnerName!,
                                  fontSize: 32.sp,
                                  fontWeight: FontWeight.w900,
                                  textColor: appColors.primaryColor,
                                ),
                              );
                            },
                          ),
                        );
                      }

                      final candidates = widget.candidates.isNotEmpty
                          ? widget.candidates
                          : _placeholderNames;
                      final count = candidates.length;

                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Opacity(
                            opacity: 0.3,
                            child: CustomText(
                              title: candidates[(_controller.value * count)
                                      .floor() %
                                  count],
                              fontSize: 20.sp,
                            ),
                          ),
                          SizedBox(height: 10.h),
                          CustomText(
                            title: candidates[((_controller.value + 0.1) *
                                        count)
                                    .floor() %
                                count],
                            fontSize: 32.sp,
                            fontWeight: FontWeight.w900,
                            textColor: appColors.primaryColor,
                          ),
                          SizedBox(height: 10.h),
                          Opacity(
                            opacity: 0.3,
                            child: CustomText(
                              title: candidates[((_controller.value + 0.2) *
                                          count)
                                      .floor() %
                                  count],
                              fontSize: 20.sp,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  // Glow overlay
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          appColors.accentColor!,
                          Colors.transparent,
                          Colors.transparent,
                          appColors.accentColor!,
                        ],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.2, 0.8, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.isDrawing) ...[
            SizedBox(height: 48.h),
            const CircularProgressIndicator(),
            SizedBox(height: 16.h),
            CustomText(
              title: "waiting_for_result".tr,
              fontSize: 14.sp,
              textColor: appColors.bodyTextSmallColor,
            ),
          ],
        ],
      ),
    );
  }
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  _SliverAppBarDelegate(this.tabBar, {this.backgroundColor});

  final TabBar tabBar;
  final Color? backgroundColor;

  @override
  double get minExtent => tabBar.preferredSize.height;
  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(_SliverAppBarDelegate oldDelegate) {
    return tabBar != oldDelegate.tabBar ||
        backgroundColor != oldDelegate.backgroundColor;
  }
}


/// Shown under the Equb header while a payment is being confirmed.
///
/// The one thing on screen that explains why a contribution the member has
/// just paid is not green yet. Without it the schedule, progress and history
/// all read as "not paid" with nothing to say that is expected and temporary.
class _ConfirmingBanner extends StatelessWidget {
  const _ConfirmingBanner();

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 8.h),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
        decoration: BoxDecoration(
          color: appColors.primaryColor!.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14.r),
          border: Border.all(
            color: appColors.primaryColor!.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 18.r,
              height: 18.r,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: appColors.primaryColor,
              ),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: CustomText(
                title: 'payment_confirming_banner'.tr,
                fontSize: 13.sp,
                maxLines: 3,
                fontWeight: FontWeight.w600,
                textColor: appColors.titleTextColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Where each of the member's places stands in the draw.
///
/// ELIGIBILITY IS THE SERVER'S RULE, NOT A GUESS.
///
/// EqubDrawService::getEligibleMemberships() draws only from memberships that
/// are active, have not already won, and have at least one PAID contribution.
/// This applies exactly that test to what the Equb screen already holds, so
/// the tab cannot tell a member they are in the draw when the server would
/// leave them out, or the reverse.
class _DrawStatusSection extends StatelessWidget {
  final List<EqubMembership> places;

  const _DrawStatusSection({required this.places});

  @override
  Widget build(BuildContext context) {
    if (places.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final place in places) ...[
          _DrawStatusCard(place: place, showName: places.length > 1),
          SizedBox(height: 10.h),
        ],
      ],
    );
  }
}

class _DrawStatusCard extends StatelessWidget {
  final EqubMembership place;
  final bool showName;

  const _DrawStatusCard({required this.place, required this.showName});

  static String? _date(String? raw) {
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    return parsed == null ? null : DateFormat('MMM dd, yyyy').format(parsed.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    final won = place.hasWon == true;
    final active = (place.status ?? 'active').toLowerCase() == 'active';
    final hasPaid = (place.payments ?? const <EqubPayment>[]).any((p) => p.isPaid) ||
        (place.contributedAmount ?? 0) > 0;
    final eligible = !won && active && hasPaid;

    final Color accent;
    final IconData icon;
    final String headline;

    if (won) {
      accent = appColors.primaryColor ?? AppStaticColor.primary;
      icon = Icons.emoji_events_rounded;
      final on = _date(place.winDate);
      headline = on == null ? 'won'.tr : 'draw_won_on'.trParams({'date': on});
    } else if (!active) {
      accent = niya(context).inkSoft;
      icon = Icons.pause_circle_outline_rounded;
      headline = 'draw_place_inactive'.tr;
    } else if (eligible) {
      accent = niya(context).success;
      icon = Icons.verified_rounded;
      headline = 'draw_eligible'.tr;
    } else {
      accent = niya(context).warning;
      icon = Icons.info_outline_rounded;
      headline = 'draw_needs_first_payment'.tr;
    }

    final details = <String>[
      if (showName) place.placeName,
      if (!won && place.drawPosition != null)
        'draw_position'.trParams({'n': '${place.drawPosition}'}),
      // Never a day that has gone by. See EqubMembership.upcomingDrawDate.
      if (place.upcomingDrawDate case final next? when !won)
        '${'next_draw'.tr}: ${DateFormat('MMM dd, yyyy').format(next)} · ${_relativeDay(next)}',
    ];

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: accent, size: 26.r),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: headline,
                  fontSize: 14.sp,
                  maxLines: 2,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                ),
                for (final line in details) ...[
                  SizedBox(height: 3.h),
                  CustomText(
                    title: line,
                    fontSize: 12.sp,
                    maxLines: 2,
                    fontWeight: FontWeight.w500,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Leaving an Equb that has been paid into
//
// A member who has paid but not won may leave, by request. The request waits
// for an admin; until then the Equb shows "pending" in place of Pay and the
// payment calendar. On approval they get back what they paid, less the
// company fee (5% by default) — the server works the figures out and sends
// them as `leave_preview` / `leave_request`.
// ---------------------------------------------------------------------------

/// [key] translated, or [english] while a language file does not have it.
String _trOr(String key, String english) {
  final value = key.tr;
  return value == key ? english : value;
}

String _feeLabel(double percent) {
  final text = percent == percent.roundToDouble()
      ? percent.toStringAsFixed(0)
      : percent.toStringAsFixed(1);
  return '$text%';
}

/// Paid, minus the company fee, equals the refund — with the warning.
class _RefundBreakdown extends StatelessWidget {
  final LeavePreview preview;

  const _RefundBreakdown({required this.preview});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final warning = niya(context).warning;
    final money = NumberFormat('#,##0.##');

    Widget line(String label, String value, {Color? color, bool bold = false}) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: 4.h),
        child: Row(
          children: [
            Expanded(
              child: CustomText(
                title: label,
                fontSize: 13.sp,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                textColor: appColors.bodyTextColor,
              ),
            ),
            CustomText(
              title: value,
              fontSize: bold ? 16.sp : 13.sp,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
              textColor: color ?? appColors.titleTextColor,
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: warning.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_rounded, color: warning, size: 18.sp),
              SizedBox(width: 8.w),
              Expanded(
                child: CustomText(
                  title: _trOr(
                    'leave_fee_warning',
                    'You will get your money back, but a :percent company fee will be taken.',
                  ).replaceAll(':percent', _feeLabel(preview.feePercent)),
                  fontSize: 12.5.sp,
                  fontWeight: FontWeight.w700,
                  textColor: warning,
                ),
              ),
            ],
          ),
          SizedBox(height: 10.h),
          line(_trOr('leave_paid_so_far', 'Paid so far'), '${money.format(preview.paidAmount)} ETB'),
          line(
            '${_trOr('leave_company_fee', 'Company fee')} (${_feeLabel(preview.feePercent)})',
            '− ${money.format(preview.feeAmount)} ETB',
            color: niya(context).danger,
          ),
          Divider(height: 14.h, color: warning.withValues(alpha: 0.35)),
          line(
            _trOr('leave_you_get', 'You will get back'),
            '${money.format(preview.refundAmount)} ETB',
            color: niya(context).success,
            bold: true,
          ),
        ],
      ),
    );
  }
}

/// Shown in place of the payment calendar while the request waits.
class _LeavePendingPanel extends StatelessWidget {
  final LeaveRequestInfo request;

  const _LeavePendingPanel({required this.request});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final warning = niya(context).warning;
    final requested = DateTime.tryParse(request.requestedAt ?? '')?.toLocal();

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 24.h),
      children: [
        Container(
          padding: EdgeInsets.all(20.r),
          decoration: BoxDecoration(
            color: appColors.accentColor,
            borderRadius: BorderRadius.circular(20.r),
            border: Border.all(color: warning.withValues(alpha: 0.45)),
          ),
          child: Column(
            children: [
              Container(
                padding: EdgeInsets.all(16.r),
                decoration: BoxDecoration(
                  color: warning.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.hourglass_top_rounded, color: warning, size: 34.sp),
              ),
              SizedBox(height: 14.h),
              CustomText(
                title: _trOr('leave_pending_title', 'Leave request pending'),
                fontSize: 18.sp,
                fontWeight: FontWeight.w800,
                textAlign: TextAlign.center,
                textColor: appColors.titleTextColor,
              ),
              SizedBox(height: 8.h),
              CustomText(
                title: _trOr(
                  'leave_pending_body',
                  'Niya is reviewing your request to leave this Equb. You do not need to pay while you wait. We will notify you when it is approved.',
                ),
                fontSize: 13.sp,
                fontWeight: FontWeight.w500,
                textAlign: TextAlign.center,
                textColor: appColors.bodyTextSmallColor,
              ),
              if (requested != null) ...[
                SizedBox(height: 8.h),
                CustomText(
                  title: '${_trOr('leave_requested_on', 'Requested on')} '
                      '${DateFormat('d MMM yyyy, HH:mm').format(requested)}',
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w600,
                  textAlign: TextAlign.center,
                  textColor: appColors.bodyTextSmallColor,
                ),
              ],
              SizedBox(height: 16.h),
              _RefundBreakdown(preview: request.amounts),
            ],
          ),
        ),
      ],
    );
  }
}

/// The bottom bar while the request waits: no Pay, no Leave.
class _LeavePendingBar extends StatelessWidget {
  final LeaveRequestInfo request;

  const _LeavePendingBar({required this.request});

  @override
  Widget build(BuildContext context) {
    final warning = niya(context).warning;
    final money = NumberFormat('#,##0.##');

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 14.h),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.hourglass_top_rounded, color: warning, size: 20.sp),
          SizedBox(width: 10.w),
          Expanded(
            child: CustomText(
              title: _trOr('leave_pending_title', 'Leave request pending'),
              fontSize: 14.sp,
              fontWeight: FontWeight.w800,
              textColor: warning,
            ),
          ),
          CustomText(
            title: '${money.format(request.amounts.refundAmount)} ETB',
            fontSize: 14.sp,
            fontWeight: FontWeight.w900,
            textColor: niya(context).success,
          ),
        ],
      ),
    );
  }
}

/// A leave request an admin turned down, with their reason.
class _LeaveRejectedNote extends StatelessWidget {
  final String? note;

  const _LeaveRejectedNote({this.note});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final danger = niya(context).danger;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.block_rounded, color: danger, size: 18.sp),
          SizedBox(width: 10.w),
          Expanded(
            child: CustomText(
              title: [
                _trOr('leave_rejected', 'Your leave request was not approved.'),
                if (note != null && note!.trim().isNotEmpty) note!.trim(),
              ].join(' '),
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
              textColor: appColors.bodyTextColor,
            ),
          ),
        ],
      ),
    );
  }
}
