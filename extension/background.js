const DEBUG = false;
const API_ENDPOINT = 'http://localhost:8000/v1/translate';
const BLOCKED_PREFIXES = ['chrome://', 'edge://'];
const CONTENT_STYLE = 'content.css';
const CONTENT_FILES = [
  'content/api.js',
  'content/selection.js',
  'content/capture.js',
  'content/overlay.js',
  'content/main.js'
];

const dbg = (...args) => {
  if (DEBUG) console.log('[mtr]', ...args);
};

function isBlockedUrl(url) {
  if (typeof url !== 'string') return false;
  const lower = url.toLowerCase();
  return BLOCKED_PREFIXES.some((prefix) => lower.startsWith(prefix));
}

async function injectToggle(tabId) {
  await chrome.scripting.insertCSS({ target: { tabId }, files: [CONTENT_STYLE] });
  await chrome.scripting.executeScript({ target: { tabId }, files: CONTENT_FILES });
}

chrome.action.onClicked.addListener((tab) => {
  if (!tab || typeof tab.id !== 'number' || isBlockedUrl(tab.url)) return;
  injectToggle(tab.id).catch(dbg);
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message !== 'object') return false;
  if (message.type === 'capture') {
    captureVisible(sender)
      .then(sendResponse)
      .catch((error) => {
        dbg(error);
        sendResponse({ ok: false, error: 'capture_failed' });
      });
    return true;
  }
  if (message.type === 'translate') {
    translateImage(message)
      .then(sendResponse)
      .catch((error) => {
        dbg(error);
        sendResponse({ ok: false, error: 'request_failed' });
      });
    return true;
  }
  return false;
});

async function captureVisible(sender) {
  const tab = sender && sender.tab;
  if (!tab || typeof tab.windowId !== 'number') {
    return { ok: false, error: 'capture_failed' };
  }
  const dataUrl = await new Promise((resolve, reject) => {
    chrome.tabs.captureVisibleTab(tab.windowId, { format: 'png' }, (result) => {
      const error = chrome.runtime.lastError;
      if (error) reject(new Error(error.message));
      else resolve(result);
    });
  });
  return { ok: true, dataUrl };
}

async function translateImage(message) {
  if (typeof message.image !== 'string' || message.image.length === 0) {
    return { ok: false, error: 'bad_request' };
  }
  let response;
  try {
    response = await fetch(API_ENDPOINT, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ image: message.image })
    });
  } catch (error) {
    dbg(error);
    return { ok: false, error: 'request_failed' };
  }
  if (!response.ok) {
    return { ok: false, error: 'http_' + response.status };
  }
  let data;
  try {
    data = await response.json();
  } catch (error) {
    dbg(error);
    return { ok: false, error: 'bad_response' };
  }
  return {
    ok: true,
    source: typeof data.source === 'string' ? data.source : '',
    translation: typeof data.translation === 'string' ? data.translation : ''
  };
}
