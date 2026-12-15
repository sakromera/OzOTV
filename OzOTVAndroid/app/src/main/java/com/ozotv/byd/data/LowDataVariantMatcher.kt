package com.ozotv.byd.data

import com.ozotv.byd.model.StreamItem

/**
 * Matches lower-bandwidth sibling streams (SD / LOW / HD) when Low Data Mode is active
 * (e.g., on a BYD mobile hotspot).
 */
object LowDataVariantMatcher {
    data class Match(
        val variant: StreamItem,
        val qualityLabel: String
    )

    private val qualityTokenRegex = Regex(
        """\b(4k|uhd|2160p|fhd|1080p|full\s*hd|hd|720p|sd|480p|360p|low|lq|hevc|h\.?265|raw|vip|60fps)\b""",
        RegexOption.IGNORE_CASE
    )
    private val bracketNoiseRegex = Regex("""[\[\(\|\-\]\):]+""")
    private val multiSpaceRegex = Regex("""\s+""")

    fun qualityRank(name: String): Pair<Int, String> {
        val lower = name.lowercase()
        return when {
            lower.contains("360p") || lower.contains(" low") || lower.endsWith("low") || lower.contains(" lq") -> 1 to "LOW"
            lower.contains(" sd") || lower.endsWith("sd") || lower.contains("480p") || lower.contains("[sd]") -> 2 to "SD"
            lower.contains("720p") || (lower.contains(" hd") && !lower.contains("fhd") && !lower.contains("uhd") && !lower.contains("full hd")) -> 3 to "HD"
            lower.contains("fhd") || lower.contains("1080p") || lower.contains("full hd") -> 4 to "FHD"
            lower.contains("4k") || lower.contains("uhd") || lower.contains("2160p") -> 5 to "4K"
            else -> 3 to "STD"
        }
    }

    fun canonicalBaseName(name: String): String {
        val withoutQuality = qualityTokenRegex.replace(name, " ")
        val withoutNoise = bracketNoiseRegex.replace(withoutQuality, " ")
        return multiSpaceRegex.replace(withoutNoise, " ").trim().lowercase()
    }

    fun preferredLowDataVariant(item: StreamItem, pool: List<StreamItem>): Match? {
        val base = canonicalBaseName(item.name)
        if (base.length < 3) return null
        val (currentRank, _) = qualityRank(item.name)
        if (currentRank <= 2) return null

        // Fast substring anchor so we skip regex normalization for 99% of non-matching streams in 50k+ pools.
        val anchorToken = base.split(' ').firstOrNull { it.length >= 3 } ?: base
        var bestCandidate: StreamItem? = null
        var bestRank = currentRank
        var bestLabel = ""

        for (candidate in pool) {
            if (candidate.id == item.id) continue
            if (!candidate.name.contains(anchorToken, ignoreCase = true)) continue
            val (rank, label) = qualityRank(candidate.name)
            if (rank >= bestRank) continue
            if (canonicalBaseName(candidate.name) == base) {
                bestCandidate = candidate
                bestRank = rank
                bestLabel = label
                if (bestRank == 1) break
            }
        }
        return bestCandidate?.let { Match(variant = it, qualityLabel = bestLabel) }
    }
}
