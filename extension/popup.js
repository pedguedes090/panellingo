'use strict';

// The icon's control panel: server state, the scan mode, quick toggles, and
// the one button that starts the chapter. Everything talks to the tab the
// same way the icon menu does - message first, inject when nobody answers.

const el = (id) => document.getElementById(id);
const CONTENT_STYLE = 'content.css';
const CONTENT_FILES = [
  'content/api.js',
  'content/selection.js',
  'content/capture.js',
  'content/render.js',
  'content/main.js'
];

function send(message) {
  return chrome.runtime.sendMessage(message).then((response) => {
    if (!response || response.ok === false) {
      throw new Error(response && response.error ? response.error : 'request_failed');
    }
    return response;
  });
}

async function activeTab() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  return tab;
}

async function ensureInjected(tabId) {
  try {
    await chrome.tabs.sendMessage(tabId, { type: 'ping:content' });
    return true;
  } catch (error) {
    try {
      await chrome.scripting.insertCSS({ target: { tabId }, files: [CONTENT_STYLE] });
      await chrome.scripting.executeScript({ target: { tabId }, files: CONTENT_FILES });
      return true;
    } catch (failure) {
      return false;
    }
  }
}

function setServerState(state, text) {
  const server = el('server');
  server.className = `server ${state}`;
  el('serverText').textContent = text;
}

function setMode(mode) {
  const active = mode === 'strip' ? 'strip' : 'pages';
  for (const button of document.querySelectorAll('.mode')) {
    button.dataset.active = button.dataset.mode === active ? '1' : '0';
  }
}

async function refresh() {
  try {
    const settings = (await send({ type: 'settings:get' })).settings;
    setMode(settings.mode);
    el('auto').checked = settings.auto !== false;
    el('showSource').checked = Boolean(settings.showSource);
    el('series').value = settings.series || 'default';
    el('chapter').value = settings.chapter || '';
  } catch (error) {
    setServerState('down', 'không đọc được cấu hình');
  }
  const started = performance.now();
  try {
    await send({ type: 'ping' });
    setServerState('ok', `đang chạy · ${Math.round(performance.now() - started)}ms`);
  } catch (error) {
    setServerState('down', 'không phản hồi — kiểm tra server');
  }
}

async function withTab(run) {
  const tab = await activeTab();
  if (!tab || typeof tab.id !== 'number') return false;
  if (!(await ensureInjected(tab.id))) return false;
  try {
    await run(tab.id);
    return true;
  } catch (error) {
    return false;
  }
}

el('scan').addEventListener('click', async () => {
  const ok = await withTab((tabId) => send({ type: 'scan:start' }).then(() => undefined));
  el('hint').hidden = !ok;
  if (ok) setTimeout(() => window.close(), 900);
});

el('stop').addEventListener('click', async () => {
  await withTab((tabId) => send({ type: 'scan:stop' }).then(() => undefined));
  el('hint').hidden = true;
});

for (const button of document.querySelectorAll('.mode')) {
  button.addEventListener('click', async () => {
    const mode = button.dataset.mode;
    await send({ type: 'settings:set', patch: { mode } });
    setMode(mode);
    await withTab((tabId) =>
      send({ type: 'scan:start' }).then(() => undefined)
    );
    el('hint').hidden = false;
  });
}

el('auto').addEventListener('change', (event) => {
  send({ type: 'settings:set', patch: { auto: event.target.checked } }).then(() => undefined);
});

el('showSource').addEventListener('change', (event) => {
  send({ type: 'settings:set', patch: { showSource: event.target.checked } }).then(() => undefined);
});

el('series').addEventListener('change', (event) => {
  const value = event.target.value.trim() || 'default';
  event.target.value = value;
  send({ type: 'settings:set', patch: { series: value } }).then(() => undefined);
});

el('chapter').addEventListener('change', (event) => {
  send({ type: 'settings:set', patch: { chapter: event.target.value.trim() } }).then(() => undefined);
});

el('openOptions').addEventListener('click', () => {
  chrome.runtime.openOptionsPage();
});

refresh();
