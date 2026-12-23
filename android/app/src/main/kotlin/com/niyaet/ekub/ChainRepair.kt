package com.niyaet.ekub

import android.net.Uri
import android.net.http.SslError
import android.os.Handler
import android.os.Looper
import java.io.ByteArrayInputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import kotlin.concurrent.thread

/**
 * Makes the in-app payment page behave like a desktop browser when EthSwitch's
 * server forgets to send its intermediate certificate.
 *
 * WHY THIS EXISTS
 * npg.ethswitch.et sends only its own certificate, not the DigiCert intermediate
 * that links it to a trusted root. Desktop browsers notice that, download the
 * missing intermediate from the address written inside the certificate
 * ("Authority Information Access"), and carry on. Android's WebView does not,
 * so it reports SSL_UNTRUSTED and the payment page never opens.
 *
 * WHAT IT DOES, AND WHY IT IS STILL SAFE
 * Only for an EthSwitch host (*.ethswitch.et) and only when the ONE problem is
 * "untrusted" (not expired, not wrong host, not anything else), it:
 *   1. takes the certificate the server actually presented,
 *   2. downloads the issuer certificate from the address inside it (HTTPS),
 *   3. asks Android's own system trust store to validate the full chain,
 *      including dates, and checks the certificate is for this host.
 * It says yes only if Android itself would have trusted the server had the
 * intermediate been sent. A fake server cannot pass: it cannot produce a
 * certificate for *.ethswitch.et signed by a real public CA.
 *
 * Remove when EthSwitch serve the full chain:
 *   openssl s_client -connect npg.ethswitch.et:9443 -showcerts | grep -c "BEGIN CERT"
 * returns 2 or more.
 */
object ChainRepair {

    private const val TRUSTED_SUFFIX = ".ethswitch.et"

    private val main = Handler(Looper.getMainLooper())

    /** Issuer certificates already downloaded and validated, by issuer name. */
    private val issuers = mutableMapOf<String, X509Certificate>()

    private val systemTrust: X509TrustManager by lazy {
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as KeyStore?) // null = Android's system trust store
        factory.trustManagers.filterIsInstance<X509TrustManager>().first()
    }

    /**
     * Decide whether this SSL error is only EthSwitch's missing intermediate.
     * [done] is called once, on the main thread, with true only if the full
     * chain validates against the system trust store.
     */
    fun check(error: SslError, done: (Boolean) -> Unit) {
        val host = Uri.parse(error.url ?: "").host?.lowercase()

        val onlyUntrusted = error.primaryError == SslError.SSL_UNTRUSTED &&
            listOf(
                SslError.SSL_NOTYETVALID,
                SslError.SSL_EXPIRED,
                SslError.SSL_IDMISMATCH,
                SslError.SSL_DATE_INVALID,
                SslError.SSL_INVALID,
            ).none { error.hasError(it) }

        if (host == null || !host.endsWith(TRUSTED_SUFFIX) || !onlyUntrusted) {
            done(false)
            return
        }

        thread(name = "chain-repair") {
            val ok = try {
                val leaf = leafOf(error) ?: throw IllegalStateException("no certificate")
                require(matchesHost(leaf, host)) { "certificate is not for $host" }

                val issuer = issuerFor(leaf)
                val authType = if (leaf.publicKey.algorithm == "EC") "ECDHE_ECDSA" else "RSA"

                // Throws if Android would not trust this chain (wrong signer,
                // unknown root, expired, revoked by the platform, ...).
                systemTrust.checkServerTrusted(arrayOf(leaf, issuer), authType)
                true
            } catch (_: Throwable) {
                false
            }
            main.post { done(ok) }
        }
    }

    /** The certificate the server presented, as a real X509Certificate. */
    private fun leafOf(error: SslError): X509Certificate? {
        val ssl = error.certificate ?: return null

        if (android.os.Build.VERSION.SDK_INT >= 29) {
            ssl.x509Certificate?.let { return it }
        }

        // Older Android: the DER bytes are kept under this key in saveState().
        val der = android.net.http.SslCertificate.saveState(ssl)
            ?.getByteArray("x509-certificate") ?: return null

        return CertificateFactory.getInstance("X.509")
            .generateCertificate(ByteArrayInputStream(der)) as X509Certificate
    }

    /** Download (once) the issuer named inside [leaf], exactly as a desktop browser does. */
    private fun issuerFor(leaf: X509Certificate): X509Certificate {
        val key = leaf.issuerX500Principal.name
        synchronized(issuers) { issuers[key]?.let { return it } }

        val url = issuerUrl(leaf) ?: throw IllegalStateException("no issuer address in certificate")

        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 8_000
            instanceFollowRedirects = true
        }

        val bytes = try {
            connection.inputStream.use { it.readBytes() }
        } finally {
            connection.disconnect()
        }

        // A small file; anything large is not a certificate.
        require(bytes.size in 200..16_384) { "unexpected issuer download size" }

        val issuer = CertificateFactory.getInstance("X.509")
            .generateCertificate(ByteArrayInputStream(bytes)) as X509Certificate

        // It must really be the certificate that signed the leaf.
        require(issuer.subjectX500Principal == leaf.issuerX500Principal) { "issuer name mismatch" }
        leaf.verify(issuer.publicKey)

        synchronized(issuers) { issuers[key] = issuer }
        return issuer
    }

    /**
     * The "CA Issuers" address from the certificate's Authority Information
     * Access extension (OID 1.3.6.1.5.5.7.1.1). Read from the raw extension
     * bytes; upgraded to HTTPS because Android blocks plain HTTP by default.
     */
    private fun issuerUrl(leaf: X509Certificate): String? {
        val raw = leaf.getExtensionValue("1.3.6.1.5.5.7.1.1") ?: return null
        val text = String(raw, Charsets.ISO_8859_1)

        return Regex("""https?://[\x21-\x7e]+?\.(?:crt|cer|der|p7c)""")
            .findAll(text)
            .map { it.value }
            .firstOrNull()
            ?.replaceFirst("http://", "https://")
    }

    /** Does the certificate name this host (exact, or one-label wildcard)? */
    private fun matchesHost(cert: X509Certificate, host: String): Boolean {
        val names = cert.subjectAlternativeNames
            ?.filter { it.size >= 2 && it[0] == 2 } // 2 = dNSName
            ?.mapNotNull { (it[1] as? String)?.lowercase() }
            ?: return false

        return names.any { name ->
            when {
                name == host -> true
                name.startsWith("*.") -> {
                    val base = name.substring(1) // ".ethswitch.et"
                    host.endsWith(base) && !host.removeSuffix(base).contains('.')
                }
                else -> false
            }
        }
    }
}
