'use strict';

(() => {
  if (window.PanellingoRender) return;

  const state = {
    groups: [],
    toolbar: null,
    fidelity: false,
    showSource: false,
    visible: true,
    onEdit: null,
    onSeries: null,
    onOptions: null,
    onRefine: null,
    flashTimer: null,
    series: ''
  };

  // ---------------------------------------------------------------- toolbar
  function ensureToolbar() {
    if (state.toolbar && state.toolbar.isConnected) return state.toolbar;
    const bar = document.createElement('div');
    bar.className = 'pg-toolbar';
    bar.hidden = true;
    bar.innerHTML = [
      '<span class="pg-chip" data-role="count"></span>',
      '<button type="button" data-act="source" title="Show the original text">src</button>',
      '<button type="button" data-act="visible" title="Hide or show the translations">hide</button>',
      '<input class="pg-series" data-role="series" spellcheck="false" title="Series id (scopes the glossary and cache)" />',
      '<button type="button" data-act="refine" title="Re-run the AI post-edit over this series">ai</button>',
      '<button type="button" data-act="options" title="Open settings">set</button>',
      '<button type="button" data-act="close" title="Close everything (Esc)">&times;</button>'
    ].join('');
    bar.addEventListener('click', onToolbarClick);
    const series = bar.querySelector('[data-role="series"]');
    series.addEventListener('change', () => {
      const value = series.value.trim() || 'default';
      series.value = value;
      state.series = value;
      if (state.onSeries) state.onSeries(value);
    });
    document.documentElement.appendChild(bar);
    state.toolbar = bar;
    return bar;
  }

  function onToolbarClick(event) {
    const button = event.target.closest('button[data-act]');
    if (!button) return;
    event.preventDefault();
    event.stopPropagation();
    const action = button.dataset.act;
    if (action === 'source') {
      setShowSource(!state.showSource);
    } else if (action === 'visible') {
      setVisible(!state.visible);
    } else if (action === 'close') {
      clear();
    } else if (action === 'refine' && state.onRefine && !button.disabled) {
      button.disabled = true;
      Promise.resolve(state.onRefine()).finally(() => {
        button.disabled = false;
      });
    } else if (action === 'options' && state.onOptions) {
      state.onOptions();
    }
  }

  // Short-lived status on the count chip: "refining 12 lines" and friends.
  function flash(text) {
    const bar = state.toolbar;
    if (!bar) return;
    const chip = bar.querySelector('[data-role="count"]');
    if (!chip) return;
    chip.textContent = text;
    if (state.flashTimer) clearTimeout(state.flashTimer);
    state.flashTimer = setTimeout(() => {
      state.flashTimer = null;
      updateToolbar();
    }, 3000);
  }

  function placeToolbar() {
    const bar = ensureToolbar();
    const group = state.groups[state.groups.length - 1];
    if (!group) {
      bar.hidden = true;
      return;
    }
    const anchor = group.anchor;
    const top = anchor.y > 44 ? anchor.y - 34 : anchor.y + anchor.h + 8;
    bar.style.left = `${Math.max(8, Math.min(anchor.x, window.scrollX + window.innerWidth - 360))}px`;
    bar.style.top = `${Math.max(4, top)}px`;
    bar.hidden = false;
    updateToolbar();
  }

  function updateToolbar() {
    const bar = state.toolbar;
    if (!bar) return;
    const regions = state.groups.reduce((total, group) => total + group.regions.length, 0);
    const cached = state.groups.reduce(
      (total, group) => total + group.regions.filter((region) => region.cached).length,
      0
    );
    const chip = bar.querySelector('[data-role="count"]');
    if (chip) {
      chip.textContent = regions === 0 ? 'no text' : `${regions} line${regions === 1 ? '' : 's'}`;
      chip.dataset.cached = cached === regions && regions > 0 ? '1' : '0';
      chip.title = cached ? `${cached} from translation memory` : 'fresh translation';
    }
    const visibleButton = bar.querySelector('[data-act="visible"]');
    if (visibleButton) visibleButton.textContent = state.visible ? 'hide' : 'show';
    const sourceButton = bar.querySelector('[data-act="source"]');
    if (sourceButton) sourceButton.dataset.active = state.showSource ? '1' : '0';
    const series = bar.querySelector('[data-role="series"]');
    if (series && document.activeElement !== series) series.value = state.series || 'default';
  }

  // ------------------------------------------------------------------ group
  const ROTATE_THRESHOLD = 0.5; // degrees; below this the skew is noise

  function boxStyleFor(region) {
    const box = region.box || {};
    const style = {
      left: `${clamp01(box.x) * 100}%`,
      top: `${clamp01(box.y) * 100}%`,
      width: `${Math.max(clamp01(box.w), 0.01) * 100}%`,
      height: `${Math.max(clamp01(box.h), 0.01) * 100}%`
    };
    const angle = Number(box.angle);
    if (Number.isFinite(angle) && Math.abs(angle) >= ROTATE_THRESHOLD) {
      style.transform = `rotate(${angle.toFixed(2)}deg)`;
    }
    return style;
  }

  function clamp01(value) {
    const number = Number(value);
    if (!Number.isFinite(number)) return 0;
    return Math.min(Math.max(number, 0), 1);
  }

  function createGroup(anchor) {
    const group = document.createElement('div');
    group.className = 'pg-group';
    group.style.left = `${anchor.x}px`;
    group.style.top = `${anchor.y}px`;
    group.style.width = `${Math.max(anchor.w, 1)}px`;
    group.style.height = `${Math.max(anchor.h, 1)}px`;
    document.documentElement.appendChild(group);
    return group;
  }

  function createBox(region) {
    const box = document.createElement('div');
    box.className = 'pg-box';
    box.dataset.cached = region.cached ? '1' : '0';
    if (region.status === 'confirmed') box.dataset.status = 'confirmed';
    if (region.writing_direction === 'vertical') box.dataset.vertical = '1';
    if (Number.isFinite(region.id)) box.dataset.id = String(region.id);
    box.dataset.version = String(region.version || 1);
    Object.assign(box.style, boxStyleFor(region));
    // Typeset the way the engine saw the line: centred captions stay centred.
    if (region.alignment === 'center' || region.alignment === 'right') {
      box.style.textAlign = region.alignment;
    }

    const text = document.createElement('div');
    text.className = 'pg-text';
    text.textContent = region.translation || '';
    const source = document.createElement('div');
    source.className = 'pg-src';
    source.textContent = region.source || '';
    box.append(text, source);

    box.addEventListener('click', (event) => {
      if (box.dataset.editing === '1') return;
      event.preventDefault();
      event.stopPropagation();
      box.classList.toggle('pg-show-source');
    });
    box.addEventListener('dblclick', (event) => {
      event.preventDefault();
      event.stopPropagation();
      startEditing(box);
    });
    return box;
  }

  function startEditing(box) {
    if (!state.onEdit || box.dataset.editing === '1' || !box.dataset.id) return;
    const text = box.querySelector('.pg-text');
    if (!text) return;
    const original = text.textContent || '';
    box.dataset.editing = '1';
    box.dataset.original = original;
    text.contentEditable = 'true';
    text.spellcheck = false;
    text.focus();
    const selection = window.getSelection();
    if (selection) {
      const range = document.createRange();
      range.selectNodeContents(text);
      selection.removeAllRanges();
      selection.addRange(range);
    }

    const finish = async (commit) => {
      text.contentEditable = 'false';
      box.dataset.editing = '0';
      document.removeEventListener('keydown', onKey, true);
      const next = (text.textContent || '').trim();
      if (!commit || !next || next === original) {
        text.textContent = original;
        return;
      }
      text.textContent = next;
      try {
        const updated = await state.onEdit(
          Number(box.dataset.id),
          next,
          Number(box.dataset.version || 1)
        );
        if (updated) {
          box.dataset.version = String(updated.version || 1);
          box.dataset.status = updated.status || 'confirmed';
          box.dataset.cached = '0';
        }
      } catch (error) {
        text.textContent = original;
        box.dataset.error = error && error.message ? error.message : 'save_failed';
        setTimeout(() => delete box.dataset.error, 2500);
      }
    };

    function onKey(event) {
      if (event.key === 'Enter' && !event.shiftKey) {
        event.preventDefault();
        event.stopPropagation();
        finish(true);
      } else if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        finish(false);
      }
    }

    document.addEventListener('keydown', onKey, true);
    text.addEventListener('blur', () => {
      if (box.dataset.editing === '1') finish(true);
    }, { once: true });
  }

  function fitText(box) {
    const text = box.querySelector('.pg-text');
    if (!text) return;
    const rect = box.getBoundingClientRect();
    if (rect.width < 2 || rect.height < 2) return;
    // Start from whichever constraint bites first: the bubble's height or its width.
    let size = Math.min(20, Math.max(9, Math.round(Math.min(rect.height * 0.42, rect.width * 0.18))));
    const characters = (text.textContent || '').length;
    const density = (characters * size * size) / Math.max(1, rect.width * rect.height);
    if (density > 12) size = Math.max(9, Math.round(size * 0.8));
    text.style.fontSize = `${size}px`;
    let guard = 0;
    while (
      size > 9 &&
      guard < 30 &&
      (text.scrollHeight > text.clientHeight + 1 || text.scrollWidth > text.clientWidth + 1)
    ) {
      size -= 1;
      text.style.fontSize = `${size}px`;
      guard += 1;
    }
    // Short lines ("ĐÙNG!!") leave the bubble half empty: grow until it fills.
    let grows = 0;
    while (size < 32 && grows < 20) {
      const candidate = size + 1;
      text.style.fontSize = `${candidate}px`;
      if (
        text.scrollHeight > text.clientHeight + 1 ||
        text.scrollWidth > text.clientWidth + 1
      ) {
        text.style.fontSize = `${size}px`;
        break;
      }
      size = candidate;
      grows += 1;
    }
    box.dataset.scaled = guard > 0 ? '1' : '0';
    box.dataset.filled = grows > 0 ? '1' : '0';
  }

  function parseHex(value) {
    if (typeof value !== 'string') return null;
    const match = /^#?([0-9a-f]{6})$/i.exec(value.trim());
    if (!match) return null;
    const number = Number.parseInt(match[1], 16);
    return [(number >> 16) & 255, (number >> 8) & 255, number & 255];
  }

  function relativeLuminance(rgb) {
    const [r, g, b] = rgb.map((channel) => {
      const value = channel / 255;
      return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  function contrastRatio(background, text) {
    const first = parseHex(background);
    const second = parseHex(text);
    if (!first || !second) return 0;
    const a = relativeLuminance(first);
    const b = relativeLuminance(second);
    const light = Math.max(a, b);
    const dark = Math.min(a, b);
    return (light + 0.05) / (dark + 0.05);
  }

  function applyPalette(box, region) {
    // Natural mode, always on: the box blurs the page behind it - the
    // original glyphs wash into their own band or bubble the way an inpaint
    // would leave it - and a translucent tint re-imposes the colour the
    // engine saw, so a textured band keeps looking like that band. A
    // translation should read as typeset into the page, not as a widget.
    const text = box.querySelector('.pg-text');
    const background =
      typeof region.background_color === 'string' ? region.background_color.trim() : '';
    const ink = typeof region.text_color === 'string' ? region.text_color.trim() : '';
    if (background) {
      box.style.background = `color-mix(in srgb, ${background} 45%, transparent)`;
    } else {
      box.style.background = 'rgba(251, 251, 253, 0.42)';
    }
    if (background && ink && contrastRatio(background, ink) >= 4.5) {
      if (text) text.style.color = ink;
      box.dataset.palette = '1';
    } else {
      if (text) text.style.color = '#191922';
    }
  }

  // ------------------------------------------------------------------- show
  function show(anchor, result) {
    clearError(anchor);
    const group = createGroup(anchor);
    group.anchor = anchor;
    const regions = Array.isArray(result && result.regions) ? result.regions : [];
    const record = { element: group, anchor, regions, boxes: [] };

    if (regions.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'pg-box pg-empty';
      Object.assign(empty.style, { left: '0', top: '0', width: '100%', height: '100%' });
      empty.textContent = 'no text found';
      group.appendChild(empty);
      record.boxes.push(empty);
    }

    for (const region of regions) {
      if (!region || !region.translation) continue;
      const translated = String(region.translation).trim();
      if (!translated) continue;
      // An engine that returns the source unchanged (stylised SFX, single
      // letters) has nothing to add: drawing a box over that art only
      // mutilates it, so Lens-style those regions stay untouched.
      const original = String(region.source || '').trim();
      if (original && translated === original) continue;
      const box = createBox(region);
      group.appendChild(box);
      // A tall box is a speech bubble: paint it as the ellipse its outline
      // traces, not as the rectangle its bounds make. Bands stay rectangles.
      const width = anchor.w * clamp01(region.box && region.box.w);
      const height = anchor.h * clamp01(region.box && region.box.h);
      if (width > 0 && height / width >= 0.6) box.dataset.shape = 'round';
      applyPalette(box, region);
      record.boxes.push(box);
    }

    state.groups.push(record);
    setVisible(state.visible, false);
    setShowSource(state.showSource, false);
    for (const box of record.boxes) fitText(box);
    group.classList.add('pg-enter');
    placeToolbar();
    return record;
  }

  function showPending(anchor) {
    const group = createGroup(anchor);
    group.anchor = anchor;
    const box = document.createElement('div');
    box.className = 'pg-box pg-pending';
    Object.assign(box.style, { left: '0', top: '0', width: '100%', height: '100%' });
    box.textContent = 'translating…';
    group.appendChild(box);
    const record = { element: group, anchor, regions: [], boxes: [box], pending: true };
    state.groups.push(record);
    placeToolbar();
    return record;
  }

  function cancelPending(record) {
    if (!record) return;
    record.element.remove();
    state.groups = state.groups.filter((entry) => entry !== record);
    placeToolbar();
  }

  function resolvePending(record, payload) {
    if (!record || !record.pending) return;
    record.element.remove();
    state.groups = state.groups.filter((entry) => entry !== record);
    show(record.anchor, payload);
  }

  function showError(anchor, message) {
    const group = createGroup(anchor);
    group.anchor = anchor;
    const box = document.createElement('div');
    box.className = 'pg-box pg-error';
    Object.assign(box.style, { left: '0', top: '0', width: '100%', height: '100%' });
    box.textContent = message;
    const close = document.createElement('button');
    close.type = 'button';
    close.className = 'pg-error-close';
    close.textContent = '×';
    close.addEventListener('click', () => {
      group.remove();
      state.groups = state.groups.filter((entry) => entry.element !== group);
      placeToolbar();
    });
    box.appendChild(close);
    group.appendChild(box);
    state.groups.push({ element: group, anchor, regions: [], boxes: [box], error: true });
    placeToolbar();
  }

  function clearError(anchor) {
    state.groups = state.groups.filter((entry) => {
      if (!entry.error) return true;
      const near =
        Math.abs(entry.anchor.x - anchor.x) < 4 && Math.abs(entry.anchor.y - anchor.y) < 4;
      if (near) {
        entry.element.remove();
        return false;
      }
      return true;
    });
  }

  // ---------------------------------------------------------------- options
  function setVisible(next, refresh = true) {
    state.visible = Boolean(next);
    for (const record of state.groups) {
      record.element.classList.toggle('pg-hidden', !state.visible);
    }
    if (refresh) updateToolbar();
  }

  function setShowSource(next, refresh = true) {
    state.showSource = Boolean(next);
    for (const box of document.querySelectorAll('.pg-box')) {
      box.classList.toggle('pg-show-source', state.showSource);
    }
    if (refresh) updateToolbar();
  }

  function setFidelity(next) {
    state.fidelity = Boolean(next);
    for (const record of state.groups) {
      if (record.error || record.pending) continue;
      const boxes = record.element.querySelectorAll('.pg-box');
      record.regions.forEach((region, index) => {
        const box = boxes[index];
        if (!box) return;
        box.style.background = '';
        const text = box.querySelector('.pg-text');
        if (text) text.style.color = '';
        applyPalette(box, region);
      });
    }
  }

  function setSeries(series) {
    state.series = series || 'default';
    updateToolbar();
  }

  function setHandlers(handlers = {}) {
    if (handlers.onEdit) state.onEdit = handlers.onEdit;
    if (handlers.onSeries) state.onSeries = handlers.onSeries;
    if (handlers.onOptions) state.onOptions = handlers.onOptions;
    if (handlers.onRefine) state.onRefine = handlers.onRefine;
  }

  // ------------------------------------------------------------- live update
  // The server fans segment edits out over SSE; a box painted from a stale
  // translation has to follow. A box the user is typing in keeps their text.
  function applyRemote(segmentId, translation, version) {
    const id = Number(segmentId);
    const text = typeof translation === 'string' ? translation.trim() : '';
    if (!Number.isFinite(id) || text === '') return 0;
    const nextVersion = Number.isFinite(Number(version)) && Number(version) >= 1 ? Math.round(Number(version)) : null;
    let touched = 0;

    for (const record of state.groups) {
      if (record.pending || record.error) continue;
      for (const region of record.regions) {
        if (!region || Number(region.id) !== id) continue;
        region.translation = text;
        if (nextVersion !== null) region.version = nextVersion;
        region.cached = false;
      }
    }

    for (const box of document.querySelectorAll('.pg-box')) {
      if (Number(box.dataset.id) !== id) continue;
      box.dataset.cached = '0';
      if (nextVersion !== null) box.dataset.version = String(nextVersion);
      if (box.dataset.editing === '1') continue;
      const node = box.querySelector('.pg-text');
      if (!node) continue;
      node.textContent = text;
      box.dataset.remote = '1';
      touched += 1;
      fitText(box);
      setTimeout(() => {
        delete box.dataset.remote;
      }, 1400);
    }

    if (touched > 0) updateToolbar();
    return touched;
  }

  function clear() {
    for (const record of state.groups) record.element.remove();
    state.groups = [];
    if (state.toolbar) {
      state.toolbar.remove();
      state.toolbar = null;
    }
  }

  function count() {
    return state.groups.reduce((total, record) => total + record.regions.length, 0);
  }

  function restyle() {
    for (const record of state.groups) {
      if (record.error || record.pending) continue;
      for (const box of record.element.querySelectorAll('.pg-box')) fitText(box);
    }
    placeToolbar();
  }

  window.PanellingoRender = {
    show,
    showPending,
    resolvePending,
    cancelPending,
    showError,
    applyRemote,
    clear,
    count,
    restyle,
    setVisible,
    setShowSource,
    setFidelity,
    setSeries,
    setHandlers,
    flash
  };
})();
