'use strict';

(() => {
  if (window.PanellingoSelection) return;

  const MIN_SIZE = 4;
  let root = null;
  let marquee = null;
  let dragging = false;
  let origin = { x: 0, y: 0 };
  let handlers = {};

  function isActive() {
    return root !== null;
  }

  function begin(options = {}) {
    if (root) return;
    handlers = { onSelect: options.onSelect, onCancel: options.onCancel };
    const overlay = document.createElement('div');
    overlay.className = 'pg-overlay';
    overlay.setAttribute('role', 'presentation');
    const box = document.createElement('div');
    box.className = 'pg-marquee';
    box.hidden = true;
    overlay.appendChild(box);
    overlay.addEventListener('mousedown', onDown);
    overlay.addEventListener('contextmenu', onRightClick);
    document.documentElement.appendChild(overlay);
    root = overlay;
    marquee = box;
    window.addEventListener('keydown', onKeyDown, true);
  }

  function end(reason = 'cancel') {
    if (!root) return;
    window.removeEventListener('keydown', onKeyDown, true);
    window.removeEventListener('mousemove', onMove, true);
    window.removeEventListener('mouseup', onUp, true);
    root.remove();
    root = null;
    marquee = null;
    dragging = false;
    const callback = reason === 'select' ? null : handlers.onCancel;
    handlers = {};
    if (callback) callback(reason);
  }

  function onRightClick(event) {
    event.preventDefault();
    event.stopPropagation();
    end('cancel');
  }

  function onKeyDown(event) {
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      end('cancel');
    }
  }

  function onDown(event) {
    if (event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    dragging = true;
    origin = { x: event.clientX, y: event.clientY };
    if (marquee) {
      marquee.hidden = false;
      paint(event.clientX, event.clientY);
    }
    window.addEventListener('mousemove', onMove, true);
    window.addEventListener('mouseup', onUp, true);
  }

  function onMove(event) {
    if (!dragging) return;
    event.preventDefault();
    paint(event.clientX, event.clientY);
  }

  function paint(x, y) {
    if (!marquee) return;
    marquee.style.left = `${Math.min(x, origin.x)}px`;
    marquee.style.top = `${Math.min(y, origin.y)}px`;
    marquee.style.width = `${Math.abs(x - origin.x)}px`;
    marquee.style.height = `${Math.abs(y - origin.y)}px`;
  }

  function onUp(event) {
    if (!dragging || event.button !== 0) return;
    dragging = false;
    const rect = {
      x: Math.min(event.clientX, origin.x),
      y: Math.min(event.clientY, origin.y),
      w: Math.abs(event.clientX - origin.x),
      h: Math.abs(event.clientY - origin.y),
      scrollX: window.scrollX,
      scrollY: window.scrollY
    };
    if (rect.w < MIN_SIZE || rect.h < MIN_SIZE) {
      if (marquee) marquee.hidden = true;
      return;
    }
    const select = handlers.onSelect;
    end('select');
    if (select) select(rect);
  }

  window.PanellingoSelection = { begin, end, isActive, MIN_SIZE };
})();
