package com.angkit.kpattendance

import com.angkit.kpattendance.core.model.ESProSession
import com.angkit.kpattendance.core.network.ESProClient
import com.angkit.kpattendance.core.network.ESProException
import kotlinx.coroutines.test.runTest
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ESProClientRetryTest {

    @Test
    fun `refreshAccessToken attaches ESPro headers and recovers from transient 502s`() = runTest {
        var attempts = 0
        var authHeader: String? = null
        var jwtId: String? = null
        var campusIds: String? = null
        var jwtType: String? = null

        val mockOkHttp = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                val req = chain.request()
                attempts += 1
                authHeader = req.header("Authorization")
                jwtId = req.header("x_jwt_id")
                campusIds = req.header("__campus_ids")
                jwtType = req.header("x_jwt_type")

                val code = if (attempts < 3) 502 else 200
                val body = if (code == 200) {
                    """{"token":"fresh.jwt.token","refreshToken":"fresh.rt"}"""
                } else {
                    "Bad Gateway"
                }
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(code)
                    .message(if (code == 200) "OK" else "Bad Gateway")
                    .body(body.toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        val client = ESProClient(baseClient = mockOkHttp, retryDelaysMillis = listOf(1L, 1L))
        val updated = client.refreshAccessToken(
            ESProSession(token = "old.jwt", refreshToken = "old.rt", campusIds = "2,3")
        )

        assertEquals(3, attempts)
        assertEquals("Bearer old.jwt", authHeader)
        assertEquals("1", jwtId)
        assertEquals("2,3", campusIds)
        assertEquals("EMP", jwtType)
        assertEquals("fresh.jwt.token", updated.token)
        assertEquals("fresh.rt", updated.refreshToken)
    }

    @Test
    fun `refreshAccessToken maps HTTP 400 to SessionExpired`() = runTest {
        val mockOkHttp = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(400)
                    .message("Bad Request")
                    .body("""{"errorCode":0,"errorMsg":"Sorry, something went wrong..","success":false}""".toResponseBody("application/json".toMediaType()))
                    .build()
            })
            .build()

        val client = ESProClient(baseClient = mockOkHttp, retryDelaysMillis = emptyList())
        val err = runCatching {
            client.refreshAccessToken(ESProSession(token = "old.jwt", refreshToken = "expired.rt"))
        }.exceptionOrNull()

        assertTrue(err is ESProException.SessionExpired)
    }

    @Test
    fun `persistent 502 during refresh throws UnexpectedResponse without marking expired`() = runTest {
        var attempts = 0
        val mockOkHttp = OkHttpClient.Builder()
            .addInterceptor(Interceptor { chain ->
                attempts += 1
                Response.Builder()
                    .request(chain.request())
                    .protocol(Protocol.HTTP_1_1)
                    .code(502)
                    .message("Bad Gateway")
                    .body("Bad Gateway".toResponseBody("text/plain".toMediaType()))
                    .build()
            })
            .build()

        val client = ESProClient(baseClient = mockOkHttp, retryDelaysMillis = listOf(1L, 1L))
        val err = runCatching {
            client.refreshAccessToken(ESProSession(token = "old.jwt", refreshToken = "valid.rt"))
        }.exceptionOrNull()

        assertEquals(3, attempts)
        assertTrue(err is ESProException.UnexpectedResponse)
        assertFalse(err is ESProException.SessionExpired)
        assertTrue(err?.message.orEmpty().contains("HTTP 502"))
        assertTrue(err?.message.orEmpty().contains("temporarily unavailable"))
    }
}
