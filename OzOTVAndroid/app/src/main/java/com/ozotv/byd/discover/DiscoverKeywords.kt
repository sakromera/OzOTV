package com.ozotv.byd.discover

/** Words that provider categories and titles use, matched in lowercase. Taken from the iPhone and Apple TV apps' tables. */
internal object DiscoverKeywords {
    val languages = mapOf(
        "en" to listOf(
            "english", " usa ", " uk ", "hollywood", "american", "british", " en|", "|en", " en ", " en:", " en-", "[en]", "(en)",
            " eng ", "اجنبي", "أجنبي", "اجنبية", "أجنبية", "انجليزي", "إنجليزي", "هوليوود", "foreign"
        ),
        "ar" to listOf(
            "arab", "arabic", "عربي", "عربى", "عربية", "مصري", "مصرية", "خليجي", "خليجية", "شامي", "سوري", "سورية", "لبناني", "لبنانية",
            "مغربي", "تونس", "جزائر", "رمضان", "shahid", "شاهد", "rotana", "روتانا", "watchit", "watch it", "weyak", "mbc", " ar|",
            "|ar", " ar ", " ar:", " ar-", "[ar]", "(ar)", " ara "
        ),
        "tr" to listOf(
            "turk", "turkish", "türk", "ترك", "trkiye", "türkiye", "dublaj", " tr|", "|tr", " tr ", " tr:", " tr-", "[tr]", "(tr)"
        ),
        "fr" to listOf(
            "french", "français", "francais", "vostfr", "فرنسي", "فرنسية", " fr|", "|fr", " fr ", " fr:", " fr-", "[fr]", "(fr)"
        ),
        "es" to listOf(
            "spanish", "español", "espanol", "latino", "castellano", "اسباني", "إسباني", " es|", "|es", " es ", " es:", " es-", "[es]",
            "(es)"
        ),
        "de" to listOf(
            "german", "deutsch", "ألماني", "الماني", " de|", "|de", " de ", " de:", " de-", "[de]", "(de)"
        ),
        "ko" to listOf(
            "korean", "korea", "k-drama", "kdrama", "asian", "japan", "anime", "كوري", "كورية", "آسيوي", "اسيوي", "ياباني", " ko|",
            "|ko", " jp|", "|jp"
        ),
        "hi" to listOf(
            "hindi", "bollywood", "indian", "india", "هندي", "هندية", "بوليوود", " in|", "|in", " hi|", "|hi"
        )
    )

    val genres = mapOf(
        "action" to listOf(
            "action", "adventure", "أكشن", "اكشن", "مغامر", "aksiyon", "acción"
        ),
        "drama" to listOf(
            "drama", "دراما", "drame"
        ),
        "comedy" to listOf(
            "comedy", "كوميد", "comédie", "comedia", "komedi", "komödie"
        ),
        "thriller" to listOf(
            "thriller", "crime", "mystery", "جريم", "إثارة", "اثارة", "غموض", "gerilim", "krimi"
        ),
        "scifi" to listOf(
            "sci-fi", "scifi", "science fiction", "fantasy", "خيال", "فانتاز", "bilim kurgu", "fantasia"
        ),
        "horror" to listOf(
            "horror", "رعب", "horreur", "terror", "korku"
        ),
        "documentary" to listOf(
            "docu", "documentary", "وثائق", "belgesel", "doku"
        ),
        "romance" to listOf(
            "romance", "romantic", "رومانس", "romantik"
        ),
        "animation" to listOf(
            "animation", "anime", "أنمي", "انمي", "رسوم", "كرتون", "cartoon", "animasyon"
        ),
        "kids" to listOf(
            "kids", "family", "children", "disney", "pixar", "أطفال", "اطفال", "عائل", "çocuk", "kinder", "enfant", "infantil"
        )
    )

    val moods = mapOf(
        "smart" to listOf(
            "sci-fi", "scifi", "mystery", "thriller", "mind", "psychological", "noir", "detective", "غموض"
        ),
        "adrenaline" to listOf(
            "action", "adventure", "superhero", "spy", "heist", "war", "martial", "fast", "أكشن"
        ),
        "gritty" to listOf(
            "crime", "thriller", "horror", "noir", "dark", "mafia", "gangster", "جريم", "رعب"
        ),
        "feelgood" to listOf(
            "comedy", "family", "romance", "animation", "musical", "feel", "كوميد", "عائلي"
        ),
        "epic" to listOf(
            "4k", "uhd", "imax", "dolby", "fantasy", "sci-fi", "epic", "blockbuster", "marvel", "star wars", "history"
        ),
        "truestory" to listOf(
            "docu", "documentary", "biography", "biopic", "history", "true", "crime", "وثائق", "تاريخ"
        )
    )

    val englishStudios = listOf(
        "netflix", "apple tv", "hbo", "amazon", "prime", "disney", "pixar", "marvel", "paramount", "peacock", "showtime", "starz", "a24",
        "box office", "oscar", "imdb", "نتفلكس", "نتفليكس"
    )

    val arabicLabelsForForeignTitles = listOf(
        "اجنبي", "أجنبي", "اجنبية", "أجنبية", "مترجم", "مترجمة", "انجليزي", "إنجليزي", "هوليوود"
    )
}
