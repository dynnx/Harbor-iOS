import Foundation

// Swift port of `harbor-core/src/parser.rs` (release-name parser). Regexes and tables are copied verbatim.

enum StreamParser {

    // MARK: Tables

    static let trustedGroups: Set<String> = [
        "FRDS", "FRAMESTOR", "FORM", "EVO", "RARBG", "ETHEL", "FLUX", "QXR", "MEGUSTA",
        "ION10", "PSA", "AMIABLE", "GALAXYRG", "WEBDV", "RZEROX", "SIC", "TGX", "NTB",
        "NTG", "TEPES", "GECKOS", "SUCCESSFULCRAB", "SUBSPLEASE", "ERAI", "ERAIRAWS",
        "JUDAS", "ASW", "EMBER", "ANE", "CLEO", "BEATRICERAWS", "AKIHITO", "VODES",
        "NANDESUKA", "SMOL", "TENRAISENSEI", "GST", "ANIMEKAIZOKU", "REINFORCE", "RAWS",
        "OZR", "PURGATORY", "SHK", "KOTUWA", "KIRION", "COMMIE", "DAMEDESUYO", "MTBB",
        "GJM", "SOFCJ",
    ]

    static func isTrustedGroup(_ normalized: String?) -> Bool {
        guard let n = normalized else { return false }
        return trustedGroups.contains(n)
    }

    static let langTokens: [String: String] = [
        "ENG": "English", "ENGLISH": "English",
        "ITA": "Italian", "ITALIAN": "Italian",
        "RUS": "Russian", "RUSSIAN": "Russian",
        "HIN": "Hindi", "HINDI": "Hindi",
        "ESP": "Spanish", "SPA": "Spanish", "SPANISH": "Spanish",
        "LAT": "Spanish", "LATINO": "Spanish", "CASTELLANO": "Spanish",
        "KOR": "Korean", "KOREAN": "Korean",
        "JPN": "Japanese", "JAPANESE": "Japanese", "JAP": "Japanese",
        "CHN": "Chinese", "CHI": "Chinese", "CHINESE": "Chinese",
        "ZHO": "Chinese", "MAN": "Chinese", "MANDARIN": "Chinese",
        "CANTONESE": "Chinese",
        "POR": "Portuguese", "PORTUGUESE": "Portuguese",
        "PTBR": "Portuguese", "DUBLADO": "Portuguese",
        "GER": "German", "GERMAN": "German", "DEU": "German",
        "FRA": "French", "FRENCH": "French", "FRE": "French",
        "VFF": "French", "VFQ": "French", "VOSTFR": "French",
        "TUR": "Turkish", "TURKISH": "Turkish",
        "ARA": "Arabic", "ARABIC": "Arabic",
        "TAM": "Tamil", "TAMIL": "Tamil",
        "TEL": "Telugu", "TELUGU": "Telugu",
        "CES": "Czech", "CZECH": "Czech", "CZE": "Czech",
        "DAN": "Danish", "DANISH": "Danish",
        "FIN": "Finnish", "FINNISH": "Finnish",
        "HEB": "Hebrew", "HEBREW": "Hebrew",
        "HUN": "Hungarian", "HUNGARIAN": "Hungarian",
        "NLD": "Dutch", "DUTCH": "Dutch", "DUT": "Dutch",
        "NOR": "Norwegian", "NORWEGIAN": "Norwegian",
        "POL": "Polish", "POLISH": "Polish",
        "RON": "Romanian", "ROMANIAN": "Romanian", "ROM": "Romanian",
        "SWE": "Swedish", "SWEDISH": "Swedish",
        "THA": "Thai", "THAI": "Thai",
        "UKR": "Ukrainian", "UKRAINIAN": "Ukrainian",
        "VIE": "Vietnamese", "VIETNAMESE": "Vietnamese",
    ]

    static let flagToLanguage: [String: String] = [
        "US": "English", "GB": "English", "CA": "English", "AU": "English",
        "NZ": "English", "IE": "English",
        "ES": "Spanish", "MX": "Spanish", "AR": "Spanish", "CO": "Spanish",
        "PE": "Spanish", "CL": "Spanish",
        "IT": "Italian",
        "DE": "German", "AT": "German", "CH": "German",
        "FR": "French", "BE": "French", "LU": "French",
        "JP": "Japanese",
        "KR": "Korean", "KP": "Korean",
        "CN": "Chinese", "HK": "Chinese", "TW": "Chinese", "SG": "Chinese",
        "PT": "Portuguese", "BR": "Portuguese",
        "RU": "Russian", "BY": "Russian",
        "IN": "Hindi", "PK": "Hindi",
        "SA": "Arabic", "AE": "Arabic", "EG": "Arabic", "IQ": "Arabic",
        "JO": "Arabic", "KW": "Arabic", "LB": "Arabic", "MA": "Arabic",
        "QA": "Arabic", "SY": "Arabic", "TN": "Arabic",
        "IL": "Hebrew",
        "TR": "Turkish",
        "NL": "Dutch",
        "NO": "Norwegian",
        "PL": "Polish",
        "RO": "Romanian", "MD": "Romanian",
        "SE": "Swedish",
        "DK": "Danish",
        "FI": "Finnish",
        "CZ": "Czech",
        "HU": "Hungarian",
        "TH": "Thai",
        "UA": "Ukrainian",
        "VN": "Vietnamese",
        "GR": "Greek",
        "ID": "Indonesian",
        "MY": "Malay",
        "PH": "Tagalog",
        "IR": "Persian",
    ]

    static let isoPairToLanguage: [String: String] = [
        "EN": "English", "GB": "English", "US": "English", "CA": "English",
        "AU": "English", "NZ": "English",
        "ES": "Spanish", "MX": "Spanish",
        "IT": "Italian",
        "DE": "German",
        "FR": "French",
        "PT": "Portuguese", "BR": "Portuguese",
        "RU": "Russian",
        "JA": "Japanese", "JP": "Japanese",
        "KO": "Korean", "KR": "Korean",
        "ZH": "Chinese", "CN": "Chinese", "TW": "Chinese", "HK": "Chinese",
        "HI": "Hindi",
        "AR": "Arabic", "SA": "Arabic", "AE": "Arabic", "EG": "Arabic",
        "TR": "Turkish",
        "NL": "Dutch",
        "PL": "Polish",
        "RO": "Romanian",
        "SV": "Swedish", "SE": "Swedish",
        "DA": "Danish",
        "FI": "Finnish",
        "CS": "Czech", "CZ": "Czech",
        "HU": "Hungarian",
        "TH": "Thai",
        "UK": "Ukrainian", "UA": "Ukrainian",
        "VI": "Vietnamese",
        "IL": "Hebrew", "HE": "Hebrew",
        "GR": "Greek",
        "ID": "Indonesian",
        "MY": "Malay",
        "PH": "Tagalog",
        "IR": "Persian", "FA": "Persian",
    ]

    // MARK: Regexes

    static let episodeSpanRx: [Rx] = [
        Rx(#"(?i)(?:^|[^a-z0-9])s(\d{1,3})[ ._\-]*e(\d{1,4})[ ._\-]*e(\d{1,4})(?:\D|\z)"#),
        Rx(#"(?i)(?:^|[^a-z0-9])s(\d{1,3})[ ._\-]*e(\d{1,4})\s*-\s*e?(\d{1,4})(?:\D|\z)"#),
        Rx(#"(?i)(?:^|[^a-z0-9])(\d{1,3})x(\d{1,4})\s*-\s*(\d{1,4})(?:\D|\z)"#),
    ]

    static let langRx = Rx(#"(?i)\b(ENG(?:LISH)?|ITA(?:LIAN)?|RUS(?:SIAN)?|HIN(?:DI)?|ESP|SPA(?:NISH)?|LAT(?:INO)?|CASTELLANO|KOR(?:EAN)?|JPN|JAPANESE|JAP|CHN|CHI(?:NESE)?|ZHO|MAN(?:DARIN)?|CANTONESE|POR(?:TUGUESE)?|PTBR|DUBLADO|GER(?:MAN)?|DEU|FRA|FRENCH|FRE|VFF|VFQ|VOSTFR|TUR(?:KISH)?|ARA(?:BIC)?|TAM(?:IL)?|TEL(?:UGU)?|CES|CZECH|CZE|DAN(?:ISH)?|FIN(?:NISH)?|HEB(?:REW)?|HUN(?:GARIAN)?|NLD|DUTCH|DUT|NOR(?:WEGIAN)?|POL(?:ISH)?|RON|ROM|ROMANIAN|SWE(?:DISH)?|THA|THAI|UKR(?:AINIAN)?|VIE(?:TNAMESE)?|MULTI|DUAL)\b"#)
    static let flagRx = Rx(#"[\x{1F1E6}-\x{1F1FF}][\x{1F1E6}-\x{1F1FF}]"#)
    static let isoPairRx = Rx(#"(?i)(?:^|[\.\-_\s\[(])(EN|FR|ES|IT|DE|PT|RU|JA|JP|KO|KR|ZH|CN|HI|AR|TR|NL|PL|RO|SV|SE|DA|FI|CS|CZ|HU|TH|UK|UA|VI|GB|US|MX|BR|CA|AU|NZ|TW|HK|IL|HE|SA|AE|EG|GR|ID|MY|PH|IR|FA)(?:[\.\-_\s\])]|\z)"#)

    /// Torrentio decoration glyphs stripped from line ends (👤 👥 💾 📦 ⚡ 🌐 📺 🎬 🔊).
    static let noiseScalars: Set<UInt32> = [0x1F464, 0x1F465, 0x1F4BE, 0x1F4E6, 0x26A1, 0x1F310, 0x1F4FA, 0x1F3AC, 0x1F50A]

    static let containerRx = Rx(#"(?i)\.(mkv|mp4|m4v|avi|webm|mov|ts|wmv)\b"#)
    static let sizeRx = Rx(#"(?i)(\d{1,3}(?:[ ,]\d{3})+(?:[.,]\d{1,2})?|\d[\d.,]*\d|\d)\s*(GB|MB|TB|GiB|MiB|TiB)\b"#)
    static let seedersRx = Rx(#"(?i)(?:\x{1F465}|\x{1F464}|S:|seeds?:?|\bS\s*=\s*)\s*(\d+)"#)
    static let animeHashRx = Rx(#"(?i)\[([0-9A-F]{8})\]"#)

    static let cacheRx: [(String, Rx)] = ["RD", "TB", "AD", "PM", "DL"].map {
        ($0.lowercased(), Rx("(?i)\\[\($0)[+\\x{26A1}]\\]"))
    }
    // Invisibles (incl. U+FE0F) are stripped before matching, so the optional selector never appears.
    static let uncachedRx: [(String, Rx)] = ["RD", "TB", "AD", "PM", "DL"].map {
        ($0.lowercased(), Rx("(?i)\\[\($0)(?:[\\s\\-]?download|\\x{2B07}\\x{FE0F}?|\\x{23F3})\\]"))
    }
    static let jackettioBareUncachedRx = Rx(#"(?i)\[(RD|TB|AD|PM|DL|OC|ED|Putio)\]\s+(?:Jackettio|jackettio)\b"#)
    static let streamfusionCachedRx = Rx(#"(?im)^\x{26A1}instant"#)
    static let streamfusionServiceRx = Rx(#"(?im)^\x{26A1}instant\s*\n([^\n]+)"#)
    static let streamfusionUncachedServiceRx = Rx(#"(?im)^\x{2B07}\x{FE0F}?download\s*\n([^\n]+)"#)
    static let aiostreamsTorboxCachedRx = Rx(#"(?i)\(Instant\b"#)
    static let aiostreamsPrismCachedRx = Rx(#"(?i)\x{26A1}\s*Ready\b"#)
    static let aiostreamsPrismUncachedRx = Rx(#"(?i)\x{274C}\s*Not\s+Ready\b"#)
    static let aiostreamsGdriveCachedRx = Rx(#"\x{1F3AB}"#)
    static let aiostreamsGdriveUncachedRx = Rx(#"\x{1F39F}\x{FE0F}?"#)

    static let mediafusionService = "RD|TB|TRB|AD|PM|DL|OC|ED|ST|DBD|DB|PKP|PP|SDR|SAB|NZB|DAV|EN|NNTP|QB-WD|Putio|Offcloud|EasyDebrid"
    static let mediafusionCachedRx = Rx("(?i)\\b(?:\(mediafusionService))\\s*[+\\x{26A1}\\x{2705}]")
    static let mediafusionUncachedRx = Rx("(?i)\\b(?:\(mediafusionService))\\s*[\\x{23F3}\\x{2B07}\\x{1F53B}\\x{274C}]")

    static let serviceCachedRx = Rx(#"(?i)(?:\x{26A1}\x{FE0F}?|\x{2705})\s*(?:cached(?:\s+on)?|instant(?:\s+on)?|ready(?:\s+on)?)?\s*(real[\s\-_]?debrid|realdebrid|rd|torbox|tb|all[\s\-_]?debrid|alldebrid|ad|premiumize|pm|debrid[\s\-_]?link|debridlink|dl)"#)
    static let serviceUncachedRx = Rx(#"(?i)(?:\x{23F3}|\x{2B07}\x{FE0F}?|\x{1F53B}|\x{274C})\s*(?:need[\s_\-]?cache|need[\s_\-]?to[\s_\-]?cache|download(?:\s+via)?|not\s+ready|uncached(?:\s+on)?)?\s*(real[\s\-_]?debrid|realdebrid|rd|torbox|tb|all[\s\-_]?debrid|alldebrid|ad|premiumize|pm|debrid[\s\-_]?link|debridlink|dl)"#)

    static let hdrFormats: [(Rx, HdrFormat)] = [
        (Rx(#"(?i)\bDV[+\-\s.]?HDR10\+?\b|\bDoVi[+\-\s.]?HDR10\+?\b|\bDolby[\.\s]?Vision[+\-\s.]?HDR10\+?\b"#), .dvHdr10),
        (Rx(#"(?i)\bDV\b|\bDoVi\b|\bDolby[\.\s]?Vision\b"#), .dv),
        (Rx(#"(?i)\bHDR10\+\b"#), .hdr10Plus),
        (Rx(#"(?i)\bHLG\b"#), .hlg),
        (Rx(#"(?i)\bHDR10?\b|\bHDR\b"#), .hdr10),
    ]

    static let sourceRx: [(Rx, ReleaseSource)] = [
        (Rx(#"(?i)\bHC[\s._\-]?(?:HDRip|HD[\s._\-]?Rip|CAM(?:Rip)?)\b"#), .cam),
        (Rx(#"(?i)\b(?:HD|Clean|New|HQ|TS)[\s._\-]?CAM(?:Rip)?\b|\bCAM(?:Rip)?\b"#), .cam),
        (Rx(#"(?i)\bHD[\s._\-]?TS\b|\bHDTS\b"#), .hdts),
        (Rx(#"(?i)\bTELESYNC\b|\bTS[\s._\-]?Rip\b|\bPDVDRip\b"#), .ts),
        (Rx(#"(?i)\bTELECINE\b|\bHD[\s._\-]?TC\b"#), .tc),
        (Rx(#"(?i)\bSCREENER\b|\bDVDSCR\b|\bDVDScreener\b|\bBDSCR\b|\bWEB[\s._\-]?SCR\b|\bSCR\b"#), .scr),
        (Rx(#"(?i)\bRemux\b"#), .remux),
        (Rx(#"(?i)\bBluRay\b|\bBDRip\b|\bBRRip\b"#), .bluRay),
        (Rx(#"(?i)\bWEB[\.\-]?DL\b"#), .webDl),
        (Rx(#"(?i)\bWEBRip\b|\bWEB-Rip\b"#), .webRip),
        (Rx(#"(?i)\bHDRip\b"#), .hdRip),
        (Rx(#"(?i)\bDVDRip\b"#), .dvdRip),
        (Rx(#"(?i)\bHDTV\b"#), .hdtv),
    ]

    static let audioCodecRx: [(Rx, AudioCodec)] = [
        (Rx(#"(?i)\bAtmos\b"#), .atmos),
        (Rx(#"(?i)\bTrueHD\b"#), .trueHd),
        (Rx(#"(?i)\bDTS-HD\.?MA\b|\bDTS\.?HD\.?MA\b"#), .dtsHdMa),
        (Rx(#"(?i)\bDTS\b"#), .dts),
        (Rx(#"(?i)\bDDP?5?\.?1\+?\b|\bE-?AC3\b|\bDD\+\b"#), .ddPlus),
        (Rx(#"(?i)\bAC3\b"#), .ac3),
        (Rx(#"(?i)\bAAC\b"#), .aac),
        (Rx(#"(?i)\bFLAC\b"#), .flac),
        (Rx(#"(?i)\bOpus\b"#), .opus),
    ]

    static let channelsRx = Rx(#"\b(7\.1|5\.1|6\.1|2\.1|2\.0)\b"#)
    static let bitDepthRx = Rx(#"(?i)\b(8|10|12)\s*bit\b"#)
    static let repackRx = Rx(#"(?i)\bREPACK(\d+)?\b"#)
    static let remuxRx = Rx(#"(?i)\bRemux\b"#)
    static let hardcodedRx = Rx(#"(?i)\b(HC|HARDCODED|HARDSUB)\b"#)
    static let yearRangeRx = Rx(#"\b(19\d\d|20\d\d)[\-\.](19\d\d|20\d\d)\b"#)
    static let discRx = Rx(#"(?i)\bDISC\s*(\d+)\b"#)
    static let editionRx = Rx(#"(?i)\b(IMAX|EXTENDED|DIRECTORS?[.\s]?CUT|THEATRICAL|UNRATED|UNCUT|REMASTERED|RESTORATION|CRITERION|OPEN[.\s]?MATTE|HYBRID)\b"#)
    static let editionNormalizeRx = Rx(#"[\.\s]+"#)

    static let qualityStopRx = Rx(#"(?i)\.(?:480p|576p|720p|1080p|1440p|2160p|4k|uhd|hdr|hdr10|dv|dovi|bluray|bdrip|brrip|web[\.\-]?dl|webrip|hdrip|hdtv|remux|cam|ts|hdts|tc|scr|x264|x265|hevc|avc|h\.?264|h\.?265|av1|aac|ac3|ddp?|eac3|dts|truehd|atmos|flac|opus|10bit|8bit|repack|proper|extended|directors?|imax|hybrid|hdr10\+|repack\d?|multi|dual|dubbed|sub|subbed|complete|amzn|nf|hulu|max|atvp|dsnp)"#)

    static let fnTorrentioPrefixRx = Rx(#"(?i)^(?:torrentio|comet|mediafusion|aiostreams|knightcrawler|jackettio|torbox)\b"#)
    static let fnQualityOnlyRx = Rx(#"(?i)^(?:4k|1080p|720p|480p|sd|hd|hdr|dv|uhd)\z"#)
    static let fnLabelPrefixRx = Rx(#"(?i)^(?:size|seeders?|peers?|languages?)\s*[:=]"#)
    static let fnLibraryLabelRx = Rx(#"(?i)^\[(?:RD|TB|AD|PM|DL)\+\]\s+\S+\s+library"#)
    static let fnYearRx = Rx(#"\b(?:19|20)\d{2}\b"#)
    static let fnResNumRx = Rx(#"(?i)\b\d{3,4}p\b"#)
    static let fnRes4kRx = Rx(#"(?i)\b(?:4k|uhd|2160p)\b"#)
    static let fnEpisodeRx = Rx(#"(?i)\bS\d{1,2}E\d{1,3}\b"#)
    static let fnSourceRx = Rx(#"(?i)\b(?:Blu[\.\-]?Ray|WEB[\.\-]?DL|WEBRip|HDRip|BDRip|HDTV|REMUX|Remux|HDCAM|TELESYNC|TELECINE|CAM|HDTS|DVDRip)\b"#)
    static let fnCodecRx = Rx(#"(?i)\b(?:x264|x265|HEVC|AVC|h264|h265|AV1|MPEG2|MPEG-2)\b"#)
    static let fnContainerRx = Rx(#"(?i)\.(?:mkv|mp4|m4v|avi|ts)\b"#)

    static let seasonPackRx = Rx(#"(?i)\b(complete|season[\s\.]?pack|s\d{1,2})\b"#)
    // Anime names a single episode "S3 - 01"; a range after it ("S3 - 01 ~ 12", "S3 - 01 to 12") is still a pack.
    static let seasonDashEpisodeRx = Rx(#"^[\s._]+[\-–][\s._]+\d{1,4}(?:v\d)?\b"#)
    static let episodeRangeTailRx = Rx(#"(?i)^\s*(?:[\-~]|to)\s*\d"#)

    static let eptitleTrimLeadRx = Rx(#"^[\.\-_\s]+"#)
    static let eptitleDotsRx = Rx(#"[\.\-_]+"#)
    static let eptitleSpacesRx = Rx(#"\s+"#)
    static let eptitleBadRx = Rx(#"(?i)^(?:e\d+|episode|hdtv|webrip)\z"#)

    static let groupNormalizeRx = Rx(#"[^A-Z0-9]"#)
    static let cometBingeRx = Rx(#"(?i)^comet\|([a-z\-]+)\|"#)
    static let urlHttpRx = Rx(#"(?i)^https?://"#)
    static let urlDebridRx = Rx(#"(?i)(?:realdebrid|real-debrid|torbox|alldebrid|premiumize|debridlink|debrid-link|elfhosted)"#)
    static let debridAwareAddonRx = Rx(#"(?i)(?:mediafusion|comet|torrentio|aiostreams|knightcrawler|jackettio|streamfusion|easynews)"#)

    static let mfTrbRx = Rx(#"(?i)\bTRB\b|\bTorBox\b"#)
    static let mfTbRx = Rx(#"(?i)\bTB\b"#)
    static let mfRdFullRx = Rx(#"(?i)\bReal[\s\-]?Debrid\b"#)
    static let mfRdRx = Rx(#"(?i)\bRD\b"#)
    static let mfAdFullRx = Rx(#"(?i)\bAllDebrid\b"#)
    static let mfAdRx = Rx(#"(?i)\bAD\b"#)
    static let mfPmFullRx = Rx(#"(?i)\bPremiumize\b"#)
    static let mfPmRx = Rx(#"(?i)\bPM\b"#)
    static let mfDlFullRx = Rx(#"(?i)\bDebrid[\s\-]?Link\b"#)
    static let mfDlRx = Rx(#"(?i)\bDL\b"#)

    static let addonTorboxRx = Rx(#"torbox|trb"#)
    static let addonRdRx = Rx(#"real[\s\-]?debrid|\brd\b"#)
    static let addonAdRx = Rx(#"all[\s\-]?debrid|\bad\b"#)
    static let addonPmRx = Rx(#"premiumize|\bpm\b"#)
    static let addonDlRx = Rx(#"debrid[\s\-]?link|\bdl\b"#)

    // parse-torrent-title port ("ptt")
    static let pttYearRx = Rx(#"[^a-zA-Z0-9][\(\[]?((?:19[0-9]|20[012])[0-9])[\)\]]?"#)
    static let pttResNumRx = Rx(#"(?i)([0-9]{3,4}[pi])"#)
    static let pttRes4kRx = Rx(#"(?i)\b(4k)"#)
    static let pttRes1080Rx = Rx(#"(?i)FHD|\b1080\b"#)
    static let pttResUhdRx = Rx(#"(?i)UHD"#)
    static let pttExtendedRx = Rx(#"(?i)EXTENDED(?:[\s.]CUT)?"#)
    static let pttTheatricalRx = Rx(#"Theatrical(?:[. ]Cut)?"#)
    static let pttUncutRx = Rx(#"(?i).+\bUNCUT\b"#)
    static let pttOpenMatteRx = Rx(#"(?i)OPEN[. ]MATTE"#)
    static let pttHardcodedRx = Rx(#"HC|HARDCODED"#)
    static let pttProperRx = Rx(#"(?i)\b(?:REAL.)?PROPER\b"#)
    static let pttRepackRx = Rx(#"(?i)REPACK|RERIP"#)
    static let pttRemasteredRx = Rx(#"(?i)\bRemaster(?:ed)?\b"#)
    static let pttUnratedRx = Rx(#"(?i)\bunrated|uncensored\b"#)
    static let pttCriterionRx = Rx(#"\bCriterion\b"#)
    static let pttCodec265Rx = Rx(#"(?i)h[\-. ]?265|hevc"#)
    static let pttCodec264Rx = Rx(#"(?i)h[\-. ]?264|avc"#)
    static let pttCodecOtherRx = Rx(#"(?i)dvix|mpeg2|divx|xvid|x[\-. ]?26[45]"#)
    static let pttChannelsDotRx = Rx(#"\d+[.\s](?:1|0)\b"#)
    static let pttChannels2chRx = Rx(#"2(?:ch)"#)
    static let pttChannels6chRx = Rx(#"6(?:ch)"#)
    static let pttChannels8chRx = Rx(#"8(?:ch)"#)
    static let pttBitDepthRx = Rx(#"(?i)\b(8|10|12|16|24)[\-\s.]?bits?\b"#)
    static let pttGroupRx = Rx(#"(?i)-[ \(\[]*(?:\w+[ \]\)]+)?(\w+(?:\.\w+)?)[\)\]]?(?:\.(?:mkv|mp4))?\z"#)
    static let pttSeasonXallRx = Rx(#"(?i)([0-9]{1,2})xall"#)
    static let pttSeasonSeRx = Rx(#"(?i)S([0-9]{1,2}) ?E[0-9]{1,2}"#)
    static let pttSeasonXRx = Rx(#"([0-9]{1,2})x[0-9]{1,2}"#)
    static let pttSeasonWordRx = Rx(#"(?i)(?:Saison|Season)[. _\-]?([0-9]{1,2})"#)
    static let pttSeasonSRx = Rx(#"(?i)\bS([0-9]{1,2})([0-9])?"#)
    static let pttEpisodeSeRx = Rx(#"(?i)S[0-9]{1,2} ?E([0-9]{1,5})"#)
    static let pttEpisodeXRx = Rx(#"[0-9]{1,2}x([0-9]{1,5})"#)
    static let pttEpisodeEpRx = Rx(#"(?i)[e\x{00E9}]p(?:isode)?[. _\-]?([0-9]{1,5})"#)

    // MARK: PTT

    struct PttResult {
        var title = ""
        var year: Int?
        var resolution: String?
        var codec: String?
        var season: Int?
        var episode: Int?
        var group: String?
        var channels: Double?
        var bitdepth: Int?
        var repack = false
        var proper = false
        var hardcoded = false
        var extended = false
        var unrated = false
        var theatrical = false
        var uncut = false
        var remastered = false
        var criterion = false
        var openmatte = false
    }

    static func pttParse(_ t: Txt) -> PttResult {
        var r = PttResult()
        var endOfTitle = t.len

        func note(_ idx: Int?) {
            if let i = idx, i > 0, i < endOfTitle { endOfTitle = i }
        }

        if let c = pttYearRx.captures(t), let y = t.group(c, 1) {
            r.year = Int(y)
            note(c.range.location)
        }

        if let c = pttResNumRx.captures(t) {
            r.resolution = t.group(c, 1)?.lowercased()
            note(c.range.location)
        }
        if r.resolution == nil, let c = pttRes4kRx.captures(t) {
            r.resolution = t.group(c, 1)?.lowercased()
            note(c.range.location)
        }
        if r.resolution == nil, let m = pttRes1080Rx.find(t) {
            r.resolution = "1080p"
            note(m.location)
        }
        if r.resolution == nil, let m = pttResUhdRx.find(t) {
            r.resolution = "4k"
            note(m.location)
        }

        if let m = pttExtendedRx.find(t) { r.extended = true; note(m.location) }
        if let m = pttTheatricalRx.find(t) { r.theatrical = true; note(m.location) }
        if let m = pttUncutRx.find(t) { r.uncut = true; note(m.location) }
        if let m = pttOpenMatteRx.find(t) { r.openmatte = true; note(m.location) }
        if let m = pttHardcodedRx.find(t) { r.hardcoded = true; note(m.location) }
        if let m = pttProperRx.find(t) { r.proper = true; note(m.location) }
        if let m = pttRepackRx.find(t) { r.repack = true; note(m.location) }
        if let m = pttRemasteredRx.find(t) { r.remastered = true; note(m.location) }
        if let m = pttUnratedRx.find(t) { r.unrated = true; note(m.location) }
        if let m = pttCriterionRx.find(t) { r.criterion = true; note(m.location) }

        if let m = pttCodec265Rx.find(t) {
            r.codec = "h265"
            note(m.location)
        } else if let m = pttCodec264Rx.find(t) {
            r.codec = "h264"
            note(m.location)
        } else if let m = pttCodecOtherRx.find(t) {
            r.codec = t.sub(m).lowercased().filter { $0 != " " && $0 != "." && $0 != "-" }
            note(m.location)
        }

        if let m = pttChannelsDotRx.find(t) {
            let s = t.sub(m).replacingOccurrences(of: " ", with: ".")
            if let v = Double(s) { r.channels = v }
            note(m.location)
        }
        if r.channels == nil {
            if let m = pttChannels2chRx.find(t) {
                r.channels = 2.0; note(m.location)
            } else if let m = pttChannels6chRx.find(t) {
                r.channels = 5.1; note(m.location)
            } else if let m = pttChannels8chRx.find(t) {
                r.channels = 7.1; note(m.location)
            }
        }

        if let c = pttBitDepthRx.captures(t) {
            if let v = t.group(c, 1).flatMap({ Int($0) }) { r.bitdepth = v }
            note(c.range.location)
        }

        if let c = pttGroupRx.captures(t), let candidate = t.group(c, 1) {
            let lc = candidate.lowercased()
            if lc != "mkv" && lc != "mp4" {
                r.group = candidate
                note(c.range.location)
            }
        }

        if let c = pttSeasonXallRx.captures(t), let s = t.group(c, 1) {
            r.season = Int(s); note(c.range.location)
        }
        if r.season == nil, let c = pttSeasonSeRx.captures(t), let s = t.group(c, 1) {
            r.season = Int(s); note(c.range.location)
        }
        if r.season == nil, let c = pttSeasonXRx.captures(t), let s = t.group(c, 1) {
            r.season = Int(s); note(c.range.location)
        }
        if r.season == nil, let c = pttSeasonWordRx.captures(t), let s = t.group(c, 1) {
            r.season = Int(s); note(c.range.location)
        }
        if r.season == nil, let c = pttSeasonSRx.captures(t), c.range(at: 2).location == NSNotFound,
           let s = t.group(c, 1) {
            r.season = Int(s); note(c.range.location)
        }

        if let c = pttEpisodeSeRx.captures(t), let e = t.group(c, 1) {
            r.episode = Int(e); note(c.range.location)
        }
        if r.episode == nil, let c = pttEpisodeXRx.captures(t), let e = t.group(c, 1) {
            r.episode = Int(e); note(c.range.location)
        }
        if r.episode == nil, let c = pttEpisodeEpRx.captures(t), let e = t.group(c, 1) {
            r.episode = Int(e); note(c.range.location)
        }

        r.title = cleanTitle(t.ns.substring(to: min(endOfTitle, t.len)))
        return r
    }

    static func cleanTitle(_ raw: String) -> String {
        var s = Substring(raw)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") { s.removeLast() }
        var str = String(s)
        if !str.contains(" ") && str.contains(".") {
            str = str.replacingOccurrences(of: ".", with: " ")
        }
        str = str.replacingOccurrences(of: "_", with: " ")
        while str.hasSuffix("(") || str.hasSuffix("_") { str.removeLast() }
        if str.hasSuffix("- ") { str.removeLast(2) }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: parse_stream

    static func parse(_ stream: AddonStream) -> ParsedStream {
        let filenameLine = extractFilenameLine(stream)
        var parts: [String] = []
        if !filenameLine.isEmpty { parts.append(filenameLine) }
        if let t = stream.title, !t.isEmpty { parts.append(t) }
        if let d = stream.description, !d.isEmpty { parts.append(d) }
        if let n = stream.name, !n.isEmpty { parts.append(n) }
        let textString = parts.joined(separator: " ")
        let text = Txt(textString)
        let fileTxt = Txt(filenameLine)
        let ptt = pttParse(filenameLine.isEmpty ? text : fileTxt)

        let resolution = mapResolution(ptt.resolution)
        let hdr = detectHdr(text)
        let codec = mapCodec(ptt.codec ?? "")
        let source = detectSource(text)
        let (audioCodec, channels, bitDepth) = parseAudio(text, ptt)
        let languages = parseLanguages(text)
        let sizeHint = stream.behaviorHints?.videoSize
        let size = parseSize(text, hint: sizeHint)
        let seeders = parseSeeders(text)
        let cached = parseCacheFlags(textString, bingeGroup: stream.behaviorHints?.bingeGroup,
                                     addonName: stream.addonName, url: stream.url)
        let filenameHint = stream.behaviorHints?.filename
        let container = parseContainer(filenameHint: filenameHint, filenameLine: fileTxt, text: text)
        let group = ptt.group
        let groupNormalized = group.map { groupNormalizeRx.replaceAll($0.uppercased()) }
        let remux = remuxRx.test(text)
        let edition = parseEdition(text, ptt)
        let span = parseEpisodeSpan(fileTxt)
        let season = span?.0 ?? ptt.season
        let episode = span?.1 ?? ptt.episode
        let episodeEnd = span?.2 ?? episode
        let seasonPack = parseSeasonPack(text, ptt)
        let hardcoded = hardcodedRx.test(text) || ptt.hardcoded

        let parsedTitle: String
        if !ptt.title.isEmpty {
            parsedTitle = ptt.title
        } else if !filenameLine.isEmpty {
            parsedTitle = String(filenameLine.prefix(100))
        } else {
            parsedTitle = String(textString.prefix(100))
        }

        return ParsedStream(
            stream: stream,
            parsedTitle: parsedTitle,
            episodeTitle: parseEpisodeTitle(fileTxt, season: ptt.season, episode: ptt.episode),
            resolution: resolution,
            hdr: hdr,
            codec: codec,
            source: source,
            audioCodec: audioCodec,
            audioChannels: channels,
            bitDepth: bitDepth,
            audioLanguages: languages,
            size: size,
            seeders: seeders,
            cached: cached,
            inLibrary: [:],
            container: container,
            releaseGroup: group,
            releaseGroupNormalized: groupNormalized,
            remux: remux,
            edition: edition,
            year: ptt.year,
            yearRange: parseYearRange(text),
            season: season,
            episode: episode,
            episodeEnd: episodeEnd,
            seasonPack: seasonPack,
            discIndex: parseDisc(text),
            repackIteration: parseRepackIteration(text, ptt),
            proper: ptt.proper,
            hardcoded: hardcoded,
            animeHash: animeHashRx.captures(text).flatMap { text.group($0, 1)?.uppercased() },
            scamScore: computeScamScore(source: source, resolution: resolution, size: size)
        )
    }

    static func parseEpisodeSpan(_ t: Txt) -> (Int, Int, Int)? {
        if t.isEmpty { return nil }
        for rx in episodeSpanRx {
            guard let c = rx.captures(t) else { continue }
            guard let s = t.group(c, 1).flatMap({ Int($0) }),
                  let e = t.group(c, 2).flatMap({ Int($0) }),
                  let end = t.group(c, 3).flatMap({ Int($0) }) else { return nil }
            return (s > 0 && e > 0 && end == e + 1) ? (s, e, end) : nil
        }
        return nil
    }

    static func mapResolution(_ r: String?) -> Resolution {
        guard let lower = r?.lowercased() else { return .sd }
        if lower.contains("2160") || lower == "4k" || lower == "uhd" { return .uhd }
        if lower.contains("1080") { return .p1080 }
        if lower.contains("720") { return .p720 }
        if lower.contains("480") { return .p480 }
        return .sd
    }

    static func detectHdr(_ t: Txt) -> HdrFormat? {
        for (rx, label) in hdrFormats where rx.test(t) { return label }
        return nil
    }

    static func mapCodec(_ c: String) -> VideoCodec {
        let lower = c.lowercased()
        if lower.contains("265") || lower == "hevc" { return .hevc }
        if lower.contains("264") || lower == "avc" { return .avc }
        if lower.contains("av1") { return .av1 }
        if lower.contains("vp9") { return .vp9 }
        if lower.contains("mpeg") { return .mpeg2 }
        return .other
    }

    static func detectSource(_ t: Txt) -> ReleaseSource {
        for (rx, label) in sourceRx where rx.test(t) { return label }
        return .other
    }

    static func parseAudio(_ t: Txt, _ ptt: PttResult) -> (AudioCodec, Int, Int?) {
        var codec = AudioCodec.other
        for (rx, label) in audioCodecRx where rx.test(t) { codec = label; break }
        let channels: Int
        if let c = channelsRx.captures(t), let label = t.group(c, 1) {
            channels = mapChannels(label)
        } else if let ch = ptt.channels {
            channels = mapChannels(formatChannels(ch))
        } else {
            channels = 2
        }
        let bitDepth: Int?
        if let c = bitDepthRx.captures(t) {
            bitDepth = t.group(c, 1).flatMap { Int($0) }
        } else {
            bitDepth = ptt.bitdepth
        }
        return (codec, channels, bitDepth)
    }

    static func formatChannels(_ v: Double) -> String {
        if abs(v - 7.1) < 0.05 { return "7.1" }
        if abs(v - 6.1) < 0.05 { return "6.1" }
        if abs(v - 5.1) < 0.05 { return "5.1" }
        if abs(v - 2.1) < 0.05 { return "2.1" }
        if abs(v - 2.0) < 0.05 { return "2.0" }
        return "\(v)"
    }

    static func mapChannels(_ label: String) -> Int {
        switch label {
        case "7.1": 8
        case "6.1": 7
        case "5.1": 6
        case "2.1": 3
        default: 2
        }
    }

    static func parseLanguages(_ t: Txt) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ s: String) {
            if seen.insert(s).inserted { out.append(s) }
        }

        for m in langRx.all(t) {
            let upper = t.sub(m.range).uppercased()
            if let mapped = langTokens[upper] {
                add(mapped)
            } else if upper == "MULTI" || upper == "DUAL" {
                add("Multi")
            }
        }

        // Regional-indicator pairs only exist outside the BMP; skip the scan for plain text.
        if t.s.utf16.contains(where: { $0 == 0xD83C }) {
            for m in flagRx.all(t) {
                let scalars = Array(t.sub(m.range).unicodeScalars)
                guard scalars.count >= 2 else { continue }
                let ca = Int(scalars[0].value) - 0x1F1E6 + 65
                let cb = Int(scalars[1].value) - 0x1F1E6 + 65
                guard (65...90).contains(ca), (65...90).contains(cb),
                      let ua = UnicodeScalar(ca), let ub = UnicodeScalar(cb) else { continue }
                let code = String(Character(ua)) + String(Character(ub))
                if let lang = flagToLanguage[code] { add(lang) }
            }
        }

        for c in isoPairRx.all(t) {
            guard let g = t.group(c, 1), let lang = isoPairToLanguage[g.uppercased()] else { continue }
            // PORT NOTE: upstream reads the size unit in "2.5 GB" as the GB (English) country pair, which
            // tags nearly every stream English. Skip the pair when it directly follows a number.
            if g.uppercased() == "GB" {
                var i = c.range(at: 1).location - 1
                while i >= 0, t.ns.character(at: i) == 0x20 { i -= 1 }
                if i >= 0, (0x30...0x39).contains(t.ns.character(at: i)) { continue }
            }
            add(lang)
        }

        let concrete = out.filter { $0 != "Multi" }
        if concrete.count > 1 { return ["Multi"] + concrete }
        if concrete.count == 1 { return concrete }
        if seen.contains("Multi") { return ["Multi"] }
        return []
    }

    static func parseEpisodeTitle(_ filename: Txt, season: Int?, episode: Int?) -> String? {
        guard let s = season, let e = episode else { return nil }
        let code = String(format: "S%02dE%02d", s, e)
        let idx = filename.ns.range(of: code, options: [.caseInsensitive])
        guard idx.location != NSNotFound else { return nil }
        var after = filename.from(idx.location + idx.length)
        after = eptitleTrimLeadRx.replaceAll(after)
        let afterTxt = Txt(after)
        if let m = qualityStopRx.find(afterTxt), m.location > 0 {
            after = afterTxt.ns.substring(to: m.location)
        }
        var cleaned = eptitleDotsRx.replaceAll(after, with: " ")
        cleaned = eptitleSpacesRx.replaceAll(cleaned, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count < 2 || cleaned.count > 80 { return nil }
        if eptitleBadRx.test(cleaned) { return nil }
        return cleaned
    }

    static func parseContainer(filenameHint: String?, filenameLine: Txt, text: Txt) -> String? {
        var sources: [Txt] = []
        if let h = filenameHint, !h.isEmpty { sources.append(Txt(h)) }
        if !filenameLine.isEmpty { sources.append(filenameLine) }
        if !text.isEmpty { sources.append(text) }
        for src in sources {
            if let c = containerRx.captures(src), let ext = src.group(c, 1) {
                return ext.lowercased()
            }
        }
        return nil
    }

    // MARK: Filename line

    @inline(__always)
    private static func isNoiseOrSpace(_ u: Unicode.Scalar) -> Bool {
        u.properties.isWhitespace || noiseScalars.contains(u.value)
    }

    /// Rust: strip TORRENTIO_NOISE_PREFIX/SUFFIX, then `trim()`.
    static func stripNoise(_ line: Substring) -> Substring {
        let scalars = line.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, isNoiseOrSpace(scalars[start]) { start = scalars.index(after: start) }
        while end > start {
            let prev = scalars.index(before: end)
            if isNoiseOrSpace(scalars[prev]) { end = prev } else { break }
        }
        return Substring(scalars[start..<end])
    }

    static func extractFilenameLine(_ stream: AddonStream) -> String {
        var sources: [String] = []
        if let t = stream.title, !t.isEmpty { sources.append(t) }
        if let f = stream.behaviorHints?.filename, !f.isEmpty { sources.append(f) }
        if let d = stream.description, !d.isEmpty { sources.append(d) }
        if let n = stream.name, !n.isEmpty { sources.append(n) }

        var best = ""
        var bestScore = Int.min
        for raw in sources {
            // Split on scalars so "\r\n" (one Character) still breaks the line.
            for piece in raw.unicodeScalars.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let trimmed = stripNoise(Substring(piece))
                if trimmed.isEmpty { continue }
                let line = String(trimmed)
                let score = filenameScore(line)
                if score > bestScore {
                    bestScore = score
                    best = line
                }
            }
        }
        return best
    }

    static func filenameScore(_ line: String) -> Int {
        let count = line.count
        if count < 8 { return -100 }
        let t = Txt(line)
        if fnTorrentioPrefixRx.test(t) { return -100 }
        if fnQualityOnlyRx.test(t) { return -100 }
        if let first = line.unicodeScalars.first, noiseScalars.contains(first.value) { return -100 }
        if fnLabelPrefixRx.test(t) { return -50 }
        if fnLibraryLabelRx.test(t) { return -50 }
        let hasYear = fnYearRx.test(t)
        let hasResolution = fnResNumRx.test(t) || fnRes4kRx.test(t)
        let hasEpisode = fnEpisodeRx.test(t)
        let hasSource = fnSourceRx.test(t)
        let hasCodec = fnCodecRx.test(t)
        let hasContainer = fnContainerRx.test(t)
        var dots = 0
        for u in line.utf8 where u == 0x2E { dots += 1 }
        let hasDots = dots >= 3
        let markers = [hasYear, hasResolution, hasEpisode, hasSource, hasCodec, hasContainer, hasDots].filter { $0 }.count
        if markers == 0 { return -20 }
        var s = 0
        if count >= 20 { s += 2 }
        if hasDots { s += 3 }
        if hasYear { s += 2 }
        if hasResolution { s += 2 }
        if hasEpisode { s += 3 }
        if hasSource { s += 3 }
        if hasCodec { s += 1 }
        if hasContainer { s += 2 }
        return s
    }

    // MARK: Size / seeders

    static func sizeNumber(_ token: String) -> Double? {
        let isSep: (Character) -> Bool = { $0 == " " || $0 == "." || $0 == "," }
        guard let lastSep = token.lastIndex(where: isSep) else { return Double(token) }
        let groups = token.split(omittingEmptySubsequences: false, whereSeparator: isSep)
        if groups.contains(where: { $0.isEmpty }) { return nil }
        let tail = groups[groups.count - 1]
        let looksLikeThousands: Bool
        if groups.count > 2 {
            looksLikeThousands = groups[1...].allSatisfy { $0.count == 3 }
        } else {
            looksLikeThousands = tail.count == 3 && token[lastSep] != "."
        }
        let digits = token.filter { $0.isASCII && $0.isNumber }
        if looksLikeThousands { return Double(digits) }
        let intLen = digits.count - tail.count
        if intLen < 0 { return nil }
        return Double("\(digits.prefix(intLen)).\(tail)")
    }

    static func parseSize(_ t: Txt, hint: Int64?) -> Int64? {
        if let h = hint, h > 0 { return h }
        guard let c = sizeRx.captures(t), let num = t.group(c, 1), let n = sizeNumber(num),
              let unit = t.group(c, 2)?.lowercased() else { return nil }
        let bytes: Double
        if unit.hasPrefix("t") {
            bytes = n * pow(1024, 4)
        } else if unit.hasPrefix("g") {
            bytes = n * pow(1024, 3)
        } else if unit.hasPrefix("m") {
            bytes = n * pow(1024, 2)
        } else {
            return nil
        }
        let rounded = bytes.rounded()
        guard rounded.isFinite, rounded >= 0, rounded < 9.0e18 else { return nil }
        return Int64(rounded)
    }

    static func parseSeeders(_ t: Txt) -> Int? {
        guard let c = seedersRx.captures(t), let s = t.group(c, 1), let n = Int(s), n <= Int(UInt32.max) else {
            return nil
        }
        return n
    }

    // MARK: Cache flags

    static func stripInvisibles(_ text: String) -> String {
        var needs = false
        for u in text.unicodeScalars {
            let v = u.value
            if (0x200B...0x200D).contains(v) || v == 0x2060 || v == 0xFEFF || v == 0xFE0F { needs = true; break }
        }
        if !needs { return text }
        var out = String.UnicodeScalarView()
        for u in text.unicodeScalars {
            let v = u.value
            if (0x200B...0x200D).contains(v) || v == 0x2060 || v == 0xFEFF || v == 0xFE0F { continue }
            out.append(u)
        }
        return String(out)
    }

    static func parseCacheFlags(_ rawText: String, bingeGroup: String?, addonName: String?, url: String?) -> [String: Bool] {
        let text = Txt(stripInvisibles(rawText))
        var out: [String: Bool] = [:]
        var denied = Set<String>()
        func markUncached(_ slug: String) {
            denied.insert(slug)
            out[slug] = false
        }

        // Every marker below needs a '[' tag, an emoji / symbol, a '+' or the word "instant".
        // Plain release names have none of them, so most of the 25 regexes can be skipped.
        var hasBracket = false, hasSymbol = false, hasPlus = false, hasParen = false
        for u in text.s.utf16 {
            if u == 0x5B { hasBracket = true }
            else if u == 0x2B { hasPlus = true }
            else if u == 0x28 { hasParen = true }
            else if u >= 0x2300 { hasSymbol = true }
        }

        if hasBracket {
            for (slug, rx) in uncachedRx where rx.test(text) { markUncached(slug) }
            if let c = jackettioBareUncachedRx.captures(text), let g = text.group(c, 1),
               let slug = serviceNameToSlug(g) {
                markUncached(slug)
            }
        }
        if hasSymbol {
            if let c = streamfusionUncachedServiceRx.captures(text), let g = text.group(c, 1),
               let slug = serviceNameToSlug(g.trimmingCharacters(in: .whitespacesAndNewlines)) {
                markUncached(slug)
            }
            if let c = serviceUncachedRx.captures(text), let g = text.group(c, 1), let slug = serviceNameToSlug(g) {
                markUncached(slug)
            }
            if aiostreamsPrismUncachedRx.test(text) || aiostreamsGdriveUncachedRx.test(text)
                || mediafusionUncachedRx.test(text) {
                if let slug = bingeGroup.flatMap(cometServiceFrom) ?? mediafusionAbbrevSlug(text) ?? addonNameSlug(addonName) {
                    markUncached(slug)
                }
            }
        }

        if hasBracket {
            for (slug, rx) in cacheRx where rx.test(text) {
                if !denied.contains(slug) { out[slug] = true }
            }
        }

        if hasSymbol {
            if let c = streamfusionServiceRx.captures(text), let g = text.group(c, 1),
               let slug = serviceNameToSlug(g.trimmingCharacters(in: .whitespacesAndNewlines)),
               !denied.contains(slug) {
                out[slug] = true
            }
            if let c = serviceCachedRx.captures(text), let g = text.group(c, 1), let slug = serviceNameToSlug(g),
               !denied.contains(slug) {
                out[slug] = true
            }
        }

        let templateCached = (hasSymbol && aiostreamsPrismCachedRx.test(text))
            || (hasParen && aiostreamsTorboxCachedRx.test(text))
            || (hasSymbol && aiostreamsGdriveCachedRx.test(text))
            || (hasSymbol && streamfusionCachedRx.test(text))
            || ((hasSymbol || hasPlus) && mediafusionCachedRx.test(text))
        if templateCached {
            if let slug = bingeGroup.flatMap(cometServiceFrom) ?? mediafusionAbbrevSlug(text) ?? addonNameSlug(addonName),
               !denied.contains(slug), out[slug] != true {
                out[slug] = true
            }
        }

        if let url, let name = addonName, let slug = addonNameSlug(name),
           !denied.contains(slug), out[slug] != true {
            let u = Txt(url)
            if urlHttpRx.test(u) && (urlDebridRx.test(u) || debridAwareAddonRx.test(name)) {
                out[slug] = true
            }
        }

        return out
    }

    static func mediafusionAbbrevSlug(_ t: Txt) -> String? {
        if mfTrbRx.test(t) { return "tb" }
        if checkWordIsolated(t, mfTbRx) { return "tb" }
        if mfRdFullRx.test(t) { return "rd" }
        if checkWordIsolated(t, mfRdRx) { return "rd" }
        if mfAdFullRx.test(t) { return "ad" }
        if checkWordIsolated(t, mfAdRx) { return "ad" }
        if mfPmFullRx.test(t) { return "pm" }
        if checkWordIsolated(t, mfPmRx) { return "pm" }
        if mfDlFullRx.test(t) { return "dl" }
        if checkWordIsolated(t, mfDlRx) { return "dl" }
        return nil
    }

    static func checkWordIsolated(_ t: Txt, _ rx: Rx) -> Bool {
        for m in rx.all(t) {
            let end = m.range.location + m.range.length
            if end >= t.len { return true }
            let ch = t.ns.character(at: end)
            let isWord = (ch >= 0x30 && ch <= 0x39) || (ch >= 0x41 && ch <= 0x5A) || (ch >= 0x61 && ch <= 0x7A) || ch == 0x5F
            if !isWord { return true }
        }
        return false
    }

    static func addonNameSlug(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        let lower = Txt(name.lowercased())
        if addonTorboxRx.test(lower) { return "tb" }
        if addonRdRx.test(lower) { return "rd" }
        if addonAdRx.test(lower) { return "ad" }
        if addonPmRx.test(lower) { return "pm" }
        if addonDlRx.test(lower) { return "dl" }
        return nil
    }

    static func cometServiceFrom(_ bingeGroup: String) -> String? {
        let t = Txt(bingeGroup)
        guard let c = cometBingeRx.captures(t), let raw = t.group(c, 1)?.lowercased() else { return nil }
        switch raw {
        case "realdebrid", "real-debrid", "rd": return "rd"
        case "torbox", "tb": return "tb"
        case "alldebrid", "ad": return "ad"
        case "premiumize", "pm": return "pm"
        case "debridlink", "debrid-link", "dl": return "dl"
        default: return nil
        }
    }

    static func serviceNameToSlug(_ s: String) -> String? {
        let n = s.lowercased().filter { $0 != " " && $0 != "-" }
        switch n {
        case "realdebrid", "rd": return "rd"
        case "torbox", "tb": return "tb"
        case "alldebrid", "ad": return "ad"
        case "premiumize", "pm": return "pm"
        case "debridlink", "dl": return "dl"
        default: return nil
        }
    }

    // MARK: Metadata

    static func parseEdition(_ t: Txt, _ ptt: PttResult) -> String? {
        if ptt.extended { return "EXTENDED" }
        if ptt.unrated { return "UNRATED" }
        if ptt.theatrical { return "THEATRICAL" }
        if ptt.uncut { return "UNCUT" }
        if ptt.remastered { return "REMASTERED" }
        if ptt.criterion { return "CRITERION" }
        if ptt.openmatte { return "OPEN MATTE" }
        guard let c = editionRx.captures(t), let raw = t.group(c, 1)?.uppercased() else { return nil }
        return editionNormalizeRx.replaceAll(raw, with: " ")
    }

    static func parseYearRange(_ t: Txt) -> (Int, Int)? {
        guard let c = yearRangeRx.captures(t), let a = t.group(c, 1).flatMap({ Int($0) }),
              let b = t.group(c, 2).flatMap({ Int($0) }) else { return nil }
        let diff = b - a
        return (diff > 0 && diff < 30) ? (a, b) : nil
    }

    static func parseSeasonPack(_ t: Txt, _ ptt: PttResult) -> Bool {
        guard ptt.season != nil, ptt.episode == nil else { return false }
        for c in seasonPackRx.all(t) {
            guard let raw = t.group(c, 1) else { continue }
            let lower = raw.lowercased()
            if lower == "complete" || lower.hasPrefix("season") { return true }
            if lower.hasPrefix("s") {
                let after = t.from(c.range.location + c.range.length)
                if !after.uppercased().hasPrefix("E") && !isSeasonDashEpisode(after) { return true }
            }
        }
        return false
    }

    static func isSeasonDashEpisode(_ after: String) -> Bool {
        let t = Txt(after)
        guard let m = seasonDashEpisodeRx.find(t) else { return false }
        return !episodeRangeTailRx.test(Txt(t.from(m.location + m.length)))
    }

    static func parseDisc(_ t: Txt) -> Int? {
        guard let c = discRx.captures(t) else { return nil }
        return t.group(c, 1).flatMap { Int($0) }
    }

    static func parseRepackIteration(_ t: Txt, _ ptt: PttResult) -> Int {
        if let c = repackRx.captures(t) {
            if let g = t.group(c, 1) { return Int(g) ?? 1 }
            return 1
        }
        return ptt.repack ? 1 : 0
    }

    static func computeScamScore(source: ReleaseSource, resolution: Resolution, size: Int64?) -> Int {
        var s = 0
        let mib: Int64 = 1024 * 1024
        let gib = mib * 1024
        if let sz = size {
            switch resolution {
            case .uhd: if sz < 5 * gib { s += 3 }
            case .p1080: if sz < 700 * mib { s += 3 }
            case .p720: if sz < 250 * mib { s += 3 }
            case .sd: if sz < 250 * mib { s += 3 }
            case .p480: break
            }
        }
        if resolution == .sd && source == .other { s += 2 }
        return s
    }
}
