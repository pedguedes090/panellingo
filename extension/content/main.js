'use strict';

(() => {
  if (window.__panellingo) {
    window.__panellingo.toggle();
    return;
  }

  const api = window.PanellingoApi;
  const capture = window.PanellingoCapture;
  const selection = window.PanellingoSelection;
  const render = window.PanellingoRender;

  const state = { settings: null, running: 0, generation: 0 };

  const ERROR_TEXT = {
    capture_failed: 'Could not capture the tab. Click the page once and try again.',
    decode_failed: 'Could not process the screenshot.',
    server_unreachable: 'Translation server unreachable. Is it running on port 8000?',
    bad_response: 'The server returned something unexpected.',
    bad_request: 'The request was rejected by the server.',
    extension_reloaded: 'Extension was reloaded. Reload this page and try again.',
    unknown_message: 'Internal message error.',
    internal_error: 'Internal error.',
    conflict: 'This line was edited elsewhere. Reload the page and translate again.'
  };

  function describe(error) {
    const code = error && error.message ? error.message : 'internal_error';
    if (ERROR_TEXT[code]) return ERROR_TEXT[code];
    if (code.startsWith('http_')) {
      const status = code.slice(5);
      const detail = error && error.detail ? ` — ${error.detail}` : '';
      return `Server error ${status}${detail}`;
    }
    return (error && error.detail) || 'Translation failed.';
  }

  async function loadSettings() {
    try {
      state.settings = await api.getSettings();
    } catch (error) {
      state.settings = { series: 'default', fidelity: false, showSource: false };
    }
    render.setFidelity(Boolean(state.settings.fidelity));
    render.setShowSource(Boolean(state.settings.showSource));
    render.setSeries(state.settings.series || 'default');
    return state.settings;
  }

  render.setHandlers({
    onEdit: async (id, translation, version) => {
      try {
        return await api.updateSegment(id, translation, version);
      } catch (error) {
        if (error.message === 'conflict') throw new Error('conflict');
        throw error;
      }
    },
    onSeries: async (series) => {
      state.settings = await api.setSettings({ series });
      render.setSeries(state.settings.series || 'default');
    },
    onOptions: async () => {
      try {
        await chrome.runtime.sendMessage({ type: 'options:open' });
      } catch (error) {
        /* options page is a nicety, never break the page over it */
      }
    }
  });

  async function onSelect(rect) {
    const anchor = { x: rect.x + rect.scrollX, y: rect.y + rect.scrollY, w: rect.w, h: rect.h };
    const generation = state.generation;
    const settings = state.settings || (await loadSettings());
    const pending = render.showPending(anchor);
    state.running += 1;
    try {
      const shot = await api.capture();
      const crop = await capture.crop(shot.dataUrl, rect);
      const result = await api.translate(crop.image, {
        series: settings.series || 'default',
        chapter: settings.chapter
      });
      if (generation !== state.generation) return; // cleared while we were waiting
      render.cancelPending(pending);
      render.show(anchor, result);
    } catch (error) {
      if (generation !== state.generation) return;
      render.cancelPending(pending);
      render.showError(anchor, describe(error));
    } finally {
      state.running -= 1;
    }
  }

  function clearAll() {
    state.generation += 1;
    render.clear();
  }

  function arm() {
    selection.begin({ onSelect, onCancel: () => {} });
  }

  function toggle() {
    if (selection.isActive()) {
      selection.end('cancel');
      return;
    }
    arm();
  }

  document.addEventListener(
    'keydown',
    (event) => {
      if (event.key !== 'Escape') return;
      if (selection.isActive()) return; // the marquee owns this one
      if (render.count() === 0 && !document.querySelector('.pg-toolbar')) return;
      clearAll();
    },
    true
  );

  window.addEventListener('resize', () => render.restyle());

  window.__panellingo = { toggle, arm, clear: clearAll, state };

  loadSettings().then(() => {
    if (!render.count()) arm();
  });

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message && message.type === 'settings:changed') {
      loadSettings().then(() => sendResponse({ ok: true }));
      return true;
    }
    return false;
  });
})();
