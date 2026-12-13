/* Subling — what changed in each version, newest first. Shown on the home base (docs/HOME.md).
 * SL.CHANGELOG = [{ version, date: 'YYYY-MM-DD', items: ['…'] }]
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  SL.CHANGELOG = [
    {
      version: '2.81.0',
      date: '2026-12-08',
      items: [
        'Your level, on a graph: the Words page shows the language’s 10,000 most common words in five bands and how many of each you have marked. Pick level 1–5 (or Off) and the words of those bands count as known: no underline, no word translation, and they count in % understood. Nothing is marked, so changing the level changes nothing else, and a word you set yourself keeps its status.',
        'The level check (tick the words you know) is gone, and so is “Words I already know”, which marked the most common words known: the popup’s My level picks the level instead. Words the old check marked can be unmarked from the graph.',
      ],
    },
    {
      version: '2.80.0',
      date: '2026-12-08',
      items: [
        'Continue watching lists only the videos you used Subling on: a word looked up or marked, a card, a bookmark, dictation or shadowing. Videos you only played stay off the list. Once a video is listed, it keeps your place each time you watch it.',
      ],
    },
    {
      version: '2.79.0',
      date: '2026-12-08',
      items: [
        'The play-mode button on the bar opens a menu: pick the mode, how long a stop lasts before it plays on, and the pausing switches (pause when you look up a word, play again when the card closes, pause while the pointer is on the subtitles, open the first new word when you pause). V still switches modes.',
      ],
    },
    {
      version: '2.78.0',
      date: '2026-12-08',
      items: [
        'Spoken Italian as one meaning: che palle (what a pain), che figata (how cool), non me ne frega niente (I don’t care at all), sono al verde (I’m broke), fatti i fatti tuoi (mind your own business), costa un occhio della testa (an arm and a leg), sono a pezzi, ho una fame da lupi, and more.',
        'Spoken Brazilian Portuguese as one meaning: nem pensar (no way), fala sério (are you kidding), tô de boa (I’m fine), que porre (what a bore), dar um rolê (hang out), pra caramba (a lot), custa os olhos da cara (costs an arm and a leg), matar aula (skip class), and more.',
      ],
    },
    {
      version: '2.77.0',
      date: '2026-12-08',
      items: [
        'Expressions written with a curly apostrophe, as most subtitles write them, are found: Mach’s gut, Geht’s noch, You’d better, I don’t care (they were found only with a straight one).',
        'Spoken German as one meaning: null Bock (not in the mood), das ist mir Wurst (I don’t care), Schwein gehabt (lucky), fix und fertig (exhausted), er geht mir auf den Keks (gets on my nerves), Tomaten auf den Augen, spinnst du, das geht dich nichts an, and more.',
      ],
    },
    {
      version: '2.76.1',
      date: '2026-12-08',
      items: [
        'Look-up card: a verb form with several uses (allons: “inflection of aller: first-person plural present indicative, first-person plural imperative”) lists them once, not again as separate definitions underneath.',
      ],
    },
    {
      version: '2.76.0',
      date: '2026-12-08',
      items: [
        'Spoken Spanish from Spain and Mexico reads as one meaning: qué onda (what’s up), no manches (no way), me vale (I don’t care), estoy hecho polvo (I’m exhausted), qué pasada, ni de coña, ponte las pilas (get your act together), estás en las nubes (you’re daydreaming), qué rollo, buen rollo, deja de dar la lata (stop bothering), and about thirty more.',
      ],
    },
    {
      version: '2.75.0',
      date: '2026-12-08',
      items: [
        'French slang reads as people mean it: crevé is “exhausted” (not “flattened”), relou “annoying”, ça me saoule “it annoys me” (not “it makes me drunk”), il bosse “works” (not “bump”), galère “struggle”, bourré “drunk”, pigé “got it”.',
        'More spoken French as one meaning: on se casse (let’s get out of here), il pleut des cordes (it’s pouring), j’en ai ras le bol (I’m fed up), il y en a (there are some), t’as vu (did you see), je me casse la tête, quelle galère.',
        'French “t’as” reads “you have”, not “ace”.',
      ],
    },
    {
      version: '2.74.0',
      date: '2026-12-08',
      items: [
        'Arabic everyday expressions read as one meaning: إن شاء الله (God willing, not “if / he wanted / God”), مع السلامة (goodbye, not “with / safety”), على فكرة (by the way), لا يهم (it doesn’t matter), تصبح على خير (good night), يلا نروح (let’s go), and about ninety more.',
        'Names keep their capital in languages without capitals: 日本 reads “Japan”, not “japan”; الله reads “God”; days, months, countries and languages too.',
      ],
    },
    {
      version: '2.73.0',
      date: '2026-12-08',
      items: [
        'Japanese grammar patterns read as one, the verb with its grammar: 食べたことがない (I’ve never eaten it), 行ったことがあります (I’ve been there), 見てもいいですか (can I see it), 降りそうだ (looks like it’s going to rain), 読みやすい (easy to read), 行くつもりです (I intend to go), 行こうと思う (I’m thinking of going), and ことにする, ようになる, てはいけない.',
      ],
    },
    {
      version: '2.72.1',
      date: '2026-12-08',
      items: [
        'Dutch: in “Het kind komt morgen aan” the split verb is “komt aan” (it read “kind aan”: Dutch nouns are in lower case, so “het” was taken for “it”).',
        'Chinese: a word whose English has one accent (“café”, “fiancé”) is no longer mistaken for pinyin and asked again and again.',
        'Word translations: a word spelled like a built-in name (Spanish “constructor”) gets its translation; the one-time clean-up of expression translations from 2.68.0 can no longer be skipped when the browser stops at the wrong moment.',
      ],
    },
    {
      version: '2.72.0',
      date: '2026-12-08',
      items: [
        'Swedish, Indonesian and Hindi: everyday expressions read as one meaning. Swedish: det spelar ingen roll (it doesn’t matter, not “plays / role”), hör av dig (get in touch), jag har ingen aning (I have no idea), ta det lugnt (take it easy). Indonesian: hati-hati di jalan (take care on the road), terserah kamu (up to you), jangan khawatir (don’t worry), nggak usah (no need). Hindi: मुझे नहीं पता (I don’t know, not “address”), फ़िक्र मत करो (don’t worry, not “opinion”), मुझे भूख लगी है (I’m hungry), ध्यान रखना (take care).',
      ],
    },
    {
      version: '2.71.0',
      date: '2026-12-08',
      items: [
        'Polish: 120 everyday expressions read as one meaning: nie ma sprawy (no problem, not “not / has / matters”), daj spokój (leave it), wszystko jedno (it doesn’t matter), tęsknię za tobą (I miss you), nie przejmuj się (don’t worry), mam dość (I’m fed up), daj mi znać (let me know), nie mam pojęcia (I have no idea).',
        'Turkish: 140 everyday expressions: geçmiş olsun (get well soon, not “past / let it be”), kolay gelsin (hope it goes easy), boş ver (never mind), kafayı yedim (I lost my mind, not “I ate”), afiyet olsun (enjoy your meal), merak etme (don’t worry), hoşça kal (goodbye), sağ ol (thank you).',
      ],
    },
    {
      version: '2.70.0',
      date: '2026-12-08',
      items: [
        'French reflexive verbs: je m’appelle (my name is, not “me / call”), comment tu t’appelles (what’s your name), ne t’en fais pas (don’t worry), on se voit demain (see you tomorrow), je me suis fait avoir (I got tricked), je m’excuse (I apologize), tu te moques de moi (you’re making fun of me), and the everyday orders tais-toi, dépêche-toi, assieds-toi, calme-toi.',
      ],
    },
    {
      version: '2.69.0',
      date: '2026-12-08',
      items: [
        'Fixed: in 2.68.0 the translation of an expression lost its first word (“come on” showed “on”). The translations saved then are asked again.',
        'Dutch: split verbs read as one, as in German (“Ik bel je morgen op”: call; “Hij komt morgen aan”: arrives; “Hoe laat sta je op?”: get up), and 90 everyday expressions: het maakt niet uit (it doesn’t matter), ik mis je (I miss you), hou je mond (shut up), laat maar (never mind), ik heb er geen zin in (I don’t feel like it), wat is er aan de hand (what’s going on).',
        'English translations always write “I” as a capital.',
      ],
    },
    {
      version: '2.68.0',
      date: '2026-12-08',
      items: [
        'French: “a” (has) gets its translation: “il a”, “elle a”, “on a” read “has” under the “a” (alone it was read as the English article and nothing showed). One of the most common words in French.',
      ],
    },
    {
      version: '2.67.0',
      date: '2026-12-08',
      items: [
        'English: phrasal verbs read as one meaning, in any form of the verb and with a pronoun in the middle: “figure it out” (descúbrelo, not “figura / eso / fuera”), “ran out of” (se quedó sin), “pick you up” (recogerte), “put up with” (aguantar), “broke up with” (rompió con), “turned out” (resultó). 230 of them, and everyday idioms: give me a break, take it easy, never mind, it’s up to you, you’d better, what’s going on.',
      ],
    },
    {
      version: '2.66.0',
      date: '2026-12-08',
      items: [
        'French: 150 more everyday expressions, the spoken French of TV shows: elle m’a posé un lapin (she stood me up, not “placed / rabbit”), il a pété les plombs (he lost it), tu me manques (I miss you: the right way round), tu te fous de moi (you’re making fun of me), j’ai hâte de (I can’t wait to), ça ne sert à rien (it’s useless), je n’en peux plus (I can’t take it anymore), ça te dit (do you feel like), il a beau essayer (no matter how hard he tries), t’inquiète (don’t worry), laisse-moi tranquille (leave me alone).',
      ],
    },
    {
      version: '2.65.0',
      date: '2026-12-08',
      items: [
        'Russian: 170 everyday expressions get their meaning instead of word by word: мне всё равно (I don’t care, not “me / everything / equals”), у меня есть (I have, not “at / me / is”), не за что (you’re welcome), так себе (so-so), понятия не имею (I have no idea), мне пора (I have to go), что с тобой (what’s wrong with you), ни в коем случае (no way), это не твоё дело (none of your business).',
      ],
    },
    {
      version: '2.64.0',
      date: '2026-12-08',
      items: [
        'Chinese: word translations could come back as pinyin (“nǐ zěnme le” under 你怎么了) when Google was busy: the backup service read the alphabetical word list as a pinyin index. Words now go in an order it translates, and any pinyin answer is asked again.',
        'Chinese: 190 set phrases read as one: 我想你了 (I miss you, not “I think / you”), 开什么玩笑 (are you kidding), 你怎么了 (what’s wrong with you), 不关你的事 (none of your business), 好久不见 (long time no see), 算了吧 (forget it). The particles 了, 吗, 吧 and 呢 show their role (“done / now”, “question”, “let’s / right?”) instead of nothing or “ba”.',
      ],
    },
    {
      version: '2.63.0',
      date: '2026-12-08',
      items: [
        'Korean: 150 set phrases read as one: 어쩔 수 없어 (it can’t be helped, not “what to do / can / doesn’t exist”), 말도 안 돼 (no way), 신경 쓰지 마 (don’t worry about it), 그럴 리가 없어 (that can’t be), 마음에 들어요 (I like it), 배고파 죽겠어 (I’m starving), 보고 싶어 (I miss you).',
        'Korean particles show their role under them: in 눈치가 the 가 reads “subject” (it read “go”), 을/를 “object”, 은/는 “topic”, 와/과 “and / with”.',
      ],
    },
    {
      version: '2.62.0',
      date: '2026-12-08',
      items: [
        'Japanese: 180 set phrases read as one, even where the line is split into words in the middle of them. “しょうがないね” reads “it can’t be helped” (not “ginger” and “not”), “頑張ってください” “please do your best” (it was cut after its first character), and お疲れ様でした (thank you for your hard work), 気にしないで (don’t worry about it), 気をつけてね (take care), どうしたの (what happened), そうなんだ (I see).',
        'Translations with two meanings are both in lower case (“did / done”, not “did / Done”), and a long Japanese or Chinese word gets a translation of up to five words.',
      ],
    },
    {
      version: '2.61.0',
      date: '2026-12-08',
      items: [
        'Italian: 120 everyday expressions get their meaning instead of misleading words. “Mi rendo conto” reads “I realize” (not “I give back / bill”), “in bocca al lupo” “good luck” (not “mouth / wolf”), and non vedo l’ora (I can’t wait), mi manchi (I miss you), non mi va di (I don’t feel like), ce l’ho fatta (I made it), lascia perdere (forget it), fammi sapere (let me know), non ce la faccio più (I can’t take it anymore).',
        'Portuguese: 115 everyday expressions: estou com saudades (I miss you), tanto faz (it doesn’t matter), deu certo (it worked out), fica à vontade (make yourself comfortable), não aguento mais (I can’t take it anymore), tô nem aí (I don’t care), de saco cheio (fed up), tomara que (hopefully), dar um jeito (find a way).',
      ],
    },
    {
      version: '2.60.0',
      date: '2026-12-08',
      items: [
        'German: separable verbs read as one. In “Hör auf!” the verb reads “stop” (not “hear” and “on”), and the particle at the end of the line gets no translation of its own: “Ruf mich morgen an” (call), “Wann fängt der Film an?” (begins), “Mach die Tür zu” (close), “Was hast du vor?” (intend), “Das kommt darauf an” (it depends).',
        'German: 100 everyday expressions get their meaning: was ist los (what’s up), ich habe keine Lust (I don’t feel like it), das ist mir egal (I don’t care), mach dir keine Sorgen (don’t worry), ich habe es satt (I’m fed up), lass mich in Ruhe (leave me alone), ich drücke dir die Daumen (fingers crossed), nicht mein Bier (not my business), ich freue mich auf (I look forward to).',
      ],
    },
    {
      version: '2.59.0',
      date: '2026-12-08',
      items: [
        'Spanish: 160 everyday expressions get their meaning instead of misleading words. “Echo de menos” reads “I miss” (not “I throw / less”), “me di cuenta” “I realized” (not “say / account”), “tenías razón” “you were right”, and no me da la gana (I don’t feel like it), me cae bien (I like him), se me olvidó (I forgot), date prisa (hurry up), no tiene nada que ver (has nothing to do with), hace frío (it’s cold), me hace falta (I need), me llevo bien con (I get along with), estoy hasta las narices (I’m fed up), ¿te importa si…? (do you mind if…).',
        'Translations with two meanings keep each one whole: “I feel like”, not “I feel like / I”.',
      ],
    },
    {
      version: '2.58.0',
      date: '2026-12-08',
      items: [
        'French: 60 more everyday expressions get their meaning instead of misleading words. “Tu as raison” reads “you’re right” (not “reason”), “tu te rends compte” “you realize” (not “give back / account”), and laisse tomber (forget it), c’est pas grave (it’s okay), ça fait longtemps (it’s been a long time), fais gaffe (watch out), elle a l’air (she looks), il vaut mieux (it’s better), je me demande (I wonder), je m’en occupe (I’ll take care of it), arrête de… (stop…), ça ne me regarde pas (none of my business).',
      ],
    },
    {
      version: '2.57.0',
      date: '2026-12-08',
      items: [
        'French: “je vais vous montrer” reads “will show you” (pronouns between the verb and its infinitive), and everyday idioms get their meaning instead of word by word: on y va (let’s go), ça vaut le coup (it’s worth it), je m’en fiche (I don’t care), ça me fait plaisir (it makes me happy), ce qui s’est passé (what happened).',
        'Word translations are tidier: no notes in brackets (“you (object)” is “you”), each meaning once (“what / what”), nothing cut off mid-way (“see again /”), and expressions may run to five words (“it makes me happy”).',
      ],
    },
    {
      version: '2.56.0',
      date: '2026-12-08',
      items: [
        'French (and Italian) word translations for elided words: l’, d’, j’, m’, t’, c’, s’ and qu’ now read “the”, “of”, “I”, “me”, “you”, “this”, “oneself”, “that” (before, nothing showed under them). “C’est” reads “it is”, “c’était” “it was” and “s’il” “if he” while one of their words is new to you.',
      ],
    },
    {
      version: '2.55.0',
      date: '2026-12-08',
      items: [
        'French word translations understand negation: in “je ne sais plus” the meaning “no longer” shows once under ne, and plus no longer reads “more”; likewise ne … pas (“not”), jamais (“never”), rien (“nothing”), personne (“no one”), guère (“hardly”), and “Personne ne sait”. Spoken French without ne (“je sais pas”) gets “not” under pas, while “un pas” is still a step.',
      ],
    },
    {
      version: '2.54.0',
      date: '2026-12-08',
      items: [
        'Word translations: a verb pattern and the verb after it get one translation together, instead of a misleading one per word. Spanish “te vuelven a invitar” reads “they invite again” (not “they return / to / to invite”), “voy a comer” “I’m going to eat”, “acabo de llegar” “I just arrived”, “deja de hablar” “stop talking”, “tengo que irme” “I have to go”. French “je vais manger”, “il vient de partir”, and “ça va être” (no longer “how’s it going”). Only after a real infinitive (“vuelve a casa”, “il vient de Paris” stay word by word), and only while one of its words is new to you.',
      ],
    },
    {
      version: '2.53.0',
      date: '2026-12-08',
      items: [
        'Making a card no longer moves the video: a card made just after its line played takes the line’s sound and picture from what you just watched, so the video stays where it is (no jump back, no replay). Subling keeps the last 45 seconds of sound in memory while a video plays, only on this page, and drops it as it goes. On protected videos (Netflix, Disney+…), and in Firefox and Safari, cards are recorded the old way. Turn it off with Take the line from what just played in the card settings.',
        'Fixes: Undo of a word a card marked Known puts back its status exactly (a word that followed its family follows it again) and takes back the day’s count; statuses of expressions saved with a curly apostrophe (d’accord) work again; Mix only listens to cards that have a sound or a voice to read them; a line on loop (O) stays on screen in the pause even when the page is busy.',
      ],
    },
    {
      version: '2.52.0',
      date: '2026-12-08',
      items: [
        'Popup: a new switch, Picture and audio on cards. Turn it off and making a card never moves the video back to record its line: the card keeps the line and its meaning. (The switch below it, now called Let Chrome record this tab, only gives Chrome’s permission for protected videos such as Netflix; it never decided whether cards are recorded.)',
        'The bar at the top of the video fits when it has less room (a smaller window, the site’s own buttons beside it): the i+1 count and the share you understand step aside first, so no button is cut off at the end.',
        'Word translations stay readable in small players (never smaller than 11 px).',
      ],
    },
    {
      version: '2.51.0',
      date: '2026-12-08',
      items: [
        'Look-up card: the base form of a word (comió → comer) now shows whenever the word lists know it, also when the translator gives none, with one click to look it up. Cards get it as their base form, and a word Wiktionary has no entry for is looked up by its base form.',
      ],
    },
    {
      version: '2.50.0',
      date: '2026-12-08',
      items: [
        'Cards: when you remember a card three weeks out, its word is marked Known by itself (as mature Anki cards do when you import them), so your known words and the translations on the subtitles keep up with what you study. Undo puts it back. Turn it off with Mark remembered words known on the Cards page.',
      ],
    },
    {
      version: '2.49.0',
      date: '2026-12-08',
      items: [
        'Cards: a new card front, Mix. Each card is studied a different way each time it comes back: reading it, listening to it, filling the gap or saying it. Recalling a word several ways makes it stick.',
        'Expressions: when no translation comes for an expression, its words get their own again (they stayed blank). A known expression split over two lines, or typed with a curly apostrophe, is now the same expression.',
        'Word families: setting several words to New at once only keeps New the ones that took their family’s status; the others still follow it. Setting a word New in the library now stays New after a reload.',
        'Translations that fit the line only look for other meanings when the second subtitles are in your language, so they don’t use up the lookups on a track in another language.',
      ],
    },
    {
      version: '2.48.0',
      date: '2026-12-08',
      items: [
        'Expressions have a status of their own: with translations for unknown words only, “il y a” keeps its translation until you know the expression, even when you know il, y and a. Click the translation to look the expression up whole, and mark it known there (3); its words then show their own again.',
      ],
    },
    {
      version: '2.47.0',
      date: '2026-12-08',
      items: [
        'Word translations: set expressions get one translation under the whole expression, instead of a misleading one under each word: “d’accord” reads “okay” (not “of agreement”), “il y a” “there is”, “sin embargo” “however”, “auf jeden Fall” “in any case”. Over 300 common expressions in French, Spanish, German, Italian, Portuguese and English.',
      ],
    },
    {
      version: '2.46.0',
      date: '2026-12-08',
      items: [
        'The translation under a word is the meaning its line has: when the line’s translation doesn’t have the usual one, Subling looks up the word’s other meanings once and shows the one it has (“cours” reads “class” in “Pour votre premier cours”, not “course”).',
      ],
    },
    {
      version: '2.45.1',
      date: '2026-12-08',
      items: [
        'Netflix: the subtitles move up above Netflix’s own controls (the timeline, the buttons and the episode title) while they show, measured on the page instead of guessed, in full screen and in a window; they go back down when the controls fade.',
        'The subtitles stay inside the window when a site makes its video larger than the window, so the word translations under the words are never cut off at the bottom.',
        'Check this tab → Copy report now lists the last errors Subling met on the page, and one part of Subling failing no longer stops the others from following a settings change.',
      ],
    },
    {
      version: '2.45.0',
      date: '2026-12-08',
      items: [
        'Forms of a word share its status: mark comer known and come, comemos and comió count as known too, without their underline and translation; the card says “Known as a form of comer”. Two forms you know do the same for the rest of the word. Set a status on one form and it changes that form only. In 19 languages, among them Spanish, French, German, Italian, Portuguese and Russian (Settings → Words in the subtitles).',
        'To learn next on the Words page leaves out the forms of words you know.',
      ],
    },
    {
      version: '2.44.1',
      date: '2026-12-08',
      items: [
        'Word translations above the words: on a subtitle that wraps onto two lines, the second line’s translations sit clear of the first line, so each one reads with its own word.',
      ],
    },
    {
      version: '2.44.0',
      date: '2026-12-08',
      items: [
        'Word translations now go under each word, so the line itself stays where your eyes are. If you liked them above, choose Above (video settings → Words → Put them, or Settings → Word list).',
        'A new play mode, Stop at new words: lines you know play on, and the video stops after a line with a new or learning word, so you stop only where there is something to learn. Custom mode has the same switch.',
      ],
    },
    {
      version: '2.43.1',
      date: '2026-12-08',
      items: [
        'Home: the time-watched tile reads “Watched · 12 min” and no longer cuts its label off; with no known words yet, the progress chart offers Check your level.',
        'Home: if you don’t use Anki, its tile says it is optional and offers Connect, instead of “Not connected”.',
      ],
    },
    {
      version: '2.43.0',
      date: '2026-12-08',
      items: ['iPhone: Check Your Level, in Words. Tick the words you know among 48 from very common to rare; Subling tells you about how many words of the language you know and marks the common ones known, as on the browser’s words page. Shown while you have fewer than 500 known words; Undo puts them back.'],
    },
    {
      version: '2.42.1',
      date: '2026-12-08',
      items: ['Check your level leaves out names and typos from the subtitle word lists (a word whose translation is the word itself), so every word you see is one to know.'],
    },
    {
      version: '2.42.0',
      date: '2026-12-08',
      items: [
        'Check your level, on the Words page: tick the words you know among 48 picked from very common to rare. Subling tells you about how many words of the language you know and marks the common ones known (every band you know 80% or more of, and the words you ticked), so the underlines and translations go to the words you don’t know yet. Offered while you have fewer than 500 known words; also in the popup (Words I already know → Check my level…) and on Get started. Undo puts them back.',
      ],
    },
    {
      version: '2.41.0',
      date: '2026-12-08',
      items: [
        'Cards: when you show the answer, a button beside the word plays native speakers saying it, if Wiktionary has recordings (W does the same, the next speaker each time).',
        'Anki: a card’s word audio is a native speaker’s recording when there is one, and the computer voice otherwise.',
      ],
    },
    {
      version: '2.40.0',
      date: '2026-12-08',
      items: [
        'The word card plays real people saying the word, when Wiktionary has recordings of it (many words have them, French, German, Italian, Portuguese and Russian ones especially): the second speaker button beside the word. Each press plays the next speaker, and the card says where they are from (France, Canada (Québec)…), so you hear the accents. Shift+P does the same. The recordings come from Wikimedia Commons, most of them from Lingua Libre.',
        'If a recording doesn’t load, you hear the computer voice instead.',
      ],
    },
    {
      version: '2.39.0',
      date: '2026-12-08',
      items: ['Cards: a daily reminder in the browser too (Cards → Daily reminder). At the hour you pick, a notification says how many cards are ready, once a day and only when some are due; a click opens Cards. The browser asks for permission to show notifications when you turn it on, and the hour stays on that computer.'],
    },
    {
      version: '2.38.0',
      date: '2026-12-08',
      items: ['iPhone: a daily reminder for your cards (Settings → Cards → Daily Reminder). At the time you choose it tells you how many cards are ready to review, and stays quiet on days with nothing due; tapping it opens Cards. iOS asks for permission when you turn it on.'],
    },
    {
      version: '2.37.1',
      date: '2026-12-08',
      items: ['Get started: step 2 is now about Subling’s own cards (nothing to install), with Anki as an extra, instead of asking you to set up Anki first.'],
    },
    {
      version: '2.37.0',
      date: '2026-12-08',
      items: ['RTVE: Subling reads RTVE’s own subtitle files, so its programmes (the Telediario news among them) show the Spanish line with RTVE’s English subtitles as the translation, without turning captions on. Catalan, Galician and Basque files are used when you learn those.'],
    },
    {
      version: '2.36.4',
      date: '2026-12-08',
      items: ['Tubi: on a film Tubi has no subtitles for, Subling says so, instead of asking you to turn subtitles on.'],
    },
    {
      version: '2.36.3',
      date: '2026-12-08',
      items: ['ARTE: its own subtitles no longer show under Subling’s. Sites with their own entry now also hide the common players’ subtitle layers (video.js, JW Player, Plyr, Shaka and others).'],
    },
    {
      version: '2.36.2',
      date: '2026-12-08',
      items: ['TED: talks show the learning-language line and the translation again. TED loads only the subtitles it shows; Subling now fetches the two languages it needs itself.'],
    },
    {
      version: '2.36.1',
      date: '2026-12-08',
      items: ['Keys: loop the line is now O and Shadowing P, so YouTube’s own J and L (10 seconds back and forward) work again. If you set your own keys for them, yours stay.'],
    },
    {
      version: '2.36.0',
      date: '2026-12-08',
      items: ['Cards: the page shows what is coming (reviews in the next 7 days, and how many tomorrow) and how much you really remember: the share of review cards you recalled in the past 30 days, next to what Remember aims for. If you remember far more than you aim for, a lower Remember saves time; far less, a higher one helps.'],
    },
    {
      version: '2.35.0',
      date: '2026-12-08',
      items: ['Cards: a card you forget for the 8th time is paused (again every 4 more), as Anki does, so it stops eating your reviews. Subling says so with an Edit button: a note, a picture or a simpler line can make it stick. Undo resumes it; the list marks it Paused · often forgotten.'],
    },
    {
      version: '2.34.0',
      date: '2026-12-08',
      items: ['Cards: a Fill the gap front (Card front → Fill the gap). The line shows without your word and with its meaning; type the word and press Enter. Subling marks it right, right but for the accents, almost, or wrong, shows what you typed, plays the line, and suggests Good, Hard or Again.'],
    },
    {
      version: '2.33.0',
      date: '2026-12-08',
      items: ['Cards: Remember sets how much you want to remember when a card comes back: 85% for fewer reviews, 90% (the default), or 95% for a stronger memory at the cost of more reviews. The answer buttons show the new times right away.'],
    },
    {
      version: '2.32.0',
      date: '2026-12-08',
      items: ['iPhone: Shadowing records you too, as in the browser, so you hear yourself next to the line. iOS asks for the microphone once; the recording stays on your iPhone.'],
    },
    {
      version: '2.31.0',
      date: '2026-12-08',
      items: ['Cards: a Say it front (Card front → Say it). The card shows the meaning, you say the line in the language you learn, then the answer shows it and plays how it is said. Practice for speaking, not only understanding.'],
    },
    {
      version: '2.30.0',
      date: '2026-12-08',
      items: [
        'Cards are scheduled with FSRS, the scheduler Anki uses today: each card comes back just before you would forget it, for fewer reviews and the same recall. Your cards keep their history (they start from their current interval).',
        'A card’s details show Recall now: how likely you are to remember it at this moment.',
      ],
    },
    {
      version: '2.29.0',
      date: '2026-12-08',
      items: ['The word card says how often you have met the word in your videos (Met 12×) and shows a line you met it in elsewhere, under From your videos: a word sticks better seen in more than one place.'],
    },
    {
      version: '2.28.0',
      date: '2026-12-08',
      items: ['Cards: Listen, hands-free. The cards shown play one after another like a podcast: the line, its translation read aloud, the line again. Pause, Next and Stop at the bottom (Space, →, Esc). For a walk or the kitchen; in the iPhone app too.'],
    },
    {
      version: '2.27.1',
      date: '2026-12-08',
      items: ['The keyboard shortcuts in the video’s settings now list Shadowing (J).'],
    },
    {
      version: '2.27.0',
      date: '2026-12-08',
      items: ['Continue watching shows how much of each video you know (Easy, Comfortable, Challenging, Hard, with the percentage), so you can pick the next one at your level: videos where you know most of the words, but not all, teach you the most.'],
    },
    {
      version: '2.26.0',
      date: '2026-12-08',
      items: ['Shadowing (J, or the microphone beside the line): hear the line, say it the same way while Subling records you, then hear yourself and the line one after the other. Once more and Next line keep you going; the recap counts the lines you said. Your recording stays on your computer.'],
    },
    {
      version: '2.25.0',
      date: '2026-12-08',
      items: ['Cards: a Listening front (Card front → Listen to the line). Each card plays its line first with the text hidden; the text comes with the answer, with Play again. Trains your ear for real speech; cards without recorded audio are read aloud. In the iPhone app too.'],
    },
    {
      version: '2.24.0',
      date: '2026-12-08',
      items: ['Netflix: the bar at the top of the video leaves room for Netflix’s back arrow and report button, so both stay clickable while the bar shows.'],
    },
    {
      version: '2.23.0',
      date: '2026-12-08',
      items: [
        'iPhone: swipe a word in To Learn Next to the left and tap Make Card. You get a card with the line you met it in and both translations, and the word becomes Learning.',
        'iPhone: words you are learning show a Learning tag in To Learn Next.',
      ],
    },
    {
      version: '2.22.1',
      date: '2026-12-08',
      items: [
        'To learn next: click a word to see its translation, and the translation of the line, right under it.',
        'Practice marks only the whole word in its sentence (“la”, not the “la” in “palabra”).',
      ],
    },
    {
      version: '2.22.0',
      date: '2026-12-08',
      items: ['Make cards, in To learn next: select words and get a card for each, with the line you met it in and both translations, studied on a schedule in Cards (and sent to Anki when you use it). The words become Learning.'],
    },
    {
      version: '2.21.0',
      date: '2026-12-08',
      items: ['To learn next points out the words you have met 15 times or more and never looked up: you probably know them. Select them in one click, check, and mark them Known (with Undo), so the list keeps to words you really don’t know.'],
    },
    {
      version: '2.20.0',
      date: '2026-12-08',
      items: [
        'Each word to learn next now shows a line you met it in, with the word in bold, on the words page and on the iPhone.',
        'Practise the top 10 uses those lines, so you practise each word in context.',
      ],
    },
    {
      version: '2.19.0',
      date: '2026-12-08',
      items: [
        'Check this tab, in the Subling menu: what Subling sees on the page (the video, the subtitles it found, whether the bar is ready) and what to do when something is off.',
        'Copy report puts it on the clipboard, to send along with a problem.',
      ],
    },
    {
      version: '2.18.0',
      date: '2026-12-08',
      items: ['Accent colour: pick Blue, Teal, Orange, Red or Graphite in Settings → Languages → General. Buttons, links and highlights follow it, on the video and on Subling’s pages.'],
    },
    {
      version: '2.17.0',
      date: '2026-12-08',
      items: [
        'Say it, in dictation: say the line you heard instead of typing it, and it is checked word by word the same way. Speaking and listening practice in one.',
        'It uses your browser’s speech recognition (in Chrome the audio goes to Google); the site asks for the microphone the first time. Not in the iPhone app yet.',
      ],
    },
    {
      version: '2.16.1',
      date: '2026-12-08',
      items: ['A dictation button beside the line (next to loop), so dictation works without a keyboard, on the iPhone too.'],
    },
    {
      version: '2.16.0',
      date: '2026-12-08',
      items: ['iPhone: Words shows To Learn Next under your known-word count: the words you meet most often in your videos and don’t know yet. Swipe to mark one known, learning or ignored.'],
    },
    {
      version: '2.15.1',
      date: '2026-12-08',
      items: ['To learn next has a Practise the top 10 button: the ten words you meet most often and don’t know yet, in the practice on the home base.'],
    },
    {
      version: '2.15.0',
      date: '2026-12-08',
      items: [
        'To learn next, on the words page: the words you meet most often in the videos you watch and don’t know yet, with how many times you have met each. Your own frequency list, built from what you actually watch.',
        'Mark them learning, known or ignored right there; known and ignored words leave the list.',
      ],
    },
    {
      version: '2.14.0',
      date: '2026-12-07',
      items: [
        'Words you miss in dictation join the video’s recap, so Practise these words includes them.',
        'After checking a dictated line, the Card button makes a card from it.',
      ],
    },
    {
      version: '2.13.1',
      date: '2026-12-07',
      items: ['Dictation counts a word spelled almost right (“cosina” for “cocina”) as close, underlined, instead of missed plus an extra word. Point at it to see what you typed.'],
    },
    {
      version: '2.13.0',
      date: '2026-12-07',
      items: [
        'Dictation: press H and the line plays with its text hidden. Type what you hear and press Enter to see each word marked right, almost (accents) or missed; Enter again goes on to the next line.',
        'Hear the line again with Tab or the Again button, or slower with Slower. Esc stops.',
        'The recap at the end of a video counts the lines you typed and the words you got right.',
      ],
    },
    {
      version: '2.12.0',
      date: '2026-12-07',
      items: [
        'The Subling button in the toolbar shows how many cards are due for review, so you see when it is time to study. Cards waiting for Anki still show first, in orange.',
        'Turn the count off on the Cards page (Count on toolbar button).',
      ],
    },
    {
      version: '2.11.0',
      date: '2026-12-07',
      items: [
        'New words in the subtitle browser: every new word in the video, most frequent first, with how often it comes up. Learn the top ones before you watch.',
        'Mark a word learning, known or ignored right in the list, look it up with a click, or play the first line that uses it.',
        'The recap at the end of a video shows your total known words for the language and how many this video added.',
      ],
    },
    {
      version: '2.10.0',
      date: '2026-12-07',
      items: [
        'A recap when a video ends: minutes watched, words looked up, words now known and cards made.',
        'The words you looked up are listed, coloured by status: click one to look it up again, or practise them all in one go on the home base.',
        'Turn it off in Settings → Play modes → Goal and recap.',
      ],
    },
    {
      version: '2.9.0',
      date: '2026-12-07',
      items: [
        'Daily goal: choose how many minutes of watching a day you aim for (15 by default, or off) in Settings.',
        'The home base shows a ring that fills as you watch, the popup shows today’s minutes against the goal, and the video tells you once a day when you reach it.',
      ],
    },
    {
      version: '2.8.0',
      date: '2026-12-07',
      items: [
        'Loop a line: press L (or the loop button beside the line) and it plays again and again, with a short pause to say it back, until you press L again. The pass count shows on the button, and the previous/next line keys move the loop along.',
        'Replay a line slower with Shift+S (70 %); normal speed comes back when the line ends.',
        'Both keys, the pause between passes and the slower speed can be changed in Settings.',
      ],
    },
    {
      version: '2.7.3',
      date: '2026-12-07',
      items: [
        'One button per job on the video bar. The level (“Comfortable · 92% understood”) is the subtitle-browser button; the separate list button is gone.',
        'Keyboard shortcuts are in the settings button’s sheet; the extra keyboard button is gone.',
        'Translation shown, blurred or hidden is chosen in the CC menu, next to the translation track; the extra translate button is gone (its shortcut still works).',
      ],
    },
    {
      version: '2.7.2',
      date: '2026-12-07',
      items: ['iPhone: Words opens with your language’s big flag (tap it to change language), your known-word count, and how many words you are learning, have saved and ignore, like the words page in the browser.'],
    },
    {
      version: '2.7.1',
      date: '2026-12-07',
      items: ['The bar shows when you move the mouse over the video on players that keep mouse movement to themselves, as some streaming sites do.'],
    },
    {
      version: '2.7.0',
      date: '2026-12-07',
      items: [
        'Updates reach pages that are already open: no need to reload Netflix or any other tab to get the new version. The old copy steps aside by itself.',
        'The bar’s known-word count follows the language on its flag, even before any subtitles are found.',
        'The words page opens with your language’s big flag and known-word count, learning, saved and ignored counts that filter the list, Sort by and Filter menus, and check boxes to change many words at once.',
        'The Subling menu: a large flag and known-word count at the top, Subling on or off, on or off for this site, the mode, and round shortcuts to Home, Words, Cards, Bookmarks, Reader and Settings. Light or dark from the bottom of the menu.',
      ],
    },
    {
      version: '2.6.1',
      date: '2026-12-07',
      items: ['The bar’s subtitle-browser and settings buttons show as pressed while their panel is open.'],
    },
    {
      version: '2.6.0',
      date: '2026-12-07',
      items: [
        'CC on the video bar: choose the subtitles to learn from and the translation (another track, machine translation or none), or open a subtitle file.',
        'The lock on the bar keeps it on screen while the video plays; unlock it to let it fade again.',
        'The same subtitles picked up twice from a page are listed once.',
      ],
    },
    {
      version: '2.5.3',
      date: '2026-12-07',
      items: [
        'The bar’s language and bookmark menus work from the keyboard: ↑ ↓ move through them, Enter picks, Esc closes.',
      ],
    },
    {
      version: '2.5.2',
      date: '2026-12-07',
      items: [
        'iPhone: the video bar fits the screen. Flag, known words, level, subtitles, translation, bookmarks, settings and fold stay on the bar; the rest is in settings.',
        'iPhone: the language menu opens without popping up the keyboard, and it is as tall as the screen allows.',
        'The flag shows the language you chose. When this video has no subtitles in it, a yellow ring says so.',
        'The language menu shows above the "no subtitles in your language" note. The known count only shows next to the language it belongs to.',
        'Videos played from a file on the device have no bookmark button (bookmarks reopen web pages).',
      ],
    },
    {
      version: '2.5.1',
      date: '2026-12-07',
      items: [
        'On the video bar, the known-words count opens your word list, and the i+1 count opens the subtitle browser showing only the lines with exactly one new word.',
        'On touch screens a tap brings the bar back while the video plays.',
        'After choosing a language with the mouse, the bar fades again while the video plays (it stayed up before).',
      ],
    },
    {
      version: '2.5.0',
      date: '2026-12-07',
      items: [
        'The flag on the video bar changes the language you learn, right from the video: the subtitles this video has come first, then your languages, and a search for any other.',
        'Bookmarks in this video: the number next to the bookmark button lists the lines you bookmarked. Click one to go back to it, or remove it.',
        'Messages and the "no subtitles in your language" note now show under the bar instead of over it.',
        'The bar works on every site Subling works on (YouTube, Netflix, TED, Vimeo, any page with a video), not only YouTube.',
      ],
    },
    {
      version: '2.4.0',
      date: '2026-12-07',
      items: [
        'A bar at the top of the video: your language, how many words you know, how hard these subtitles are for you (Easy, Comfortable, Challenging, Hard), the share of words you understand and how many lines have exactly one new word.',
        'The bar holds the video switches: subtitles on or off, translation, play mode, subtitle browser, card for this line, bookmark, keyboard shortcuts, every video setting and a button that opens Subling.',
        'Fold it into a small tab at the top with the arrow; the tab opens it again. Settings → Subtitles & video → Bar over the video: at the top, folded, or off (the corner button comes back).',
      ],
    },
    {
      version: '2.3.0',
      date: '2026-12-07',
      items: [
        'Cards: Subling keeps every card you make — the line with the word marked, its meaning and translation, a picture of the moment, the audio of the line and the video time. Open Cards in the sidebar to browse them.',
        'Study your cards on a schedule, the Anki way: Show answer, then Again / Hard / Good / Easy, with new cards per day, learning steps and Undo. Press R to hear the line again, V to play the clip.',
        'Play clip plays that moment of a YouTube video right on the card; Watch from opens the video at that line.',
        'Works without Anki. Settings → Anki → Send cards to Anki chooses whether cards also go to Anki ("When Anki is set up" by default). "Add to Anki" is now "Add card".',
        'Cards sync between your browsers and the iPhone app (text and schedule; pictures and audio stay on the device that made them).',
        'iPhone app: a Cards tab with the same cards, study sessions in full screen and clips in a sheet. Words and Bookmarks are together in Library.',
        'Home: a Your cards panel with what is due today.',
      ],
    },
    {
      version: '2.2.2',
      date: '2026-12-07',
      items: [
        'Word translations over subtitles are right again: some were shifted onto the wrong word (French "je" showed "am"). Saved word translations are fetched again.',
        'Popup → Words I already know: mark the 100 to 5,000 most common words of your language as known in one go, so only new words keep an underline and a translation. Undo puts them back.',
        'Popup → Sentence translation: show, blur or turn off the translated line under the subtitle.',
      ],
    },
    {
      version: '2.2.1',
      date: '2026-12-07',
      items: ['Library: click a bookmarked line (or its book button) to look up any of its words on the Study page, as in the iPhone app.'],
    },
    {
      version: '2.2.0',
      date: '2026-12-07',
      items: [
        'iPhone app: tap a word in Words to open its lookup card — meanings, Wiktionary, example sentences with audio, status and Add to Anki, the same card as on subtitles.',
        'iPhone app: tap a saved line in Bookmarks to study it: every word can be tapped, the translation shows underneath, and "Watch from" plays the video from that line.',
        'No keyboard-shortcut hints on the lookup card on touch screens.',
      ],
    },
    {
      version: '2.1.5',
      date: '2026-12-07',
      items: [
        'Video thumbnail files (ARTE and other players) are no longer taken for subtitles: no more picture file names on screen or a "Translate Japanese subtitles" offer.',
      ],
    },
    {
      version: '2.1.4',
      date: '2026-12-07',
      items: [
        'Tubi: subtitles show on their own, without turning on captions in Tubi\'s player.',
        'Pluto TV and other sites that stream subtitles in pieces: Subling switches the subtitles on quietly and reads them.',
        'Machine translation shows the line on screen within a second or two, even while the rest of the video is still being translated.',
        'Subtitle files that name their language in the folder (…/text_en_cc/…) get the right language; a few short captions such as "(MUSIC PLAYING)" no longer pass for another language.',
        'No "turn on subtitles" hint over small preview videos.',
      ],
    },
    {
      version: '2.1.3',
      date: '2026-12-07',
      items: [
        'Machine-translated subtitles keep working when Google and Microsoft limit requests: a few lines at a time, just ahead of the video. Checked on TED.',
      ],
    },
    {
      version: '2.1.2',
      date: '2026-12-07',
      items: [
        'iPhone app: tapping a page while it was still loading could close the app. Fixed.',
        'The note about missing subtitles fits on a phone screen.',
      ],
    },
    {
      version: '2.1.1',
      date: '2026-12-07',
      items: [
        'When a video has no subtitles in the language you learn, a note says which languages it has. On YouTube it can ask YouTube to translate them; on other sites it makes a machine translation, labelled as such.',
        'The subtitle browser on YouTube sits beside the video instead of covering it.',
        'The iPhone app opens on Home, the same home page as in the browser.',
      ],
    },
    {
      version: '2.1.0',
      date: '2026-12-07',
      items: [
        'A home page with your progress, a calendar of the days you studied, videos to continue watching and your Anki reviews.',
        'Every setting is now in the toolbar menu.',
        'Copies installed from a folder (Load unpacked) update themselves when a new build lands in that folder.',
      ],
    },
    {
      version: '2.0.0',
      date: '2026-12-07',
      items: [
        'Translations work without keys: Google first, then Microsoft, your own keys if you add them, then MyMemory.',
        'Optional small translations above the words in the subtitle, plus word frequency and noun gender.',
        'No bar on the player: a small corner button opens the video settings. Eight play modes, skipping quiet parts and removing bracketed text.',
        'A subtitle browser lists the whole episode: jump to a line, look up words, bookmark, make cards or save the subtitles as .srt.',
        'Bookmarks for lines you want to come back to, with a page that lists them by video.',
        'A card editor, one-key cards and fixes to how cards are made.',
        'An iPhone and iPad app with Subling built in: watch videos, read articles, and keep words, bookmarks and settings in sync.',
      ],
    },
    {
      version: '1.0.0',
      date: '2026-12-07',
      items: ['First release.'],
    },
  ];
})(typeof globalThis !== 'undefined' ? globalThis : self);
