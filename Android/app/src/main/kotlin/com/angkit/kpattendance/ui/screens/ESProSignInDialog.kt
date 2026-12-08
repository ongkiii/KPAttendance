package com.angkit.kpattendance.ui.screens

import android.annotation.SuppressLint
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Security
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
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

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
    if (token.length > 20 && refreshToken.length > 10 && (isLoggedIn || userName.length > 0 || loginId.length > 0)) {
      return JSON.stringify({ token, refreshToken, campusIds, loginId, userName });
    }
  } catch (e) {}
  return '';
})();
"""

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ESProSignInDialog(
    onSessionCaptured: (ESProSession) -> Unit,
    onDismiss: () -> Unit
) {
    var isLoading by remember { mutableStateOf(true) }
    var statusText by remember {
        mutableStateOf("Sign in directly to ESPro (complete reCAPTCHA if prompted). ESPro is kept strictly as secondary backup.")
    }
    var captured by remember { mutableStateOf(false) }
    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    val json = remember { Json { ignoreUnknownKeys = true } }

    LaunchedEffect(webViewRef, captured) {
        val wv = webViewRef ?: return@LaunchedEffect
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
                val token = obj["token"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                val refreshToken = obj["refreshToken"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                if (token.isNotEmpty() && refreshToken.isNotEmpty()) {
                    captured = true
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
                }
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose {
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
                    }
                )
            }
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
            ) {
                Surface(tonalElevation = 2.dp, modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.Security,
                            contentDescription = null,
                            tint = KpBlue,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = statusText,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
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
                        CookieManager.getInstance().removeAllCookies(null)
                        WebStorage.getInstance().deleteAllData()
                        WebView(ctx).apply {
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            settings.useWideViewPort = true
                            settings.loadWithOverviewMode = true
                            webChromeClient = WebChromeClient()
                            webViewClient = object : WebViewClient() {
                                override fun onPageStarted(view: WebView?, url: String?, favicon: android.graphics.Bitmap?) {
                                    isLoading = true
                                }

                                override fun onPageFinished(view: WebView?, url: String?) {
                                    isLoading = false
                                }
                            }
                            loadUrl(ESProClient.PORTAL_URL)
                            webViewRef = this
                        }
                    }
                )
            }
        }
    }
}
