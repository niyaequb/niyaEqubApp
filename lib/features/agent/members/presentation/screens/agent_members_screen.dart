import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_color.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/init/failures.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/core/service/snack_bar.dart';
import 'package:niya_equb/features/agent/members/state/agent_members_bloc.dart';
import 'package:niya_equb/features/agent/members/data/repository/agent_members_repository.dart';
import 'package:niya_equb/features/agent/members/state/agent_members_event.dart';
import 'package:niya_equb/features/agent/members/state/agent_members_state.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';
import 'package:url_launcher/url_launcher.dart';

class AgentMembersScreen extends StatelessWidget {
  static const String routeName = '/agent-members';

  const AgentMembersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          sl<AgentMembersBloc>()..add(AgentMembersLoadEvent()),
      child: const _AgentMembersView(),
    );
  }
}

class _AgentMembersView extends StatefulWidget {
  const _AgentMembersView();

  @override
  State<_AgentMembersView> createState() => _AgentMembersViewState();
}

class _AgentMembersViewState extends State<_AgentMembersView> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<AgentMember> _filter(List<AgentMember> all) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all
        .where(
          (m) =>
              (m.name ?? '').toLowerCase().contains(q) ||
              (m.phone ?? '').toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: appColors.scaffoldBackgroundColor,
      body: BlocConsumer<AgentMembersBloc, AgentMembersState>(
        listener: (ctx, state) {
          if (state is AgentMembersFailure) {
            showErrorSnackBar(context, state.failure.errorMessage);
          }
        },
        builder: (ctx, state) {
          final isLoading = state is AgentMembersLoading;
          final allMembers =
              state is AgentMembersSuccess ? state.members : null;
          final members =
              allMembers == null ? null : _filter(allMembers);
          final inEqub =
              (allMembers ?? const <AgentMember>[])
                  .where((m) => m.activeEqubs > 0)
                  .length;
          final failure = state is AgentMembersFailure ? state.failure : null;

          return CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                floating: true,
                title: CustomText(
                  title: 'members_referred'.tr,
                  fontSize: 18.sp,
                  fontWeight: FontWeight.w700,
                  textColor: Colors.white,
                ),
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              if (allMembers != null && allMembers.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 0),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _SummaryPill(
                                icon: Icons.people_rounded,
                                value: '${allMembers.length}',
                                label: 'ag_total_members'.tr,
                              ),
                            ),
                            SizedBox(width: 10.w),
                            Expanded(
                              child: _SummaryPill(
                                icon: Icons.savings_rounded,
                                value: '$inEqub',
                                label: 'ag_in_an_equb'.tr,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 12.h),
                        TextField(
                          controller: _searchCtrl,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            hintText: 'ag_search_members'.tr,
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () => setState(() {
                                      _searchCtrl.clear();
                                      _query = '';
                                    }),
                                  ),
                            filled: true,
                            fillColor: appColors.accentColor,
                            contentPadding: EdgeInsets.symmetric(
                              vertical: 12.h,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14.r),
                              borderSide: BorderSide(
                                color: appColors.borderColor!,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14.r),
                              borderSide: BorderSide(
                                color: appColors.borderColor!,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (isLoading)
                SliverFillRemaining(
                  child: Center(
                    child: CircularProgressIndicator(
                      color: appColors.primaryColor,
                    ),
                  ),
                )
              else if (failure != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(24.w, 24.h, 24.w, 24.h),
                    child: _ErrorMembersState(
                      failure: failure,
                      appColors: appColors,
                      isDark: isDark,
                      onRetry: () => context
                          .read<AgentMembersBloc>()
                          .add(AgentMembersLoadEvent()),
                    ),
                  ),
                )
              else if (members != null &&
                  members.isEmpty &&
                  (allMembers?.isNotEmpty ?? false))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32.w),
                    child: CustomText(
                      title: 'ag_no_search_results'.tr,
                      fontSize: 14.sp,
                      textColor: appColors.bodyTextSmallColor,
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else if (members == null || members.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(24.w),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.people_outline_rounded,
                            size: 56.sp,
                            color: appColors.bodyTextSmallColor
                                ?.withValues(alpha: 0.5),
                          ),
                          SizedBox(height: 16.h),
                          CustomText(
                            title: 'no_members_yet'.tr,
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w600,
                            textColor: appColors.titleTextColor,
                            textAlign: TextAlign.center,
                          ),
                          SizedBox(height: 8.h),
                          CustomText(
                            title: 'no_members_subtitle'.tr,
                            fontSize: 13.sp,
                            textColor: appColors.bodyTextSmallColor,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 24.h),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final member = members[index];
                        return Padding(
                          padding: EdgeInsets.only(bottom: 12.h),
                          child: _MemberCard(
                            member: member,
                            isDark: isDark,
                          ),
                        );
                      },
                      childCount: members.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SummaryPill extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;

  const _SummaryPill({
    required this.icon,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 10.h),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Row(
        children: [
          Icon(icon, color: appColors.primaryColor, size: 20.sp),
          SizedBox(width: 8.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: value,
                  fontSize: 16.sp,
                  fontWeight: FontWeight.w800,
                  textColor: appColors.titleTextColor,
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
    );
  }
}

class _ErrorMembersState extends StatelessWidget {
  final Failure failure;
  final AppColors appColors;
  final bool isDark;
  final VoidCallback onRetry;

  const _ErrorMembersState({
    required this.failure,
    required this.appColors,
    required this.isDark,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: 40.h, horizontal: 24.w),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(20.r),
        border: Border.all(color: appColors.borderColor!),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 20,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 72.r,
            width: 72.r,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: niya(context).danger.withValues(alpha: isDark ? 0.2 : 0.12),
            ),
            child: Icon(
              Icons.error_outline_rounded,
              size: 36.sp,
              color: niya(context).danger,
            ),
          ),
          SizedBox(height: 20.h),
          CustomText(
            title: 'could_not_load_members'.tr,
            fontSize: 17.sp,
            fontWeight: FontWeight.w800,
            textColor: appColors.titleTextColor,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: failure.errorMessage,
            fontSize: 13.sp,
            fontWeight: FontWeight.w500,
            textColor: appColors.bodyTextSmallColor,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: 8.h),
          CustomText(
            title: 'error_load_members_subtitle'.tr,
            fontSize: 12.sp,
            fontWeight: FontWeight.w400,
            textColor: appColors.bodyTextSmallColor?.withValues(alpha: 0.85),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: 28.h),
          RoundedButton(
            label: 'retry'.tr,
            height: 48.h,
            backgroundColor: appColors.buttonColor,
            foregroundColor: Colors.white,
            onPressed: onRetry,
            icon: Icon(Icons.refresh_rounded, size: 20.sp),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;

  const _Tag({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.h),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.sp,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

String _joined(String? iso) {
  final d = DateTime.tryParse(iso ?? '');
  if (d == null) return '';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final l = d.toLocal();
  return '${months[l.month - 1]} ${l.day}, ${l.year}';
}

Future<void> _call(BuildContext context, String phone) async {
  final uri = Uri(scheme: 'tel', path: phone);
  var ok = false;
  try {
    ok = await launchUrl(uri);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    showErrorSnackBar(context, phone);
  }
}

class _MemberCard extends StatelessWidget {
  final AgentMember member;
  final bool isDark;

  const _MemberCard({required this.member, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final name =
        member.name?.toString().trim().isNotEmpty == true
            ? member.name
            : '—';
    final phone =
        member.phone?.toString().trim().isNotEmpty == true
            ? member.phone
            : '—';
    final email =
        member.email?.toString().trim().isNotEmpty == true
            ? member.email
            : null;

    return Container(
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Row(
        children: [
          Container(
            height: 48.r,
            width: 48.r,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14.r),
              color: appColors.primaryColor!.withValues(
                alpha: isDark ? 0.18 : 0.12,
              ),
            ),
            child: Icon(
              Icons.person_rounded,
              color: appColors.primaryColor,
              size: 24.sp,
            ),
          ),
          SizedBox(width: 14.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: name ?? '—',
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: 4.h),
                CustomText(
                  title: phone ?? '—',
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w500,
                  textColor: appColors.bodyTextSmallColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
                if (email != null) ...[
                  SizedBox(height: 2.h),
                  CustomText(
                    title: email,
                    fontSize: 11.sp,
                    fontWeight: FontWeight.w500,
                    textColor: appColors.bodyTextSmallColor?.withValues(
                      alpha: 0.8,
                    ),
                    maxLines: 1,
                    textOverflow: TextOverflow.ellipsis,
                  ),
                ],
                SizedBox(height: 6.h),
                Wrap(
                  spacing: 6.w,
                  runSpacing: 4.h,
                  children: [
                    _Tag(
                      text: member.activeEqubs > 0
                          ? '${member.activeEqubs} ${'ag_active_equbs'.tr}'
                          : 'ag_not_in_equb'.tr,
                      color: member.activeEqubs > 0
                          ? niya(context).success
                          : niya(context).warning,
                    ),
                    if (_joined(member.registeredAt).isNotEmpty)
                      _Tag(
                        text: _joined(member.registeredAt),
                        color: appColors.bodyTextSmallColor ??
                            niya(context).inkSoft,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (member.phone?.trim().isNotEmpty == true)
            IconButton(
              tooltip: 'ag_call'.tr,
              onPressed: () => _call(context, member.phone!.trim()),
              icon: Icon(Icons.call_rounded, color: niya(context).success),
            ),
        ],
      ),
    );
  }
}
