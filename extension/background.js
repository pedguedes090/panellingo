importScripts('lib/sse.js');

const DEFAULT_SETTINGS = {
  serverUrl: 'http://127.0.0.1:8000',
  series: 'default',
  chapter: '',
  auto: true,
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
  registerMenus();
});

// ---------------------------------------------------------------- icon menu
// Right-clicking the toolbar icon: the scan mode as radio items, plus start,
// stop and settings. The icon click itself stays the one-click scan toggle.
const MENU = {
  root: 'pnl-root',
  pages: 'pnl-mode-pages',
  strip: 'pnl-mode-strip',
  start: 'pnl-start',
  stop: 'pnl-stop',
  options: 'pnl-options'
};

function registerMenus() {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: MENU.root, title: 'Panellingo', contexts: ['action'] });
    chrome.contextMenus.create({
      id: MENU.pages,
      parentId: MENU.root,
      title: 'Scan mode: page images',
      type: 'radio',
      checked: true,
      contexts: ['action']
    });
    chrome.contextMenus.create({
      id: MENU.strip,
      parentId: MENU.root,
      title: 'Scan mode: full-page strip',
      type: 'radio',
      checked: false,
      contexts: ['action']
    });
    chrome.contextMenus.create({ id: MENU.start, parentId: MENU.root, title: 'Scan now', contexts: ['action'] });
    chrome.contextMenus.create({ id: MENU.stop, parentId: MENU.root, title: 'Stop and clear', contexts: ['action'] });
    chrome.contextMenus.create({ id: MENU.options, parentId: MENU.root, title: 'Settings', contexts: ['action'] });
    syncMenuChecks();
  });
}

async function syncMenuChecks() {
  const { mode } = await getSettings();
  chrome.contextMenus.update(MENU.pages, { checked: mode !== 'strip' });
  chrome.contextMenus.update(MENU.strip, { checked: mode === 'strip' });
}

// A fresh tab may not have the content script yet; inject, then message it.
async function ensureContentScript(tabId) {
  try {
    await chrome.tabs.sendMessage(tabId, { type: 'ping:content' });
    return true;
  } catch (error) {
    try {
      await chrome.scripting.insertCSS({ target: { tabId }, files: [CONTENT_STYLE] });
      await chrome.scripting.executeScript({ target: { tabId }, files: CONTENT_FILES });
      return true;
    } catch (failure) {
      dbg('inject failed', failure);
      return false;
    }
  }
}

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (!tab || typeof tab.id !== 'number' || isBlockedUrl(tab.url)) return;
  switch (info.menuItemId) {
    case MENU.pages:
    case MENU.strip: {
      await setSettings({ mode: info.menuItemId === MENU.strip ? 'strip' : 'pages' });
      await syncMenuChecks();
      if (await ensureContentScript(tab.id)) {
        await chrome.tabs.sendMessage(tab.id, { type: 'settings:changed' }).catch(() => {});
        await chrome.tabs.sendMessage(tab.id, { type: 'scan:start' }).catch(() => {});
      }
      break;
    }
    case MENU.start:
      if (await ensureContentScript(tab.id)) {
        await chrome.tabs.sendMessage(tab.id, { type: 'scan:start' }).catch(() => {});
      }
      break;
    case MENU.stop:
      if (await ensureContentScript(tab.id)) {
        await chrome.tabs.sendMessage(tab.id, { type: 'scan:stop' }).catch(() => {});
      }
      break;
    case MENU.options:
      await chrome.runtime.openOptionsPage();
      break;
    default:
      break;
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
    case 'image:fetch':
      return fetchPageImage(message);
    case 'badge':
      await chrome.action.setBadgeText({ text: String(message.text || '').slice(0, 4) });
      return { ok: true };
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
    case 'refine':
      return refineSeries(message);
    case 'events:start':
      return startEvents();
    case 'events:stop':
      return stopEvents();
    case 'events:state':
      return { ok: true, running: Boolean(eventController), errors: eventState.errors };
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

// The chapter's page images live on the site's CDN without CORS headers, so
// the content script cannot read their bytes; the worker (holding the broad
// host permissions) fetches them and hands back base64 for the server.
async function fetchPageImage(message) {
  if (typeof message.url !== 'string' || !/^https?:\/\//i.test(message.url)) {
    return { ok: false, error: 'bad_request' };
  }
  try {
    const response = await fetch(message.url, { cache: 'force-cache' });
    if (!response.ok) return { ok: false, error: `http_${response.status}` };
    const bytes = new Uint8Array(await response.arrayBuffer());
    let binary = '';
    const chunk = 0x8000;
    for (let index = 0; index < bytes.length; index += chunk) {
      binary += String.fromCharCode.apply(null, bytes.subarray(index, index + chunk));
    }
    return { ok: true, base64: btoa(binary), contentType: response.headers.get('content-type') || '' };
  } catch (error) {
    dbg('image fetch', error);
    return { ok: false, error: 'image_fetch_failed', detail: String(error) };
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

async function refineSeries(message) {
  const settings = await getSettings();
  const series = (message.series || settings.series || 'default').trim() || 'default';
  const body = { series_id: series, force: Boolean(message.force) };
  const chapter = Number.parseInt(message.chapter === '' || message.chapter == null ? settings.chapter : message.chapter, 10);
  if (Number.isFinite(chapter)) body.chapter = chapter;
  const result = await request('/v1/refine', { method: 'POST', body: JSON.stringify(body) });
  if (!result.ok) return result;
  await broadcast({ type: 'refined', updated: result.data.updated, candidates: result.data.candidates });
  return { ok: true, updated: result.data.updated, candidates: result.data.candidates };
}

// ----------------------------------------------------------------- live sync
// A MV3 service worker has no EventSource, and a content script cannot open one
// cross-origin without CORS, so the worker keeps the stream and fans frames out
// to every tab through chrome.tabs.sendMessage.

const STREAM_RETRY_MS = 3000;
const STREAM_MAX_RETRY_MS = 60000;
const eventState = { errors: 0, lastEvent: null };
let eventController = null;

async function broadcast(payload) {
  const tabs = await chrome.tabs.query({}).catch(() => []);
  await Promise.all(
    tabs.map((tab) =>
      typeof tab.id === 'number'
        ? chrome.tabs.sendMessage(tab.id, payload).catch(() => undefined)
        : undefined
    )
  );
}

async function startEvents() {
  if (eventController) return { ok: true, running: true };
  const { serverUrl } = await getSettings();
  const controller = new AbortController();
  eventController = controller;
  runStream(serverUrl.replace(/\/+$/, ''), controller);
  return { ok: true, running: true };
}

function stopEvents() {
  if (eventController) {
    eventController.abort();
    eventController = null;
  }
  return { ok: true, running: false };
}

async function runStream(base, controller) {
  let backoff = STREAM_RETRY_MS;
  while (!controller.signal.aborted) {
    try {
      const response = await fetch(`${base}/v1/events`, {
        headers: { Accept: 'text/event-stream' },
        signal: controller.signal,
        cache: 'no-store'
      });
      if (!response.ok || !response.body) throw new Error(`http_${response.status}`);
      backoff = STREAM_RETRY_MS;
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      const parser = PanellingoSse.createParser((message) => onStreamEvent(message));
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        parser.feed(decoder.decode(value, { stream: true }));
      }
      parser.end();
    } catch (error) {
      if (controller.signal.aborted) break;
      eventState.errors += 1;
      dbg('stream ended', error);
    }
    if (controller.signal.aborted) break;
    await new Promise((resolve) => setTimeout(resolve, backoff));
    backoff = Math.min(backoff * 2, STREAM_MAX_RETRY_MS);
  }
  if (eventController === controller) eventController = null;
  await broadcast({ type: 'stream:state', running: false });
}

function onStreamEvent(message) {
  if (!message || message.event === 'ping') return;
  let payload;
  try {
    payload = JSON.parse(message.data || '{}');
  } catch (error) {
    dbg('bad event payload', message.data);
    return;
  }
  eventState.lastEvent = message.event;
  if (message.event === 'segment') {
    broadcast({
      type: 'segment:changed',
      segmentId: Number(payload.segment_id),
      translation: typeof payload.translation === 'string' ? payload.translation : '',
      version: Number(payload.version) || 1
    }).catch((error) => dbg('broadcast failed', error));
  }
}
