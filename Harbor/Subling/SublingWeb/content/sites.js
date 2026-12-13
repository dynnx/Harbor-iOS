/* Subling — per-site knowledge: where the native subtitles live (to hide them, or to read
 * them when no subtitle file can be captured) and site-specific behaviour.
 * Everything not listed here still works through network capture and <track> elements.
 */
(function (g) {
  const SL = (g.SL = g.SL || {});

  // Broad class-match fallbacks must never catch the player's CC button or subtitle menus.
  // (No [role=dialog] ancestor check: some players live inside a modal dialog.)
  const CTRL = 'button,[role="button"],[role="menu"],[role="menuitem"],[role="listbox"],[class*="button" i],[class*="btn" i],[class*="menu" i],[class*="setting" i],[class*="toggle" i]';
  const cap = (sel) => `${sel}:not(${CTRL},[role="dialog"]):not(:is(${CTRL}) *)`;

  const SITES = [
    {
      id: 'youtube',
      name: 'YouTube',
      host: /(^|\.)youtube(-nocookie)?\.com$/,
      hide: ['.ytp-caption-window-container', '.caption-window'],
      dom: ['.ytp-caption-segment'],
    },
    {
      id: 'netflix',
      name: 'Netflix',
      host: /(^|\.)netflix\.com$/,
      hide: ['.player-timedtext'],
      dom: ['.player-timedtext-text-container'],
      // The site's own buttons in the top corners of the picture: the bar keeps clear of them.
      top: ['[data-uia="control-nav-back"]', '.watch-video--back-container', '[data-uia="control-flag"]', '.watch-video--flag-container'],
      // The site's own controls along the bottom (timeline, buttons, episode title): the line
      // moves up above them while they show (player.js siteControls).
      bottom: ['.watch-video--bottom-controls-container', '[data-uia="controls-standard"] [data-uia="timeline"]', '[data-uia="timeline-bar"]', '[data-uia="video-title"]', '.PlayerControlsNeo__bottom-controls'],
      pageSeek: true,
    },
    {
      id: 'hulu',
      name: 'Hulu',
      host: /(^|\.)hulu\.(com|jp)$/,
      hide: ['.ClosedCaption', '.CaptionBox', cap('[class*="ClosedCaption"]'), '.caption-text-box'],
      dom: ['.CaptionBox', '.ClosedCaption__outband', '.caption-text-box'],
    },
    {
      id: 'disney',
      name: 'Disney+',
      host: /(^|\.)(disneyplus|starplus|hotstar)\.com$/,
      hide: ['.dss-subtitle-renderer-wrapper', '.dss-hls-subtitle-overlay', '.TimedTextOverlay', cap('[class*="subtitle-renderer"]')],
      dom: ['.dss-subtitle-renderer-cue', '.dss-subtitle-renderer-line', '.TimedTextOverlay'],
    },
    {
      id: 'prime',
      name: 'Prime Video',
      host: /(^|\.)(primevideo\.com|amazon\.(com|co\.uk|de|co\.jp|fr|it|es|ca|com\.br|com\.mx|in|com\.au|nl|pl|se))$/,
      hide: ['.atvwebplayersdk-captions-overlay', '.persistentPanel'],
      dom: ['.atvwebplayersdk-captions-text'],
    },
    {
      id: 'max',
      name: 'Max',
      host: /(^|\.)(max|hbomax|hbo)\.com$/,
      hide: ['[data-testid="CueBoxContainer"]', cap('[class*="CaptionWindow"]'), cap('[class*="TextCueContainer"]')],
      dom: ['[data-testid="CueBoxRowTextCue"]', '[data-testid="CueBoxContainer"]'],
    },
    {
      id: 'crunchyroll',
      name: 'Crunchyroll',
      host: /(^|\.)crunchyroll\.com$/,
      hide: ['canvas.libassjs-canvas', '#velocity-canvas', 'canvas[class*="subtitles"]'],
      dom: [],
    },
    {
      id: 'appletv',
      name: 'Apple TV+',
      host: /(^|\.)tv\.apple\.com$/,
      hide: ['.subtitles', cap('[class*="subtitle"]')],
      dom: ['.subtitles .text-track-cue', '.subtitles'],
    },
    {
      id: 'paramount',
      name: 'Paramount+',
      host: /(^|\.)paramountplus\.com$/,
      hide: ['.subtitles-overlay', cap('[class*="captions"]')],
      dom: ['.subtitles-overlay'],
    },
    {
      id: 'peacock',
      name: 'Peacock',
      host: /(^|\.)peacocktv\.com$/,
      hide: ['.video-player__subtitles', cap('[class*="subtitles"]')],
      dom: ['.video-player__subtitles'],
    },
    {
      id: 'viki',
      name: 'Viki',
      host: /(^|\.)viki\.com$/,
      hide: ['.vjs-text-track-display'],
      dom: ['.vjs-text-track-display'],
    },
    {
      id: 'bilibili',
      name: 'Bilibili',
      host: /(^|\.)bilibili\.(com|tv)$/,
      hide: ['.bpx-player-subtitle-panel-wrap', '.bili-subtitle-x-subtitle-panel-major-group'],
      dom: ['.bpx-player-subtitle-panel-text', '.bili-subtitle-x-subtitle-panel-text'],
    },
    {
      id: 'tubi',
      name: 'Tubi',
      host: /(^|\.)tubitv\.com$/,
      hide: [],
      dom: [],
    },
    {
      id: 'vimeo',
      name: 'Vimeo',
      host: /(^|\.)vimeo\.com$/,
      hide: ['.vp-captions', cap('[class*="CaptionsRenderer"]')],
      dom: ['.vp-captions', cap('[class*="CaptionsRenderer"]')],
    },
    {
      id: 'ted',
      name: 'TED',
      host: /(^|\.)ted\.com$/,
      hide: [],
      dom: [],
    },
    {
      id: 'udemy',
      name: 'Udemy',
      host: /(^|\.)udemy\.com$/,
      hide: ['[data-purpose="captions-cue-text"]', cap('[class*="captions-display--captions-container"]')],
      dom: ['[data-purpose="captions-cue-text"]'],
    },
    {
      id: 'coursera',
      name: 'Coursera',
      host: /(^|\.)coursera\.org$/,
      hide: [],
      dom: [],
    },
    {
      id: 'twitch',
      name: 'Twitch',
      host: /(^|\.)twitch\.tv$/,
      hide: ['[data-a-target="player-captions-container"]'],
      dom: ['[data-a-target="player-captions-container"]'],
    },
    {
      id: 'dailymotion',
      name: 'Dailymotion',
      host: /(^|\.)dailymotion\.com$/,
      hide: ['.subtitles_wrapper', cap('[class*="Subtitles"]')],
      dom: ['.subtitles_wrapper'],
    },
    {
      id: 'tver',
      name: 'TVer',
      host: /(^|\.)tver\.jp$/,
      hide: ['.vjs-text-track-display'],
      dom: ['.vjs-text-track-display'],
    },
    {
      id: 'abema',
      name: 'ABEMA',
      host: /(^|\.)abema\.tv$/,
      hide: ['.com-vod-VODSubtitle', cap('[class*="Subtitle"]')],
      dom: ['.com-vod-VODSubtitle', cap('[class*="Subtitle"]')],
    },
    {
      id: 'rtve',
      name: 'RTVE',
      host: /(^|\.)rtve\.es$/,
      hide: ['.vjs-text-track-display'],
      dom: ['.vjs-text-track-display'],
    },
    {
      id: 'arte',
      name: 'ARTE',
      host: /(^|\.)arte\.tv$/,
      hide: [],
      dom: [],
    },
  ];

  const GENERIC = {
    id: 'generic',
    name: 'This site',
    host: /.*/,
    hide: ['.vjs-text-track-display', '.jw-captions', '.plyr__captions', '.shaka-text-container', '.bmpui-ui-subtitle-overlay', '.fp-captions', '.mejs__captions-layer'],
    dom: ['.vjs-text-track-display', '.jw-captions', '.plyr__captions', '.shaka-text-container', '.bmpui-ui-subtitle-overlay'],
  };

  function detect(hostname) {
    const h = hostname || location.hostname;
    return SITES.find((s) => s.host.test(h)) || GENERIC;
  }

  SL.sites = { SITES, GENERIC, detect };
})(typeof globalThis !== 'undefined' ? globalThis : self);
