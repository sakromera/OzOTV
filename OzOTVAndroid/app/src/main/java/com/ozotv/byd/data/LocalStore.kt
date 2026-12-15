package com.ozotv.byd.data

import android.content.Context
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.CachedLibrarySnapshot
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.UserProfile
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromStream
import kotlinx.serialization.json.encodeToStream
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File

class LocalStore(private val context: Context) {
    private val prefs = context.getSharedPreferences("ozotv_byd_prefs", Context.MODE_PRIVATE)
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    companion object {
        private const val KEY_PROVIDERS = "saved_providers"
        private const val KEY_PROFILES = "user_profiles"
        private const val KEY_SETTINGS = "app_settings"
        private const val KEY_PROFILE_DATA_PREFIX = "profile_data_"
        const val CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L

        val defaultProfiles = listOf(
            UserProfile(id = "profile-main", name = "Driver / Family", isKids = false, avatarColorHex = 0xFF06B6D4L),
            UserProfile(id = "profile-kids", name = "Kids Lounge", isKids = true, avatarColorHex = 0xFFF59E0BL)
        )
    }

    fun loadSettings(): AppSettings {
        val raw = prefs.getString(KEY_SETTINGS, null) ?: return AppSettings()
        return runCatching { json.decodeFromString<AppSettings>(raw) }.getOrDefault(AppSettings())
    }

    fun saveSettings(settings: AppSettings) {
        prefs.edit().putString(KEY_SETTINGS, json.encodeToString(settings)).apply()
    }

    fun loadProviders(): List<ProviderProfile> {
        val raw = prefs.getString(KEY_PROVIDERS, null) ?: return listOf(DemoCatalog.demoProvider)
        val parsed = runCatching { json.decodeFromString<List<ProviderProfile>>(raw) }.getOrNull()
        return if (parsed.isNullOrEmpty()) listOf(DemoCatalog.demoProvider) else parsed
    }

    fun saveProviders(providers: List<ProviderProfile>) {
        prefs.edit().putString(KEY_PROVIDERS, json.encodeToString(providers)).apply()
    }

    fun loadUserProfiles(): List<UserProfile> {
        val raw = prefs.getString(KEY_PROFILES, null) ?: return defaultProfiles
        val parsed = runCatching { json.decodeFromString<List<UserProfile>>(raw) }.getOrNull()
        return if (parsed.isNullOrEmpty()) defaultProfiles else parsed
    }

    fun saveUserProfiles(profiles: List<UserProfile>) {
        prefs.edit().putString(KEY_PROFILES, json.encodeToString(profiles)).apply()
    }

    fun loadProfileData(profileId: String): ProfileDataBundle {
        val raw = prefs.getString(KEY_PROFILE_DATA_PREFIX + profileId, null) ?: return ProfileDataBundle()
        return runCatching { json.decodeFromString<ProfileDataBundle>(raw) }.getOrDefault(ProfileDataBundle())
    }

    fun saveProfileData(profileId: String, data: ProfileDataBundle) {
        prefs.edit().putString(KEY_PROFILE_DATA_PREFIX + profileId, json.encodeToString(data)).apply()
    }

    @OptIn(ExperimentalSerializationApi::class)
    fun loadCachedLibrary(accountKey: String): CachedLibrarySnapshot? {
        val file = cacheFile(accountKey)
        if (!file.exists()) return null
        return runCatching {
            BufferedInputStream(file.inputStream()).use { input ->
                json.decodeFromStream<CachedLibrarySnapshot>(input)
            }
        }.getOrNull()
    }

    @OptIn(ExperimentalSerializationApi::class)
    fun saveCachedLibrary(snapshot: CachedLibrarySnapshot) {
        runCatching {
            val target = cacheFile(snapshot.accountKey)
            target.parentFile?.mkdirs()
            // Write atomically via temp file so sudden vehicle ignition power-off never corrupts cache.
            val tmp = File(target.parentFile, "${target.name}.tmp")
            BufferedOutputStream(tmp.outputStream()).use { output ->
                json.encodeToStream(snapshot, output)
                output.flush()
            }
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
        }
    }

    fun clearCachedLibrary(accountKey: String) {
        runCatching { cacheFile(accountKey).delete() }
    }

    private fun cacheFile(accountKey: String): File {
        val safeName = accountKey.hashCode().toUInt().toString(16)
        return File(context.cacheDir, "library_cache_$safeName.json")
    }
}
