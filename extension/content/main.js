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

  const state = { settings: null, running: 0, generation: 0, streaming: false, scanning: false, scannedSrcs: new Set(), imageCache: new Map() };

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
    render.setMode(state.settings.mode === 'strip' ? 'strip' : 'pages');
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
    },
    onMode: async (next) => {
      state.settings = await api.setSettings({ mode: next });
      render.setMode((state.settings || {}).mode === 'strip' ? 'strip' : 'pages');
      await beginAuto();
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
    // Full-strip mode covered the page top to bottom in one pass; nothing
    // re-fires while reading it.
    if ((state.settings || {}).mode === 'strip') return;
    // Newly loaded chapter pages come first: they are whole images and join
    // the seam context of their neighbours. While a scan is already running
    // the scroll events just wait for its next stop.
    if (state.scanning) return;
    const pendingImages = collectImages().filter((entry) => !state.scannedSrcs.has(entry.src));
    if (pendingImages.length > 0) {
      try {
        await scanImages(collectImages());
      } catch (error) {
        clearTimeout(session.retry);
        session.retry = setTimeout(sessionScan, 3000);
      }
      return;
    }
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

  function armSession() {
    session.active = true;
    window.addEventListener('scroll', sessionSchedule, { passive: true });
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
  // one is fetched through the worker (page CORS does not bind it) and sent
  // WHOLE - native resolution, from its top to its bottom - together with a
  // slice of the pages above and below: the reader cuts the strip into
  // pages, and a speech bubble sliced in half by a cut is only whole again
  // inside that context. The context is sized so the stitched image stays
  // inside the Lens budget (1600 px) and is never downscaled. The returned
  // overlay picture is sliced back per page and stamped over the element;
  // hulls and lines that straddle a cut land at the same pixel positions in
  // both neighbours' bands, so the page boundaries disappear completely.
  // Small images (icons, avatars) are skipped; pages land one by one while
  // the reader scrolls, and lazy-loaded ones follow through the session.
  const MIN_IMAGE_W = 260;
  const MIN_IMAGE_H = 200;
  const MAX_IMAGES = 60;
  const LENS_MAX_H = 1600;
  const CONTEXT_MAX_PX = 420;
  const CONTEXT_MIN_PX = 80;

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

  function sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }

  function loadImageElement(src) {
    return new Promise((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error('decode_failed'));
      image.src = src;
    });
  }

  // Fetched bytes decoded as data URLs: drawing a cross-origin <img> onto a
  // canvas taints it and toDataURL throws, so every pixel that goes into the
  // stitch comes from the worker's copy. One fetch per image per session,
  // however many neighbours reuse it.
  async function imageFor(src) {
    const cached = state.imageCache.get(src);
    if (cached) return cached;
    const fetched = await api.fetchImage(src);
    if (!fetched.base64) throw new Error('image_fetch_failed');
    const mime = /^image\//.test(fetched.contentType || '') ? fetched.contentType : 'image/jpeg';
    const image = await loadImageElement(`data:${mime};base64,${fetched.base64}`);
    if (state.imageCache.size > 120) state.imageCache.clear();
    state.imageCache.set(src, image);
    return image;
  }

  // One page plus its seam context, stitched on a canvas: returns the JPEG
  // for the server, and where the page's own band sits inside it.
  async function stitchPage(entry, previous, next) {
    const width = Math.max(
      entry.naturalWidth,
      previous ? previous.naturalWidth : 0,
      next ? next.naturalWidth : 0
    );
    const pageH = entry.naturalHeight * (width / entry.naturalWidth);
    const spare = Math.max(0, LENS_MAX_H - pageH);
    const context = Math.max(
      CONTEXT_MIN_PX,
      Math.min(CONTEXT_MAX_PX, Math.floor(spare / 2))
    );
    const parts = [];
    for (const neighbour of [previous, next]) {
      if (!neighbour) {
        parts.push({ height: 0 });
        continue;
      }
      const scale = width / neighbour.naturalWidth;
      const natural = Math.min(neighbour.naturalHeight, Math.round(context / scale));
      parts.push({ image: neighbour, natural, height: natural * scale });
    }
    const totalH = Math.ceil(parts[0].height + pageH + parts[1].height);
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = totalH;
    const context2d = canvas.getContext('2d', { alpha: false });
    if (!context2d) throw new Error('decode_failed');
    context2d.fillStyle = '#ffffff';
    context2d.fillRect(0, 0, width, totalH);
    const top = parts[0];
    if (top.image) {
      context2d.drawImage(
        top.image,
        0,
        top.image.naturalHeight - top.natural,
        top.image.naturalWidth,
        top.natural,
        0,
        0,
        width,
        top.height
      );
    }
    context2d.drawImage(
      entry,
      0,
      0,
      entry.naturalWidth,
      entry.naturalHeight,
      0,
      top.height,
      width,
      pageH
    );
    const bottom = parts[1];
    if (bottom.image) {
      context2d.drawImage(
        bottom.image,
        0,
        0,
        bottom.image.naturalWidth,
        bottom.natural,
        0,
        top.height + pageH,
        width,
        bottom.height
      );
    }
    const dataUrl = canvas.toDataURL('image/jpeg', 0.95);
    return {
      base64: dataUrl.split(',')[1],
      width,
      height: totalH,
      bandY: Math.round(top.height),
      bandH: Math.round(pageH)
    };
  }

  // Cut the full-strip overlay back into the page's own band: the overlay
  // has the stitched image's exact size, so the band is a straight slice.
  async function sliceOverlay(overlayBase64, stitched) {
    const overlay = await loadImageElement(`data:image/png;base64,${overlayBase64}`);
    const canvas = document.createElement('canvas');
    canvas.width = stitched.width;
    canvas.height = stitched.bandH;
    const context2d = canvas.getContext('2d', { alpha: false });
    if (!context2d) throw new Error('decode_failed');
    context2d.drawImage(
      overlay,
      0,
      stitched.bandY,
      stitched.width,
      stitched.bandH,
      0,
      0,
      stitched.width,
      stitched.bandH
    );
    return canvas.toDataURL('image/png').split(',')[1];
  }

  function bandRegions(regions, stitched) {
    const top = stitched.bandY / stitched.height;
    const bottom = (stitched.bandY + stitched.bandH) / stitched.height;
    const kept = [];
    for (const region of regions || []) {
      if (!region || !region.box) continue;
      const centre = Number(region.box.y) + Number(region.box.h) / 2;
      if (centre < top || centre >= bottom) continue;
      kept.push({
        ...region,
        box: {
          ...region.box,
          y: (Number(region.box.y) * stitched.height - stitched.bandY) / stitched.bandH,
          h: (Number(region.box.h) * stitched.height) / stitched.bandH
        }
      });
    }
    return kept;
  }

  async function scanImages(requested) {
    const settings = state.settings || (await loadSettings());
    const images = requested || collectImages();
    const fresh = images.filter((entry) => !state.scannedSrcs.has(entry.src));
    if (images.length === 0) return false;
    if (fresh.length === 0) return true;
    const generation = state.generation;
    state.scanning = true;
    let done = 0;
    try {
      for (let index = 0; index < fresh.length; index += 1) {
        if (generation !== state.generation) return true;
        const entry = fresh[index];
        state.scannedSrcs.add(entry.src);
        render.flash(`page ${done + 1}/${fresh.length}`);
        try {
          // The neighbours only feed the seams; whichever loaded pages sit
          // next to this one will do, scanned or not.
          const previous = index > 0 ? await imageFor(fresh[index - 1].src).catch(() => null) : null;
          const next =
            index < fresh.length - 1 ? await imageFor(fresh[index + 1].src).catch(() => null) : null;
          const stitched = await stitchPage(await imageFor(entry.src), previous, next);
          const result = await api.translate(stitched.base64, {
            series: settings.series || 'default',
            chapter: settings.chapter
          });
          if (generation !== state.generation) return true;
          const overlay =
            result && result.overlay_image
              ? await sliceOverlay(result.overlay_image, stitched)
              : '';
          const rect = entry.element.getBoundingClientRect();
          if (rect.width > 0 && rect.height > 0) {
            render.show(
              {
                x: rect.left + window.scrollX,
                y: rect.top + window.scrollY,
                w: rect.width,
                h: rect.height
              },
              {
                ...result,
                overlay_image: overlay,
                regions: overlay ? bandRegions(result.regions, stitched) : result.regions
              }
            );
            ensureStream();
          }
        } catch (error) {
          if (generation !== state.generation) return true;
          // one failed page must not stop the chapter; its retry is a re-click
        }
        done += 1;
      }
      render.flash(`${done}/${fresh.length} pages`);
      return true;
    } finally {
      state.scanning = false;
    }
  }

  async function beginAuto() {
    state.generation += 1;
    state.scannedSrcs = new Set();
    const mode = (state.settings || {}).mode === 'strip' ? 'strip' : 'pages';
    if (mode === 'strip') {
      await scanStrip();
      return;
    }
    render.clear();
    const hadImages = await scanImages();
    armSession();
    if (!hadImages) sessionScan();
  }

  // Full-strip mode ("full"): many readers paint their pages into a canvas,
  // where no <img> exists to fetch - the only pixels are the tab's own. The
  // page is captured from its top to its bottom the hard way: scroll step by
  // step, capture each viewport, and stack the tiles into one long strip.
  // The strip is cut into bands of at most 1600 device px - the Lens budget,
  // so nothing is downscaled - at quiet rows (no ink), so no band ever
  // slices a bubble; each band is translated whole and its overlay stamped
  // back over the page at the exact rows it came from. Progress rides on
  // the action badge: the toolbar stays out of the captures.
  const STRIP_BAND_PX = 1500;
  const STRIP_CUT_WINDOW = 160;
  const STRIP_SEGMENT_PX = 24000; // canvas height caps at 32767
  const STRIP_SCROLLBAR_PX = 16; // CSS px of scrollbar cropped from the stamps
  const STRIP_TILE_SETTLE_MS = 560; // lazy render + the 2 captures/second cap

  function quietRowNear(mapData, width, height, centre, halfWindow) {
    // The row whose pixels hew closest to their middle pixel: a gutter, a
    // panel border, anything without ink. Cuts land there, never in a bubble.
    const from = Math.max(1, Math.round(centre - halfWindow));
    const to = Math.min(height - 2, Math.round(centre + halfWindow));
    let best = Math.round(centre);
    let bestScore = Infinity;
    for (let y = from; y <= to; y += 1) {
      const row = y * width * 4;
      const mid = row + (width >> 1) * 4;
      const mr = mapData[mid];
      const mg = mapData[mid + 1];
      const mb = mapData[mid + 2];
      let busy = 0;
      for (let x = 0; x < width; x += 2) {
        const i = row + x * 4;
        if (
          Math.abs(mapData[i] - mr) > 26 ||
          Math.abs(mapData[i + 1] - mg) > 26 ||
          Math.abs(mapData[i + 2] - mb) > 26
        ) {
          busy += 1;
        }
      }
      if (busy < bestScore) {
        bestScore = busy;
        best = y;
        if (busy === 0) break;
      }
    }
    return best;
  }

  async function scanStrip() {
    const settings = state.settings || (await loadSettings());
    const generation = state.generation;
    const startedY = window.scrollY;
    state.scanning = true;
    try {
      render.clear(); // the toolbar would photobomb every tile
      window.scrollTo(0, 0);
      await sleep(STRIP_TILE_SETTLE_MS);
      const probe = await loadImageElement((await api.capture()).dataUrl);
      const scale = probe.naturalWidth / Math.max(1, window.innerWidth);
      const tileW = probe.naturalWidth;
      const cssTileH = window.innerHeight;

      for (let segStart = 0; ; segStart += Math.floor(STRIP_SEGMENT_PX / scale)) {
        if (generation !== state.generation) return;
        const docH = document.documentElement.scrollHeight;
        const segEnd = Math.min(docH, segStart + Math.floor(STRIP_SEGMENT_PX / scale));
        if (segEnd <= segStart) break;
        const canvas = document.createElement('canvas');
        canvas.width = tileW;
        canvas.height = Math.ceil((segEnd - segStart) * scale);
        const ctx2d = canvas.getContext('2d', { alpha: false });
        if (!ctx2d) throw new Error('decode_failed');
        ctx2d.fillStyle = '#ffffff';
        ctx2d.fillRect(0, 0, canvas.width, canvas.height);

        for (let y = segStart; y < segEnd; y += cssTileH) {
          if (generation !== state.generation) return;
          window.scrollTo(0, Math.min(y, Math.max(0, docH - cssTileH)));
          await sleep(STRIP_TILE_SETTLE_MS);
          let shot;
          try {
            shot = await api.capture();
          } catch (error) {
            continue; // one failed tile leaves a white gap, not a broken scan
          }
          const tile = await loadImageElement(shot.dataUrl);
          ctx2d.drawImage(tile, 0, Math.round((Math.min(y, docH - cssTileH) - segStart) * scale));
          api.badge(`${Math.round((Math.min(y, docH - cssTileH) / Math.max(1, docH)) * 100)}%`);
        }

        const map = document.createElement('canvas');
        map.width = Math.max(1, Math.round(canvas.width * 0.25));
        map.height = Math.max(1, Math.round(canvas.height * 0.25));
        const mctx = map.getContext('2d', { alpha: false });
        if (!mctx) throw new Error('decode_failed');
        mctx.drawImage(canvas, 0, 0, canvas.width, canvas.height, 0, 0, map.width, map.height);
        const mapData = mctx.getImageData(0, 0, map.width, map.height).data;

        const cuts = [0];
        let target = STRIP_BAND_PX;
        while (target < canvas.height - 40) {
          const quiet = quietRowNear(
            mapData,
            map.width,
            map.height,
            target * 0.25,
            (STRIP_CUT_WINDOW * 0.25)
          );
          cuts.push(Math.round(quiet / 0.25));
          target = cuts[cuts.length - 1] + STRIP_BAND_PX;
        }
        cuts.push(canvas.height);

        for (let b = 0; b < cuts.length - 1; b += 1) {
          if (generation !== state.generation) return;
          const y0 = cuts[b];
          const y1 = cuts[b + 1];
          if (y1 - y0 < 40) continue;
          const bandCanvas = document.createElement('canvas');
          bandCanvas.width = canvas.width;
          bandCanvas.height = y1 - y0;
          const bctx = bandCanvas.getContext('2d', { alpha: false });
          if (!bctx) throw new Error('decode_failed');
          bctx.drawImage(canvas, 0, y0, canvas.width, y1 - y0, 0, 0, canvas.width, y1 - y0);
          const result = await api.translate(bandCanvas.toDataURL('image/jpeg', 0.95).split(',')[1], {
            series: settings.series || 'default',
            chapter: settings.chapter
          });
          if (generation !== state.generation) return;
          if (!result || !result.overlay_image) continue; // failed band: nothing stamped
          const overlay = await loadImageElement(`data:image/png;base64,${result.overlay_image}`);
          const cropW = canvas.width - Math.round(STRIP_SCROLLBAR_PX * scale);
          const piece = document.createElement('canvas');
          piece.width = cropW;
          piece.height = y1 - y0;
          const pctx = piece.getContext('2d', { alpha: false });
          if (!pctx) throw new Error('decode_failed');
          pctx.drawImage(overlay, 0, 0, cropW, y1 - y0, 0, 0, cropW, y1 - y0);
          render.show(
            {
              x: 0,
              y: segStart + y0 / scale,
              w: cropW / scale,
              h: (y1 - y0) / scale
            },
            {
              ...result,
              overlay_image: piece.toDataURL('image/png').split(',')[1]
            }
          );
          ensureStream();
          api.badge(`${b + 1}/${cuts.length - 1}`);
        }
        if (segEnd >= docH) break;
      }
    } finally {
      window.scrollTo(0, startedY);
      state.scanning = false;
      api.badge('');
      render.flash('full page done');
    }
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

  // Lazy-loaded chapter pages announce themselves with a load event; each
  // one joins the queue on the next scroll stop.
  document.addEventListener(
    'load',
    (event) => {
      if (event.target && event.target.tagName === 'IMG') sessionSchedule();
    },
    true
  );

  chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (!message || typeof message.type !== 'string') return false;
    if (message.type === 'ping:content') {
      sendResponse({ ok: true });
      return false;
    }
    if (message.type === 'scan:start') {
      beginAuto().then(
        () => sendResponse({ ok: true }),
        () => sendResponse({ ok: false })
      );
      return true;
    }
    if (message.type === 'scan:stop') {
      clearAll();
      sendResponse({ ok: true });
      return false;
    }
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
