package com.angkit.kpattendance.ui.screens

import android.annotation.SuppressLint
import android.net.http.SslError
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Security
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.angkit.kpattendance.core.model.ESProSession
import com.angkit.kpattendance.core.network.ESProClient
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.ui.theme.KpBlue
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.io.ByteArrayInputStream

private const val DEFAULT_ESPRO_STATUS =
    "Sign in directly to ESPro (complete reCAPTCHA if prompted). ESPro is kept strictly as secondary backup."

private const val ESPRO_SESSION_INSPECTION_JS = """
(() => {
  try {
    const clean = (v) => (!v || v === 'null' || v === 'undefined') ? '' : String(v).trim();
    const token = clean(localStorage.getItem('token') || sessionStorage.getItem('token'));
    const refreshToken = clean(localStorage.getItem('refreshToken') || sessionStorage.getItem('refreshToken'));
    const isLoggedIn = clean(sessionStorage.getItem('isLoggedIn')) === 'true';
    const campusIds = clean(localStorage.getItem('campusIds') || sessionStorage.getItem('campusIds')) || '2';
    const loginId = clean(localStorage.getItem('loginId') || sessionStorage.getItem('loginId'));
    const userName = clean(localStorage.getItem('userName'));
    const rootEl = document.getElementById('root');
    const rootChildren = rootEl ? rootEl.childElementCount : -1;
    const errs = Array.isArray(window.__kpEsproErrors) ? window.__kpEsproErrors : [];
    const firstError = errs.length > 0 ? String(errs[0]) : '';
    return JSON.stringify({
      ready: token.length > 20 && refreshToken.length > 10 && (isLoggedIn || userName.length > 0 || loginId.length > 0),
      token,
      refreshToken,
      campusIds,
      loginId,
      userName,
      rootChildren,
      firstError
    });
  } catch (e) {
    return JSON.stringify({ ready: false, rootChildren: -1, firstError: String(e && e.message ? e.message : e) });
  }
})();
"""

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ESProSignInDialog(
    onSessionCaptured: (ESProSession) -> Unit,
    onDismiss: () -> Unit
) {
    var isLoading by remember { mutableStateOf(true) }
    var hasError by remember { mutableStateOf(false) }
    var statusText by remember { mutableStateOf(DEFAULT_ESPRO_STATUS) }
    var captured by remember { mutableStateOf(false) }
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var detectedChromeMajor by remember { mutableStateOf<Int?>(null) }
    var consoleErrorNote by remember { mutableStateOf<String?>(null) }
    var disposed by remember { mutableStateOf(false) }
    val json = remember { Json { ignoreUnknownKeys = true } }

    LaunchedEffect(webViewRef, captured) {
        val wv = webViewRef ?: return@LaunchedEffect
        var emptyRootTicks = 0
        while (!captured) {
            delay(700)
            wv.evaluateJavascript(ESPRO_SESSION_INSPECTION_JS) { rawResult ->
                if (captured || rawResult.isNullOrBlank() || rawResult == "null" || rawResult == "\"\"") {
                    return@evaluateJavascript
                }
                val unwrapped = runCatching { json.parseToJsonElement(rawResult).jsonPrimitive.contentOrNull }.getOrNull()
                    ?: return@evaluateJavascript
                if (unwrapped.isBlank()) return@evaluateJavascript
                val obj = runCatching { json.decodeFromString<JsonObject>(unwrapped) }.getOrNull()
                    ?: return@evaluateJavascript

                val isReady = obj["ready"]?.jsonPrimitive?.booleanOrNull == true
                val token = obj["token"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                val refreshToken = obj["refreshToken"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                if (isReady && token.isNotEmpty() && refreshToken.isNotEmpty()) {
                    captured = true
                    hasError = false
                    statusText = "ESPro session captured. Saving…"
                    val session = ESProSession(
                        token = token,
                        refreshToken = refreshToken,
                        campusIds = obj["campusIds"]?.jsonPrimitive?.contentOrNull?.trim()?.ifEmpty { "2" } ?: "2",
                        loginId = obj["loginId"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty(),
                        userName = obj["userName"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty(),
                        capturedAtMillis = IstTime.nowMillis()
                    )
                    onSessionCaptured(session)
                    return@evaluateJavascript
                }

                val rootChildren = obj["rootChildren"]?.jsonPrimitive?.intOrNull ?: -1
                val firstError = obj["firstError"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    .ifEmpty { consoleErrorNote.orEmpty() }
                if (!isLoading) {
                    if (rootChildren > 0) {
                        emptyRootTicks = 0
                        if (hasError) {
                            hasError = false
                            statusText = DEFAULT_ESPRO_STATUS
                        }
                    } else {
                        emptyRootTicks += 1
                        if (firstError.isNotEmpty() || emptyRootTicks >= 4) {
                            hasError = true
                            val webViewNote = detectedChromeMajor?.let { "WebView Chrome $it" } ?: "Android WebView"
                            statusText = if (firstError.isNotEmpty()) {
                                "ESPro page error ($webViewNote): $firstError. Tap Reload or update Android System WebView."
                            } else {
                                "ESPro portal did not render ($webViewNote). Tap Reload or update Android System WebView."
                            }
                        }
                    }
                } else {
                    emptyRootTicks = 0
                }
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            disposed = true
            webViewRef?.stopLoading()
            webViewRef?.destroy()
            webViewRef = null
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            topBar = {
                TopAppBar(
                    title = { Text("Connect ESPro Backup") },
                    navigationIcon = {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Default.Close, contentDescription = "Cancel")
                        }
                    },
                    actions = {
                        IconButton(
                            onClick = {
                                val wv = webViewRef ?: return@IconButton
                                hasError = false
                                consoleErrorNote = null
                                isLoading = true
                                statusText = DEFAULT_ESPRO_STATUS
                                if (wv.url.isNullOrBlank()) {
                                    wv.loadUrl(ESProClient.PORTAL_URL)
                                } else {
                                    wv.reload()
                                }
                            }
                        ) {
                            Icon(Icons.Default.Refresh, contentDescription = "Reload")
                        }
                    }
                )
            }
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .imePadding()
            ) {
                Surface(
                    tonalElevation = 2.dp,
                    color = if (hasError) {
                        MaterialTheme.colorScheme.errorContainer
                    } else {
                        MaterialTheme.colorScheme.surface
                    },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = if (hasError) Icons.Default.Warning else Icons.Default.Security,
                            contentDescription = null,
                            tint = if (hasError) MaterialTheme.colorScheme.error else KpBlue,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = statusText,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (hasError) {
                                MaterialTheme.colorScheme.onErrorContainer
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            },
                            modifier = Modifier.weight(1f)
                        )
                        if (isLoading) {
                            Spacer(Modifier.width(4.dp))
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        }
                    }
                }

                @SuppressLint("SetJavaScriptEnabled")
                AndroidView(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                    factory = { ctx ->
                        WebView(ctx).apply {
                            layoutParams = ViewGroup.LayoutParams(
                                ViewGroup.LayoutParams.MATCH_PARENT,
                                ViewGroup.LayoutParams.MATCH_PARENT
                            )
                            isFocusable = true
                            isFocusableInTouchMode = true
                            requestFocus()

                            val cookieManager = CookieManager.getInstance()
                            cookieManager.setAcceptCookie(true)
                            cookieManager.setAcceptThirdPartyCookies(this, true)

                            val cleanedUa = ESProWebCompat.cleanUserAgent(settings.userAgentString)
                            detectedChromeMajor = ESProWebCompat.parseChromeMajor(cleanedUa)

                            settings.apply {
                                javaScriptEnabled = true
                                domStorageEnabled = true
                                allowContentAccess = true
                                useWideViewPort = true
                                loadWithOverviewMode = true
                                javaScriptCanOpenWindowsAutomatically = true
                                setSupportMultipleWindows(false)
                                mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                                cacheMode = WebSettings.LOAD_DEFAULT
                                if (cleanedUa.isNotBlank()) {
                                    userAgentString = cleanedUa
                                }
                            }

                            webChromeClient = object : WebChromeClient() {
                                override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean {
                                    if (consoleMessage != null &&
                                        consoleMessage.messageLevel() == ConsoleMessage.MessageLevel.ERROR
                                    ) {
                                        val msg = consoleMessage.message().orEmpty()
                                        if (msg.contains("[KP_ESPRO]")) {
                                            val cleanMsg = msg.substringAfter("[KP_ESPRO]").trim()
                                            if (cleanMsg.isNotEmpty() && consoleErrorNote == null) {
                                                post {
                                                    if (!disposed) {
                                                        consoleErrorNote = cleanMsg
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    return super.onConsoleMessage(consoleMessage)
                                }
                            }

                            webViewClient = object : WebViewClient() {
                                override fun shouldInterceptRequest(
                                    view: WebView?,
                                    request: WebResourceRequest?
                                ): WebResourceResponse? {
                                    val req = request ?: return null
                                    val uri = req.url ?: return null
                                    if (!req.isForMainFrame || !req.method.equals("GET", ignoreCase = true)) {
                                        return null
                                    }
                                    if (!ESProWebCompat.isMainPortalPageUrl(uri.scheme, uri.host, uri.port, uri.path)) {
                                        return null
                                    }
                                    val urlStr = uri.toString()
                                    val existingCookies = cookieManager.getCookie(urlStr)
                                    val patched = runCatching {
                                        ESProWebCompat.fetchPatchedPortalHtml(
                                            url = urlStr,
                                            requestHeaders = req.requestHeaders.orEmpty(),
                                            cookieHeader = existingCookies,
                                            effectiveUserAgent = cleanedUa
                                        )
                                    }.getOrNull() ?: return null

                                    if (patched.setCookies.isNotEmpty()) {
                                        for (cookie in patched.setCookies) {
                                            cookieManager.setCookie(urlStr, cookie)
                                        }
                                        cookieManager.flush()
                                    }
                                    return WebResourceResponse(
                                        "text/html",
                                        "UTF-8",
                                        200,
                                        patched.reasonPhrase,
                                        patched.responseHeaders,
                                        ByteArrayInputStream(patched.htmlBytes)
                                    )
                                }

                                override fun onPageStarted(
                                    view: WebView?,
                                    url: String?,
                                    favicon: android.graphics.Bitmap?
                                ) {
                                    isLoading = true
                                }

                                override fun onPageFinished(view: WebView?, url: String?) {
                                    isLoading = false
                                }

                                override fun onReceivedError(
                                    view: WebView?,
                                    request: WebResourceRequest?,
                                    error: WebResourceError?
                                ) {
                                    if (request?.isForMainFrame == true) {
                                        isLoading = false
                                        hasError = true
                                        val desc = error?.description?.toString()?.takeIf { it.isNotBlank() }
                                            ?: "Network error"
                                        statusText = "Could not load ESPro ($desc). Tap Reload to try again."
                                    }
                                }

                                override fun onReceivedHttpError(
                                    view: WebView?,
                                    request: WebResourceRequest?,
                                    errorResponse: WebResourceResponse?
                                ) {
                                    if (request?.isForMainFrame == true) {
                                        val code = errorResponse?.statusCode ?: 0
                                        if (code >= 400) {
                                            isLoading = false
                                            hasError = true
                                            statusText = "ESPro returned HTTP $code. Tap Reload to try again."
                                        }
                                    }
                                }

                                override fun onReceivedSslError(
                                    view: WebView?,
                                    handler: SslErrorHandler?,
                                    error: SslError?
                                ) {
                                    handler?.cancel()
                                    isLoading = false
                                    hasError = true
                                    statusText = "ESPro TLS verification failed (${error?.primaryError ?: "SSL error"}). Check device clock or network."
                                }

                                override fun onRenderProcessGone(
                                    view: WebView?,
                                    detail: RenderProcessGoneDetail?
                                ): Boolean {
                                    isLoading = false
                                    hasError = true
                                    statusText = "WebView renderer stopped unexpectedly. Tap Reload."
                                    return true
                                }
                            }

                            webViewRef = this

                            // Clear cookies & WebStorage cleanly BEFORE navigating so async wipes cannot race with loadUrl.
                            cookieManager.removeAllCookies {
                                cookieManager.flush()
                                WebStorage.getInstance().deleteAllData()
                                post {
                                    if (!disposed) {
                                        clearCache(true)
                                        loadUrl(ESProClient.PORTAL_URL)
                                    }
                                }
                            }
                        }
                    }
                )
            }
        }
    }
}
