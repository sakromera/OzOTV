package com.ozotv.byd.data

import android.content.Context
import android.util.Log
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
import java.security.MessageDigest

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
        private const val KEY_PROVIDER_PROFILE_DATA_PREFIX = "provider_profile_data_"
        private const val KEY_PROVIDER_SCOPE_MIGRATION_VERSION = "provider_scope_migration_version"
        private const val CURRENT_MIGRATION_VERSION = 1
        const val CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L

        val defaultProfiles = listOf(
            UserProfile(id = "profile-main", name = "Driver / Family", isKids = false, avatarColorHex = 0xFF06B6D4L),
            UserProfile(id = "profile-kids", name = "Kids Lounge", isKids = true, avatarColorHex = 0xFFF59E0BL)
        )

        /** Collision-resistant SHA-256 storage key (128-bit hex) preserving case-sensitive accountKeys. */
        fun providerScopeHash(accountKey: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(accountKey.trim().toByteArray(Charsets.UTF_8))
            val sb = StringBuilder(32)
            for (i in 0 until 16) {
                sb.append(String.format("%02x", digest[i]))
            }
            return sb.toString()
        }
    }

    fun loadSettings(): AppSettings {
        val raw = prefs.getString(KEY_SETTINGS, null) ?: return AppSettings()
        return runCatching { json.decodeFromString<AppSettings>(raw) }.getOrDefault(AppSettings())
    }

    fun saveSettings(settings: AppSettings) {
        prefs.edit().putString(KEY_SETTINGS, json.encodeToString(settings)).apply()
    }

    fun loadProviders(selectedId: String?): List<ProviderProfile> {
        val raw = prefs.getString(KEY_PROVIDERS, null) ?: return listOf(DemoCatalog.demoProvider)
        val parsed = try {
            json.decodeFromString<List<ProviderProfile>>(raw)
        } catch (_: kotlinx.serialization.SerializationException) {
            Log.e("LocalStore", "Could not read saved providers")
            return listOf(DemoCatalog.demoProvider)
        }
        val migrated = ProviderProfile.migrateSaved(parsed, selectedId)
        if (migrated != parsed) saveProviders(migrated)
        return migrated.ifEmpty { listOf(DemoCatalog.demoProvider) }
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

    private fun scopedProfileDataKey(profileId: String, providerAccountKey: String): String {
        return "${KEY_PROVIDER_PROFILE_DATA_PREFIX}${providerScopeHash(providerAccountKey)}_$profileId"
    }

    fun loadProfileData(profileId: String, providerAccountKey: String): ProfileDataBundle {
        val raw = prefs.getString(scopedProfileDataKey(profileId, providerAccountKey), null)
            ?: return ProfileDataBundle()
        return runCatching { json.decodeFromString<ProfileDataBundle>(raw) }.getOrDefault(ProfileDataBundle())
    }

    fun saveProfileData(profileId: String, providerAccountKey: String, data: ProfileDataBundle) {
        val encoded = runCatching { json.encodeToString(data) }.getOrNull() ?: return
        prefs.edit().putString(scopedProfileDataKey(profileId, providerAccountKey), encoded).apply()
    }

    /**
     * One-time idempotent migration for existing users: attaches legacy unscoped profile data
     * (favourites, watch later, watch history) to the currently active provider without touching AppSettings or profiles.
     */
    fun migrateLegacyProfileDataIfNeeded(activeProviderAccountKey: String, profileIds: List<String>): Boolean {
        if (prefs.getInt(KEY_PROVIDER_SCOPE_MIGRATION_VERSION, 0) >= CURRENT_MIGRATION_VERSION) {
            return false
        }
        val editor = prefs.edit()
        for (profileId in profileIds) {
            val legacyRaw = prefs.getString(KEY_PROFILE_DATA_PREFIX + profileId, null) ?: continue
            val scopedKey = scopedProfileDataKey(profileId, activeProviderAccountKey)
            if (!prefs.contains(scopedKey)) {
                editor.putString(scopedKey, legacyRaw)
            }
        }
        editor.putInt(KEY_PROVIDER_SCOPE_MIGRATION_VERSION, CURRENT_MIGRATION_VERSION)
        editor.apply()
        return true
    }

    /**
     * Permanently deletes provider-attached watch history, favourites, Watch Later, and catalog cache
     * across all user profiles when a saved provider is deleted.
     */
    fun purgeProviderData(providerAccountKey: String, profileIds: List<String>) {
        val editor = prefs.edit()
        for (profileId in profileIds) {
            editor.remove(scopedProfileDataKey(profileId, providerAccountKey))
        }
        editor.apply()
        clearCachedLibrary(providerAccountKey)
    }

    @OptIn(ExperimentalSerializationApi::class)
    fun loadCachedLibrary(accountKey: String): CachedLibrarySnapshot? {
        val file = cacheFile(accountKey)
        if (!file.exists()) return null
        val decoded = runCatching {
            BufferedInputStream(file.inputStream()).use { input ->
                json.decodeFromStream<CachedLibrarySnapshot>(input)
            }
        }.getOrNull() ?: return null
        return if (decoded.accountKey == accountKey) decoded else null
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
        val safeName = providerScopeHash(accountKey)
        return File(context.cacheDir, "library_cache_$safeName.json")
    }
}
