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

  const state = { settings: null, running: 0, generation: 0, streaming: false };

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

  // The worker holds the /v1/events stream (a content script cannot read it
  // cross-origin) and relays each edited segment back here.
  async function ensureStream() {
    if (state.streaming) return;
    state.streaming = true;
    try {
      await api.startEvents();
    } catch (error) {
      state.streaming = false;
    }
  }

  function stopStream() {
    if (!state.streaming) return;
    state.streaming = false;
    api.stopEvents().catch(() => {});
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
    onRefine: async () => {
      const settings = state.settings || (await loadSettings());
      try {
        render.flash('refining…');
        const result = await api.refine({ series: settings.series || 'default' });
        await ensureStream();
        render.flash(
          result.candidates === 0
            ? 'nothing to refine'
            : `refined ${result.updated}/${result.candidates}`
        );
      } catch (error) {
        render.flash(describe(error));
      }
    },
    onOptions: async () => {
      try {
        await chrome.runtime.sendMessage({ type: 'options:open' });
      } catch (error) {
        /* options page is a nicety, never break the page over it */
      }
    }
  });

  // One scan of a viewport-sized rect: capture, translate, paint. Silent
  // scans (session follow-up bands) skip the pending veil - the raw art
  // shows for a moment, then the translation lands; reading never blocks.
  async function scanViewport(rect, { silent = false } = {}) {
    const anchor = { x: rect.x + rect.scrollX, y: rect.y + rect.scrollY, w: rect.w, h: rect.h };
    const generation = state.generation;
    const settings = state.settings || (await loadSettings());
    const pending = silent ? null : render.showPending(anchor);
    state.running += 1;
    try {
      const shot = await api.capture();
      const crop = await capture.crop(shot.dataUrl, rect);
      const result = await api.translate(crop.image, {
        series: settings.series || 'default',
        chapter: settings.chapter
      });
      if (generation !== state.generation) return; // cleared while we were waiting
      if (pending) render.cancelPending(pending);
      render.show(anchor, result);
      ensureStream();
    } catch (error) {
      if (generation !== state.generation) return;
      if (pending) render.cancelPending(pending);
      if (render.count() === 0 && !silent) {
        render.showError(anchor, describe(error));
        return;
      }
      throw error; // the caller decides how a follow-up band failure reads
    } finally {
      state.running -= 1;
    }
  }

  async function onSelect(rect) {
    try {
      await scanViewport(rect);
    } catch (error) {
      /* first-scan failures already show an error box; the rest retry */
    }
  }

  function clearAll() {
    stopSession();
    render.clear();
    stopStream();
  }

  // Session mode (the Lens flow): one click - or the page load - starts it,
  // and from then on every band of the long strip is translated as the
  // reader reaches it. No second click per screen. Bands anchor in page
  // coordinates, so scrolling back re-shows what was already translated,
  // and a line that repeats across scans comes out of the memory instantly.
  const session = { active: false, timer: 0, retry: 0, bands: [], inflight: new Set() };

  function addBand(top, bottom) {
    session.bands.push([top, bottom]);
    session.bands.sort((a, b) => a[0] - b[0]);
    const merged = [];
    for (const band of session.bands) {
      const last = merged[merged.length - 1];
      if (last && band[0] <= last[1] + 4) last[1] = Math.max(last[1], band[1]);
      else merged.push([band[0], band[1]]);
    }
    session.bands = merged;
  }

  function coveredRatio(top, bottom) {
    let covered = 0;
    for (const [a, b] of session.bands) {
      const low = Math.max(a, top);
      const high = Math.min(b, bottom);
      if (high > low) covered += high - low;
    }
    return covered / Math.max(1, bottom - top);
  }

  async function sessionScan() {
    if (!session.active || document.hidden) return;
    const scrollY = window.scrollY;
    const bottom = scrollY + window.innerHeight;
    const key = String(Math.round(scrollY / 4));
    // Mostly-scanned viewports are left alone: re-entering a translated
    // stretch never re-fires, and neither does a wheel step inside one.
    if (coveredRatio(scrollY, bottom) >= 0.85 || session.inflight.has(key)) return;
    session.inflight.add(key);
    try {
      await scanViewport(
        {
          x: 0,
          y: 0,
          w: window.innerWidth,
          h: window.innerHeight,
          scrollX: window.scrollX,
          scrollY
        },
        { silent: session.bands.length > 0 }
      );
      addBand(scrollY, bottom);
    } catch (error) {
      // The band stayed unbooked: the next scroll stop or the retry timer
      // sweeps it again.
      clearTimeout(session.retry);
      session.retry = setTimeout(sessionScan, 3000);
    } finally {
      session.inflight.delete(key);
    }
  }

  function sessionSchedule() {
    if (!session.active) return;
    clearTimeout(session.timer);
    session.timer = setTimeout(sessionScan, 450);
  }

  function startSession() {
    state.generation += 1;
    session.active = true;
    window.addEventListener('scroll', sessionSchedule, { passive: true });
    render.clear();
    sessionScan();
  }

  function stopSession() {
    state.generation += 1;
    session.active = false;
    clearTimeout(session.timer);
    clearTimeout(session.retry);
    session.inflight.clear();
    session.bands = [];
    window.removeEventListener('scroll', sessionSchedule);
  }

  function arm() {
    selection.begin({ onSelect, onCancel: () => {} });
  }

  // Image mode: the chapter's own <img> elements are the unit of work. Each
  // one is fetched through the worker (page CORS does not bind it) and
  // translated WHOLE - native resolution, from its top to its bottom - then
  // its overlay picture is stamped exactly over the element. Small images
  // (icons, avatars) are skipped, and a chapter renders page by page while
  // the reader keeps scrolling: no marquee, no dimming, no viewport chunks.
  const MIN_IMAGE_W = 260;
  const MIN_IMAGE_H = 200;
  const MAX_IMAGES = 60;

  function collectImages() {
    const found = [];
    for (const image of document.images) {
      if (!image.complete || !image.naturalWidth) continue;
      const rect = image.getBoundingClientRect();
      if (rect.width < MIN_IMAGE_W || rect.height < MIN_IMAGE_H) continue;
      const src = image.currentSrc || image.src;
      if (!src || !/^https?:/i.test(src)) continue;
      found.push({ element: image, src, top: rect.top + window.scrollY });
    }
    found.sort((a, b) => a.top - b.top);
    return found.slice(0, MAX_IMAGES);
  }

  async function scanImages() {
    const settings = state.settings || (await loadSettings());
    const images = collectImages();
    if (images.length === 0) return false;
    const generation = state.generation;
    state.scanning = true;
    let done = 0;
    try {
      for (const entry of images) {
        if (generation !== state.generation) return true;
        render.flash(`page ${done + 1}/${images.length}`);
        try {
          const fetched = await api.fetchImage(entry.src);
          if (generation !== state.generation) return true;
          if (!fetched.base64) throw new Error('image_fetch_failed');
          const result = await api.translate(fetched.base64, {
            series: settings.series || 'default',
            chapter: settings.chapter
          });
          if (generation !== state.generation) return true;
          // Re-measure at paint time: images above may have loaded and
          // shifted the layout since the scan started.
          const rect = entry.element.getBoundingClientRect();
          if (rect.width > 0 && rect.height > 0) {
            render.show(
              {
                x: rect.left + window.scrollX,
                y: rect.top + window.scrollY,
                w: rect.width,
                h: rect.height
              },
              result
            );
            ensureStream();
          }
        } catch (error) {
          if (generation !== state.generation) return true;
          // one failed page must not stop the chapter; its retry is a re-click
        }
        done += 1;
      }
      render.flash(`${done}/${images.length} pages`);
      return true;
    } finally {
      state.scanning = false;
    }
  }

  async function beginAuto() {
    state.generation += 1;
    render.clear();
    if (await scanImages()) return;
    startSession(); // no big images on the page: follow the viewport instead
  }

  // Auto mode (default): the icon or the page load translates every big
  // image of the chapter top to bottom, then keeps following the viewport
  // only when there are no images to hold on to. Manual mode (auto: false)
  // keeps the marquee. The icon or Escape ends it.
  async function toggle() {
    if (selection.isActive()) {
      selection.end('cancel');
      return;
    }
    if (session.active || state.scanning) {
      clearAll();
      return;
    }
    const settings = state.settings || (await loadSettings());
    if (settings.auto === false) {
      arm();
      return;
    }
    await beginAuto();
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

  // A page load translates the chapter the same way a click would; a tab
  // opened in the background waits until it is actually seen. Manual mode
  // keeps the marquee on load, as before.
  loadSettings().then(() => {
    if (render.count() || session.active || state.running > 0) return;
    if ((state.settings || {}).auto === false) {
      arm();
      return;
    }
    beginAuto();
  });

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && session.active) sessionSchedule();
  });

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (!message || typeof message.type !== 'string') return false;
    if (message.type === 'settings:changed') {
      loadSettings().then(() => sendResponse({ ok: true }));
      return true;
    }
    if (message.type === 'segment:changed') {
      render.applyRemote(message.segmentId, message.translation, message.version);
      sendResponse({ ok: true });
      return false;
    }
    if (message.type === 'stream:state') {
      state.streaming = Boolean(message.running);
      sendResponse({ ok: true });
      return false;
    }
    if (message.type === 'refined') {
      sendResponse({ ok: true });
      return false;
    }
    return false;
  });
})();
