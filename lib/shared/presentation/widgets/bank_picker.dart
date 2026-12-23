// Choosing how to pay.
//
// Niya collects through several banks, and which ones are live is decided by
// the server, not by this build — so the list is passed in. On the phone app
// two options are offered for now:
//
//   1. EthSwitch      the card / account / wallet checkout, paid inside this
//                     app (kind `web_checkout`, from the server)
//   2. Dashen Bank    opens the Dashen SuperApp, where Niya runs as a mini
//      SuperApp       app and the member pays there (a local option)
//
//   3. CBE Mobile     a 10-digit code the member pays from the CBE app
//      Banking        (kind `bill_reference`, from the server)
//
//   4. YagoutPay      Telebirr, CBE Birr, Awash and more on YagoutPay's page,
//                     paid inside this app exactly like EthSwitch (kind
//                     `web_checkout`, slug `yagoutpay`, from the server)
//
// Other banks the server may list for the phone (Hijra's USSD push, for one)
// are still in testing and are not shown on the phone yet; see
// [phoneLiveBanks].
//
// It is a bottom sheet rather than a dialog on purpose: it appears while the
// payment confirmation dialog is still open behind it, and a second dialog
// stacked on the first reads as an error state. A sheet reads as one more step.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:niya_equb/core/config/app_theme.dart';
import 'package:niya_equb/core/service/payments/payment_bridge.dart';
import 'package:niya_equb/shared/widgets/custom_text.dart';

/// Slug of the local "open the Dashen SuperApp" option. Never sent to the
/// server: picking it opens the SuperApp instead of creating an order.
const String kDashenSuperAppSlug = 'dashen_superapp';

/// The `kind` of the local Dashen SuperApp option.
const String kSuperAppLaunchKind = 'superapp_launch';

/// The option that opens the Dashen SuperApp.
const PaymentClientConfig dashenSuperAppOption = PaymentClientConfig(
  slug: kDashenSuperAppSlug,
  name: 'Dashen Bank SuperApp',
  kind: kSuperAppLaunchKind,
);

/// Whether [bank] is the local Dashen SuperApp option.
bool isDashenSuperAppOption(PaymentClientConfig? bank) =>
    bank?.slug == kDashenSuperAppSlug;

/// Slug of YagoutPay, a hosted checkout (kind `web_checkout`) like EthSwitch.
/// It pays through the same in-app payment screen; only its look differs.
const String kYagoutPaySlug = 'yagoutpay';

/// Whether [bank] is YagoutPay.
bool isYagoutPay(PaymentClientConfig? bank) => bank?.slug == kYagoutPaySlug;

/// Banks the phone app offers right now: the EthSwitch checkout and CBE Mobile
/// Banking (a code paid from the CBE app). The rest are still in testing. The
/// mini app (web) is never filtered. Whether CBE appears is still the server's
/// call: it is listed only while CBE_SHOW_IN_APPS=true.
List<PaymentClientConfig> phoneLiveBanks(List<PaymentClientConfig> banks) {
  if (kIsWeb) return banks;
  const live = {'web_checkout', 'bill_reference'};
  return banks
      .where((b) => live.contains(b.kind) && b.slug.trim().isNotEmpty)
      .toList(growable: false);
}

/// Ask the member how to pay.
///
/// Returns null if they dismiss it, which callers must treat as "changed their
/// mind" and not as a failure — nothing has been charged.
///
/// With [offerDashenSuperApp] the Dashen SuperApp option is listed below the
/// banks and the sheet is always shown, even for a single bank. Without it, a
/// single bank resolves immediately as before.
Future<PaymentClientConfig?> pickPaymentBank(
  BuildContext context,
  List<PaymentClientConfig> banks, {
  bool offerDashenSuperApp = false,
}) async {
  // The order the member sees, top to bottom. Change it HERE:
  //   1. YagoutPay            (slug yagoutpay, kind web_checkout)
  //   2. CBE Mobile Banking   (kind bill_reference)
  //   3. Dashen Bank SuperApp (the local option)
  //   4. EthSwitch Card       (any other web_checkout)
  //   5. anything else the server lists, in the server's order
  bool isCbe(PaymentClientConfig b) =>
      b.kind == 'bill_reference' || b.slug == 'cbe';
  bool isCard(PaymentClientConfig b) =>
      b.kind == 'web_checkout' && !isYagoutPay(b);

  final options = [
    ...banks.where(isYagoutPay),
    ...banks.where(isCbe),
    if (offerDashenSuperApp) dashenSuperAppOption,
    ...banks.where(isCard),
    ...banks.where((b) => !isYagoutPay(b) && !isCbe(b) && !isCard(b)),
  ];

  if (options.isEmpty) return null;
  if (options.length == 1 && !offerDashenSuperApp) return options.first;

  return showModalBottomSheet<PaymentClientConfig>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _BankSheet(banks: options),
  );
}

/// [key] translated, or [english] while a language file does not have it.
String _tr(String key, String english) {
  final value = key.tr;
  return value == key ? english : value;
}

/// How one option is presented: its logo, colours and the line under its name.
class _BankLook {
  final String logoAsset;
  final String monogram;
  final List<Color> gradient;
  final String subtitle;
  final IconData badgeIcon;

  const _BankLook({
    required this.logoAsset,
    required this.monogram,
    required this.gradient,
    required this.subtitle,
    required this.badgeIcon,
  });

  static _BankLook of(PaymentClientConfig bank) {
    if (isDashenSuperAppOption(bank) || bank.slug == 'dashen') {
      return _BankLook(
        logoAsset: 'assets/images/banks/dashen.png',
        monogram: 'D',
        gradient: const [Color(0xFF14306B), Color(0xFF2A4F9E)],
        subtitle: _tr(
          'payment_dashen_superapp_hint',
          'Open the Dashen SuperApp and pay there',
        ),
        badgeIcon: Icons.open_in_new_rounded,
      );
    }
    // YagoutPay is a web_checkout too, so it must be matched before the
    // EthSwitch look below, which every other web_checkout gets.
    if (isYagoutPay(bank)) {
      return _BankLook(
        logoAsset: 'assets/images/banks/yagoutpay.png',
        monogram: 'YP',
        gradient: const [Color(0xFF0B2A6F), Color(0xFFB0001E)],
        subtitle: _tr(
          'payment_yagoutpay_hint',
          'Telebirr, CBE Birr, Awash and more — secure checkout',
        ),
        badgeIcon: Icons.lock_rounded,
      );
    }
    if (bank.kind == 'web_checkout') {
      return _BankLook(
        logoAsset: 'assets/images/banks/ethswitch.png',
        monogram: 'ES',
        gradient: const [Color(0xFF00695C), Color(0xFF26A69A)],
        subtitle: _tr(
          'payment_ethswitch_hint',
          'Card, bank account, wallet or QR — secure checkout',
        ),
        badgeIcon: Icons.lock_rounded,
      );
    }
    if (bank.kind == 'bill_reference' || bank.slug == 'cbe') {
      return _BankLook(
        logoAsset: 'assets/images/banks/cbe.png',
        monogram: 'CBE',
        gradient: const [Color(0xFF5B2C83), Color(0xFF8A4FBF)],
        subtitle: _tr(
          'payment_cbe_hint',
          'Get a code and pay it in the CBE Mobile Banking app',
        ),
        badgeIcon: Icons.pin_rounded,
      );
    }
    final name = bank.name.trim();
    return _BankLook(
      logoAsset: 'assets/images/banks/${bank.slug}.png',
      monogram: name.isEmpty ? '?' : name.characters.first.toUpperCase(),
      gradient: const [Color(0xFF8C1C35), Color(0xFFC2284F)],
      subtitle: _tr('payment_bank_generic_hint', 'Pay through this bank'),
      badgeIcon: Icons.account_balance_rounded,
    );
  }
}

class _BankSheet extends StatelessWidget {
  final List<PaymentClientConfig> banks;

  const _BankSheet({required this.banks});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);

    return Container(
      decoration: BoxDecoration(
        color: appColors.scaffoldBackgroundColor,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.r)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 16.h),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Grab handle.
              Center(
                child: Container(
                  width: 44.w,
                  height: 5.h,
                  margin: EdgeInsets.only(bottom: 18.h),
                  decoration: BoxDecoration(
                    color: appColors.titleTextColor?.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),

              Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(8.r),
                    decoration: BoxDecoration(
                      color: (appColors.primaryColor ?? Colors.amber)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10.r),
                    ),
                    child: Icon(
                      Icons.account_balance_wallet_rounded,
                      size: 20.sp,
                      color: appColors.primaryColor,
                    ),
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                    child: CustomText(
                      title: 'payment_choose_bank'.tr,
                      fontSize: 18.sp,
                      fontWeight: FontWeight.w800,
                      textColor: appColors.titleTextColor,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 8.h),
              CustomText(
                title: 'payment_choose_bank_hint'.tr,
                fontSize: 12.5.sp,
                maxLines: 3,
                fontWeight: FontWeight.w500,
                textColor: appColors.titleTextColor?.withValues(alpha: 0.65),
              ),
              SizedBox(height: 18.h),

              // A plain list, not a grid: bank names vary a lot in length
              // across English, Amharic and Oromo.
              ...banks.map(
                (bank) => Padding(
                  padding: EdgeInsets.only(bottom: 12.h),
                  child: _BankTile(
                    bank: bank,
                    onTap: () => Navigator.of(context).pop(bank),
                  ),
                ),
              ),

              Padding(
                padding: EdgeInsets.only(top: 2.h, bottom: 4.h),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.verified_user_rounded,
                      size: 14.sp,
                      color: appColors.titleTextColor?.withValues(alpha: 0.45),
                    ),
                    SizedBox(width: 6.w),
                    Flexible(
                      child: CustomText(
                        title: _tr(
                          'payment_more_banks_soon',
                          'Secure payment · More banks coming soon',
                        ),
                        fontSize: 11.5.sp,
                        fontWeight: FontWeight.w500,
                        textColor:
                            appColors.titleTextColor?.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),

              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('cancel'.tr),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BankTile extends StatelessWidget {
  final PaymentClientConfig bank;
  final VoidCallback onTap;

  const _BankTile({required this.bank, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final appColors = colors(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final look = _BankLook.of(bank);
    // The server sends bank names in English; the ones offered on the phone
    // are named in the member's language here, falling back to the server's.
    final name = isDashenSuperAppOption(bank)
        ? _tr('payment_dashen_superapp', 'Dashen Bank SuperApp')
        : isYagoutPay(bank)
        ? _tr('payment_yagoutpay_name', bank.name)
        : bank.kind == 'web_checkout'
        ? _tr('payment_ethswitch_name', bank.name)
        : bank.kind == 'bill_reference' || bank.slug == 'cbe'
        ? _tr('payment_cbe_name', bank.name)
        : bank.name;

    return Material(
      color: appColors.accentColor ??
          (isDark ? const Color(0xFF1E1A1C) : Colors.white),
      borderRadius: BorderRadius.circular(18.r),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18.r),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 14.h),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18.r),
            border: Border.all(
              color: (appColors.borderColor ?? Colors.grey)
                  .withValues(alpha: isDark ? 0.35 : 0.6),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              _BankLogo(look: look),
              SizedBox(width: 14.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CustomText(
                      title: name,
                      fontSize: 15.sp,
                      maxLines: 2,
                      fontWeight: FontWeight.w800,
                      textColor: appColors.titleTextColor,
                    ),
                    SizedBox(height: 3.h),
                    Row(
                      children: [
                        Icon(
                          look.badgeIcon,
                          size: 12.sp,
                          color:
                              appColors.titleTextColor?.withValues(alpha: 0.5),
                        ),
                        SizedBox(width: 4.w),
                        Expanded(
                          child: CustomText(
                            title: look.subtitle,
                            fontSize: 11.5.sp,
                            maxLines: 2,
                            fontWeight: FontWeight.w500,
                            textColor: appColors.titleTextColor
                                ?.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(width: 8.w),
              Container(
                width: 30.r,
                height: 30.r,
                decoration: BoxDecoration(
                  color: look.gradient.first.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 20.sp,
                  color: isDark ? Colors.white70 : look.gradient.first,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bank's logo, from assets/images/banks/<name>.png when the file is
/// there, otherwise a monogram in the bank's colours — so the sheet looks
/// finished before the logo files are added, and picks them up when they are.
class _BankLogo extends StatelessWidget {
  final _BankLook look;

  const _BankLogo({required this.look});

  @override
  Widget build(BuildContext context) {
    final size = 48.r;

    final monogram = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: look.gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14.r),
      ),
      alignment: Alignment.center,
      child: Text(
        look.monogram,
        style: TextStyle(
          color: Colors.white,
          fontSize: look.monogram.length > 1 ? 16.sp : 20.sp,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(14.r),
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        child: Image.asset(
          look.logoAsset,
          width: size,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => monogram,
        ),
      ),
    );
  }
}
