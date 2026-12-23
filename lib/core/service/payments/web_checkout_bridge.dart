// Card payments on the phone: EthSwitch's checkout, inside the app.
//
// ============================================================================
// WHAT THIS IS
// ============================================================================
//
// The phone app cannot reach Dashen's SuperApp bridge (see payment_bridge.dart),
// so "Pay" on a phone used to mean "go and pay in the SuperApp". EthSwitch's
// National Payment Gateway lets the phone take the money itself: the server
// registers the order and returns a `checkout_url`, the member pays on
// EthSwitch's secure page (card, account / wallet, alias or QR), and the
// server confirms it with EthSwitch before anything is credited. The money
// lands in the same Dashen Bank account, with Dashen as EthSwitch's acquirer.
//
// ============================================================================
// HOW IT LOOKS AND BEHAVES
// ============================================================================
//
// On Android the page opens in the app's own payment screen
// (android/app/src/main/kotlin/com/niyaet/ekub/NiyaCheckout.kt): Niya's bar
// with "Secure payment" and the amount, a loading bar, EthSwitch's page
// underneath. Back goes back a page (from the card form to the choice of
// payment method), and only from the first page does it ask "Leave this
// payment?". When EthSwitch sends the member back, the screen shows
// "Confirming your payment" and closes itself; the Equb screen then says
// whether the bank took the payment.
//
// The page itself is EthSwitch's and cannot be redesigned: card numbers are
// typed on their certified page and never reach Niya. A phone layout of it is
// EthSwitch's to switch on (NPG_PAGE_VIEW on the server, see PAYMENTS.md).
//
// On iPhone, and on an Android build without the native screen, the page opens
// in url_launcher's in-app browser instead (an in-app Safari sheet on iPhone).
//
// While the page is open the server is also asked every few seconds how the
// contribution stands. That is the backstop: if the server learns the answer
// some other way, the page is closed for the member.
//
// ============================================================================
// WHY THE MINI APP IS UNTOUCHED
// ============================================================================
//
// The mini app (inside the Dashen SuperApp) is built from these same files. It
// never takes this path: [isWebCheckout] is false whenever kIsWeb is true, and
// the server never offers a card checkout to the mini app anyway. Nothing here
// needs a package the web build lacks: the native screen is reached over a
// MethodChannel, and url_launcher is in both builds.

import 'dart:async';

import 'package:dartz/dartz.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:niya_equb/core/init/failures.dart';
import 'package:niya_equb/core/service/payments/payment_bridge.dart';
import 'package:niya_equb/core/util/logger.dart';
import 'package:url_launcher/url_launcher.dart';

/// The `kind` the server sends for a hosted-checkout bank (EthSwitch NPG).
const String kWebCheckoutKind = 'web_checkout';

/// Whether this order is paid on a hosted checkout from the phone.
///
/// Always false on web, so the mini app never takes this path whatever it is
/// sent.
bool isWebCheckout(PaymentClientConfig? config) =>
    !kIsWeb && config?.kind == kWebCheckoutKind;

/// The `kind` the server sends for a USSD push bank (Hijra Bank): the server
/// asks the bank to send a PIN prompt to the member's phone, and the app only
/// waits for the answer.
const String kUssdPushKind = 'ussd_push';

/// Whether this order is approved on the member's phone by USSD prompt.
///
/// Always false on web, so the mini app never takes this path.
bool isUssdPush(PaymentClientConfig? config) =>
    !kIsWeb && config?.kind == kUssdPushKind;

/// The `kind` the server sends for a bill-reference bank (CBE Mobile Banking):
/// the server opens a 10-digit code, the member pays it from the bank's own
/// app (Pay for -> Niya), and the bank tells the server. The app only shows the
/// code and waits.
const String kBillReferenceKind = 'bill_reference';

/// Whether this order is paid by typing a code into the bank's app.
///
/// Always false on web, so the mini app never takes this path.
bool isBillReference(PaymentClientConfig? config) =>
    !kIsWeb && config?.kind == kBillReferenceKind;

/// How a card checkout ended, as far as the phone can tell.
enum CardCheckoutEnd {
  /// The payment was decided at EthSwitch, paid or declined. The Equb screen
  /// confirms it with the server and says which.
  decided,

  /// The member left the page, most likely without paying.
  closed,

  /// The page could not be opened at all.
  failed,
}

/// Everything the payment screen says, already translated.
class CardCheckoutTexts {
  final String title;
  final String subtitle;

  /// The amount being paid, ready to show ("ETB 315.00"). Empty for none.
  final String amount;
  final String confirming;
  final String leaveTitle;
  final String leaveBody;
  final String leave;
  final String stay;

  /// Read out for the bar's arrow, when it goes back a page.
  final String back;
  final String loadFailed;
  final String retry;

  const CardCheckoutTexts({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.confirming,
    required this.leaveTitle,
    required this.leaveBody,
    required this.leave,
    required this.stay,
    required this.back,
    required this.loadFailed,
    required this.retry,
  });

  /// Keyed exactly as CheckoutActivity.TEXT_KEYS reads them.
  Map<String, String> toMap() => <String, String>{
    'title': title,
    'subtitle': subtitle,
    'amount': amount,
    'confirming': confirming,
    'leaveTitle': leaveTitle,
    'leaveBody': leaveBody,
    'leave': leave,
    'stay': stay,
    'back': back,
    'loadFailed': loadFailed,
    'retry': retry,
  };
}

/// Opens EthSwitch's checkout and waits until the member is back.
class CardCheckoutFlow {
  CardCheckoutFlow._();

  static const MethodChannel _channel = MethodChannel(
    'com.niyaet.ekub/checkout',
  );

  /// How often to ask the server while the page is open. The server asks
  /// EthSwitch at most every 15 seconds per order, so asking more often would
  /// only re-read the same answer.
  static const Duration _pollEvery = Duration(seconds: 4);

  /// The longest a page is waited on. EthSwitch's own session ends well
  /// before this; the server goes on checking regardless.
  static const Duration _maxWait = Duration(minutes: 30);

  static bool _busy = false;

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Loads the page engine ahead of the first payment, so the checkout opens
  /// without the pause the first page of a session costs on a modest phone.
  /// Called as the payment confirmation opens. Android only. Never throws.
  static Future<void> warmUp() async {
    if (!_android) return;
    try {
      await _channel.invokeMethod<bool>('warmUp');
    } catch (_) {
      // A build without the native screen. The checkout falls back by itself.
    }
  }

  /// Shows the checkout for [orderPayload] and returns once the member is
  /// back in the app.
  ///
  /// [checkSettled] asks the server whether the order has been decided, so
  /// the page can be closed for the member if the server learns the answer
  /// some other way.
  static Future<CardCheckoutEnd> run({
    required Map<String, dynamic> orderPayload,
    required CardCheckoutTexts texts,
    required Color color,
    Future<bool> Function()? checkSettled,
  }) async {
    final url = Uri.tryParse(orderPayload['checkout_url']?.toString() ?? '');

    // Only ever an https page. Anything else in this field is a server fault,
    // and opening it would hand the member to an address nobody vetted.
    if (kIsWeb || url == null || url.scheme != 'https' || url.host.isEmpty) {
      logger('CardCheckout: the order carries no usable checkout_url');
      return CardCheckoutEnd.failed;
    }

    if (_busy) {
      logger('CardCheckout: a checkout is already open');
      return CardCheckoutEnd.failed;
    }
    _busy = true;

    final checkout = _CheckoutRun(checkSettled);

    try {
      final how = _android
          ? await checkout.openNative(
              url,
              returnUrl: orderPayload['return_url']?.toString() ?? '',
              color: color,
              texts: texts,
            )
          : await checkout.openInAppBrowser(url);

      logger(
        'CardCheckout: page ended ($how), server decided: ${checkout.decided}',
      );

      if (checkout.decided || how == 'returned' || how == 'decided') {
        return CardCheckoutEnd.decided;
      }
      if (how == 'failed') return CardCheckoutEnd.failed;
      return CardCheckoutEnd.closed;
    } catch (e) {
      logger('CardCheckout: $e');
      return CardCheckoutEnd.failed;
    } finally {
      checkout.stop();
      _busy = false;
    }
  }
}

/// One checkout, from opening the page to the member being back.
class _CheckoutRun {
  _CheckoutRun(this.checkSettled);

  final Future<bool> Function()? checkSettled;

  /// The server has the bank's answer.
  bool decided = false;

  bool _native = false;
  bool _asking = false;
  Timer? _poll;

  /// Ends the wait on an in-app browser page.
  final Completer<String> _ended = Completer<String>();

  /// The app's own payment screen (Android). Returns how it ended:
  /// "returned", "closed", "decided", or what the fallback returns.
  Future<String> openNative(
    Uri url, {
    required String returnUrl,
    required Color color,
    required CardCheckoutTexts texts,
  }) async {
    _native = true;
    _startPolling();

    try {
      final how = await CardCheckoutFlow._channel.invokeMethod<String>(
        'open',
        <String, Object?>{
          'url': url.toString(),
          'returnUrl': returnUrl,
          'color': color.toARGB32(),
          ...texts.toMap(),
        },
      );

      if (how == 'unavailable') {
        // No working WebView on this phone: the browser is the way left.
        logger('CardCheckout: no WebView on this phone, opening the browser');
        return await _switchToFallback(url, browser: true);
      }

      return how ?? 'closed';
    } on MissingPluginException {
      // A build without the native screen.
      return await _switchToFallback(url);
    } on PlatformException catch (e) {
      logger('CardCheckout: payment screen refused: ${e.code} ${e.message}');
      return await _switchToFallback(url);
    }
  }

  Future<String> _switchToFallback(Uri url, {bool browser = false}) {
    _native = false;
    stop();
    return openInAppBrowser(url, browser: browser);
  }

  /// url_launcher's in-app browser: an in-app Safari sheet on iPhone. The
  /// phone's browser when nothing in-app can show the page.
  Future<String> openInAppBrowser(Uri url, {bool browser = false}) async {
    _native = false;

    final watcher = _ReturnWatcher();
    WidgetsBinding.instance.addObserver(watcher);

    try {
      var opened = false;

      if (!browser) {
        try {
          opened = await launchUrl(
            url,
            mode: LaunchMode.inAppWebView,
            webViewConfiguration: const WebViewConfiguration(
              enableJavaScript: true,
              enableDomStorage: true,
            ),
          );
        } catch (e) {
          // On iPhone a page that fails to load is reported as an error while
          // the sheet still shows it.
          logger('CardCheckout: in-app browser failed: $e');
          await _closeInAppBrowser();
        }
      }

      if (!opened) {
        opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      }

      if (!opened) return 'failed';

      _startPolling();

      watcher.returned.then((_) {
        if (!_ended.isCompleted) _ended.complete('closed');
      });

      return await _ended.future.timeout(
        CardCheckoutFlow._maxWait,
        onTimeout: () => 'closed',
      );
    } finally {
      WidgetsBinding.instance.removeObserver(watcher);
    }
  }

  /// Asks the server every few seconds while the page is open, and closes the
  /// page as soon as the bank has answered.
  void _startPolling() {
    final check = checkSettled;
    if (check == null || _poll != null) return;

    _poll = Timer.periodic(CardCheckoutFlow._pollEvery, (_) async {
      if (decided || _asking || _ended.isCompleted) return;
      _asking = true;
      try {
        if (await check()) {
          decided = true;
          await _closePage();
        }
      } catch (e) {
        logger('CardCheckout: settlement check failed: $e');
      } finally {
        _asking = false;
      }
    });
  }

  Future<void> _closePage() async {
    if (_native) {
      try {
        await CardCheckoutFlow._channel.invokeMethod<bool>('close');
      } catch (e) {
        logger('CardCheckout: could not close the payment screen: $e');
      }
      return;
    }

    await _closeInAppBrowser();

    // An in-app sheet closed by the app does not always come back through the
    // app's lifecycle (iPhone), so the wait is ended here.
    if (!_ended.isCompleted) _ended.complete('decided');
  }

  static Future<void> _closeInAppBrowser() async {
    try {
      if (await supportsCloseForLaunchMode(LaunchMode.inAppWebView)) {
        await closeInAppWebView();
      }
    } catch (e) {
      logger('CardCheckout: could not close the in-app browser: $e');
    }
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
  }
}

/// Completes the first time the app is resumed AFTER it has actually left.
///
/// An in-app browser or the phone's browser is a screen of its own, so the
/// app is paused while it shows and resumed when the member closes it. The
/// "after it has left" part matters: opening the page fires `inactive` and
/// sometimes a quick `resumed` before the page is even on screen, and treating
/// that as a return would end the wait while the member is still paying.
class _ReturnWatcher with WidgetsBindingObserver {
  final Completer<void> _done = Completer<void>();
  bool _left = false;

  Future<void> get returned => _done.future;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _left = true;
    } else if (state == AppLifecycleState.resumed && _left && !_done.isCompleted) {
      _done.complete();
    }
  }
}

/// Whether the server offers this member a card checkout on the phone, and
/// through which bank.
///
/// Asked when the Equb screen opens ([prefetch]), so that Pay knows at once
/// and goes straight to the checkout. A "yes" is remembered for five minutes. A
/// "no" is remembered for a few seconds only, so a bank switched on at the
/// server, or a member who was briefly offline, gets the card checkout on the
/// next tap rather than minutes later.
class CardCheckout {
  CardCheckout._();

  static bool? _offered;
  static String? _slug;
  static DateTime? _expires;
  static Future<bool>? _asking;

  /// The cached answer, or null when there is none worth trusting.
  static bool? get offeredNow {
    final expires = _expires;
    if (expires == null || DateTime.now().isAfter(expires)) return null;
    return _offered;
  }

  /// The card checkout's gateway slug, while [offeredNow] is true. Passed with
  /// the payment, so the bank list is not fetched a second time on Pay.
  static String? get cardSlug => offeredNow == true ? _slug : null;

  /// Starts finding out, without waiting for the answer. Does nothing on web,
  /// or when the answer is already known.
  static void prefetch(
    Future<Either<Failure, List<PaymentClientConfig>>> Function() fetchProviders,
  ) {
    if (kIsWeb || offeredNow != null) return;
    unawaited(refresh(fetchProviders));
  }

  /// Asks the server. Never throws; always leaves an answer cached, so a caller
  /// that re-enters after this completes cannot loop. Callers arriving while a
  /// question is out share it.
  static Future<bool> refresh(
    Future<Either<Failure, List<PaymentClientConfig>>> Function() fetchProviders,
  ) {
    return _asking ??= _ask(fetchProviders).whenComplete(() => _asking = null);
  }

  static Future<bool> _ask(
    Future<Either<Failure, List<PaymentClientConfig>>> Function() fetchProviders,
  ) async {
    if (kIsWeb) {
      _remember(false, null, const Duration(minutes: 5));
      return false;
    }

    try {
      final result = await fetchProviders();
      final card = result.fold<PaymentClientConfig?>(
        (failure) {
          logger('CardCheckout: could not read the banks: ${failure.errorMessage}');
          return null;
        },
        (banks) {
          // What the server actually offered this phone. The first thing to
          // look at when Pay shows the Dashen sheet instead of the checkout.
          logger(
            'CardCheckout: server offered '
            '${banks.map((b) => '${b.slug}(${b.kind})').join(', ')}',
          );
          // Banks the phone can pay through by itself. For now only the card
          // checkout (EthSwitch) is live on the phone; USSD push (Hijra) is
          // still in testing and is not offered. The Dashen SuperApp is
          // offered beside it by the bank sheet (bank_picker.dart).
          final selfPay = banks
              .where(
                (bank) =>
                    bank.kind == kWebCheckoutKind &&
                    bank.slug.trim().isNotEmpty,
              )
              .toList(growable: false);

          if (selfPay.isEmpty) return null;
          if (selfPay.length == 1) return selfPay.first;

          // Several: offered, but with no slug, so Pay leaves the provider
          // unset and the bank picker asks the member which one.
          return const PaymentClientConfig(
            slug: '',
            name: '',
            kind: kWebCheckoutKind,
          );
        },
      );

      final offered = card != null;
      _remember(
        offered,
        card?.slug.trim(),
        offered ? const Duration(minutes: 5) : const Duration(seconds: 20),
      );
      return offered;
    } catch (e) {
      logger('CardCheckout.refresh: $e');
      _remember(false, null, const Duration(seconds: 20));
      return false;
    }
  }

  /// Record "no card checkout" for a short while, for a caller that gave up
  /// waiting on [refresh]. Returns false so it can be used as an onTimeout.
  static bool giveUp() {
    _remember(false, null, const Duration(seconds: 20));
    return false;
  }

  static void _remember(bool offered, String? slug, Duration ttl) {
    _offered = offered;
    _slug = slug;
    _expires = DateTime.now().add(ttl);
  }
}
