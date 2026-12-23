import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/core/service/snack_bar.dart';
import 'package:niya_equb/features/agent/dashboard/data/repository/agent_dashboard_repository.dart'
    show formatEtb;
import 'package:niya_equb/features/agent/payout/data/repository/agent_payout_repository.dart';
import 'package:niya_equb/features/agent/payout/presentation/screens/agent_bank_details_screen.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';

/// Withdrawal request: amount → review → confirm → receipt.
/// Pops with `true` when a request was submitted.
class AgentRequestPayoutScreen extends StatefulWidget {
  final double balance;
  final AgentBank bank;

  const AgentRequestPayoutScreen({
    super.key,
    required this.balance,
    required this.bank,
  });

  @override
  State<AgentRequestPayoutScreen> createState() => _AgentRequestPayoutScreenState();
}

class _AgentRequestPayoutScreenState extends State<AgentRequestPayoutScreen> {
  final _repo = sl<AgentPayoutRepository>();
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  late AgentBank _bank;
  bool _submitting = false;
  AgentPayment? _done;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    _bank = widget.bank;
    _amountCtrl.addListener(() => setState(() => _amountError = null));
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  double get _amount => double.tryParse(_amountCtrl.text.trim()) ?? 0;

  void _setFraction(double f) {
    final v = (widget.balance * f * 100).floorToDouble() / 100;
    _amountCtrl.text = v.toStringAsFixed(2);
    _amountCtrl.selection = TextSelection.collapsed(offset: _amountCtrl.text.length);
  }

  String? _validate() {
    final t = _amountCtrl.text.trim();
    if (t.isEmpty || _amount <= 0) return 'enter_amount'.tr;
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(t)) return 'ag_two_decimals'.tr;
    if (_amount > widget.balance + 0.0001) return 'amount_exceeds_balance'.tr;
    return null;
  }

  Future<void> _changeBank() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AgentBankDetailsScreen(initial: _bank)),
    );
    if (saved == true) {
      final result = await _repo.fetchBank();
      if (!mounted) return;
      result.fold((_) {}, (b) => setState(() => _bank = b));
    }
  }

  Future<void> _review() async {
    final error = _validate();
    if (error != null) {
      setState(() => _amountError = error);
      return;
    }
    FocusScope.of(context).unfocus();

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ConfirmSheet(
        amount: _amount,
        bank: _bank,
        note: _noteCtrl.text.trim(),
      ),
    );
    if (ok == true) _submit();
  }

  Future<void> _submit() async {
    setState(() => _submitting = true);
    final result = await _repo.requestPayment(_amount, note: _noteCtrl.text);
    if (!mounted) return;
    setState(() => _submitting = false);

    result.fold(
      (failure) => showErrorSnackBar(context, failure.errorMessage),
      (payment) => setState(
        () => _done = payment ??
            AgentPayment(
              amount: _amount,
              status: 'pending',
              bankName: _bank.bankName,
              accountNumber: _bank.accountNumber,
              accountHolderName: _bank.accountHolderName,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return PopScope(
      canPop: _done == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _done != null) Navigator.of(context).pop(true);
      },
      child: Scaffold(
        backgroundColor: appColors.scaffoldBackgroundColor,
        appBar: AppBar(
          title: Text(_done == null ? 'request_payout'.tr : 'ag_request_sent'.tr),
          automaticallyImplyLeading: _done == null,
        ),
        body: SafeArea(child: _done == null ? _form(context) : _receipt(context, _done!)),
      ),
    );
  }

  Widget _form(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);
    final primary = appColors.primaryColor ?? const Color(0xFF8E1B32);

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 24.h),
      children: [
        // Balance
        Container(
          padding: EdgeInsets.all(16.r),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18.r),
            gradient: LinearGradient(
              colors: [primary, Color.lerp(primary, Colors.black, 0.35)!],
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.account_balance_wallet_rounded, color: Colors.white70, size: 26.sp),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomText(
                      title: 'ag_available_balance'.tr,
                      fontSize: 12.sp,
                      textColor: Colors.white70,
                    ),
                    CustomText(
                      title: formatEtb(widget.balance),
                      fontSize: 22.sp,
                      fontWeight: FontWeight.w800,
                      textColor: Colors.white,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 20.h),

        // Amount
        CustomText(
          title: 'withdraw_amount'.tr,
          fontSize: 14.sp,
          fontWeight: FontWeight.w800,
          textColor: appColors.titleTextColor,
        ),
        SizedBox(height: 8.h),
        TextField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
          ],
          style: TextStyle(fontSize: 26.sp, fontWeight: FontWeight.w800),
          decoration: InputDecoration(
            prefixText: 'ETB ',
            hintText: '0.00',
            errorText: _amountError,
            filled: true,
            fillColor: appColors.accentColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14.r)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14.r),
              borderSide: BorderSide(color: appColors.borderColor!),
            ),
          ),
        ),
        SizedBox(height: 10.h),
        Wrap(
          spacing: 8.w,
          children: [
            for (final f in const [0.25, 0.5, 0.75])
              ActionChip(
                label: Text('${(f * 100).round()}%'),
                onPressed: widget.balance > 0 ? () => _setFraction(f) : null,
              ),
            ActionChip(
              label: Text('ag_all_balance'.tr),
              onPressed: widget.balance > 0 ? () => _setFraction(1) : null,
            ),
          ],
        ),
        SizedBox(height: 20.h),

        // Bank
        Row(
          children: [
            Expanded(
              child: CustomText(
                title: 'ag_pay_to'.tr,
                fontSize: 14.sp,
                fontWeight: FontWeight.w800,
                textColor: appColors.titleTextColor,
              ),
            ),
            TextButton.icon(
              onPressed: _changeBank,
              icon: const Icon(Icons.edit_rounded, size: 16),
              label: Text('ag_change'.tr),
            ),
          ],
        ),
        AgentBankCard(bank: _bank),
        SizedBox(height: 20.h),

        // Note
        CustomText(
          title: 'ag_note_optional'.tr,
          fontSize: 14.sp,
          fontWeight: FontWeight.w800,
          textColor: appColors.titleTextColor,
        ),
        SizedBox(height: 8.h),
        TextField(
          controller: _noteCtrl,
          maxLength: 200,
          maxLines: 2,
          decoration: InputDecoration(
            hintText: 'ag_note_hint'.tr,
            filled: true,
            fillColor: appColors.accentColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14.r)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14.r),
              borderSide: BorderSide(color: appColors.borderColor!),
            ),
          ),
        ),
        SizedBox(height: 8.h),

        // Summary
        Container(
          padding: EdgeInsets.all(14.r),
          decoration: BoxDecoration(
            color: appColors.accentColor,
            borderRadius: BorderRadius.circular(14.r),
            border: Border.all(color: appColors.borderColor!),
          ),
          child: Column(
            children: [
              _SummaryLine('ag_amount'.tr, formatEtb(_amount)),
              _SummaryLine('ag_fee'.tr, formatEtb(0)),
              const Divider(),
              _SummaryLine('ag_you_receive'.tr, formatEtb(_amount), bold: true),
            ],
          ),
        ),
        SizedBox(height: 10.h),
        Row(
          children: [
            Icon(Icons.schedule_rounded, size: 16.sp, color: skin.warning),
            SizedBox(width: 6.w),
            Expanded(
              child: CustomText(
                title: 'ag_processing_time'.tr,
                fontSize: 11.sp,
                textColor: appColors.bodyTextSmallColor,
              ),
            ),
          ],
        ),
        SizedBox(height: 22.h),
        RoundedButton(
          label: 'ag_review_request'.tr,
          height: 50.h,
          submitting: _submitting,
          backgroundColor: appColors.buttonColor,
          foregroundColor: Colors.white,
          onPressed: _submitting ? null : _review,
        ),
      ],
    );
  }

  Widget _receipt(BuildContext context, AgentPayment p) {
    final appColors = colors(context);
    final skin = niya(context);

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 32.h, 16.w, 24.h),
      children: [
        Center(
          child: Container(
            height: 84.r,
            width: 84.r,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: skin.success.withValues(alpha: 0.14),
            ),
            child: Icon(Icons.check_rounded, size: 48.sp, color: skin.success),
          ),
        ),
        SizedBox(height: 16.h),
        Center(
          child: CustomText(
            title: 'ag_request_sent'.tr,
            fontSize: 20.sp,
            fontWeight: FontWeight.w800,
            textColor: appColors.titleTextColor,
          ),
        ),
        SizedBox(height: 6.h),
        Center(
          child: CustomText(
            title: 'ag_request_sent_sub'.tr,
            fontSize: 13.sp,
            textColor: appColors.bodyTextSmallColor,
            textAlign: TextAlign.center,
          ),
        ),
        SizedBox(height: 24.h),
        Container(
          padding: EdgeInsets.all(16.r),
          decoration: BoxDecoration(
            color: appColors.accentColor,
            borderRadius: BorderRadius.circular(16.r),
            border: Border.all(color: appColors.borderColor!),
          ),
          child: Column(
            children: [
              if (p.reference != null)
                _SummaryLine('ag_reference'.tr, p.reference!, bold: true, copy: true),
              _SummaryLine('ag_amount'.tr, formatEtb(p.amount ?? 0)),
              _SummaryLine('ag_bank_name'.tr, p.bankName ?? '—'),
              _SummaryLine('ag_account_number'.tr, p.accountNumber ?? '—'),
              _SummaryLine('ag_account_holder'.tr, p.accountHolderName ?? '—'),
              _SummaryLine('ag_status'.tr, 'ag_status_pending'.tr),
            ],
          ),
        ),
        SizedBox(height: 28.h),
        RoundedButton(
          label: 'ag_done'.tr,
          height: 50.h,
          backgroundColor: appColors.buttonColor,
          foregroundColor: Colors.white,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

/// The saved bank account, shown as a card.
class AgentBankCard extends StatelessWidget {
  final AgentBank bank;
  final VoidCallback? onEdit;

  const AgentBankCard({super.key, required this.bank, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final mobile = (bank.bankName ?? '').toLowerCase().contains('birr') ||
        (bank.bankName ?? '').toLowerCase().contains('pesa');

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: appColors.accentColor,
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: appColors.borderColor!),
      ),
      child: Row(
        children: [
          Container(
            height: 44.r,
            width: 44.r,
            decoration: BoxDecoration(
              color: appColors.primaryColor!.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12.r),
            ),
            child: Icon(
              mobile ? Icons.phone_android_rounded : Icons.account_balance_rounded,
              color: appColors.primaryColor,
            ),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomText(
                  title: bank.bankName ?? '—',
                  fontSize: 14.sp,
                  fontWeight: FontWeight.w700,
                  textColor: appColors.titleTextColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: 2.h),
                CustomText(
                  title: '${bank.maskedAccount} · ${bank.accountHolderName ?? ''}',
                  fontSize: 12.sp,
                  textColor: appColors.bodyTextSmallColor,
                  maxLines: 1,
                  textOverflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (onEdit != null)
            IconButton(
              tooltip: 'ag_change'.tr,
              onPressed: onEdit,
              icon: Icon(Icons.edit_rounded, color: appColors.primaryColor),
            ),
        ],
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final bool copy;

  const _SummaryLine(this.label, this.value, {this.bold = false, this.copy = false});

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
              textColor: appColors.bodyTextSmallColor,
            ),
          ),
          Flexible(
            child: CustomText(
              title: value,
              fontSize: 13.sp,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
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
                child: Icon(Icons.copy_rounded, size: 16.sp, color: appColors.primaryColor),
              ),
            ),
        ],
      ),
    );
  }
}

class _ConfirmSheet extends StatelessWidget {
  final double amount;
  final AgentBank bank;
  final String note;

  const _ConfirmSheet({required this.amount, required this.bank, required this.note});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Container(
      padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 20.h),
      decoration: BoxDecoration(
        color: appColors.scaffoldBackgroundColor,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22.r)),
      ),
      child: SafeArea(
        top: false,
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
            CustomText(
              title: 'ag_confirm_withdrawal'.tr,
              fontSize: 17.sp,
              fontWeight: FontWeight.w800,
              textColor: appColors.titleTextColor,
            ),
            SizedBox(height: 16.h),
            Center(
              child: CustomText(
                title: formatEtb(amount),
                fontSize: 30.sp,
                fontWeight: FontWeight.w800,
                textColor: appColors.titleTextColor,
              ),
            ),
            SizedBox(height: 16.h),
            AgentBankCard(bank: bank),
            if (note.isNotEmpty) ...[
              SizedBox(height: 10.h),
              CustomText(
                title: '“$note”',
                fontSize: 12.sp,
                textColor: appColors.bodyTextSmallColor,
              ),
            ],
            SizedBox(height: 20.h),
            RoundedButton(
              label: 'ag_confirm_and_send'.tr,
              height: 50.h,
              backgroundColor: appColors.buttonColor,
              foregroundColor: Colors.white,
              onPressed: () => Navigator.pop(context, true),
            ),
            SizedBox(height: 6.h),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('cancel'.tr),
            ),
          ],
        ),
      ),
    );
  }
}
