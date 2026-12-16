'use strict';

const defaults = {
  serverUrl: 'http://127.0.0.1:8000',
  series: 'default',
  chapter: '',
  auto: true,
  mode: 'pages',
  showSource: false
};

const el = (id) => document.getElementById(id);

function setStatus(node, text, kind) {
  node.textContent = text;
  node.className = `status${kind ? ` ${kind}` : ''}`;
}

async function send(message) {
  const response = await chrome.runtime.sendMessage(message);
  if (!response || response.ok === false) {
    const error = new Error((response && response.error) || 'request_failed');
    error.detail = (response && response.detail) || '';
    throw error;
  }
  return response;
}

async function loadSettings() {
  const response = await send({ type: 'settings:get' });
  return { ...defaults, ...response.settings };
}

function fill(settings) {
  el('serverUrl').value = settings.serverUrl;
  el('series').value = settings.series;
  el('chapter').value = settings.chapter;
  el('auto').checked = settings.auto !== false;
  el('showSource').checked = Boolean(settings.showSource);
  const mode = settings.mode === 'strip' ? 'strip' : 'pages';
  el(mode === 'strip' ? 'modeStrip' : 'modePages').checked = true;
  el('glossarySeries').textContent = settings.series || 'default';
}

async function ensurePermission(url) {
  let origin;
  try {
    origin = new URL(url).origin;
  } catch (error) {
    throw new Error('invalid_url');
  }
  if (/^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(origin)) return true;
  const granted = await chrome.permissions.contains({ origins: [`${origin}/*`] });
  if (granted) return true;
  const grantedNow = await chrome.permissions.request({ origins: [`${origin}/*`] });
  if (!grantedNow) throw new Error('permission_denied');
  return true;
}

async function save() {
  const status = el('saveStatus');
  try {
    const serverUrl = el('serverUrl').value.trim() || defaults.serverUrl;
    await ensurePermission(serverUrl);
    const settings = await send({
      type: 'settings:set',
      patch: {
        serverUrl,
        series: el('series').value.trim() || 'default',
        chapter: el('chapter').value.trim(),
        auto: el('auto').checked,
        mode: (el('modeStrip').checked ? 'strip' : 'pages'),
        showSource: el('showSource').checked
      }
    });
    fill({ ...defaults, ...settings.settings });
    setStatus(status, 'saved', 'ok');
    await loadTerms();
    notifyTabs();
  } catch (error) {
    const text =
      error.message === 'permission_denied'
        ? 'permission for that host was declined'
        : error.message === 'invalid_url'
          ? 'that is not a valid URL'
          : `not saved: ${error.message}`;
    setStatus(status, text, 'bad');
  }
}

async function notifyTabs() {
  const tabs = await chrome.tabs.query({});
  for (const tab of tabs) {
    if (typeof tab.id !== 'number') continue;
    chrome.tabs.sendMessage(tab.id, { type: 'settings:changed' }).catch(() => {});
  }
}

async function test() {
  const status = el('status');
  setStatus(status, 'checking…');
  try {
    const response = await send({ type: 'ping' });
    const data = response.data || {};
    setStatus(
      status,
      `ok — v${data.version || '?'} · engine ${data.engine || '?'} · post-edit ${data.post_edit ? 'on' : 'off'}`,
      'ok'
    );
  } catch (error) {
    setStatus(
      status,
      error.message === 'server_unreachable'
        ? 'unreachable — is the server running?'
        : `failed: ${error.message}`,
      'bad'
    );
  }
}

async function refine() {
  const status = el('refineStatus');
  const button = el('refine');
  button.disabled = true;
  setStatus(status, 'refining…');
  try {
    const response = await send({
      type: 'refine',
      series: (el('series').value || '').trim() || 'default',
      chapter: el('chapter').value.trim(),
      force: el('refineForce').checked
    });
    setStatus(
      status,
      response.candidates === 0
        ? 'nothing to refine — no drafts stored yet'
        : `updated ${response.updated} of ${response.candidates} lines`,
      'ok'
    );
    await loadTerms();
  } catch (error) {
    setStatus(
      status,
      error.message === 'http_404'
        ? 'post-edit is off — no LLM credentials on the server'
        : error.message === 'server_unreachable'
          ? 'unreachable — is the server running?'
          : `failed: ${error.message}`,
      'bad'
    );
  } finally {
    button.disabled = false;
  }
}

async function loadTerms() {
  const container = el('terms');
  const series = (el('series').value || '').trim() || 'default';
  el('glossarySeries').textContent = series;
  try {
    const response = await send({ type: 'terms:list', series });
    const terms = response.terms || [];
    if (terms.length === 0) {
      container.innerHTML = '<div class="empty">No terms yet for this series.</div>';
      return;
    }
    const rows = terms
      .map((term) => {
        const aliases = (term.aliases || []).join(', ');
        return `<tr>
          <td>${escapeHtml(term.source_term)}</td>
          <td>${escapeHtml(term.target_term)}</td>
          <td>${escapeHtml(term.pos || '')}</td>
          <td>${escapeHtml(aliases)}</td>
          <td><button class="link" data-delete="${term.id}" type="button">remove</button></td>
        </tr>`;
      })
      .join('');
    container.innerHTML = `<table>
      <thead><tr><th>Source</th><th>Translation</th><th>Kind</th><th>Aliases</th><th></th></tr></thead>
      <tbody>${rows}</tbody>
    </table>`;
    container.querySelectorAll('[data-delete]').forEach((button) => {
      button.addEventListener('click', async () => {
        await send({ type: 'terms:delete', id: Number(button.dataset.delete) }).catch(() => {});
        await loadTerms();
      });
    });
  } catch (error) {
    container.innerHTML = `<div class="empty">Could not load terms (${escapeHtml(error.message)}).</div>`;
  }
}

function escapeHtml(value) {
  return String(value ?? '').replace(/[&<>"']/g, (character) => {
    return {
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;'
    }[character];
  });
}

async function addTerm() {
  const status = el('termStatus');
  const source = el('termSource').value.trim();
  const target = el('termTarget').value.trim();
  if (!source || !target) {
    setStatus(status, 'source and translation are required', 'bad');
    return;
  }
  const aliases = el('termAliases')
    .value.split(',')
    .map((alias) => alias.trim())
    .filter(Boolean);
  try {
    await send({
      type: 'terms:add',
      term: {
        series_id: (el('series').value || '').trim() || 'default',
        source_term: source,
        target_term: target,
        pos: el('termPos').value,
        notes: '',
        aliases
      }
    });
    el('termSource').value = '';
    el('termTarget').value = '';
    el('termAliases').value = '';
    setStatus(status, 'added', 'ok');
    await loadTerms();
  } catch (error) {
    setStatus(status, `failed: ${error.message}`, 'bad');
  }
}

(async () => {
  fill(await loadSettings());
  el('save').addEventListener('click', save);
  el('test').addEventListener('click', test);
  el('refine').addEventListener('click', refine);
  el('addTerm').addEventListener('click', addTerm);
  el('series').addEventListener('change', loadTerms);
  await loadTerms();
})();
