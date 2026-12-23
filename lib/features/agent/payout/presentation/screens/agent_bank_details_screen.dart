import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/init/injections.dart';
import 'package:niya_equb/core/service/snack_bar.dart';
import 'package:niya_equb/features/agent/payout/data/repository/agent_payout_repository.dart';
import 'package:niya_equb/shared/presentation/widgets/niya_style.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';
import 'package:niya_equb/shared/widgets/rounded_button.dart';

/// Banks and mobile wallets an agent can be paid to.
const List<String> kEthiopianPayoutBanks = [
  'Commercial Bank of Ethiopia (CBE)',
  'Dashen Bank',
  'Awash Bank',
  'Bank of Abyssinia',
  'Wegagen Bank',
  'Hibret Bank',
  'Nib International Bank',
  'Cooperative Bank of Oromia',
  'Oromia Bank',
  'Lion International Bank',
  'Zemen Bank',
  'Bunna Bank',
  'Berhan Bank',
  'Abay Bank',
  'Addis International Bank',
  'Enat Bank',
  'Global Bank Ethiopia',
  'Amhara Bank',
  'Hijra Bank',
  'ZamZam Bank',
  'Siinqee Bank',
  'Ahadu Bank',
  'Tsehay Bank',
  'Gadaa Bank',
  'Shabelle Bank',
  'Development Bank of Ethiopia',
  'telebirr',
  'CBE Birr',
  'M-PESA Ethiopia',
];

/// Add or edit the bank account the agent's withdrawals are paid into.
/// Pops with `true` when saved.
class AgentBankDetailsScreen extends StatefulWidget {
  final AgentBank? initial;

  const AgentBankDetailsScreen({super.key, this.initial});

  @override
  State<AgentBankDetailsScreen> createState() => _AgentBankDetailsScreenState();
}

class _AgentBankDetailsScreenState extends State<AgentBankDetailsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _repo = sl<AgentPayoutRepository>();
  final _accountCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _holderCtrl = TextEditingController();
  final _otherBankCtrl = TextEditingController();

  String? _bank;
  bool _otherBank = false;
  bool _saving = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _fill(widget.initial!);
    } else {
      _loadSaved();
    }
  }

  void _fill(AgentBank b) {
    final name = b.bankName?.trim() ?? '';
    if (name.isNotEmpty) {
      if (kEthiopianPayoutBanks.contains(name)) {
        _bank = name;
      } else {
        _otherBank = true;
        _bank = 'other';
        _otherBankCtrl.text = name;
      }
    }
    _accountCtrl.text = b.accountNumber ?? '';
    _confirmCtrl.text = b.accountNumber ?? '';
    _holderCtrl.text = b.accountHolderName ?? '';
  }

  Future<void> _loadSaved() async {
    setState(() => _loading = true);
    final result = await _repo.fetchBank();
    if (!mounted) return;
    result.fold((_) {}, (b) => _fill(b));
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _accountCtrl.dispose();
    _confirmCtrl.dispose();
    _holderCtrl.dispose();
    _otherBankCtrl.dispose();
    super.dispose();
  }

  String get _bankName =>
      _otherBank ? _otherBankCtrl.text.trim() : (_bank ?? '');

  Future<void> _pickBank() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _BankPickerSheet(),
    );
    if (picked == null) return;
    setState(() {
      _otherBank = picked == 'other';
      _bank = picked;
    });
  }

  Future<void> _save() async {
    if (_bankName.isEmpty) {
      showErrorSnackBar(context, 'ag_bank_required'.tr);
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    setState(() => _saving = true);
    final result = await _repo.saveBank(
      AgentBank(
        bankName: _bankName,
        accountNumber: _accountCtrl.text,
        accountHolderName: _holderCtrl.text,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);

    result.fold(
      (failure) => showErrorSnackBar(context, failure.errorMessage),
      (_) {
        showSuccessSnackBar(context, 'ag_bank_saved'.tr);
        Navigator.pop(context, true);
      },
    );
  }

  InputDecoration _decoration(String label, IconData icon, {String? hint}) {
    final appColors = colors(context);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: appColors.primaryColor),
      filled: true,
      fillColor: appColors.accentColor,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14.r)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14.r),
        borderSide: BorderSide(color: appColors.borderColor!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final skin = niya(context);

    return Scaffold(
      backgroundColor: appColors.scaffoldBackgroundColor,
      appBar: AppBar(title: Text('ag_bank_account'.tr)),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: appColors.primaryColor))
          : SafeArea(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 24.h),
                  children: [
                    Container(
                      padding: EdgeInsets.all(14.r),
                      decoration: BoxDecoration(
                        color: skin.success.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14.r),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.verified_user_rounded, color: skin.success),
                          SizedBox(width: 10.w),
                          Expanded(
                            child: CustomText(
                              title: 'ag_bank_intro'.tr,
                              fontSize: 12.sp,
                              fontWeight: FontWeight.w500,
                              textColor: appColors.titleTextColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: 20.h),

                    // Bank
                    InkWell(
                      onTap: _pickBank,
                      borderRadius: BorderRadius.circular(14.r),
                      child: InputDecorator(
                        decoration: _decoration(
                          'ag_bank_name'.tr,
                          Icons.account_balance_rounded,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _otherBank
                                    ? 'ag_other_bank'.tr
                                    : (_bank ?? 'ag_choose_bank'.tr),
                                style: TextStyle(
                                  fontSize: 14.sp,
                                  color: _bank == null
                                      ? appColors.bodyTextSmallColor
                                      : appColors.titleTextColor,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: appColors.bodyTextSmallColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_otherBank) ...[
                      SizedBox(height: 14.h),
                      TextFormField(
                        controller: _otherBankCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: _decoration(
                          'ag_other_bank_name'.tr,
                          Icons.edit_rounded,
                        ),
                        validator: (v) => (v == null || v.trim().length < 2)
                            ? 'ag_bank_required'.tr
                            : null,
                      ),
                    ],
                    SizedBox(height: 14.h),

                    // Account number
                    TextFormField(
                      controller: _accountCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(30),
                      ],
                      decoration: _decoration(
                        'ag_account_number'.tr,
                        Icons.numbers_rounded,
                        hint: '1000123456789',
                      ),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.length < 5) return 'ag_account_invalid'.tr;
                        return null;
                      },
                    ),
                    SizedBox(height: 14.h),
                    TextFormField(
                      controller: _confirmCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(30),
                      ],
                      decoration: _decoration(
                        'ag_confirm_account'.tr,
                        Icons.done_all_rounded,
                      ),
                      validator: (v) => (v ?? '').trim() != _accountCtrl.text.trim()
                          ? 'ag_account_mismatch'.tr
                          : null,
                    ),
                    SizedBox(height: 14.h),

                    // Holder
                    TextFormField(
                      controller: _holderCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: _decoration(
                        'ag_account_holder'.tr,
                        Icons.person_rounded,
                        hint: 'ag_account_holder_hint'.tr,
                      ),
                      validator: (v) => (v == null || v.trim().length < 3)
                          ? 'ag_holder_required'.tr
                          : null,
                    ),
                    SizedBox(height: 28.h),
                    RoundedButton(
                      label: 'ag_save_bank'.tr,
                      height: 50.h,
                      submitting: _saving,
                      backgroundColor: appColors.buttonColor,
                      foregroundColor: Colors.white,
                      onPressed: _saving ? null : _save,
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _BankPickerSheet extends StatefulWidget {
  const _BankPickerSheet();

  @override
  State<_BankPickerSheet> createState() => _BankPickerSheetState();
}

class _BankPickerSheetState extends State<_BankPickerSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final banks = kEthiopianPayoutBanks
        .where((b) => b.toLowerCase().contains(_q.toLowerCase()))
        .toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 8.h),
      decoration: BoxDecoration(
        color: appColors.scaffoldBackgroundColor,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22.r)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 44.w,
              height: 5.h,
              decoration: BoxDecoration(
                color: Colors.black12,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            SizedBox(height: 14.h),
            CustomText(
              title: 'ag_choose_bank'.tr,
              fontSize: 16.sp,
              fontWeight: FontWeight.w800,
              textColor: appColors.titleTextColor,
            ),
            SizedBox(height: 12.h),
            TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                hintText: 'ag_search_bank'.tr,
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: appColors.accentColor,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14.r),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            SizedBox(height: 8.h),
            Expanded(
              child: ListView(
                children: [
                  ...banks.map(
                    (b) => ListTile(
                      leading: Icon(
                        b == 'telebirr' || b.contains('Birr') || b.contains('PESA')
                            ? Icons.phone_android_rounded
                            : Icons.account_balance_rounded,
                        color: appColors.primaryColor,
                      ),
                      title: Text(b),
                      onTap: () => Navigator.pop(context, b),
                    ),
                  ),
                  ListTile(
                    leading: Icon(Icons.more_horiz_rounded, color: appColors.primaryColor),
                    title: Text('ag_other_bank'.tr),
                    onTap: () => Navigator.pop(context, 'other'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
