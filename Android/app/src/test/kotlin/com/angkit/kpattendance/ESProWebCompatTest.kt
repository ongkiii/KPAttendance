package com.angkit.kpattendance

import com.angkit.kpattendance.ui.screens.ESProWebCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ESProWebCompatTest {

    @Test
    fun `injectHeadCompat inserts polyfills after head and before module script`() {
        val raw = """
            <!doctype html>
            <html lang="en">
              <head>
                <meta charset="UTF-8" />
                <script type="module" crossorigin src="/ERP/assets/index-BPEdVP-0.js"></script>
              </head>
              <body><div id="root"></div></body>
            </html>
        """.trimIndent()

        val patched = ESProWebCompat.injectHeadCompat(raw)
        val compatIdx = patched.indexOf(ESProWebCompat.COMPAT_MARKER_ID)
        val moduleIdx = patched.indexOf("""type="module"""")

        assertTrue("compat script should exist", compatIdx != -1)
        assertTrue("module script should still exist", moduleIdx != -1)
        assertTrue("compat polyfills must run before module script", compatIdx < moduleIdx)
        assertTrue(patched.contains("structuredClone"))
        assertTrue(patched.contains("Object.hasOwn"))
        assertTrue(patched.contains("@supports not (color: color-mix(in srgb, red 50%, blue))"))
        assertEquals("injection must be idempotent", patched, ESProWebCompat.injectHeadCompat(patched))
    }

    @Test
    fun `injectHeadCompat handles head attributes and missing head`() {
        val upperHead = "<HTML><HEAD data-test=\"1\"><script type=\"module\" src=\"a.js\"></script></HEAD><BODY></BODY></HTML>"
        val patchedUpper = ESProWebCompat.injectHeadCompat(upperHead)
        assertTrue(patchedUpper.indexOf(ESProWebCompat.COMPAT_MARKER_ID) < patchedUpper.indexOf("type=\"module\""))

        val noHead = "<html><body><div id=\"root\"></div></body></html>"
        val patchedNoHead = ESProWebCompat.injectHeadCompat(noHead)
        assertTrue(patchedNoHead.contains("<head>"))
        assertTrue(patchedNoHead.contains(ESProWebCompat.COMPAT_MARKER_ID))
    }

    @Test
    fun `isMainPortalPageUrl matches only main HTTPS portal document`() {
        assertTrue(ESProWebCompat.isMainPortalPageUrl("https", "espro.christuniversity.in", -1, "/ERP/"))
        assertTrue(ESProWebCompat.isMainPortalPageUrl("HTTPS", "ESPRO.CHRISTUNIVERSITY.IN", 443, "/ERP/index.html"))

        assertFalse(ESProWebCompat.isMainPortalPageUrl("http", "espro.christuniversity.in", -1, "/ERP/"))
        assertFalse(ESProWebCompat.isMainPortalPageUrl("https", "espro.christuniversity.in", 81, "/ERP/"))
        assertFalse(ESProWebCompat.isMainPortalPageUrl("https", "espro.christuniversity.in", -1, "/ERP/assets/index.js"))
        assertFalse(ESProWebCompat.isMainPortalPageUrl("https", "espro.christuniversity.in", -1, "/ERP"))
        assertFalse(ESProWebCompat.isMainPortalPageUrl("https", "example.com", -1, "/ERP/"))
    }

    @Test
    fun `cleanUserAgent strips wv marker and parseChromeMajor extracts version`() {
        val raw = "Mozilla/5.0 (Linux; Android 12; sdk_gphone64_arm64 Build/SE1A.220826.008; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/91.0.4472.114 Mobile Safari/537.36"
        val cleaned = ESProWebCompat.cleanUserAgent(raw)
        assertFalse(cleaned.contains("; wv"))
        assertTrue(cleaned.contains("Chrome/91.0.4472.114"))
        assertEquals(91, ESProWebCompat.parseChromeMajor(cleaned))
        assertNull(ESProWebCompat.parseChromeMajor("CustomUA/1.0"))
    }

    @Test
    fun `filterResponseHeaders omits stale framing and transport headers`() {
        val rawHeaders = mapOf(
            "Content-Type" to listOf("text/html; charset=utf-8"),
            "Content-Length" to listOf("14101"),
            "Content-Encoding" to listOf("gzip"),
            "Transfer-Encoding" to listOf("chunked"),
            "X-Frame-Options" to listOf("DENY"),
            "Set-Cookie" to listOf("a=1; Path=/"),
            "ETag" to listOf("\"abc\"")
        )
        val filtered = ESProWebCompat.filterResponseHeaders(rawHeaders)
        assertEquals("text/html; charset=utf-8", filtered["Content-Type"])
        assertEquals("\"abc\"", filtered["ETag"])
        assertFalse(filtered.containsKey("Content-Length"))
        assertFalse(filtered.containsKey("Content-Encoding"))
        assertFalse(filtered.containsKey("Transfer-Encoding"))
        assertFalse(filtered.containsKey("X-Frame-Options"))
        assertFalse(filtered.containsKey("Set-Cookie"))
    }
}
