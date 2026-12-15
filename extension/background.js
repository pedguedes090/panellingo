const DEFAULT_SETTINGS = {
  serverUrl: 'http://127.0.0.1:8000',
  series: 'default',
  chapter: '',
  fidelity: false,
  showSource: false
};

const BLOCKED_PREFIXES = [
  'chrome://',
  'edge://',
  'about:',
  'devtools://',
  'chrome-extension://',
  'edge-extension://',
  'view-source:',
  'https://chromewebstore.google.com',
  'https://chrome.google.com/webstore'
];

const CONTENT_STYLE = 'content.css';
const CONTENT_FILES = [
  'content/api.js',
  'content/selection.js',
  'content/capture.js',
  'content/render.js',
  'content/main.js'
];

const DEBUG = false;
const dbg = (...args) => {
  if (DEBUG) console.log('[panellingo]', ...args);
};

function isBlockedUrl(url) {
  if (typeof url !== 'string') return true;
  const lower = url.toLowerCase();
  return BLOCKED_PREFIXES.some((prefix) => lower.startsWith(prefix));
}

async function getSettings() {
  const stored = await chrome.storage.local.get('settings');
  return { ...DEFAULT_SETTINGS, ...(stored.settings || {}) };
}

async function setSettings(patch) {
  const next = { ...(await getSettings()), ...patch };
  await chrome.storage.local.set({ settings: next });
  return next;
}

async function flashBadge(text) {
  try {
    await chrome.action.setBadgeText({ text });
    await chrome.action.setBadgeBackgroundColor({ color: '#b3261e' });
    setTimeout(() => chrome.action.setBadgeText({ text: '' }), 2500);
  } catch (error) {
    dbg('badge failed', error);
  }
}

chrome.action.onClicked.addListener(async (tab) => {
  if (!tab || typeof tab.id !== 'number' || isBlockedUrl(tab.url)) {
    flashBadge('n/a');
    return;
  }
  try {
    await chrome.scripting.insertCSS({ target: { tabId: tab.id }, files: [CONTENT_STYLE] });
    await chrome.scripting.executeScript({ target: { tabId: tab.id }, files: CONTENT_FILES });
  } catch (error) {
    dbg('inject failed', error);
    flashBadge('err');
  }
});

chrome.runtime.onInstalled.addListener(async (details) => {
  if (details.reason === 'install') {
    await chrome.storage.local.set({ settings: DEFAULT_SETTINGS });
  }
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message !== 'object' || typeof message.type !== 'string') return false;
  handle(message, sender)
    .then(sendResponse)
    .catch((error) => {
      dbg('handler failed', error);
      sendResponse({ ok: false, error: 'internal_error', detail: String(error) });
    });
  return true;
});

async function handle(message, sender) {
  switch (message.type) {
    case 'capture':
      return captureVisible(sender);
    case 'translate':
      return translate(message);
    case 'segment:update':
      return updateSegment(message);
    case 'settings:get':
      return { ok: true, settings: await getSettings() };
    case 'settings:set':
      return { ok: true, settings: await setSettings(message.patch || {}) };
    case 'terms:list':
      return listTerms(message.series);
    case 'terms:add':
      return addTerm(message.term);
    case 'terms:delete':
      return deleteTerm(message.id);
    case 'ping':
      return ping();
    case 'options:open':
      await chrome.runtime.openOptionsPage();
      return { ok: true };
    default:
      return { ok: false, error: 'unknown_message' };
  }
}

async function request(path, options = {}) {
  const { serverUrl } = await getSettings();
  const headers = { 'Content-Type': 'application/json', ...(options.headers || {}) };
  let response;
  try {
    response = await fetch(`${serverUrl.replace(/\/+$/, '')}${path}`, { ...options, headers });
  } catch (error) {
    dbg('network', error);
    return { ok: false, error: 'server_unreachable', detail: String(error) };
  }
  if (response.status === 409) return { ok: false, error: 'conflict' };
  if (!response.ok) {
    let detail = '';
    try {
      detail = (await response.json()).detail || '';
    } catch (error) {
      detail = '';
    }
    return { ok: false, error: `http_${response.status}`, detail };
  }
  try {
    return { ok: true, data: await response.json() };
  } catch (error) {
    return { ok: false, error: 'bad_response' };
  }
}

async function captureVisible(sender) {
  const tab = sender && sender.tab;
  if (!tab || typeof tab.windowId !== 'number') return { ok: false, error: 'capture_failed' };
  try {
    const dataUrl = await chrome.tabs.captureVisibleTab(tab.windowId, { format: 'png' });
    if (typeof dataUrl !== 'string' || !dataUrl.startsWith('data:')) {
      return { ok: false, error: 'capture_failed' };
    }
    return { ok: true, dataUrl };
  } catch (error) {
    dbg('capture', error);
    return { ok: false, error: 'capture_failed' };
  }
}

async function translate(message) {
  if (typeof message.image !== 'string' || message.image.length === 0) {
    return { ok: false, error: 'bad_request' };
  }
  const settings = await getSettings();
  const body = {
    image: message.image,
    series_id: message.series || settings.series || 'default'
  };
  const chapter = message.chapter === '' || message.chapter == null ? settings.chapter : message.chapter;
  const parsed = Number.parseInt(chapter, 10);
  if (Number.isFinite(parsed)) body.chapter = parsed;
  if (Number.isFinite(message.page)) body.page = message.page;
  return request('/v1/translate', { method: 'POST', body: JSON.stringify(body) });
}

async function updateSegment(message) {
  if (!Number.isFinite(message.id)) return { ok: false, error: 'bad_request' };
  return request(`/v1/segments/${message.id}`, {
    method: 'PATCH',
    body: JSON.stringify({
      translation: String(message.translation ?? ''),
      version: Number(message.version) || 1,
      edited_by: 'extension'
    })
  });
}

async function listTerms(series) {
  const query = series ? `?series_id=${encodeURIComponent(series)}` : '';
  const result = await request(`/v1/terms${query}`, { method: 'GET' });
  return result.ok ? { ok: true, terms: result.data.terms || [] } : result;
}

async function addTerm(term) {
  if (!term || !term.source_term || !term.target_term) return { ok: false, error: 'bad_request' };
  return request('/v1/terms', { method: 'POST', body: JSON.stringify(term) });
}

async function deleteTerm(id) {
  if (!Number.isFinite(id)) return { ok: false, error: 'bad_request' };
  return request(`/v1/terms/${id}`, { method: 'DELETE' });
}

async function ping() {
  return request('/v1/ping', { method: 'GET' });
}
