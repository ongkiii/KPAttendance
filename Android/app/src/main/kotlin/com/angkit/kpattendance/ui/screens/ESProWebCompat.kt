package com.angkit.kpattendance.ui.screens

import java.util.Locale
import okhttp3.CacheControl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.util.concurrent.TimeUnit

/**
 * Ensures the ESPro React bundle loads reliably across Android WebView versions,
 * including older System WebView builds lacking structuredClone / Object.hasOwn
 * or CSS color-mix(), and surfaces early mount/runtime errors instead of leaving
 * a blank warm-cream canvas (#EEEDEB).
 */
object ESProWebCompat {

    const val COMPAT_MARKER_ID = "kp-espro-compat"

    private val HEAD_OPEN_REGEX = Regex("<head(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)
    private val HTML_OPEN_REGEX = Regex("<html(?:\\s[^>]*)?>", RegexOption.IGNORE_CASE)
    private val CHROME_MAJOR_REGEX = Regex("Chrome/(\\d+)\\.")
    private val SKIPPED_RESPONSE_HEADERS = setOf(
        "content-length",
        "content-encoding",
        "transfer-encoding",
        "x-frame-options"
    )
    private val SKIPPED_REQUEST_HEADERS = setOf(
        "if-none-match",
        "if-modified-since",
        "accept-encoding",
        "content-length"
    )

    internal val HEAD_COMPAT_BLOCK: String = """
        <script id="$COMPAT_MARKER_ID">
        (function () {
          var g = typeof globalThis !== "undefined" ? globalThis : window;
          if (typeof g.globalThis === "undefined") { try { g.globalThis = g; } catch (_) {} }
          g.__kpEsproErrors = g.__kpEsproErrors || [];
          function recordErr(msg) {
            var text = String(msg || "Unknown script error").trim();
            if (!text) return;
            if (g.__kpEsproErrors.length < 8 && g.__kpEsproErrors.indexOf(text) === -1) {
              g.__kpEsproErrors.push(text);
            }
            if (typeof console !== "undefined" && console.error) {
              console.error("[KP_ESPRO] " + text);
            }
          }
          g.addEventListener("error", function (e) {
            if (e && e.target && e.target !== g) {
              var src = e.target.src || e.target.href;
              if (src && String(src).indexOf("espro.christuniversity.in") !== -1) {
                recordErr("Asset failed to load: " + src);
              }
              return;
            }
            if (e && (e.message || (e.error && e.error.message))) {
              recordErr(e.message || e.error.message);
            }
          }, true);
          g.addEventListener("unhandledrejection", function (e) {
            var r = e && e.reason;
            var msg = (r && r.message) ? r.message : String(r || "Unhandled rejection");
            if (msg && msg.indexOf("status.json") === -1) {
              recordErr("Async error: " + msg);
            }
          });
          if (typeof Object.hasOwn !== "function") {
            Object.hasOwn = function (obj, prop) {
              if (obj === null || obj === undefined) {
                throw new TypeError("Cannot convert undefined or null to object");
              }
              return Object.prototype.hasOwnProperty.call(Object(obj), prop);
            };
          }
          if (typeof g.structuredClone !== "function") {
            var kpClone = function (val, seen) {
              if (val === null || typeof val !== "object") return val;
              if (!seen) seen = typeof WeakMap === "function" ? new WeakMap() : null;
              if (seen && seen.has(val)) return seen.get(val);
              if (val instanceof Date) return new Date(val.getTime());
              if (val instanceof RegExp) return new RegExp(val.source, val.flags);
              if (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(val)) {
                return typeof val.slice === "function" ? val.slice() : val;
              }
              if (typeof Map !== "undefined" && val instanceof Map) {
                var m = new Map();
                if (seen) seen.set(val, m);
                val.forEach(function (v, k) { m.set(kpClone(k, seen), kpClone(v, seen)); });
                return m;
              }
              if (typeof Set !== "undefined" && val instanceof Set) {
                var s = new Set();
                if (seen) seen.set(val, s);
                val.forEach(function (v) { s.add(kpClone(v, seen)); });
                return s;
              }
              if (Array.isArray(val)) {
                var arr = new Array(val.length);
                if (seen) seen.set(val, arr);
                for (var i = 0; i < val.length; i++) {
                  if (i in val) arr[i] = kpClone(val[i], seen);
                }
                return arr;
              }
              var out = {};
              if (seen) seen.set(val, out);
              var keys = Object.keys(val);
              for (var j = 0; j < keys.length; j++) {
                var key = keys[j];
                out[key] = kpClone(val[key], seen);
              }
              return out;
            };
            g.structuredClone = function (value) { return kpClone(value, null); };
          }
          if (typeof Array.prototype.at !== "function") {
            Array.prototype.at = function (n) {
              var len = this.length >>> 0;
              var k = Math.trunc(Number(n)) || 0;
              if (k < 0) k += len;
              return (k < 0 || k >= len) ? undefined : this[k];
            };
          }
          if (typeof String.prototype.at !== "function") {
            String.prototype.at = function (n) {
              var len = this.length;
              var k = Math.trunc(Number(n)) || 0;
              if (k < 0) k += len;
              return (k < 0 || k >= len) ? undefined : this.charAt(k);
            };
          }
          if (typeof g.requestIdleCallback !== "function") {
            g.requestIdleCallback = function (cb) {
              var start = Date.now();
              return g.setTimeout(function () {
                cb({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - start)); } });
              }, 16);
            };
            g.cancelIdleCallback = function (id) { g.clearTimeout(id); };
          }
          if (typeof g.crypto !== "undefined" && typeof g.crypto.getRandomValues === "function" && typeof g.crypto.randomUUID !== "function") {
            g.crypto.randomUUID = function () {
              var b = new Uint8Array(16);
              g.crypto.getRandomValues(b);
              b[6] = (b[6] & 0x0f) | 0x40;
              b[8] = (b[8] & 0x3f) | 0x80;
              var hex = [];
              for (var i = 0; i < b.length; i++) {
                hex.push((b[i] + 0x100).toString(16).slice(1));
              }
              return hex.slice(0, 4).join("") + "-" + hex.slice(4, 6).join("") + "-" + hex.slice(6, 8).join("") + "-" + hex.slice(8, 10).join("") + "-" + hex.slice(10, 16).join("");
            };
          }
        })();
        </script>
        <style id="kp-espro-css-fallback">
        @supports not (color: color-mix(in srgb, red 50%, blue)) {
          html, body, #root { min-height: 100%; height: 100%; }
          .app-login-page.login-page { background: #0b3f64 !important; color: #f8fafc; min-height: 100vh; }
          .app-login-page .login-box { background: rgba(255, 255, 255, 0.12) !important; border: 1px solid rgba(255, 255, 255, 0.25) !important; color: #ffffff; }
          .app-login-page input.login-input-box { background: #ffffff !important; color: #0f172a !important; }
          .app-login-page .login-button { background: #1d4ed8 !important; color: #ffffff !important; }
        }
        </style>
    """.trimIndent()

    val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .build()
    }

    fun cleanUserAgent(rawUa: String?): String {
        val ua = rawUa?.trim().orEmpty()
        if (ua.isEmpty()) return ""
        return ua.replace("; wv)", ")").replace("; wv;", ";")
    }

    fun parseChromeMajor(userAgent: String?): Int? {
        if (userAgent.isNullOrBlank()) return null
        return CHROME_MAJOR_REGEX.find(userAgent)?.groupValues?.getOrNull(1)?.toIntOrNull()
    }

    fun isMainPortalPageUrl(scheme: String?, host: String?, port: Int, path: String?): Boolean {
        if (!scheme.equals("https", ignoreCase = true)) return false
        if (!host.equals("espro.christuniversity.in", ignoreCase = true)) return false
        if (port != -1 && port != 443) return false
        val p = path.orEmpty()
        return p == "/ERP/" || p == "/ERP/index.html"
    }

    fun injectHeadCompat(html: String): String {
        if (html.contains(COMPAT_MARKER_ID)) return html
        val headMatch = HEAD_OPEN_REGEX.find(html)
        if (headMatch != null) {
            val insertAt = headMatch.range.last + 1
            return buildString(html.length + HEAD_COMPAT_BLOCK.length + 4) {
                append(html, 0, insertAt)
                append('\n')
                append(HEAD_COMPAT_BLOCK)
                append('\n')
                append(html, insertAt, html.length)
            }
        }
        val htmlMatch = HTML_OPEN_REGEX.find(html)
        if (htmlMatch != null) {
            val insertAt = htmlMatch.range.last + 1
            return buildString(html.length + HEAD_COMPAT_BLOCK.length + 16) {
                append(html, 0, insertAt)
                append("\n<head>\n")
                append(HEAD_COMPAT_BLOCK)
                append("\n</head>\n")
                append(html, insertAt, html.length)
            }
        }
        return "$HEAD_COMPAT_BLOCK\n$html"
    }

    fun filterResponseHeaders(headers: Map<String, List<String>>): Map<String, String> {
        val filtered = LinkedHashMap<String, String>()
        for ((name, values) in headers) {
            val lower = name.lowercase(Locale.US)
            if (lower in SKIPPED_RESPONSE_HEADERS || lower == "set-cookie") continue
            if (values.isNotEmpty()) {
                filtered[name] = values.joinToString(", ")
            }
        }
        return filtered
    }

    fun fetchPatchedPortalHtml(
        url: String,
        requestHeaders: Map<String, String>,
        cookieHeader: String?,
        effectiveUserAgent: String
    ): PatchedHtmlResponse? {
        val builder = Request.Builder()
            .url(url)
            .cacheControl(CacheControl.FORCE_NETWORK)

        for ((k, v) in requestHeaders) {
            if (k.lowercase(Locale.US) !in SKIPPED_REQUEST_HEADERS && k.lowercase(Locale.US) != "cookie" && k.lowercase(Locale.US) != "user-agent") {
                builder.header(k, v)
            }
        }
        if (effectiveUserAgent.isNotBlank()) {
            builder.header("User-Agent", effectiveUserAgent)
        }
        if (!cookieHeader.isNullOrBlank()) {
            builder.header("Cookie", cookieHeader)
        }

        val response: Response = httpClient.newCall(builder.build()).execute()
        response.use { res ->
            if (res.code != 200) return null
            val contentType = res.header("Content-Type").orEmpty()
            if (!contentType.contains("text/html", ignoreCase = true)) return null
            val rawHtml = res.body?.string() ?: return null
            val patchedHtml = injectHeadCompat(rawHtml)
            return PatchedHtmlResponse(
                htmlBytes = patchedHtml.toByteArray(Charsets.UTF_8),
                setCookies = res.headers("Set-Cookie"),
                responseHeaders = filterResponseHeaders(res.headers.toMultimap()),
                reasonPhrase = res.message.ifBlank { "OK" }
            )
        }
    }

    data class PatchedHtmlResponse(
        val htmlBytes: ByteArray,
        val setCookies: List<String>,
        val responseHeaders: Map<String, String>,
        val reasonPhrase: String
    )
}
