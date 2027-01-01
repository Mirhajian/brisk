package io.github.mirhajian.brisk

import android.content.Context
import org.json.JSONArray

/**
 * Process-wide + persisted bounded ring buffer of notified event keys so
 * foreground Flutter/Rust notifications and background [BriskSyncService]
 * notifications never duplicate the same Matrix event.
 */
object BriskNotifDedupe {

    private const val PREFS_NAME = "brisk_notif_dedupe"
    private const val KEY_IDS = "recent_event_keys"
    private const val MAX_ENTRIES = 300

    private val lock = Any()
    private val cache = LinkedHashSet<String>()
    private var loaded = false

    fun record(context: Context, key: String) {
        if (key.isBlank()) return
        synchronized(lock) {
            ensureLoaded(context)
            if (cache.remove(key)) {
                cache.add(key)
                return
            }
            cache.add(key)
            trimLocked()
            persistLocked(context)
        }
    }

    fun markIfNew(context: Context, key: String): Boolean {
        if (key.isBlank()) return true
        synchronized(lock) {
            ensureLoaded(context)
            if (cache.contains(key)) {
                return false
            }
            cache.add(key)
            trimLocked()
            persistLocked(context)
            return true
        }
    }

    fun clear(context: Context) {
        synchronized(lock) {
            cache.clear()
            loaded = true
            context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .clear()
                .apply()
        }
    }

    private fun ensureLoaded(context: Context) {
        if (loaded) return
        loaded = true
        val raw = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_IDS, null)
            ?: return
        try {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val item = arr.optString(i, "")
                if (item.isNotEmpty()) {
                    cache.add(item)
                }
            }
            trimLocked()
        } catch (_: Exception) {
            cache.clear()
        }
    }

    private fun trimLocked() {
        while (cache.size > MAX_ENTRIES) {
            val first = cache.iterator().next()
            cache.remove(first)
        }
    }

    private fun persistLocked(context: Context) {
        val arr = JSONArray()
        for (item in cache) {
            arr.put(item)
        }
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_IDS, arr.toString())
            .apply()
    }
}
