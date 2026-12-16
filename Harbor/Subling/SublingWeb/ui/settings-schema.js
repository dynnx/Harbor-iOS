/* Subling — every user-facing setting, grouped, with the settings page's labels and wording.
 * Rendered by ui/settings-ui.js (popup pages). Loaded after shared/settings.js and shared/langs.js.
 *
 * Group: { id, title, icon, tint, sub, sections: [{ title?, note?, showIf?, items: [...] }] }
 * Item:  { key, label, type, help?, options?, min?, max?, step?, unit?, fmt?, showIf?, ... }
 *   type: toggle | select | range | number | text | key | color   (settings)
 *         action                                                  (a button: ui.onAction(id))
 *         custom                                                  (drawn by the page: ui.custom[id])
 *   key 'customMode.x' — one field of settings.customMode.
 *   showIf: { key, is } | { key, not } | function (S) → boolean
 *   select style: 'seg' (segmented control) or 'list' (one row per option, with its help).
 *   number fallback: the older setting shown while this one is unset (null).
 *   also(v): extra settings written with this one, so every part of Subling agrees.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  const langOptions = () =>
    (SL.LANGS || [])
      .slice()
      .sort((a, b) => a.name.localeCompare(b.name))
      .map((l) => [l.code, l.name + (l.native !== l.name ? ' — ' + l.native : '')]);

  const playModes = () => (SL.PLAY_MODES || []).map(([v, name, about]) => [v, name, about]);

  const SCHEMA = [
    {
      id: 'video',
      title: 'Subtitles & video',
      icon: 'cc',
      tint: '#0a84ff',
      sub: 'Lines, size, timing',
      sections: [
        {
          title: 'Subtitles',
          note: "Pick the subtitle tracks for a video, or import your own file, from the Subling button in the video's corner.",
          items: [
            { key: 'subsEnabled', type: 'toggle', label: 'Show Subling subtitles on videos' },
            { key: 'hideNativeSubs', type: 'toggle', label: "Hide the site's own subtitles" },
            { key: 'stripBrackets', type: 'toggle', label: 'Remove bracketed text', help: '[music], (laughs), ♪ …' },
            { key: 'hideTarget', type: 'toggle', label: 'Always hide the learning-language line' },
            { key: 'hideSecondary', type: 'toggle', label: 'Always hide the translation' },
            {
              key: 'translationMode',
              type: 'select',
              label: 'Translation line',
              options: [
                ['show', 'Show'],
                ['blur', 'Blur until I point at it'],
                ['hide', 'Hide'],
              ],
            },
            { key: 'showReadings', type: 'toggle', label: 'Readings above words', help: 'Japanese furigana, Chinese pinyin' },
            { key: 'showRomanization', type: 'toggle', label: 'Romanization line' },
            { key: 'hideSubsUntilHover', type: 'toggle', label: 'Blur the subtitles until I point at them' },
          ],
        },
        {
          title: 'Subtitles made from the sound',
          note: 'For a video that has none, like most Twitch streams: the subtitles menu on the video has “Make subtitles”. The sound stays on this computer.',
          chromeOnly: true,
          items: [
            {
              key: 'madeEngine',
              type: 'select',
              style: 'list',
              label: 'What listens',
              options: [
                ['auto', 'The best one available', 'The Subling app, else the AI model if you downloaded it, else Chrome.'],
                ['mac', 'The Subling app on this Mac', 'Apple’s speech recognition. Fast, with punctuation; needs macOS 26 and the app open.'],
                ['chrome', 'Chrome', 'A small download per language. Less punctuation.'],
                ['ai', 'AI model (Voxtral)', 'The most accurate, in 13 languages. A 2.8 GB download and a fast graphics card.'],
              ],
            },
            {
              key: 'madeDelay',
              type: 'select',
              style: 'seg',
              label: 'Hold live streams back',
              help: 'On Twitch: the stream plays a few seconds later than live, so each line is there when it is said. Chat stays live.',
              search: 'delay live twitch late sync on time seconds behind',
              options: [
                [0, 'Off'],
                [5, '5 s'],
                [8, '8 s'],
                [12, '12 s'],
              ],
            },
            { type: 'custom', id: 'made', label: 'Speech recognition on this computer', search: 'twitch live auto generate captions transcribe ai model download voxtral mac app chrome speech' },
            { key: 'madeDraftTranslation', type: 'toggle', label: 'Translate a line while it’s being said', help: 'A quick translation, lighter, until the line is finished' },
            { type: 'custom', id: 'pack', label: 'Translation on this computer', search: 'chrome translator offline download language pack' },
            { key: 'madeTranscripts', type: 'toggle', label: 'Keep the text of streams', help: 'The last 20, with translations, in Library → History. On this computer only.' },
            { key: 'madeAutoLang', type: 'toggle', label: 'Follow the language of a stream', help: 'A stream in another language you study uses that one, in its tab only.', search: 'automatic switch french chinese' },
            {
              key: 'madeLines',
              type: 'select',
              label: 'On a live stream, show',
              options: [
                ['two', 'Two lines'],
                ['one', 'One line'],
              ],
            },
            { key: 'madeVoices', type: 'toggle', label: 'Mark who is speaking', help: 'A small coloured shape for each voice. Not every engine can tell voices apart.' },
            { key: 'madeHints', type: 'toggle', label: 'Listen for the names and words of the stream', help: 'From its title, game and chat. They stay on this computer.' },
            { type: 'custom', id: 'madeFixes', label: 'Corrected words', search: 'wrong word correction fix' },
            { type: 'custom', id: 'madeSites', label: 'Sites where they start by themselves', search: 'twitch always automatic' },
            { key: 'madeSecondPass', type: 'toggle', label: 'Correct lines with the AI model', help: 'Listens again to lines that just passed and fixes wrong words. Only with the AI model downloaded, and not on battery.', search: 'second pass voxtral accurate' },
          ],
        },
        {
          title: 'Size and background',
          items: [
            { key: 'subtitleScale', type: 'range', label: 'Text size', min: 0.5, max: 2.5, step: 0.05, fmt: 'pct' },
            { key: 'secondaryScale', type: 'range', label: 'Translation size', min: 0.5, max: 1.5, step: 0.05, fmt: 'pct' },
            { key: 'subtitleBottom', type: 'range', label: 'Distance from the bottom', min: 1, max: 90, step: 1, fmt: 'int%' },
            { key: 'subShade', type: 'toggle', label: 'Shade behind the subtitles' },
            { key: 'subShadeOpacity', type: 'range', label: 'Shade opacity', min: 0.1, max: 1, step: 0.02, fmt: 'pct', showIf: { key: 'subShade', is: true } },
            { key: 'subtitleDelay', type: 'number', label: 'Timing offset', help: '+ shows subtitles later', step: 0.05, unit: 's' },
            { key: 'secondaryDelay', type: 'number', label: 'Translation timing', help: 'On top of the offset, for the translation only', step: 0.05, unit: 's' },
          ],
        },
        {
          title: 'Controls on the video',
          items: [
            {
              key: 'toolbar',
              type: 'select',
              label: 'Bar over the video',
              help: 'Your language, known words, how much of the video you understand, and buttons for subtitles, translation, cards, every setting and Subling itself. The arrow folds it into a small tab.',
              options: [
                ['top', 'At the top of the video'],
                ['folded', 'Folded into a small tab'],
                ['hidden', 'Off (shortcuts still work)'],
              ],
            },
            {
              key: 'cornerButton',
              type: 'toggle',
              label: "Subling button in the video's corner",
              help: 'When the bar is off. Shows on hover; opens play modes, subtitle tracks and these options.',
              showIf: { key: 'toolbar', is: 'hidden' },
            },
            { key: 'arrowKeys', type: 'toggle', label: 'Arrow keys move between lines', help: '← → previous / next, ↓ replay, ↑ learning-language line, ⇧↑ translation' },
          ],
        },
      ],
    },
    {
      id: 'play',
      title: 'Play modes',
      icon: 'play',
      tint: '#ff9f0a',
      sub: 'Pausing and pacing',
      sections: [
        {
          title: 'Play mode',
          note: 'Change it on the video with the “Next play mode” key.',
          items: [{ key: 'playMode', type: 'select', style: 'list', label: 'Play mode', options: playModes }],
        },
        {
          title: 'Custom',
          showIf: { key: 'playMode', is: 'custom' },
          items: [
            { key: 'customMode.pauseBefore', type: 'toggle', label: 'Stop before each line' },
            {
              key: 'customMode.beforeShow',
              type: 'select',
              label: 'While stopped, show',
              options: [
                ['target', 'The line'],
                ['secondary', 'Only the translation'],
              ],
              showIf: { key: 'customMode.pauseBefore', is: true },
            },
            { key: 'customMode.pauseAfter', type: 'toggle', label: 'Stop after each line' },
            { key: 'customMode.hidePlaying', type: 'toggle', label: 'Hide the subtitles while playing' },
            { key: 'customMode.showOnPause', type: 'toggle', label: 'Show the subtitles only while paused' },
            { key: 'customMode.onlyI1', type: 'toggle', label: 'Only lines with exactly one new word' },
          ],
        },
        {
          title: 'Pacing',
          items: [
            {
              key: 'skipSilence',
              type: 'select',
              style: 'seg',
              label: 'Speed through stretches with no dialogue',
              help: 'Plays faster, or jumps to the next line, where there are no subtitles.',
              options: [
                ['off', 'Off'],
                ['2', '2×'],
                ['4', '4×'],
                ['6', '6×'],
                ['8', '8×'],
                ['jump', 'Jump'],
              ],
            },
            { key: 'unpauseAfter', type: 'number', label: 'Unpause after', help: 'When a play mode pauses, carry on by itself after this many seconds. 0 stays paused.', min: 0, max: 60, step: 1, unit: 's' },
            { key: 'loopGap', type: 'number', label: 'Pause between loops', help: 'Time to say a looped line (O) back before it plays again.', min: 0, max: 5, step: 0.5, unit: 's' },
            {
              key: 'slowRate',
              type: 'select',
              label: 'Slower replay speed',
              help: 'Shift+S replays the line at this speed.',
              options: [['0.5', '50 %'], ['0.6', '60 %'], ['0.7', '70 %'], ['0.8', '80 %'], ['0.9', '90 %']],
            },
          ],
        },
        {
          title: 'Goal and recap',
          items: [
            {
              key: 'goalMinutes',
              type: 'select',
              label: 'Watch every day',
              help: 'Home shows how far you are today, and the video tells you when you reach it.',
              options: [['0', 'Off'], ['5', '5 minutes'], ['10', '10 minutes'], ['15', '15 minutes'], ['20', '20 minutes'], ['30', '30 minutes'], ['45', '45 minutes'], ['60', '1 hour'], ['90', '1½ hours'], ['120', '2 hours']],
            },
            { key: 'videoRecap', type: 'toggle', label: 'Recap at the end of a video', help: 'Minutes watched, words looked up and marked, cards made, and the words to practise.' },
          ],
        },
      ],
    },
    {
      id: 'translate',
      title: 'Translation & dictionary',
      icon: 'translate',
      tint: '#30b0c7',
      sub: 'Services and sources',
      sections: [
        {
          title: 'Languages',
          note: 'The language you learn changes only from the flag at the top.',
          items: [
            { key: 'nativeLang', type: 'select', label: 'Translate to', options: langOptions, notSameAs: 'targetLang' },
            {
              key: 'translationSource',
              type: 'select',
              label: 'Translation comes from',
              options: [
                ['auto', "Site's subtitles, else machine"],
                ['track', "Only the site's subtitles"],
                ['machine', 'Always machine translation'],
              ],
            },
          ],
        },
        {
          title: 'Translation service',
          note: 'A free DeepL API key translates 500,000 characters a month. It stays in this browser and is never synced.',
          items: [
            {
              key: 'translator',
              type: 'select',
              label: 'Use',
              options: [
                ['google', 'Google Translate (free, no key)'],
                ['deepl', 'DeepL (your key)'],
                ['libre', 'LibreTranslate (your server)'],
                ['mymemory', 'MyMemory (free, slower)'],
              ],
            },
            { key: 'deeplKey', type: 'text', secret: true, label: 'DeepL key', placeholder: 'xxxxxxxx-xxxx-…:fx' },
            { key: 'libreUrl', type: 'text', inputType: 'url', label: 'LibreTranslate address', placeholder: 'https://libretranslate.example.com', showIf: { key: 'translator', is: 'libre' } },
            { key: 'libreKey', type: 'text', secret: true, label: 'LibreTranslate key', placeholder: 'If your server needs one', showIf: { key: 'translator', is: 'libre' } },
          ],
        },
        {
          title: 'Dictionaries',
          items: [
            { key: 'dictWiktionary', type: 'toggle', label: 'Wiktionary definitions' },
            { key: 'dictJisho', type: 'toggle', label: 'Jisho', help: 'Japanese readings and JLPT level' },
            { key: 'slang', type: 'toggle', label: 'Slang and gaming words', help: 'What they mean in streams and chats, also when a line is translated' },
            { key: 'exTatoeba', type: 'toggle', label: 'Tatoeba example sentences' },
            { key: 'exGoogle', type: 'toggle', label: 'Google example phrases' },
            { key: 'externalLinks', type: 'toggle', label: 'Links to other dictionaries', help: 'Forvo, Reverso, Jisho, Naver…' },
          ],
        },
      ],
    },
    {
      id: 'lookup',
      title: 'Lookup card',
      icon: 'lookup',
      tint: '#34c759',
      sub: 'Pointing, pausing, sound',
      sections: [
        {
          title: 'Looking up words',
          items: [
            { key: 'hoverLookup', type: 'toggle', label: 'Open the dictionary when I point at a word', also: (v) => ({ lookupTrigger: v ? 'hover' : 'click' }) },
            { key: 'hoverLookupUnknownOnly', type: 'toggle', label: "Only for words I don't know yet", showIf: { key: 'hoverLookup', is: true }, sub: true },
            { key: 'pauseOnLookup', type: 'toggle', label: 'Pause the video while I look up a word' },
            { key: 'resumeAfterLookup', type: 'toggle', label: 'Play again when I close the card', showIf: { key: 'pauseOnLookup', is: true }, sub: true },
            { key: 'autoLookupOnPause', type: 'toggle', label: 'Look up the first unknown word when I pause' },
            { key: 'pauseOnHover', type: 'toggle', label: 'Pause while the pointer is on the subtitles' },
          ],
        },
        {
          title: 'Sound',
          items: [{ key: 'ttsOnLookup', type: 'toggle', label: 'Say the word when I look it up' }],
        },
      ],
    },
    {
      id: 'anki',
      title: 'Anki',
      icon: 'cards',
      tint: '#5a7bd8',
      sub: 'Connection, decks, cards',
      sections: [
        { items: [{ type: 'custom', id: 'ankiStatus', label: 'Anki connection', search: 'connect anki status waiting cards send queue' }] },
        {
          title: 'Connection and decks',
          note: 'Cards go to the deck of the language you learn. Subling creates a new deck with the first card.',
          items: [
            {
              key: 'ankiUse',
              type: 'select',
              label: 'Send cards to Anki',
              help: 'Cards are always kept in Subling (Cards). This decides whether they also go to Anki.',
              options: [
                ['auto', 'When Anki is set up'],
                ['on', 'Always (keep them until Anki opens)'],
                ['off', 'Never: Subling cards only'],
              ],
            },
            { key: 'ankiUrl', type: 'text', inputType: 'url', label: 'AnkiConnect address' },
            { key: 'ankiKey', type: 'text', secret: true, label: 'API key', help: 'Only if you set one in AnkiConnect' },
            { key: 'ankiDeck', type: 'text', label: 'Default deck', placeholder: 'Subling' },
            { key: 'ankiTags', type: 'text', label: 'Tags', placeholder: 'subling' },
          ],
        },
        {
          title: 'Card design',
          items: [
            { key: 'ankiWordCard', type: 'toggle', label: 'Also make a word card', help: 'Each note gets a second card: the word on the front, its meaning and the sentence on the back.' },
            { type: 'action', id: 'cardDesign', label: 'Note type, fields and card preview', help: 'On the settings page', ext: true },
          ],
        },
        {
          title: 'Card contents',
          items: [
            { key: 'ankiScreenshot', type: 'toggle', label: 'Screenshot of the video' },
            { key: 'ankiAudio', type: 'toggle', label: 'Audio of the line' },
            { key: 'cardsNoRewind', type: 'toggle', label: 'Take the line from what just played', help: 'The video does not go back to record it. Not on protected videos (Netflix, Disney+…).' },
            { key: 'ankiTabAudio', type: 'toggle', label: 'Record from the tab when the video is protected', help: 'Netflix, Disney+…' },
            { key: 'ankiWordAudio', type: 'toggle', label: 'Spoken word audio' },
            { key: 'ankiImageWidth', type: 'number', label: 'Screenshot width', min: 240, max: 1920, step: 10, unit: 'px' },
            { key: 'markLearningOnAdd', type: 'toggle', label: 'Mark the word Learning when I add a card' },
            { key: 'ankiAllowDuplicates', type: 'toggle', label: 'Allow duplicate cards' },
          ],
        },
        {
          title: 'Recording for Anki',
          note: 'A little extra keeps the first and last syllable from being cut off.',
          items: [
            { key: 'ankiAudioPadStart', type: 'number', label: 'Audio before the line', min: 0, max: 3, step: 0.05, unit: 's', fallback: 'ankiAudioPad' },
            { key: 'ankiAudioPadEnd', type: 'number', label: 'Audio after the line', min: 0, max: 3, step: 0.05, unit: 's', fallback: 'ankiAudioPad' },
          ],
        },
      ],
    },
    {
      id: 'web',
      title: 'Web pages',
      icon: 'globe',
      tint: '#0a84ff',
      sub: 'Lookups on any page',
      sections: [
        {
          title: 'Any web page',
          note: 'You can also select text, right-click, and choose “Look up with Subling” or “Add card”.',
          items: [
            { key: 'pageLookup', type: 'toggle', label: 'Look up words while holding a key' },
            {
              key: 'pageLookupKey',
              type: 'select',
              style: 'seg',
              label: 'Key',
              options: [
                ['Shift', 'Shift'],
                ['Alt', 'Alt / Option'],
                ['Control', 'Control'],
              ],
            },
            { key: 'chatLookup', type: 'toggle', label: 'Look up words in live chat', help: 'Click a word in Twitch, Kick or YouTube Live chat. Only messages in the language you’re learning.', search: 'twitch kick youtube chat message translate click' },
            { key: 'pageHighlight', type: 'toggle', label: 'Colour new and learning words in page text', help: 'Full mode only' },
          ],
        },
        {
          title: 'Reader',
          items: [{ type: 'action', id: 'reader', label: 'Open the Reader', help: 'Paste any text, or open an article by its address, and read it with your word colours.', ext: true }],
        },
        {
          title: 'Sites where Subling is off',
          items: [{ type: 'custom', id: 'disabledSites', label: 'Sites where Subling is off', search: 'disabled sites off blocked' }],
        },
      ],
    },
    {
      id: 'keys',
      title: 'Shortcuts',
      icon: 'keyboard',
      tint: '#8e8e93',
      sub: 'Keys on the video',
      sections: [
        {
          intro: 'Tap a key and press the new one; Shift, Alt and Ctrl combinations work. Backspace turns a shortcut off, Esc cancels.',
          title: 'Video',
          items: [
            { key: 'keyPrev', type: 'key', label: 'Previous line' },
            { key: 'keyReplay', type: 'key', label: 'Replay the line' },
            { key: 'keySlow', type: 'key', label: 'Replay the line slower' },
            { key: 'keyLoop', type: 'key', label: 'Loop the line', help: 'It plays again and again, with a pause to say it back, until you press the key again' },
            { key: 'keyDictate', type: 'key', label: 'Dictation', help: 'The line plays with its text hidden; type what you hear and Enter checks it word by word' },
            { key: 'keyShadow', type: 'key', label: 'Shadowing', help: 'The line plays, then you say it the same way; your take and the line play one after the other to compare' },
            { key: 'keyNext', type: 'key', label: 'Next line' },
            { key: 'keySeek', type: 'key', label: 'Forward 5 seconds', derivedNote: 'seek' },
            { key: 'keyPlayMode', type: 'key', label: 'Next play mode' },
          ],
        },
        {
          title: 'Subtitles',
          items: [
            { key: 'keySubs', type: 'key', label: 'Show or hide Subling subtitles' },
            { key: 'keyTarget', type: 'key', label: 'Show or hide the learning-language line', derivedNote: 'target' },
            { key: 'keyTranslation', type: 'key', label: 'Translation: show, blur, hide' },
            { key: 'keyTranscript', type: 'key', label: 'Subtitle browser' },
            { key: 'keyCopy', type: 'key', label: 'Copy the line' },
          ],
        },
        {
          title: 'Learning status',
          items: [
            { type: 'key', fixed: ['1', 'u'], label: 'New', help: 'On the open card, or the word under the pointer' },
            { type: 'key', fixed: ['2', 't'], label: 'Learning' },
            { type: 'key', fixed: ['3', 'k'], label: 'Known' },
            { type: 'key', fixed: ['4', 'i'], label: 'Ignored' },
            { key: 'keyNextUnknown', type: 'key', label: 'Look up the next unknown word' },
            { key: 'keyKnownLine', type: 'key', label: 'Mark the line’s new words Known' },
          ],
        },
        {
          title: 'Cards',
          items: [
            { key: 'keyAddLine', type: 'key', label: 'Make a card in one key', help: 'From the line on screen and the word you looked up last' },
            { key: 'keyCreator', type: 'key', label: 'Open the card editor' },
            { key: 'keyBookmark', type: 'key', label: 'Bookmark the line', help: 'Saved lines are in Bookmarks' },
          ],
        },
        {
          title: 'In the lookup card',
          items: [
            { type: 'key', fixed: ['Enter'], label: 'Add card' },
            { type: 'key', fixed: ['P'], label: 'Listen' },
            { type: 'key', fixed: ['ArrowRight', 'ArrowLeft'], label: 'Add the next word / remove the last word' },
            { type: 'key', fixed: ['Shift+ArrowLeft', 'Shift+ArrowRight'], label: 'Add / remove a word at the start' },
            { type: 'key', fixed: ['Escape'], label: 'Close' },
          ],
        },
        {
          title: 'Browser shortcuts',
          note: 'These work on any tab, also where a site uses Subling’s single keys for itself.',
          items: [
            { type: 'custom', id: 'commands', label: 'Browser shortcuts', search: 'browser commands chrome' },
            { type: 'action', id: 'browserShortcuts', label: 'Change browser shortcuts', ext: true },
            { type: 'action', id: 'keysReset', label: 'Reset all shortcuts', confirm: 'Tap again to reset every shortcut', danger: true },
          ],
        },
      ],
    },
    {
      id: 'look',
      title: 'Appearance',
      icon: 'appearance',
      tint: '#3a3a3c',
      sub: 'Theme, mode, word colours',
      sections: [
        {
          title: 'Subling',
          items: [
            {
              key: 'theme',
              type: 'select',
              style: 'seg',
              label: "Appearance of Subling's pages",
              options: [
                ['auto', 'Automatic'],
                ['light', 'Light'],
                ['dark', 'Dark'],
              ],
              apply: (v) => SL.applyPageTheme && SL.applyPageTheme(v),
            },
            {
              key: 'accent',
              type: 'select',
              style: 'seg',
              label: 'Accent colour',
              help: 'Buttons, links and highlights, on the video and on Subling’s pages.',
              options: [
                ['blue', 'Blue'],
                ['teal', 'Teal'],
                ['orange', 'Orange'],
                ['red', 'Red'],
                ['graphite', 'Graphite'],
              ],
              apply: (v) => SL.applyPageAccent && SL.applyPageAccent(v),
            },
            {
              key: 'renderMode',
              type: 'select',
              style: 'seg',
              label: 'Mode',
              help: 'Light translates only the line on screen, skips readings and leaves web pages uncoloured. Easier on slow computers.',
              options: [
                ['light', 'Light'],
                ['full', 'Full'],
              ],
            },
          ],
        },
        {
          title: 'Words in the subtitles',
          items: [
            { key: 'colorWords', type: 'toggle', label: 'Colour words by status' },
            {
              key: 'highlightStyle',
              type: 'select',
              label: 'Colour style',
              options: [
                ['underline', 'Underline'],
                ['text', 'Coloured text'],
                ['background', 'Background'],
              ],
            },
            { key: 'colorNew', type: 'color', label: 'New words' },
            { key: 'colorLearning', type: 'color', label: 'Learning words' },
            {
              key: 'wordGlosses',
              type: 'select',
              style: 'seg',
              label: 'Word translations',
              help: 'A short meaning under each word.',
              options: [
                ['none', 'Off'],
                ['unknown', 'Unknown words'],
                ['all', 'All'],
              ],
            },
            {
              key: 'glossPosition',
              type: 'select',
              style: 'seg',
              label: 'Put word translations',
              options: [
                ['below', 'Under the word'],
                ['above', 'Above'],
              ],
            },
            {
              key: 'genderColors',
              type: 'select',
              style: 'seg',
              label: 'Colour nouns by gender',
              help: 'Where the dictionary knows it (German, French, Spanish…).',
              options: [
                ['none', 'Off'],
                ['color', 'On'],
              ],
            },
            { key: 'showComprehension', type: 'toggle', label: 'Show how much of a video I understand' },
            {
              key: 'wordFamilies',
              type: 'toggle',
              label: 'Forms of a word share its status',
              help: 'Mark comer known and comes, comemos and comió are known too. A status set on one form changes that form only. Spanish, French, German, Italian, Portuguese, Russian and 13 more.',
              search: 'lemma base form word family inflection conjugation',
            },
          ],
        },
      ],
    },
    {
      id: 'sync',
      title: 'Sync',
      icon: 'sync',
      tint: '#30d158',
      sub: 'Between browsers and iPhone',
      sections: [{ items: [{ type: 'custom', id: 'sync', label: 'Sync with GitHub', search: 'sync github token gist iphone connect disconnect' }] }],
    },
    {
      id: 'backup',
      title: 'Backup & about',
      icon: 'archive',
      tint: '#8e8e93',
      sub: 'Backup file, reset, version',
      sections: [
        {
          title: 'Backup file',
          note: 'Everything stays in your browser. A backup file moves your settings, word lists, bookmarks and lookup history to another browser.',
          items: [
            { type: 'action', id: 'backupSave', label: 'Save backup' },
            { type: 'action', id: 'backupRestore', label: 'Restore backup', help: 'On the settings page', ext: true },
          ],
        },
        {
          title: 'Reset',
          note: 'Every setting goes back to its default. Word lists, bookmarks and history are kept.',
          items: [{ type: 'action', id: 'settingsReset', label: 'Reset settings', confirm: 'Tap again to reset all settings', danger: true }],
        },
        {
          title: 'About',
          items: [
            { type: 'custom', id: 'about', label: 'About Subling', search: 'version about license privacy source' },
            { type: 'action', id: 'guide', label: 'Guide', help: 'Getting started', ext: true },
            { type: 'action', id: 'feedback', label: 'Report a problem or suggest something', ext: true },
            { type: 'action', id: 'source', label: 'Source code', help: 'github.com/dynnx/subling · MIT License', ext: true },
            { type: 'action', id: 'fullSettings', label: 'Open the full settings page', help: 'Word import, Anki field mapping, card preview', ext: true },
          ],
        },
      ],
    },
  ];

  SL.SETTINGS_SCHEMA = SCHEMA;
  // Subtitles made from the sound need Chrome's offscreen page (offscreen/ears.js).
  if (!(g.chrome && g.chrome.offscreen)) for (const x of SL.SETTINGS_SCHEMA) x.sections = x.sections.filter((y) => !y.chromeOnly);
})(typeof globalThis !== 'undefined' ? globalThis : self);
