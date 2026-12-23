import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:niya_equb/core/config/app_color.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/service/snack_bar.dart';
import 'package:niya_equb/core/constants/hive_constants.dart';
import 'package:niya_equb/core/service/shared_preference_service.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/features/agent/dashboard/data/repository/agent_dashboard_repository.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_add_member_bloc.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_add_member_event.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_add_member_state.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_dashboard_bloc.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_dashboard_event.dart';
import 'package:niya_equb/features/agent/dashboard/state/agent_dashboard_state.dart';
import 'package:niya_equb/features/agent/stats/data/agent_analytics.dart';
import 'package:niya_equb/features/agent/stats/presentation/screens/agent_stats_screen.dart';
import 'package:niya_equb/features/agent/stats/presentation/widgets/agent_charts.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/shared/widgets/custom_text_field.dart';
import 'package:niya_equb/shared/widgets/custom_phone_field.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';

class AgentDashboardScreen extends StatelessWidget {
  const AgentDashboardScreen({super.key, this.onNavigateToPayout});

  final VoidCallback? onNavigateToPayout;

  /// Opens a card's detail page. Coming back refreshes the dashboard, and
  /// "Withdraw" on the Balance page jumps to the Payout tab.
  Future<void> _openStats(
    BuildContext context,
    AgentStatType type, [
    AgentPeriod period = AgentPeriod.month,
  ]) async {
    final bloc = context.read<AgentDashboardBloc>();
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AgentStatsScreen(type: type, initialPeriod: period),
      ),
    );
    bloc.add(AgentDashboardLoadEvent());
    if (result == 'withdraw') onNavigateToPayout?.call();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final user = PreferencesService.getUser();
    final name = user?.name.isNotEmpty == true
        ? user!.name
        : 'agent_fallback'.tr;

    return BlocConsumer<AgentDashboardBloc, AgentDashboardState>(
      listener: (context, state) {
        if (state is AgentDashboardFailure) {
          showErrorSnackBar(context, state.failure.errorMessage);
        }
      },
      builder: (context, state) {
        final isLoading = state is AgentDashboardLoading;
        final data = switch (state) {
          AgentDashboardSuccess s => s.data,
          _ => null,
        };

        return Scaffold(
          backgroundColor: appColors.scaffoldBackgroundColor,
          body: RefreshIndicator(
            onRefresh: () async {
              context.read<AgentDashboardBloc>().add(AgentDashboardLoadEvent());
              await Future.delayed(const Duration(milliseconds: 400));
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
                    title: name,
                    fontSize: 18.sp,
                    fontWeight: FontWeight.w700,
                    textColor: Colors.white,
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'add_user_tooltip'.tr,
                      onPressed: () => _showAddUserSheet(context),
                      icon: const Icon(Icons.person_add_rounded),
                    ),
                    ValueListenableBuilder(
                      valueListenable: Hive.box(
                        HiveConstants.appSettingsBox,
                      ).listenable(),
                      builder: (context, box, _) {
                        final isDarkTheme =
                            box.get(
                                  HiveConstants.isDarkTheme,
                                  defaultValue: false,
                                )
                                as bool;
                        return IconButton(
                          tooltip: isDarkTheme
                              ? 'switch_to_light'.tr
                              : 'switch_to_dark'.tr,
                          onPressed: () =>
                              box.put(HiveConstants.isDarkTheme, !isDarkTheme),
                          icon: Icon(
                            isDarkTheme
                                ? Icons.light_mode_rounded
                                : Icons.dark_mode_rounded,
                          ),
                        );
                      },
                    ),
                    SizedBox(width: 6.w),
                  ],
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 24.h),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomText(
                          title: 'overview'.tr,
                          fontSize: 16.sp,
                          fontWeight: FontWeight.w800,
                          textColor: appColors.titleTextColor,
                        ),
                        SizedBox(height: 16.h),
                        if (isLoading)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 40.h),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: appColors.primaryColor,
                              ),
                            ),
                          )
                        else ...[
                          if (data != null && !data.isActive) ...[
                            _InactiveNotice(),
                            SizedBox(height: 12.h),
                          ],
                          _BalanceHero(
                            balance: data?.balanceFormatted ?? formatEtb(0),
                            pending: data?.pendingCommissionFormatted ??
                                formatEtb(0),
                            onWithdraw: () => onNavigateToPayout?.call(),
                          ),
                          SizedBox(height: 12.h),
                          _PeriodStrip(
                            onOpen: (type, period) => _openStats(
                              context,
                              type,
                              period,
                            ),
                          ),
                          SizedBox(height: 12.h),
                          Row(
                            children: [
                              Expanded(
                                child: _StatCard(
                                  label: 'total_earned'.tr,
                                  value: data?.totalCommissionFormatted ??
                                      formatEtb(0),
                                  icon: Icons.monetization_on_rounded,
                                  onTap: () => _openStats(
                                    context,
                                    AgentStatType.earned,
                                  ),
                                ),
                              ),
                              SizedBox(width: 12.w),
                              Expanded(
                                child: _StatCard(
                                  label: 'members_referred'.tr,
                                  value: data?.membersReferredFormatted ?? '0',
                                  icon: Icons.people_rounded,
                                  onTap: () => _openStats(
                                    context,
                                    AgentStatType.members,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 12.h),
                          Row(
                            children: [
                              Expanded(
                                child: _StatCard(
                                  label: 'ag_pending_approval'.tr,
                                  value: data?.pendingCommissionFormatted ??
                                      formatEtb(0),
                                  icon: Icons.schedule_rounded,
                                  onTap: () => _openStats(
                                    context,
                                    AgentStatType.earned,
                                  ),
                                ),
                              ),
                              SizedBox(width: 12.w),
                              Expanded(
                                child: _StatCard(
                                  label: 'balance'.tr,
                                  value: data?.balanceFormatted ?? formatEtb(0),
                                  icon: Icons.account_balance_wallet_rounded,
                                  onTap: () => _openStats(
                                    context,
                                    AgentStatType.balance,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 12.h),
                          Row(
                            children: [
                              Expanded(
                                child: _StatCard(
                                  label: 'ag_paid_out'.tr,
                                  // Includes commissions an admin marked
                                  // "Paid" directly, not only paid requests.
                                  value: data?.paidAmountFormatted ??
                                      formatEtb(0),
                                  icon: Icons.check_circle_rounded,
                                  onTap: () => _openStats(
                                    context,
                                    AgentStatType.paid,
                                  ),
                                ),
                              ),
                              SizedBox(width: 12.w),
                              Expanded(
                                child: _ReferralCodeCard(
                                  code: data?.referralCode ?? '—',
                                  hasCode:
                                      (data?.referralCode ?? '').isNotEmpty,
                                  onTap: () {
                                    _showReferralCodeSheet(
                                      context,
                                      data?.referralCode ?? '—',
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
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
}

void _showReferralCodeSheet(BuildContext context, String code) {
  if (code.isEmpty || code == '—') return;
  final appColors = colors(context);
  final isDark = Theme.of(context).brightness == Brightness.dark;

  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Container(
      padding: EdgeInsets.fromLTRB(24.w, 24.h, 24.w, 32.h),
      decoration: BoxDecoration(
        color: appColors.scaffoldBackgroundColor,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.r)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40.w,
            height: 4.h,
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black12,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(height: 20.h),
          CustomText(
            title: 'referral_code'.tr,
            fontSize: 14.sp,
            fontWeight: FontWeight.w600,
            textColor: appColors.bodyTextSmallColor,
          ),
          SizedBox(height: 12.h),
          SelectableText(
            code,
            style: TextStyle(
              fontSize: 24.sp,
              fontWeight: FontWeight.w800,
              color: appColors.titleTextColor,
              letterSpacing: 2,
            ),
          ),
          SizedBox(height: 24.h),
          Row(
            children: [
              Expanded(
                child: RoundedButton(
                  label: 'copy'.tr,
                  height: 48.h,
                  backgroundColor: appColors.buttonColor,
                  foregroundColor: Colors.white,
                  onPressed: () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (sheetContext.mounted) {
                        HapticFeedback.lightImpact();
                        Navigator.pop(sheetContext);
                      }
                      if (context.mounted) {
                        showSuccessSnackBar(context, 'referral_code_copied'.tr);
                      }
                    } catch (_) {
                      try {
                        await Share.share(code, subject: 'referral_code'.tr);
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                        if (context.mounted) {
                          showSuccessSnackBar(
                            context,
                            'use_copy_from_share'.tr,
                          );
                        }
                      } catch (_) {
                        if (sheetContext.mounted) {
                          showErrorSnackBar(
                            sheetContext,
                            'long_press_to_copy'.tr,
                          );
                        }
                      }
                    }
                  },
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      await Share.share(code, subject: 'referral_code'.tr);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    } catch (_) {
                      if (sheetContext.mounted) {
                        showErrorSnackBar(sheetContext, 'share_failed'.tr);
                      }
                    }
                  },
                  icon: Icon(Icons.share_rounded, size: 18.sp),
                  label: Text('share'.tr),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: appColors.primaryColor,
                    side: BorderSide(color: appColors.primaryColor!),
                    padding: EdgeInsets.symmetric(vertical: 14.h),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12.r),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

void _showAddUserSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => BlocProvider(
      create: (_) => sl<AgentAddMemberBloc>(),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: _AddUserSheetContent(
          sheetContext: sheetContext,
          parentContext: context,
          onSuccess: () {
            Navigator.pop(sheetContext);
            if (context.mounted) {
              context.read<AgentDashboardBloc>().add(AgentDashboardLoadEvent());
              showSuccessSnackBar(context, 'add_user_success'.tr);
            }
          },
        ),
      ),
    ),
  );
}

class _AddUserSheetContent extends StatefulWidget {
  final BuildContext sheetContext;
  final BuildContext parentContext;
  final VoidCallback onSuccess;

  const _AddUserSheetContent({
    required this.sheetContext,
    required this.parentContext,
    required this.onSuccess,
  });

  @override
  State<_AddUserSheetContent> createState() => _AddUserSheetContentState();
}

class _AddUserSheetContentState extends State<_AddUserSheetContent> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  bool _autoValidate = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _phoneCtrl = TextEditingController();
    _emailCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      context.read<AgentAddMemberBloc>().add(
        AgentAddMemberSubmitEvent(
          name: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim().isEmpty ? null : _emailCtrl.text.trim(),
        ),
      );
    } else {
      setState(() => _autoValidate = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BlocConsumer<AgentAddMemberBloc, AgentAddMemberState>(
      listener: (ctx, state) {
        if (state is AgentAddMemberSuccess) {
          widget.onSuccess();
        }
        if (state is AgentAddMemberFailure) {
          CustomToast.showToast(
            state.failure.errorMessage,
            bgColor: NiyaPalette.danger,
            textColor: Colors.white,
          );
        }
      },
      builder: (ctx, state) {
        final isLoading = state is AgentAddMemberLoading;

        return Container(
          padding: EdgeInsets.fromLTRB(24.w, 24.h, 24.w, 32.h),
          decoration: BoxDecoration(
            color: appColors.scaffoldBackgroundColor,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24.r)),
          ),
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              autovalidateMode: _autoValidate
                  ? AutovalidateMode.onUserInteraction
                  : AutovalidateMode.disabled,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40.w,
                      height: 4.h,
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white24 : Colors.black12,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  SizedBox(height: 20.h),
                  CustomText(
                    title: 'add_user'.tr,
                    fontSize: 18.sp,
                    fontWeight: FontWeight.w800,
                    textColor: appColors.titleTextColor,
                  ),
                  SizedBox(height: 20.h),
                  CustomTextField(
                    label: 'full_name'.tr,
                    controller: _nameCtrl,
                    prefixIcon: Icon(
                      Icons.person_outline_rounded,
                      color: appColors.primaryColor,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'name_required'.tr;
                      }
                      return null;
                    },
                  ),
                  SizedBox(height: 16.h),
                  CustomPhoneField(
                    controller: _phoneCtrl,
                    label: 'phone_number'.tr,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'phone_number_required'.tr;
                      }
                      if (v.trim().length != 9) {
                        return 'phone_9_digits'.tr;
                      }
                      return null;
                    },
                  ),
                  SizedBox(height: 16.h),
                  CustomTextField(
                    label: 'email_optional'.tr,
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    prefixIcon: Icon(
                      Icons.email_outlined,
                      color: appColors.primaryColor,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return null;
                      final email = v.trim();
                      if (!RegExp(
                        r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$',
                      ).hasMatch(email)) {
                        return 'valid_email'.tr;
                      }
                      return null;
                    },
                  ),
                  SizedBox(height: 24.h),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: isLoading
                              ? null
                              : () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: appColors.primaryColor,
                            side: BorderSide(color: appColors.primaryColor!),
                            padding: EdgeInsets.symmetric(vertical: 14.h),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12.r),
                            ),
                          ),
                          child: Text('cancel'.tr),
                        ),
                      ),
                      SizedBox(width: 12.w),
                      Expanded(
                        child: RoundedButton(
                          label: 'add_user_submit'.tr,
                          height: 48.h,
                          backgroundColor: appColors.buttonColor,
                          foregroundColor: Colors.white,
                          submitting: isLoading,
                          onPressed: isLoading ? null : _submit,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReferralCodeCard extends StatelessWidget {
  final String code;
  final bool hasCode;
  final VoidCallback onTap;

  const _ReferralCodeCard({
    required this.code,
    required this.hasCode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return InkWell(
      onTap: hasCode ? onTap : null,
      borderRadius: BorderRadius.circular(16.r),
      child: Container(
        padding: EdgeInsets.all(14.r),
        decoration: BoxDecoration(
          color: appColors.accentColor,
          borderRadius: BorderRadius.circular(16.r),
          border: Border.all(color: appColors.borderColor!),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  height: 40.r,
                  width: 40.r,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12.r),
                    color: appColors.primaryColor!.withValues(
                      alpha: isDark ? 0.18 : 0.12,
                    ),
                  ),
                  child: Icon(
                    Icons.card_giftcard_rounded,
                    color: appColors.primaryColor,
                    size: 22,
                  ),
                ),
                const Spacer(),
                Icon(
                  Icons.copy_rounded,
                  size: 20.sp,
                  color: hasCode
                      ? appColors.primaryColor
                      : appColors.bodyTextSmallColor,
                ),
              ],
            ),
            SizedBox(height: 12.h),
            CustomText(
              title: code,
              fontSize: 15.sp,
              fontWeight: FontWeight.w800,
              textColor: appColors.titleTextColor,
              maxLines: 1,
              textOverflow: TextOverflow.ellipsis,
            ),
            SizedBox(height: 4.h),
            CustomText(
              title: 'referral_code'.tr,
              fontSize: 11.sp,
              fontWeight: FontWeight.w500,
              textColor: appColors.bodyTextSmallColor,
            ),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16.r),
        child: _statBody(appColors, isDark),
      ),
    );
  }

  Widget _statBody(AppColors appColors, bool isDark) {
    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                height: 40.r,
                width: 40.r,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12.r),
                  color: appColors.primaryColor!.withValues(
                    alpha: isDark ? 0.18 : 0.12,
                  ),
                ),
                child: Icon(icon, color: appColors.primaryColor, size: 22),
              ),
              const Spacer(),
              if (onTap != null)
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 14.sp,
                  color: appColors.bodyTextSmallColor,
                ),
            ],
          ),
          SizedBox(height: 12.h),
          CustomText(
            title: value,
            fontSize: 15.sp,
            fontWeight: FontWeight.w800,
            textColor: appColors.titleTextColor,
          ),
          SizedBox(height: 4.h),
          CustomText(
            title: label,
            fontSize: 11.sp,
            fontWeight: FontWeight.w500,
            textColor: appColors.bodyTextSmallColor,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dashboard sections
// ---------------------------------------------------------------------------

class _InactiveNotice extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final skin = niya(context);
    return Container(
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: skin.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: skin.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: skin.warning),
          SizedBox(width: 10.w),
          Expanded(
            child: CustomText(
              title: 'ag_inactive_notice'.tr,
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
              textColor: colors(context).titleTextColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Big "available to withdraw" card at the top of the dashboard.
class _BalanceHero extends StatelessWidget {
  final String balance;
  final String pending;
  final VoidCallback onWithdraw;

  const _BalanceHero({
    required this.balance,
    required this.pending,
    required this.onWithdraw,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final primary = appColors.primaryColor ?? const Color(0xFF8E1B32);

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
            color: primary.withValues(alpha: 0.30),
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
              Icon(
                Icons.account_balance_wallet_rounded,
                color: Colors.white70,
                size: 18.sp,
              ),
              SizedBox(width: 6.w),
              CustomText(
                title: 'ag_available_balance'.tr,
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
                textColor: Colors.white70,
              ),
            ],
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: balance,
            fontSize: 28.sp,
            fontWeight: FontWeight.w800,
            textColor: Colors.white,
          ),
          SizedBox(height: 4.h),
          CustomText(
            title: '${'ag_pending_approval'.tr}: $pending',
            fontSize: 12.sp,
            fontWeight: FontWeight.w500,
            textColor: Colors.white70,
          ),
          SizedBox(height: 16.h),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onWithdraw,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                  label: Text('ag_withdraw'.tr),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: primary,
                    elevation: 0,
                    padding: EdgeInsets.symmetric(vertical: 12.h),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12.r),
                    ),
                  ),
                ),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showAddUserSheet(context),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: Text('ag_add_member'.tr),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    padding: EdgeInsets.symmetric(vertical: 12.h),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12.r),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "This month / Last 3 months / All time / Custom" strip on the dashboard.
/// Loads its own figures for the chosen period; each half opens the matching
/// detail page for that same period.
class _PeriodStrip extends StatefulWidget {
  final void Function(AgentStatType type, AgentPeriod period) onOpen;

  const _PeriodStrip({required this.onOpen});

  @override
  State<_PeriodStrip> createState() => _PeriodStripState();
}

class _PeriodStripState extends State<_PeriodStrip> {
  final _repo = AgentAnalyticsRepository();
  AgentPeriod _period = AgentPeriod.month;
  AgentAnalytics? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _repo.fetch(_period);
      if (mounted) setState(() => _data = d);
    } catch (_) {
      // The strip stays quiet on errors; the dashboard shows its own.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    Widget cell(
      IconData icon,
      String value,
      String label,
      AgentStatType type,
    ) =>
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12.r),
            onTap: () => widget.onOpen(type, _period),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 4.h),
              child: Row(
                children: [
                  Icon(icon, size: 20.sp, color: appColors.primaryColor),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomText(
                          title: value,
                          fontSize: 14.sp,
                          fontWeight: FontWeight.w800,
                          textColor: appColors.titleTextColor,
                          maxLines: 1,
                          textOverflow: TextOverflow.ellipsis,
                        ),
                        CustomText(
                          title: label,
                          fontSize: 11.sp,
                          fontWeight: FontWeight.w500,
                          textColor: appColors.bodyTextSmallColor,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

    return Container(
      padding: EdgeInsets.fromLTRB(14.w, 10.h, 10.w, 10.h),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AgentPeriodPicker(
                value: _period,
                dense: true,
                onChanged: (p) {
                  setState(() => _period = p);
                  _load();
                },
              ),
              const Spacer(),
              if (_loading)
                SizedBox(
                  width: 14.r,
                  height: 14.r,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: appColors.primaryColor,
                  ),
                ),
            ],
          ),
          SizedBox(height: 10.h),
          Row(
            children: [
              cell(
                Icons.trending_up_rounded,
                formatEtb(_data?.periodEarned ?? 0),
                'ag_earned_this_month'.tr,
                AgentStatType.earned,
              ),
              SizedBox(width: 10.w),
              cell(
                Icons.person_add_rounded,
                '${_data?.periodMembers ?? 0}',
                'ag_new_members'.tr,
                AgentStatType.members,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
