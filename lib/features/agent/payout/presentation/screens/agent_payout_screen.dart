import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:niya_equb/core/config/app_color.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/core/service/snack_bar.dart';
import 'package:niya_equb/features/agent/dashboard/data/repository/agent_dashboard_repository.dart'
    show formatEtb;
import 'package:niya_equb/features/agent/payout/data/repository/agent_payout_repository.dart';
import 'package:niya_equb/features/agent/payout/presentation/screens/agent_bank_details_screen.dart';
import 'package:niya_equb/features/agent/payout/presentation/screens/agent_request_payout_screen.dart';
import 'package:niya_equb/features/agent/payout/state/agent_payout_bloc.dart';
import 'package:niya_equb/features/agent/payout/state/agent_payout_event.dart';
import 'package:niya_equb/features/agent/payout/state/agent_payout_state.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';

class AgentPayoutScreen extends StatelessWidget {
  const AgentPayoutScreen({super.key, this.onNavigateToProfile});

  /// Kept for compatibility with AgentMainScreen; bank details now have their
  /// own screen, so this is no longer needed to add them.
  final VoidCallback? onNavigateToProfile;

  static Future<void> _openBank(BuildContext context, AgentBank? bank) async {
    final bloc = context.read<AgentPayoutBloc>();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AgentBankDetailsScreen(initial: bank)),
    );
    if (saved == true) bloc.add(AgentPayoutLoadEvent());
  }

  static Future<void> _openRequest(
    BuildContext context,
    double balance,
    AgentBank bank,
  ) async {
    final bloc = context.read<AgentPayoutBloc>();
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AgentRequestPayoutScreen(balance: balance, bank: bank),
      ),
    );
    if (sent == true) bloc.add(AgentPayoutLoadEvent());
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BlocConsumer<AgentPayoutBloc, AgentPayoutState>(
      listener: (context, state) {
        if (state is AgentPayoutFailure) {
          showErrorSnackBar(context, state.failure.errorMessage);
        }
      },
      builder: (context, state) {
        final isLoading = state is AgentPayoutLoading || state is AgentPayoutInitial;
        final success = state is AgentPayoutSuccess ? state : null;
        final dashboard = success?.dashboard;
        final payments = success?.payments ?? const <AgentPayment>[];
        final bank = success?.bank;
        final hasBankInfo = success?.hasBankInfo ?? false;
        final balance = dashboard?.availableBalance ?? 0.0;
        final hasPending = payments.any((p) => p.isPending);

        return Scaffold(
          backgroundColor: appColors.scaffoldBackgroundColor,
          body: RefreshIndicator(
            onRefresh: () async {
              context.read<AgentPayoutBloc>().add(
                    AgentPayoutLoadEvent(statusFilter: success?.statusFilter),
                  );
              await Future.delayed(const Duration(milliseconds: 500));
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverAppBar(
                  pinned: true,
                  floating: true,
                  title: CustomText(
                    title: 'payout_title'.tr,
                    fontSize: 18.sp,
                    fontWeight: FontWeight.w700,
                    textColor: Colors.white,
                  ),
                ),
                if (isLoading)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  )
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 24.h),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _WalletCard(
                            balance: balance,
                            pending: dashboard?.paymentRequestsPendingAmount ?? 0,
                            paidOut: dashboard?.paidAmount ?? 0,
                            hasBankInfo: hasBankInfo,
                            hasPending: hasPending,
                            onAddBank: () => _openBank(context, bank),
                            onRequest: bank == null
                                ? null
                                : () => _openRequest(context, balance, bank),
                          ),
                          SizedBox(height: 22.h),
                          Row(
                            children: [
                              Expanded(
                                child: CustomText(
                                  title: 'ag_bank_account'.tr,
                                  fontSize: 16.sp,
                                  fontWeight: FontWeight.w800,
                                  textColor: appColors.titleTextColor,
                                ),
                              ),
                              if (hasBankInfo)
                                TextButton.icon(
                                  onPressed: () => _openBank(context, bank),
                                  icon: const Icon(Icons.edit_rounded, size: 16),
                                  label: Text('ag_change'.tr),
                                ),
                            ],
                          ),
                          SizedBox(height: 8.h),
                          if (hasBankInfo && bank != null)
                            AgentBankCard(
                              bank: bank,
                              onEdit: () => _openBank(context, bank),
                            )
                          else
                            _AddBankPrompt(onTap: () => _openBank(context, bank)),
                          SizedBox(height: 24.h),
                          CustomText(
                            title: 'payout_history'.tr,
                            fontSize: 16.sp,
                            fontWeight: FontWeight.w800,
                            textColor: appColors.titleTextColor,
                          ),
                          SizedBox(height: 12.h),
                          _FilterChips(
                            selected: success?.statusFilter ?? 'all',
                            onSelected: (s) => context
                                .read<AgentPayoutBloc>()
                                .add(AgentPayoutSelectFilterEvent(status: s)),
                          ),
                          SizedBox(height: 16.h),
                          if (payments.isEmpty)
                            _EmptyPayoutState(isDark: isDark, appColors: appColors)
                          else
                            ...payments.map(
                              (p) => Padding(
                                padding: EdgeInsets.only(bottom: 10.h),
                                child: _PaymentTile(
                                  payment: p,
                                  onTap: () => _showDetails(context, p),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static void _showDetails(BuildContext context, AgentPayment p) {
    final bloc = context.read<AgentPayoutBloc>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _PaymentDetailsSheet(
        payment: p,
        onCancelled: () {
          bloc.add(AgentPayoutLoadEvent());
          showSuccessSnackBar(context, 'ag_request_cancelled'.tr);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------

String _statusKey(String? status) => (status ?? '').toLowerCase();

Color _statusColor(BuildContext context, String status) {
  final skin = niya(context);
  return switch (status) {
    'completed' => skin.success,
    'pending' => skin.warning,
    'failed' => skin.danger,
    _ => colors(context).bodyTextSmallColor ?? skin.inkSoft,
  };
}

String _statusLabel(String status) => switch (status) {
      'completed' => 'ag_status_paid'.tr,
      'pending' => 'ag_status_processing'.tr,
      'failed' => 'ag_status_rejected'.tr,
      'cancelled' => 'ag_status_cancelled'.tr,
      '' => '—',
      _ => status,
    };

String _fmtDate(String? iso, {bool time = false}) {
  if (iso == null || iso.isEmpty) return '—';
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return DateFormat(time ? 'MMM d, yyyy · HH:mm' : 'MMM d, yyyy').format(d.toLocal());
}

class _WalletCard extends StatelessWidget {
  final double balance;
  final double pending;
  final double paidOut;
  final bool hasBankInfo;
  final bool hasPending;
  final VoidCallback onAddBank;
  final VoidCallback? onRequest;

  const _WalletCard({
    required this.balance,
    required this.pending,
    required this.paidOut,
    required this.hasBankInfo,
    required this.hasPending,
    required this.onAddBank,
    required this.onRequest,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final primary = appColors.primaryColor ?? const Color(0xFF8E1B32);

    // Exactly one clear next step, and never a button that silently does
    // nothing. "Add bank information" used to be disabled whenever there was
    // no bank on file — the one case it was meant for.
    final String label;
    final VoidCallback? action;
    if (!hasBankInfo) {
      label = 'add_bank_information'.tr;
      action = onAddBank;
    } else if (hasPending) {
      label = 'ag_withdrawal_in_progress'.tr;
      action = null;
    } else if (balance <= 0) {
      label = 'ag_nothing_to_withdraw'.tr;
      action = null;
    } else {
      label = 'request_payout'.tr;
      action = onRequest;
    }

    return Container(
      padding: EdgeInsets.all(20.r),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20.r),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [primary, Color.lerp(primary, Colors.black, 0.35)!],
        ),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.account_balance_wallet_rounded, color: Colors.white70, size: 18.sp),
              SizedBox(width: 6.w),
              CustomText(
                title: 'available_balance'.tr,
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
                textColor: Colors.white70,
              ),
            ],
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: formatEtb(balance),
            fontSize: 28.sp,
            fontWeight: FontWeight.w800,
            textColor: Colors.white,
          ),
          SizedBox(height: 14.h),
          Row(
            children: [
              Expanded(child: _WalletStat(label: 'ag_requested'.tr, value: formatEtb(pending))),
              Container(width: 1, height: 28.h, color: Colors.white24),
              SizedBox(width: 12.w),
              Expanded(child: _WalletStat(label: 'ag_paid_out'.tr, value: formatEtb(paidOut))),
            ],
          ),
          SizedBox(height: 16.h),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: action,
              icon: Icon(
                !hasBankInfo ? Icons.add_card_rounded : Icons.arrow_upward_rounded,
                size: 18,
              ),
              label: Text(label),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: primary,
                disabledBackgroundColor: Colors.white24,
                disabledForegroundColor: Colors.white70,
                elevation: 0,
                padding: EdgeInsets.symmetric(vertical: 13.h),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WalletStat extends StatelessWidget {
  final String label;
  final String value;
  const _WalletStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CustomText(
          title: value,
          fontSize: 13.sp,
          fontWeight: FontWeight.w800,
          textColor: Colors.white,
        ),
        CustomText(
          title: label,
          fontSize: 10.sp,
          textColor: Colors.white70,
        ),
      ],
    );
  }
}

class _AddBankPrompt extends StatelessWidget {
  final VoidCallback onTap;
  const _AddBankPrompt({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16.r),
      child: Container(
        padding: EdgeInsets.all(16.r),
        decoration: BoxDecoration(
          color: appColors.accentColor,
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(color: appColors.primaryColor!.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Icon(Icons.add_card_rounded, color: appColors.primaryColor, size: 28.sp),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CustomText(
                    title: 'add_bank_information'.tr,
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w700,
                    textColor: appColors.titleTextColor,
                  ),
                  SizedBox(height: 2.h),
                  CustomText(
                    title: 'ag_add_bank_sub'.tr,
                    fontSize: 12.sp,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: appColors.bodyTextSmallColor),
          ],
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  final String selected;
  final void Function(String) onSelected;

  const _FilterChips({required this.selected, required this.onSelected});

  static const _filters = ['all', 'pending', 'completed', 'failed', 'cancelled'];

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    String label(String f) => switch (f) {
          'all' => 'filter_all'.tr,
          'pending' => 'ag_status_processing'.tr,
          'completed' => 'ag_status_paid'.tr,
          'failed' => 'ag_status_rejected'.tr,
          'cancelled' => 'ag_status_cancelled'.tr,
          _ => f,
        };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _filters.map((f) {
          final isSel = selected == f;
          return Padding(
            padding: EdgeInsets.only(right: 8.w),
            child: FilterChip(
              label: Text(
                label(f),
                style: TextStyle(
                  fontSize: 13.sp,
                  fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                  color: isSel ? Colors.white : appColors.bodyTextSmallColor,
                ),
              ),
              selected: isSel,
              onSelected: (_) => onSelected(f),
              selectedColor: appColors.buttonColor,
              backgroundColor: appColors.accentColor,
              side: BorderSide(
                color: isSel
                    ? appColors.primaryColor!
                    : (appColors.borderColor ?? Colors.grey.withValues(alpha: 0.3)),
              ),
              padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 8.h),
              showCheckmark: false,
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _PaymentTile extends StatelessWidget {
  final AgentPayment payment;
  final VoidCallback onTap;

  const _PaymentTile({required this.payment, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final status = _statusKey(payment.status);
    final color = _statusColor(context, status);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14.r),
      child: Container(
        padding: EdgeInsets.all(14.r),
        decoration: BoxDecoration(
          color: appColors.accentColor,
          borderRadius: BorderRadius.circular(14.r),
          border: Border.all(color: appColors.borderColor!),
        ),
        child: Row(
          children: [
            Container(
              height: 42.r,
              width: 42.r,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12.r),
              ),
              child: Icon(
                switch (status) {
                  'completed' => Icons.check_circle_rounded,
                  'pending' => Icons.hourglass_top_rounded,
                  'failed' => Icons.cancel_rounded,
                  _ => Icons.block_rounded,
                },
                color: color,
                size: 22.sp,
              ),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CustomText(
                    title: formatEtb(payment.amount ?? 0),
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w800,
                    textColor: appColors.titleTextColor,
                  ),
                  SizedBox(height: 2.h),
                  CustomText(
                    title: [
                      payment.reference,
                      _fmtDate(payment.paidAt ?? payment.createdAt),
                    ].whereType<String>().join(' · '),
                    fontSize: 11.sp,
                    textColor: appColors.bodyTextSmallColor,
                  ),
                ],
              ),
            ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 4.h),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                _statusLabel(status),
                style: TextStyle(
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full details of one withdrawal, with a status timeline and Cancel.
class _PaymentDetailsSheet extends StatefulWidget {
  final AgentPayment payment;
  final VoidCallback onCancelled;

  const _PaymentDetailsSheet({required this.payment, required this.onCancelled});

  @override
  State<_PaymentDetailsSheet> createState() => _PaymentDetailsSheetState();
}

class _PaymentDetailsSheetState extends State<_PaymentDetailsSheet> {
  bool _cancelling = false;

  Future<void> _cancel() async {
    final id = widget.payment.id;
    if (id == null) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('ag_cancel_request'.tr),
        content: Text('ag_cancel_request_sub'.tr),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('ag_keep'.tr)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('ag_cancel_request'.tr)),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _cancelling = true);
    final result = await sl<AgentPayoutRepository>().cancelPayment(id);
    if (!mounted) return;
    setState(() => _cancelling = false);

    result.fold(
      (f) => showErrorSnackBar(context, f.errorMessage),
      (_) {
        Navigator.pop(context);
        widget.onCancelled();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);
    final p = widget.payment;
    final status = _statusKey(p.status);
    final color = _statusColor(context, status);

    final steps = <_Step>[
      _Step('ag_step_requested'.tr, _fmtDate(p.createdAt, time: true), true, skin.success),
      if (status == 'pending')
        _Step('ag_step_processing'.tr, 'ag_step_processing_sub'.tr, true, skin.warning),
      if (status == 'completed')
        _Step('ag_step_paid'.tr, _fmtDate(p.paidAt, time: true), true, skin.success),
      if (status == 'failed')
        _Step('ag_status_rejected'.tr, _fmtDate(p.updatedAt, time: true), true, skin.danger),
      if (status == 'cancelled')
        _Step('ag_status_cancelled'.tr, _fmtDate(p.cancelledAt, time: true), true,
            appColors.bodyTextSmallColor ?? skin.inkSoft),
      if (status == 'pending')
        _Step('ag_step_paid'.tr, '—', false, appColors.borderColor ?? Colors.grey),
    ];

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 16.h),
      decoration: BoxDecoration(
        color: appColors.scaffoldBackgroundColor,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22.r)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44.w,
                  height: 5.h,
                  decoration: BoxDecoration(
                    color: Colors.black12,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              SizedBox(height: 16.h),
              Center(
                child: CustomText(
                  title: formatEtb(p.amount ?? 0),
                  fontSize: 28.sp,
                  fontWeight: FontWeight.w800,
                  textColor: appColors.titleTextColor,
                ),
              ),
              SizedBox(height: 6.h),
              Center(
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 4.h),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    _statusLabel(status),
                    style: TextStyle(fontWeight: FontWeight.w700, color: color),
                  ),
                ),
              ),
              SizedBox(height: 20.h),

              // Timeline
              ...List.generate(steps.length, (i) {
                final s = steps[i];
                final last = i == steps.length - 1;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        Container(
                          width: 14.r,
                          height: 14.r,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: s.done ? s.color : Colors.transparent,
                            border: Border.all(color: s.color, width: 2),
                          ),
                        ),
                        if (!last)
                          Container(width: 2, height: 30.h, color: appColors.borderColor),
                      ],
                    ),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 10.h),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CustomText(
                              title: s.title,
                              fontSize: 13.sp,
                              fontWeight: FontWeight.w700,
                              textColor: s.done
                                  ? appColors.titleTextColor
                                  : appColors.bodyTextSmallColor,
                            ),
                            CustomText(
                              title: s.subtitle,
                              fontSize: 11.sp,
                              textColor: appColors.bodyTextSmallColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }),
              SizedBox(height: 8.h),

              // Details
              Container(
                padding: EdgeInsets.all(14.r),
                decoration: BoxDecoration(
                  color: appColors.accentColor,
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border.all(color: appColors.borderColor!),
                ),
                child: Column(
                  children: [
                    if (p.reference != null) _Detail('ag_reference'.tr, p.reference!, copy: true),
                    _Detail('ag_bank_name'.tr, p.bankName ?? '—'),
                    _Detail('ag_account_number'.tr, p.accountNumber ?? '—'),
                    _Detail('ag_account_holder'.tr, p.accountHolderName ?? '—'),
                    if (p.transactionReference != null)
                      _Detail('ag_transfer_reference'.tr, p.transactionReference!, copy: true),
                    if (p.note != null) _Detail('ag_your_note'.tr, p.note!),
                  ],
                ),
              ),
              if (p.adminNote != null) ...[
                SizedBox(height: 12.h),
                Container(
                  padding: EdgeInsets.all(12.r),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12.r),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.support_agent_rounded, color: color, size: 18.sp),
                      SizedBox(width: 8.w),
                      Expanded(
                        child: CustomText(
                          title: '${'ag_message_from_niya'.tr}: ${p.adminNote}',
                          fontSize: 12.sp,
                          textColor: appColors.titleTextColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (status == 'pending') ...[
                SizedBox(height: 16.h),
                OutlinedButton.icon(
                  onPressed: _cancelling ? null : _cancel,
                  icon: _cancelling
                      ? SizedBox(
                          width: 16.r,
                          height: 16.r,
                          child: const CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.close_rounded),
                  label: Text('ag_cancel_request'.tr),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: skin.danger,
                    side: BorderSide(color: skin.danger),
                    padding: EdgeInsets.symmetric(vertical: 12.h),
                  ),
                ),
              ],
              SizedBox(height: 8.h),
              RoundedButton(
                label: 'ag_done'.tr,
                height: 48.h,
                backgroundColor: appColors.buttonColor,
                foregroundColor: Colors.white,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step {
  final String title;
  final String subtitle;
  final bool done;
  final Color color;
  const _Step(this.title, this.subtitle, this.done, this.color);
}

class _Detail extends StatelessWidget {
  final String label;
  final String value;
  final bool copy;
  const _Detail(this.label, this.value, {this.copy = false});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5.h),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120.w,
            child: CustomText(
              title: label,
              fontSize: 12.sp,
              textColor: appColors.bodyTextSmallColor,
            ),
          ),
          Expanded(
            child: CustomText(
              title: value,
              fontSize: 12.sp,
              fontWeight: FontWeight.w700,
              textColor: appColors.titleTextColor,
              textAlign: TextAlign.end,
            ),
          ),
          if (copy)
            InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: value));
                showSuccessSnackBar(context, 'ag_copied'.tr);
              },
              child: Padding(
                padding: EdgeInsets.only(left: 6.w),
                child: Icon(Icons.copy_rounded, size: 15.sp, color: appColors.primaryColor),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyPayoutState extends StatelessWidget {
  final bool isDark;
  final AppColors appColors;

  const _EmptyPayoutState({required this.isDark, required this.appColors});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 40.h, horizontal: 24.w),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(18.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Column(
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 52.sp,
            color: appColors.bodyTextSmallColor?.withValues(alpha: 0.5),
          ),
          SizedBox(height: 14.h),
          CustomText(
            title: 'no_payout_history_yet'.tr,
            fontSize: 15.sp,
            fontWeight: FontWeight.w600,
            textColor: appColors.titleTextColor,
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: 'payout_history_empty_subtitle'.tr,
            fontSize: 13.sp,
            fontWeight: FontWeight.w500,
            textColor: appColors.bodyTextSmallColor,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
