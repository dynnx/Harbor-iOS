import Foundation

/// A world with several manga in it. Same list as desktop's `lib/manga/universes.ts`.
struct MangaUniverse: Hashable, Identifiable {
    var id: String
    var name: String
    var query: String
    var logo: String?
    var backdrop: String?

    static let all: [MangaUniverse] = [
        .init(id: "one-piece", name: "One Piece", query: "One Piece", logo: "https://artworks.thetvdb.com/banners/v4/series/81797/clearlogo/611b6189d88b6.png", backdrop: "https://artworks.thetvdb.com/banners/v4/series/81797/backgrounds/616009a8bd688.jpg"),
        .init(id: "naruto", name: "Naruto", query: "Naruto", logo: "https://artworks.thetvdb.com/banners/v4/series/78857/clearlogo/611b6a908fa9d.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/78857-18.jpg"),
        .init(id: "bleach", name: "Bleach", query: "Bleach", logo: "https://artworks.thetvdb.com/banners/v4/series/74796/clearlogo/611b6233b8698.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/74796-1.jpg"),
        .init(id: "jujutsu-kaisen", name: "Jujutsu Kaisen", query: "Jujutsu Kaisen", logo: "https://artworks.thetvdb.com/banners/v4/series/377543/clearlogo/611c681d42ac0.png", backdrop: "https://artworks.thetvdb.com/banners/v4/series/377543/backgrounds/609cba7794bab.jpg"),
        .init(id: "my-hero-academia", name: "My Hero Academia", query: "My Hero Academia", logo: "https://artworks.thetvdb.com/banners/v4/series/305074/clearlogo/611bb82a72c21.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/305074-19.jpg"),
        .init(id: "demon-slayer", name: "Demon Slayer", query: "Kimetsu no Yaiba", logo: "https://artworks.thetvdb.com/banners/v4/series/348545/clearlogo/611c7fa8222d6.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/5c93cbb2b60b6.jpg"),
        .init(id: "attack-on-titan", name: "Attack on Titan", query: "Shingeki no Kyojin", logo: "https://artworks.thetvdb.com/banners/v4/series/267440/clearlogo/611b6d09b9442.png", backdrop: "https://artworks.thetvdb.com/banners/series/267440/backgrounds/5f8611eaa79ff.jpg"),
        .init(id: "chainsaw-man", name: "Chainsaw Man", query: "Chainsaw Man", logo: "https://artworks.thetvdb.com/banners/v4/series/397934/clearlogo/6346d92034848.png", backdrop: "https://artworks.thetvdb.com/banners/v4/series/397934/backgrounds/62f7545a78181.jpg"),
        .init(id: "hunter-x-hunter", name: "Hunter x Hunter", query: "Hunter x Hunter", logo: "https://artworks.thetvdb.com/banners/v4/series/79076/clearlogo/611bd1a41c0d3.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/79076-1.jpg"),
        .init(id: "dragon-ball", name: "Dragon Ball", query: "Dragon Ball", logo: "https://artworks.thetvdb.com/banners/v4/series/76666/clearlogo/611b6f5db10ae.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/76666-2.jpg"),
        .init(id: "berserk", name: "Berserk", query: "Berserk", logo: "https://artworks.thetvdb.com/banners/v4/series/73752/clearlogo/611b9d7ba58fb.png", backdrop: "https://artworks.thetvdb.com/banners/fanart/original/73752-1.jpg"),
        .init(id: "spy-x-family", name: "Spy x Family", query: "Spy x Family", logo: "https://artworks.thetvdb.com/banners/v4/series/405920/clearlogo/6a13086a2a311.png", backdrop: "https://artworks.thetvdb.com/banners/v4/series/405920/backgrounds/6181af0258553.jpg"),
        .init(id: "fullmetal-alchemist", name: "Fullmetal Alchemist", query: "Fullmetal Alchemist", logo: "https://artworks.thetvdb.com/banners/v4/series/85249/clearlogo/65d55fa6168c7.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/5114-q0V5URebphSG.jpg"),
        .init(id: "death-note", name: "Death Note", query: "Death Note", logo: "https://artworks.thetvdb.com/banners/v4/series/79481/clearlogo/689f8d7181f1d.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/1535.jpg"),
        .init(id: "tokyo-ghoul", name: "Tokyo Ghoul", query: "Tokyo Ghoul", logo: "https://artworks.thetvdb.com/banners/v4/series/281249/clearlogo/611ba41336564.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/20605-RCJ7M71zLmrh.jpg"),
        .init(id: "one-punch-man", name: "One Punch Man", query: "One Punch-Man", logo: "https://artworks.thetvdb.com/banners/v4/series/293088/clearlogo/611bb0fee38ac.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/21087-sHb9zUZFsHe1.jpg"),
        .init(id: "jojo", name: "JoJo's Bizarre Adventure", query: "JoJo's Bizarre Adventure", logo: "https://artworks.thetvdb.com/banners/v4/series/262954/clearlogo/611bf2a856cb3.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/666-emK2J3PsdHb2.jpg"),
        .init(id: "vinland-saga", name: "Vinland Saga", query: "Vinland Saga", logo: "https://artworks.thetvdb.com/banners/v4/series/359274/clearlogo/611d013a43e48.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/101348-pivKKffCAwAY.jpg"),
        .init(id: "dr-stone", name: "Dr. Stone", query: "Dr. Stone", logo: "https://artworks.thetvdb.com/banners/v4/series/355774/clearlogo/611ca7d4b79d4.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/105333-KWKGvBM8Hyga.jpg"),
        .init(id: "fire-force", name: "Fire Force", query: "Fire Force", logo: "https://artworks.thetvdb.com/banners/v4/series/355480/clearlogo/611ca33b347aa.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/105310-ygGL9yweZM2Q.jpg"),
        .init(id: "black-clover", name: "Black Clover", query: "Black Clover", logo: "https://artworks.thetvdb.com/banners/v4/series/331753/clearlogo/611c1abd9aca1.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/97940-1URQdQ4U1a0b.jpg"),
        .init(id: "seven-deadly-sins", name: "The Seven Deadly Sins", query: "The Seven Deadly Sins", logo: "https://artworks.thetvdb.com/banners/v4/series/284131/clearlogo/611be5b9138e5.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/20789-qwG9GcxIrmVE.jpg"),
        .init(id: "haikyu", name: "Haikyu!!", query: "Haikyu", logo: "https://artworks.thetvdb.com/banners/v4/series/278157/clearlogo/611c2a032e6a6.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/20464-PpYjO9cPN1gs.jpg"),
        .init(id: "blue-lock", name: "Blue Lock", query: "Blue Lock", logo: "https://artworks.thetvdb.com/banners/v4/series/408629/clearlogo/6693f3da9b416.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/137822-oevspckMGLuY.jpg"),
        .init(id: "solo-leveling", name: "Solo Leveling", query: "Solo Leveling", logo: "https://artworks.thetvdb.com/banners/v4/series/389597/clearlogo/6749c5054f0aa.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/151807-37yfQA3ym8PA.jpg"),
        .init(id: "tokyo-revengers", name: "Tokyo Revengers", query: "Tokyo Revengers", logo: "https://artworks.thetvdb.com/banners/v4/series/393478/clearlogo/611d007ea31b7.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/120120-UDYgoHA69peT.jpg"),
        .init(id: "mob-psycho", name: "Mob Psycho 100", query: "Mob Psycho 100", logo: "https://artworks.thetvdb.com/banners/v4/series/307375/clearlogo/611c29be3e878.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/21507-Qx8bGsLXUgLo.jpg"),
        .init(id: "slime", name: "Reincarnated as a Slime", query: "That Time I Got Reincarnated as a Slime", logo: "https://artworks.thetvdb.com/banners/v4/series/352408/clearlogo/611c83c1eba90.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/101280-9t7J3774n955.jpg"),
        .init(id: "frieren", name: "Frieren", query: "Frieren", logo: "https://artworks.thetvdb.com/banners/v4/series/424536/clearlogo/65d798fbd2f61.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/anime/banner/154587-ivXNJ23SM1xB.jpg"),
        .init(id: "vagabond", name: "Vagabond", query: "Vagabond", logo: "/universe-logos/vagabond.png", backdrop: "https://s4.anilist.co/file/anilistcdn/media/manga/banner/30656-XYzvRlsc3iK4.jpg"),
    ]
}

/// A hand-picked list of manga. Same lists as desktop's `lib/manga/collections.ts`.
struct MangaCollectionList: Hashable, Identifiable {
    var id: String
    var name: String
    var subtitle: String
    var titles: [String]

    static let all: [MangaCollectionList] = [
        .init(id: "popular", name: "Most Popular", subtitle: "What everyone is reading", titles: [
            "One Piece", "Jujutsu Kaisen", "My Dress-Up Darling", "Bleach", "Black Clover",
            "The Apothecary Diaries", "Naruto", "My Hero Academia", "Kaiju No. 8", "Chainsaw Man",
            "Spy x Family", "Blue Lock", "Sakamoto Days", "One Punch Man", "Solo Leveling",
            "Dandadan", "Oshi no Ko", "Hell's Paradise", "Wind Breaker", "Kagurabachi",
        ]),
        .init(id: "acclaimed", name: "Critically Acclaimed", subtitle: "Beloved by readers and critics", titles: [
            "Vinland Saga", "Berserk", "Monster", "20th Century Boys", "Pluto",
            "Vagabond", "Slam Dunk", "Fullmetal Alchemist", "Frieren: Beyond Journey's End", "Chainsaw Man",
            "Goodnight Punpun", "A Silent Voice", "Blade of the Immortal", "Nausicaa of the Valley of the Wind", "Fire Punch",
            "Dorohedoro", "Made in Abyss", "Witch Hat Atelier", "Delicious in Dungeon", "A Bride's Story",
            "Golden Kamuy", "March Comes in Like a Lion", "Ashita no Joe", "The Rose of Versailles", "Kingdom",
            "Fist of the North Star", "Akira", "Death Note", "Phoenix", "Mushishi",
            "Solanin", "Planetes", "Real", "Homunculus", "GTO: Great Teacher Onizuka",
            "Chihayafuru", "The Climber", "Uzumaki", "Ping Pong", "Sunny",
            "Nana", "Beastars", "Look Back", "Medalist", "Hirayasumi",
        ]),
        .init(id: "anime-expo", name: "Featured at Anime Expo", subtitle: "Spotlighted at the show", titles: [
            "Jujutsu Kaisen", "Haikyu!!", "Attack on Titan", "The Apothecary Diaries", "Bungo Stray Dogs",
            "My Dress-Up Darling", "My Hero Academia", "Black Clover", "The Seven Deadly Sins", "Fire Force",
            "Tokyo Revengers", "Lycoris Recoil",
        ]),
        .init(id: "eisner", name: "Eisner Award Winners", subtitle: "The comics industry's highest honor", titles: [
            "Old Boy", "Tekkonkinkreet", "Dororo", "A Drifting Life", "20th Century Boys",
            "Onward Towards Our Noble Deaths", "The Mysterious Underground Men", "Showa: A History of Japan", "My Brother's Husband", "Tokyo Tarareba Girls",
            "Cats of the Louvre", "Witch Hat Atelier", "Remina", "Lovesickness", "Shuna's Journey",
            "My Picture Diary", "Tokyo These Days",
        ]),
        .init(id: "harvey", name: "Harvey Award Winners", subtitle: "Best Manga honorees", titles: [
            "Attack on Titan", "My Lesbian Experience with Loneliness", "My Hero Academia", "Witch Hat Atelier", "Chainsaw Man",
            "Delicious in Dungeon",
        ]),
        .init(id: "seiun", name: "Seiun Award Winners", subtitle: "Japan's top science-fiction comic honor", titles: [
            "To Terra...", "Domu: A Child's Dream", "Appleseed", "Urusei Yatsura", "Mermaid Saga",
            "Nausicaa of the Valley of the Wind", "Parasyte", "Ushio and Tora", "Cardcaptor Sakura", "Planetes",
            "From Far Away", "Yokohama Kaidashi Kikou", "20th Century Boys", "Trigun Maximum", "Pluto",
            "Fullmetal Alchemist", "Mobile Suit Gundam: The Origin", "The World of Narue", "Moyashimon", "Knights of Sidonia",
            "KochiKame", "And Yet the Town Moves", "Girls' Last Tour", "Hozuki's Coolheadedness", "Zettai Karen Children",
            "Orb: On the Movements of the Earth", "Delicious in Dungeon", "Land of the Lustrous",
        ]),
    ]
}
