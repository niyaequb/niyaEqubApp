package com.niyaet.ekub

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Card payments: EthSwitch's checkout page, inside the app's own payment
 * screen.
 *
 * WHY A SCREEN OF OUR OWN
 *
 * The page is EthSwitch's and cannot be changed: card numbers are typed on
 * their certified page and never reach Niya. Everything AROUND it is ours, and
 * this is what makes the payment feel like part of the app rather than a
 * website: Niya's bar with a close button and "Secure payment", a loading bar
 * while EthSwitch's page comes in, a question before the member walks away,
 * and the page closing itself the moment EthSwitch sends the member back.
 *
 * Back works the way a member expects: from the card form it returns to the
 * choice of payment method, and only from that first page does it ask
 * "Leave this payment?". The bar's arrow does the same.
 *
 * EthSwitch's first page, the choice of payment method, is drawn for a
 * computer screen: a card a third as wide as the window. On a phone that is a
 * sliver. [FIT_CARD] widens that card to the phone's width. It only resizes
 * the one box, and only on a page with nothing to type in, so it never runs
 * where card details are entered. EthSwitch's phone layout (NPG_PAGE_VIEW on
 * the server) makes it unnecessary, and it then finds nothing to do.
 *
 * Returning is spotted here, from the address the page goes to, so nothing has
 * to poll for it: the instant EthSwitch redirects to our return page (whose
 * server answers only after it has asked EthSwitch how the payment went), the
 * screen shows "Confirming your payment" and closes, and the app reports the
 * result. The app still asks the server every few seconds as a backstop, and
 * calls "close" if the server learns the answer some other way.
 *
 * WHY NATIVE, AND NOT webview_flutter
 *
 * The mini app (inside the Dashen SuperApp) is built from the same Dart files
 * and has no webview_flutter, so a Dart screen built on it would stop the mini
 * app compiling at its next sync. A screen here touches no Dart package at all:
 * the Dart side only talks over a MethodChannel, which every build has.
 *
 * The channel, for lib/core/service/payments/web_checkout_bridge.dart:
 *
 *     open(url, returnUrl, color, title, subtitle, amount, confirming,
 *          leaveTitle, leaveBody, leave, stay, back, loadFailed, retry)
 *         -> "returned" | "closed" | "decided" | "replaced" | "unavailable",
 *            once the screen has gone
 *     close() -> true when a screen was open
 *     warmUp() -> loads the WebView engine ahead of the page, when the main
 *         thread is idle
 */
object NiyaCheckout {

    private const val CHANNEL = "com.niyaet.ekub/checkout"

    /** Lets the payment confirmation finish appearing before the warm-up. */
    private const val WARM_UP_DELAY_MS = 400L

    /** The Dart call waiting for the open checkout to end. */
    private var pending: MethodChannel.Result? = null

    /** Which checkout [pending] is waiting for. */
    private var pendingId = 0L

    private var nextId = 0L
    private var warmed = false

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> open(activity, call, result)

                "close" -> result.success(
                    CheckoutActivity.closeIfOpen(CheckoutActivity.REASON_DECIDED),
                )

                "warmUp" -> {
                    warmUp(activity)
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun open(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url").orEmpty()
        if (!url.startsWith("https://")) {
            result.error("bad_url", "Only an https page can be opened here.", null)
            return
        }

        // One checkout at a time. One still open is closed, and the call
        // waiting on it is answered now rather than left hanging.
        CheckoutActivity.closeIfOpen(CheckoutActivity.REASON_REPLACED)
        answer(pendingId, CheckoutActivity.REASON_REPLACED)

        val id = ++nextId
        pending = result
        pendingId = id

        val color = call.argument<Number>("color")?.toLong()?.toInt()
            ?: CheckoutActivity.DEFAULT_COLOR

        val intent = Intent(activity, CheckoutActivity::class.java)
            .putExtra(CheckoutActivity.EXTRA_ID, id)
            .putExtra(CheckoutActivity.EXTRA_URL, url)
            .putExtra(CheckoutActivity.EXTRA_RETURN_URL, call.argument<String>("returnUrl").orEmpty())
            .putExtra(CheckoutActivity.EXTRA_COLOR, color)

        for (key in CheckoutActivity.TEXT_KEYS) {
            intent.putExtra(key, call.argument<String>(key).orEmpty())
        }

        try {
            activity.startActivity(intent)
        } catch (e: Exception) {
            answer(id, CheckoutActivity.REASON_UNAVAILABLE)
        }
    }

    /**
     * Answers the Dart call waiting on checkout [id], once. Anything later for
     * the same checkout, or for one that was replaced, is dropped.
     */
    fun answer(id: Long, reason: String) {
        if (id != pendingId) return
        val result = pending ?: return
        pending = null
        try {
            result.success(reason)
        } catch (e: Exception) {
            // The engine has gone away; nobody is waiting any more.
        }
    }

    /**
     * Loads the WebView engine into the process before the first payment.
     *
     * The first WebView of a session costs up to a second on a modest phone,
     * and the member would otherwise spend it looking at an empty screen after
     * tapping Pay. Asked for as the payment confirmation opens, and done a
     * moment later, once the main thread is idle: while the member reads the
     * amount and the order is being created, not during an animation.
     */
    private fun warmUp(activity: Activity) {
        if (warmed) return
        warmed = true

        val context = activity.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            Looper.myQueue().addIdleHandler {
                try {
                    WebView(context).destroy()
                } catch (e: Throwable) {
                    // No usable WebView right now. The checkout deals with
                    // that when it is opened.
                }
                false
            }
        }, WARM_UP_DELAY_MS)
    }
}

/**
 * The payment screen: Niya's bar over EthSwitch's page.
 *
 * Not exported, so only this app can open it, and only through [NiyaCheckout].
 */
class CheckoutActivity : Activity() {

    companion object {
        const val EXTRA_ID = "niya_checkout_id"
        const val EXTRA_URL = "niya_checkout_url"
        const val EXTRA_RETURN_URL = "niya_checkout_return_url"
        const val EXTRA_COLOR = "niya_checkout_color"

        /** The texts the app passes in, already translated. Same names in Dart. */
        val TEXT_KEYS = arrayOf(
            "title",
            "subtitle",
            "amount",
            "confirming",
            "leaveTitle",
            "leaveBody",
            "leave",
            "stay",
            "back",
            "loadFailed",
            "retry",
        )

        /** Niya maroon, should the app not pass a colour. */
        val DEFAULT_COLOR: Int = Color.rgb(0x8E, 0x1B, 0x32)

        /** EthSwitch sent the member back to us: the payment was decided there. */
        const val REASON_RETURNED = "returned"

        /** The member closed the page. */
        const val REASON_CLOSED = "closed"

        /** Closed by the app: the server already has EthSwitch's answer. */
        const val REASON_DECIDED = "decided"

        /** Another checkout was opened in its place. */
        const val REASON_REPLACED = "replaced"

        /** This phone has no working WebView. */
        const val REASON_UNAVAILABLE = "unavailable"

        /** How long to wait for our own return page before closing anyway. */
        private const val RETURN_TIMEOUT_MS = 12_000L

        /**
         * Widens EthSwitch's payment-method card to the phone's width.
         *
         * Finds the page's main card (the biggest box that is narrow, centred,
         * and sits in something as wide as the screen), sets its width and
         * centres it. Does nothing on a wide screen, on a page with anything
         * to type in (so never on the card form), or when there is no such
         * card. Runs again for a few seconds while the page draws itself.
         */
        private val FIT_CARD = """
            (function () {
              if (window.__niyaFit) { window.__niyaFit(); return; }
              var card = null;
              function shown(el) {
                var r = el.getBoundingClientRect();
                return r.width > 0 && r.height > 0;
              }
              function hasFields() {
                var fields = document.querySelectorAll('input, select, textarea');
                for (var i = 0; i < fields.length; i++) {
                  var type = (fields[i].getAttribute('type') || '').toLowerCase();
                  if (type !== 'hidden' && shown(fields[i])) return true;
                }
                return false;
              }
              function findCard(vw) {
                var all = document.body.getElementsByTagName('*');
                var best = null, bestArea = 0;
                for (var i = 0; i < all.length; i++) {
                  var el = all[i], parent = el.parentElement;
                  if (!parent) continue;
                  var r = el.getBoundingClientRect();
                  if (r.width < 60 || r.height < 120 || r.width >= vw * 0.6) continue;
                  if (parent.getBoundingClientRect().width < vw * 0.9) continue;
                  if (Math.abs(r.left + r.width / 2 - vw / 2) > vw * 0.06) continue;
                  var area = r.width * r.height;
                  if (area > bestArea) { best = el; bestArea = area; }
                }
                return best;
              }
              function fit() {
                try {
                  if (!document.body) return;
                  var vw = document.documentElement.clientWidth || window.innerWidth;
                  if (!vw || vw > 640 || hasFields()) return;
                  if (!card || !document.body.contains(card)) card = findCard(vw);
                  if (!card) return;
                  var s = card.style;
                  s.setProperty('width', Math.min(vw - 32, 440) + 'px', 'important');
                  s.setProperty('max-width', 'none', 'important');
                  s.setProperty('min-width', '0', 'important');
                  s.setProperty('box-sizing', 'border-box', 'important');
                  s.setProperty('flex', 'none', 'important');
                  var r = card.getBoundingClientRect();
                  var off = vw / 2 - (r.left + r.width / 2);
                  if (Math.abs(off) > 4) {
                    var left = parseFloat(window.getComputedStyle(card).marginLeft) || 0;
                    s.setProperty('margin-left', (left + off) + 'px', 'important');
                  }
                } catch (e) {}
              }
              // A page that already has fields to type in is left entirely
              // alone: nothing is added to it at all.
              if (!document.body || hasFields()) return;
              window.__niyaFit = fit;
              fit();
              try {
                var again = null;
                var watcher = new MutationObserver(function () {
                  clearTimeout(again);
                  again = setTimeout(fit, 80);
                });
                watcher.observe(document.documentElement, { childList: true, subtree: true });
                setTimeout(function () { watcher.disconnect(); }, 15000);
              } catch (e) {}
              window.addEventListener('resize', fit);
            })();
        """.trimIndent()

        private var current: WeakReference<CheckoutActivity>? = null

        /** Closes the open checkout. True when there was one. */
        fun closeIfOpen(reason: String): Boolean {
            val activity = current?.get() ?: return false
            if (activity.isFinishing) return false
            activity.end(reason)
            return true
        }
    }

    private val handler = Handler(Looper.getMainLooper())

    private var checkoutId = 0L
    private var reason = REASON_CLOSED
    private var brandColor = DEFAULT_COLOR
    private var startUrl = ""
    private var lastUrl: String? = null
    private var returnUrl: Uri? = null

    /** EthSwitch has sent the member back; we are only waiting for our page. */
    private var returning = false

    /** EthSwitch's page has been on screen, so leaving is worth a question. */
    private var pageShown = false

    /** EthSwitch's host. Back moves between its pages, and nowhere else. */
    private var checkoutHost: String? = null

    /** The first page EthSwitch showed: the choice of payment method. */
    private var firstPage: String? = null

    /**
     * The page has been somewhere other than EthSwitch: the member's bank,
     * for its 3-D Secure step. The payment is under way, so from here back
     * means leaving, never another try at the form.
     */
    private var leftCheckout = false

    private var webView: WebView? = null
    private var nav: NavGlyph? = null
    private var loadingBar: ProgressBar? = null
    private var cover: View? = null
    private var failure: View? = null
    private var leaveDialog: AlertDialog? = null

    /** An OnBackInvokedCallback on Android 13 and later. Typed loosely so this
     *  class still loads on older phones. */
    private var backCallback: Any? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Recreated after Android killed the app in the background: whatever
        // opened this page is gone, so it is not shown again.
        if (savedInstanceState != null) {
            finish()
            return
        }

        current = WeakReference(this)
        checkoutId = intent.getLongExtra(EXTRA_ID, 0L)
        startUrl = intent.getStringExtra(EXTRA_URL).orEmpty()
        checkoutHost = Uri.parse(startUrl).host
        returnUrl = intent.getStringExtra(EXTRA_RETURN_URL)
            ?.takeIf { it.isNotBlank() }
            ?.let { Uri.parse(it) }

        val web = try {
            WebView(this)
        } catch (e: Throwable) {
            // No usable WebView on this phone (switched off, or mid-update).
            end(REASON_UNAVAILABLE)
            return
        }
        webView = web

        val color = intent.getIntExtra(EXTRA_COLOR, DEFAULT_COLOR)
        brandColor = color
        setContentView(buildLayout(web, color))
        styleSystemBars(color)
        configure(web)
        listenForBack()

        web.loadUrl(startUrl)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)

        leaveDialog?.dismiss()
        leaveDialog = null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            (backCallback as? OnBackInvokedCallback)?.let {
                onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it)
            }
        }
        backCallback = null

        if (current?.get() === this) current = null

        webView?.let { web ->
            try {
                web.stopLoading()
                (web.parent as? ViewGroup)?.removeView(web)
                web.destroy()
            } catch (e: Throwable) {
                // Already torn down.
            }
        }
        webView = null

        NiyaCheckout.answer(checkoutId, reason)
        super.onDestroy()
    }

    @Deprecated("Back before Android 13, and wherever the callback below is not used")
    override fun onBackPressed() {
        onNavPressed()
    }

    private fun listenForBack() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val callback = OnBackInvokedCallback { onNavPressed() }
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                callback,
            )
            backCallback = callback
        }
    }

    private fun end(why: String) {
        if (isFinishing) return
        reason = why
        finish()
    }

    // ------------------------------------------------------------------
    // What the member sees
    // ------------------------------------------------------------------

    private fun buildLayout(web: WebView, color: Int): View {
        val match = ViewGroup.LayoutParams.MATCH_PARENT
        val wrap = ViewGroup.LayoutParams.WRAP_CONTENT
        val onColor = if (isLight(color)) Color.BLACK else Color.WHITE

        val root = LinearLayout(this)
        root.orientation = LinearLayout.VERTICAL
        root.setBackgroundColor(Color.WHITE)

        // The bar. Its colour runs up under the status bar.
        val header = LinearLayout(this)
        header.orientation = LinearLayout.VERTICAL
        header.setBackgroundColor(color)

        val bar = LinearLayout(this)
        bar.orientation = LinearLayout.HORIZONTAL
        bar.gravity = Gravity.CENTER_VERTICAL
        bar.setPadding(dp(4), 0, dp(16), 0)

        val glyph = NavGlyph(this, onColor)
        glyph.contentDescription = text("leave")
        glyph.isClickable = true
        glyph.isFocusable = true
        glyph.setBackgroundResource(borderlessRipple())
        glyph.setOnClickListener { onNavPressed() }
        bar.addView(glyph, LinearLayout.LayoutParams(dp(48), dp(48)))
        nav = glyph

        val titles = LinearLayout(this)
        titles.orientation = LinearLayout.VERTICAL
        titles.setPadding(dp(8), 0, 0, 0)

        val title = TextView(this)
        title.text = text("title")
        title.setTextColor(onColor)
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
        title.typeface = Typeface.DEFAULT_BOLD
        title.maxLines = 1
        title.ellipsize = TextUtils.TruncateAt.END
        titles.addView(title)

        val soft = withAlpha(onColor, 0.8f)
        val secure = LinearLayout(this)
        secure.orientation = LinearLayout.HORIZONTAL
        secure.gravity = Gravity.CENTER_VERTICAL

        val lockParams = LinearLayout.LayoutParams(dp(10), dp(12))
        lockParams.rightMargin = dp(5)
        secure.addView(LockGlyph(this, soft), lockParams)

        val subtitle = TextView(this)
        subtitle.text = text("subtitle")
        subtitle.setTextColor(soft)
        subtitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
        subtitle.maxLines = 1
        subtitle.ellipsize = TextUtils.TruncateAt.END
        secure.addView(subtitle)
        titles.addView(secure)

        bar.addView(titles, LinearLayout.LayoutParams(0, wrap, 1f))

        // What is being paid, at the right of the bar, on every page.
        val amount = text("amount")
        if (amount.isNotEmpty()) {
            val total = TextView(this)
            total.text = amount
            total.setTextColor(onColor)
            total.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            total.typeface = Typeface.DEFAULT_BOLD
            total.maxLines = 1
            total.setPadding(dp(12), 0, 0, 0)
            bar.addView(total, LinearLayout.LayoutParams(wrap, wrap))
        }

        header.addView(bar, LinearLayout.LayoutParams(match, dp(56)))
        root.addView(header, LinearLayout.LayoutParams(match, wrap))

        // The page, with the loading bar along its top edge, and the two
        // panels that can stand in for it: confirming, and could not load.
        val content = FrameLayout(this)
        content.addView(web, FrameLayout.LayoutParams(match, match))

        val loading = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal)
        loading.isIndeterminate = false
        loading.max = 100
        loading.progressTintList = ColorStateList.valueOf(color)
        loading.progressBackgroundTintList = ColorStateList.valueOf(Color.TRANSPARENT)
        loading.visibility = View.INVISIBLE
        content.addView(loading, FrameLayout.LayoutParams(match, dp(3), Gravity.TOP))
        loadingBar = loading

        val confirming = panel()
        val spinner = ProgressBar(this)
        spinner.isIndeterminate = true
        spinner.indeterminateTintList = ColorStateList.valueOf(color)
        confirming.addView(spinner, LinearLayout.LayoutParams(dp(44), dp(44)))
        confirming.addView(message(text("confirming")))
        confirming.visibility = View.GONE
        content.addView(confirming, FrameLayout.LayoutParams(match, match))
        cover = confirming

        val failed = panel()
        failed.addView(message(text("loadFailed")))
        val retry = TextView(this)
        retry.text = text("retry")
        retry.setTextColor(onColor)
        retry.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
        retry.typeface = Typeface.DEFAULT_BOLD
        retry.gravity = Gravity.CENTER
        retry.setPadding(dp(28), dp(12), dp(28), dp(12))
        val pill = GradientDrawable()
        pill.setColor(color)
        pill.cornerRadius = dp(24).toFloat()
        retry.background = pill
        retry.isClickable = true
        retry.isFocusable = true
        retry.setOnClickListener { retryLoad() }
        val retryParams = LinearLayout.LayoutParams(wrap, wrap)
        retryParams.topMargin = dp(20)
        failed.addView(retry, retryParams)
        failed.visibility = View.GONE
        content.addView(failed, FrameLayout.LayoutParams(match, match))
        failure = failed

        root.addView(content, LinearLayout.LayoutParams(match, 0, 1f))

        // Edge to edge from Android 11 (see styleSystemBars): the bar grows
        // under the status bar, and the page stops above the navigation bar
        // and above the keyboard while a card number is being typed.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            root.setOnApplyWindowInsetsListener { _, insets ->
                val bars = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout(),
                )
                val keyboard = insets.getInsets(WindowInsets.Type.ime())
                header.setPadding(0, bars.top, 0, 0)
                root.setPadding(0, 0, 0, maxOf(bars.bottom, keyboard.bottom))
                insets
            }
        }

        return root
    }

    /** A full-size white panel with its content centred, laid over the page. */
    private fun panel(): LinearLayout {
        val panel = LinearLayout(this)
        panel.orientation = LinearLayout.VERTICAL
        panel.gravity = Gravity.CENTER
        panel.setBackgroundColor(Color.WHITE)
        panel.setPadding(dp(32), dp(32), dp(32), dp(32))
        // Takes the touches, so none reach the page underneath.
        panel.isClickable = true
        return panel
    }

    private fun message(value: String): TextView {
        val view = TextView(this)
        view.text = value
        view.setTextColor(Color.rgb(0x3F, 0x3B, 0x3C))
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
        view.gravity = Gravity.CENTER
        view.setLineSpacing(0f, 1.2f)
        view.setPadding(0, dp(16), 0, 0)
        return view
    }

    @Suppress("DEPRECATION")
    private fun styleSystemBars(color: Int) {
        val lightBar = isLight(color)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Drawn edge to edge, the way Android 15 and later draw every
            // screen anyway, so it looks the same on every phone from 11 up.
            window.setDecorFitsSystemWindows(false)
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.WHITE
            window.insetsController?.setSystemBarsAppearance(
                (if (lightBar) WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS else 0) or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS,
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS,
            )
        } else {
            window.statusBarColor = color
            if (lightBar && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                window.decorView.systemUiVisibility =
                    window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            }
        }
    }

    // ------------------------------------------------------------------
    // The page
    // ------------------------------------------------------------------

    @SuppressLint("SetJavaScriptEnabled")
    private fun configure(web: WebView) {
        val settings = web.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        // A page that opens a "new window" (some 3-D Secure steps do) opens
        // it right here instead, so nothing is lost behind the checkout.
        settings.setSupportMultipleWindows(false)
        settings.javaScriptCanOpenWindowsAutomatically = true
        settings.setSupportZoom(true)
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW

        // The member's own bank shows its 3-D Secure step inside EthSwitch's
        // page, and some banks' pages need their cookies there to work.
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)

        web.setBackgroundColor(Color.WHITE)
        web.webViewClient = PageClient()
        web.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                val bar = loadingBar ?: return
                bar.progress = newProgress
                if (newProgress >= 100) bar.visibility = View.INVISIBLE
            }
        }
    }

    private inner class PageClient : WebViewClient() {

        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
            if (request == null || !request.isForMainFrame) return false
            return openOutside(request.url)
        }

        @Deprecated("Android 6 and earlier only")
        override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean =
            openOutside(url?.let { Uri.parse(it) })

        override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
            lastUrl = url
            if (isReturn(url)) {
                showReturning()
                return
            }
            if (returning) return

            if (!url.isNullOrEmpty() && !onCheckoutHost(url) && !url.startsWith("about:")) {
                leftCheckout = true
            }

            failure?.visibility = View.GONE
            loadingBar?.let {
                it.progress = 0
                it.visibility = View.VISIBLE
            }
        }

        override fun onPageCommitVisible(view: WebView?, url: String?) {
            // As soon as the page is on screen, before every image has loaded,
            // so the narrow card is seen for as short a time as possible.
            fitCard(view, url)
        }

        override fun onPageFinished(view: WebView?, url: String?) {
            loadingBar?.visibility = View.INVISIBLE

            if (isReturn(url)) {
                // Our return page answers only after the server has asked
                // EthSwitch, so by now the payment is settled or refused.
                end(REASON_RETURNED)
                return
            }
            if (returning) return

            pageShown = true
            if (firstPage == null && onCheckoutHost(url)) firstPage = url
            fitCard(view, url)
            updateNav()
        }

        override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
            updateNav()
        }

        @Deprecated("Main-frame load errors, on every Android version")
        override fun onReceivedError(
            view: WebView?,
            errorCode: Int,
            description: String?,
            failingUrl: String?,
        ) {
            if (returning || isReturn(failingUrl)) {
                // EthSwitch has decided either way; the app confirms it.
                end(REASON_RETURNED)
                return
            }
            showFailure()
        }

        override fun onReceivedSslError(view: WebView?, decision: SslErrorHandler?, error: SslError?) {
            // Never carry on past a certificate error on a payment page, with
            // one checked exception: EthSwitch's server not sending its
            // DigiCert intermediate. A desktop browser downloads that missing
            // certificate and carries on; ChainRepair does the same and then
            // has Android's own trust store validate the full chain (dates,
            // host, signature). Anything else is refused as before.
            if (decision == null || error == null) {
                decision?.cancel()
                if (returning) end(REASON_RETURNED) else showFailure()
                return
            }
            loadingBar?.visibility = View.VISIBLE
            ChainRepair.check(error) { trusted ->
                when {
                    isFinishing || isDestroyed -> decision.cancel()
                    trusted -> decision.proceed()
                    else -> {
                        decision.cancel()
                        if (returning) end(REASON_RETURNED) else showFailure()
                    }
                }
            }
        }

        override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
            // The page's renderer died, usually for lack of memory. Left
            // unhandled, that takes the whole app down with it.
            if (view != null) {
                (view.parent as? ViewGroup)?.removeView(view)
                view.destroy()
            }
            if (webView === view) webView = null
            end(if (returning) REASON_RETURNED else REASON_CLOSED)
            return true
        }
    }

    private fun fitCard(view: WebView?, url: String?) {
        if (view == null || returning || !onCheckoutHost(url) || isReturn(url)) return
        view.evaluateJavascript(FIT_CARD, null)
    }

    /**
     * Back, from the bar's arrow or the phone's own back: one page back inside
     * EthSwitch's checkout when there is one, otherwise the question about
     * leaving.
     */
    private fun onNavPressed() {
        if (returning || isFinishing) return
        if (!stepBack(go = true)) askToLeave()
    }

    /**
     * One page back inside EthSwitch's checkout: from the card form, say, to
     * the choice of payment method. With [go] false it only answers whether
     * there is such a page. Never once the payment has gone to the member's
     * bank, and never past EthSwitch's own pages.
     */
    private fun stepBack(go: Boolean): Boolean {
        val web = webView ?: return false
        if (returning || leftCheckout || failure?.visibility == View.VISIBLE) return false

        val current = web.url
        if (!onCheckoutHost(current)) return false

        val history = web.copyBackForwardList()
        val index = history.currentIndex
        if (index > 0) {
            val previous = history.getItemAtIndex(index - 1)?.url
            if (onCheckoutHost(previous) && !isReturn(previous)) {
                if (go) web.goBack()
                return true
            }
        }

        // Nothing behind this page, but it is not the first one either: open
        // the first page again, the choice of payment method.
        val first = firstPage ?: return false
        if (samePage(current, first)) return false
        if (go) web.loadUrl(first)
        return true
    }

    /** The bar shows an arrow while there is a page to go back to, else a cross. */
    private fun updateNav() {
        val glyph = nav ?: return
        val back = stepBack(go = false)
        glyph.back = back
        glyph.contentDescription = text(if (back) "back" else "leave")
    }

    private fun onCheckoutHost(url: String?): Boolean {
        val host = checkoutHost ?: return false
        if (url.isNullOrEmpty()) return false
        return host.equals(Uri.parse(url).host, ignoreCase = true)
    }

    private fun samePage(a: String?, b: String?): Boolean {
        if (a == null || b == null) return false
        return a.substringBefore('#') == b.substringBefore('#')
    }

    /** Whether [url] is our own return page, the end of the payment. */
    private fun isReturn(url: String?): Boolean {
        val target = returnUrl ?: return false
        if (url.isNullOrEmpty()) return false

        val uri = Uri.parse(url)
        val host = uri.host ?: return false
        if (!host.equals(target.host, ignoreCase = true)) return false

        val wanted = target.path.orEmpty().trimEnd('/')
        return wanted.isNotEmpty() && uri.path.orEmpty().trimEnd('/') == wanted
    }

    /**
     * True when [uri] is not a web page and was handed to the app that handles
     * it: a bank or wallet app the page asked for, a phone number.
     */
    private fun openOutside(uri: Uri?): Boolean {
        if (uri == null) return false
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme == "http" || scheme == "https" || scheme == "about" ||
            scheme == "data" || scheme == "javascript" || scheme == "blob"
        ) {
            return false
        }

        try {
            val intent = if (scheme == "intent") {
                Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME)
            } else {
                Intent(Intent.ACTION_VIEW, uri)
            }
            intent.addCategory(Intent.CATEGORY_BROWSABLE)
            intent.component = null
            intent.selector = null
            startActivity(intent)
        } catch (e: Exception) {
            // Nothing on the phone handles it; the member stays on the page.
        }
        return true
    }

    private fun showReturning() {
        if (returning) return
        returning = true

        leaveDialog?.dismiss()
        loadingBar?.visibility = View.INVISIBLE
        failure?.visibility = View.GONE
        cover?.visibility = View.VISIBLE
        nav?.back = false

        // Should our page never finish loading: EthSwitch has decided either
        // way, and the app goes on to confirm it with the server.
        handler.postDelayed({ end(REASON_RETURNED) }, RETURN_TIMEOUT_MS)
    }

    private fun showFailure() {
        loadingBar?.visibility = View.INVISIBLE
        failure?.visibility = View.VISIBLE
    }

    private fun retryLoad() {
        val web = webView ?: return
        failure?.visibility = View.GONE
        val again = lastUrl?.takeIf { it.startsWith("https://") } ?: startUrl
        web.loadUrl(again)
    }

    private fun askToLeave() {
        if (returning || isFinishing) return

        // Nothing typed yet, or nothing loaded: there is nothing to lose.
        if (!pageShown || failure?.visibility == View.VISIBLE) {
            end(REASON_CLOSED)
            return
        }

        if (leaveDialog?.isShowing == true) return

        val dialog = AlertDialog.Builder(this)
            .setTitle(text("leaveTitle"))
            .setMessage(text("leaveBody"))
            .setPositiveButton(text("leave")) { _, _ -> end(REASON_CLOSED) }
            .setNegativeButton(text("stay"), null)
            .show()
        dialog.getButton(AlertDialog.BUTTON_POSITIVE)?.setTextColor(brandColor)
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE)?.setTextColor(brandColor)
        leaveDialog = dialog
    }

    // ------------------------------------------------------------------
    // Small helpers
    // ------------------------------------------------------------------

    private fun text(key: String): String = intent.getStringExtra(key).orEmpty()

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()

    private fun borderlessRipple(): Int {
        val value = TypedValue()
        theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, value, true)
        return value.resourceId
    }

    private fun isLight(color: Int): Boolean {
        val luminance = 0.2126 * Color.red(color) +
            0.7152 * Color.green(color) +
            0.0722 * Color.blue(color)
        return luminance > 160
    }

    private fun withAlpha(color: Int, alpha: Float): Int =
        Color.argb((alpha * 255).toInt(), Color.red(color), Color.green(color), Color.blue(color))
}

/**
 * The bar's first button: an arrow while there is a page to go back to, a
 * cross to leave otherwise. Drawn rather than loaded, so it needs no
 * resources.
 */
private class NavGlyph(context: Context, ink: Int) : View(context) {

    var back = false
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ink
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        strokeWidth = 2f * context.resources.displayMetrics.density
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val density = resources.displayMetrics.density
        val cx = width / 2f
        val cy = height / 2f

        if (back) {
            val half = 7f * density
            val head = 6f * density
            canvas.drawLine(cx + half, cy, cx - half, cy, paint)
            canvas.drawLine(cx - half, cy, cx - half + head, cy - head, paint)
            canvas.drawLine(cx - half, cy, cx - half + head, cy + head, paint)
        } else {
            val half = 6f * density
            canvas.drawLine(cx - half, cy - half, cx + half, cy + half, paint)
            canvas.drawLine(cx + half, cy - half, cx - half, cy + half, paint)
        }
    }
}

/** A small padlock, for "secure" in the bar. Drawn, like the cross. */
private class LockGlyph(context: Context, ink: Int) : View(context) {

    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ink
        style = Paint.Style.STROKE
        strokeWidth = 1.5f * context.resources.displayMetrics.density
    }

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ink
        style = Paint.Style.FILL
    }

    private val body = RectF()
    private val shackle = RectF()

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        val corner = 1.5f * resources.displayMetrics.density

        // The body: the lower half and a little more.
        val top = h * 0.45f
        body.set(0f, top, w, h)
        canvas.drawRoundRect(body, corner, corner, fill)

        // The shackle: a half ring sitting on the body, with its legs.
        val inset = w * 0.2f
        val edge = stroke.strokeWidth / 2f
        shackle.set(inset, edge, w - inset, edge + (w - 2 * inset))
        canvas.drawArc(shackle, 180f, 180f, false, stroke)
        canvas.drawLine(inset, shackle.centerY(), inset, top, stroke)
        canvas.drawLine(w - inset, shackle.centerY(), w - inset, top, stroke)
    }
}
