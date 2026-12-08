package com.angkit.kpattendance.core.update

import com.angkit.kpattendance.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.Locale
import java.util.concurrent.TimeUnit

@Serializable
data class GitHubReleaseAsset(
    val name: String,
    val size: Long,
    @SerialName("browser_download_url") val browserDownloadUrl: String
)

@Serializable
data class GitHubReleaseInfo(
    @SerialName("tag_name") val tagName: String,
    val name: String,
    val body: String = "",
    @SerialName("html_url") val htmlUrl: String,
    @SerialName("published_at") val publishedAt: String? = null,
    val assets: List<GitHubReleaseAsset> = emptyList()
) {
    val apkDownloadUrl: String?
        get() = assets.firstOrNull { it.name.lowercase(Locale.US).endsWith(".apk") }?.browserDownloadUrl

    val ipaDownloadUrl: String?
        get() = assets.firstOrNull { it.name.lowercase(Locale.US).endsWith(".ipa") }?.browserDownloadUrl

    val macDownloadUrl: String?
        get() = assets.firstOrNull {
            val lower = it.name.lowercase(Locale.US)
            lower.endsWith(".zip") && lower.contains("macos")
        }?.browserDownloadUrl
}

object AppVersionUtils {
    const val REPOSITORY_SLUG = "ongkiii/KPAttendance"
    const val RELEASES_URL = "https://github.com/ongkiii/KPAttendance/releases"
    const val LATEST_RELEASE_API_URL = "https://api.github.com/repos/ongkiii/KPAttendance/releases/latest"

    val currentVersion: String get() = BuildConfig.VERSION_NAME
    val currentBuildNumber: Int get() = BuildConfig.VERSION_CODE
    val versionDisplayString: String get() = "v$currentVersion (build $currentBuildNumber)"

    fun isNewerVersion(candidate: String, thanCurrent: String): Boolean {
        val lhs = parseVersionComponents(candidate)
        val rhs = parseVersionComponents(thanCurrent)
        val maxCount = maxOf(lhs.size, rhs.size)
        if (maxCount == 0) return false
        for (index in 0 until maxCount) {
            val l = lhs.getOrElse(index) { 0 }
            val r = rhs.getOrElse(index) { 0 }
            if (l != r) return l > r
        }
        return false
    }

    private fun parseVersionComponents(raw: String): List<Int> {
        var cleaned = raw.trim()
        if (cleaned.startsWith("v", ignoreCase = true)) {
            cleaned = cleaned.drop(1)
        }
        cleaned = cleaned.substringBefore('-').substringBefore('+')
        if (cleaned.isEmpty()) return emptyList()
        return cleaned.split('.').map { it.toIntOrNull() ?: 0 }
    }
}

data class ReleaseCheckResult(
    val release: GitHubReleaseInfo?,
    val hasUpdateAvailable: Boolean,
    val errorMessage: String?
)

class ReleaseUpdater(
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    suspend fun checkForUpdates(): ReleaseCheckResult = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(AppVersionUtils.LATEST_RELEASE_API_URL)
            .header("Accept", "application/vnd.github+json")
            .header("User-Agent", "KPAttendance-Android/${AppVersionUtils.currentVersion}")
            .build()

        try {
            httpClient.newCall(request).execute().use { res ->
                if (res.code == 404) {
                    return@withContext ReleaseCheckResult(null, false, "No published releases yet on GitHub.")
                }
                if (res.code !in 200..299) {
                    return@withContext ReleaseCheckResult(null, false, "GitHub Releases returned HTTP ${res.code}.")
                }
                val body = res.body?.string().orEmpty()
                val decoded = json.decodeFromString<GitHubReleaseInfo>(body)
                val newer = AppVersionUtils.isNewerVersion(decoded.tagName, AppVersionUtils.currentVersion)
                ReleaseCheckResult(decoded, newer, null)
            }
        } catch (t: Throwable) {
            ReleaseCheckResult(null, false, "Unable to check updates: ${t.localizedMessage ?: t.javaClass.simpleName}")
        }
    }
}
