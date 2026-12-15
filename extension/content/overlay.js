(() => {
  const MARGIN = 8;
  const MESSAGES = {
    capture_failed: 'Screenshot capture failed.',
    decode_failed: 'Could not process the screenshot.',
    bad_response: 'Server returned invalid data.',
    request_failed: 'Could not reach the translation server.',
    bad_request: 'Invalid request.'
  };

  function show(rect, text) {
    render(rect, text);
  }

  function showError(rect, error) {
    render(rect, messageFor(error));
  }

  function messageFor(error) {
    const code = error && typeof error.message === 'string' ? error.message : '';
    if (code.indexOf('http_') === 0) return 'Server error (' + code.slice(5) + ').';
    return (code && MESSAGES[code]) || 'Translation failed.';
  }

  function render(rect, text, isError) {
    if (!rect) return;
    const el = document.createElement('div');
    el.className = isError ? 'mtr-panel mtr-panel-error' : 'mtr-panel';
    const close = document.createElement('button');
    close.type = 'button';
    close.className = 'mtr-close';
    close.textContent = '\u00d7';
    close.setAttribute('aria-label', 'Close');
    close.addEventListener('click', () => hide());
    const body = document.createElement('div');
    body.className = 'mtr-text';
    body.textContent = text;
    el.appendChild(close);
    el.appendChild(body);
    document.documentElement.appendChild(el);
    position(el, rect);
  }

  function position(el, rect) {
    const width = el.offsetWidth;
    const height = el.offsetHeight;
    const left = clamp(
      rect.x + rect.w / 2 - width / 2,
      MARGIN,
      Math.max(MARGIN, window.innerWidth - width - MARGIN)
    );
    let top = rect.y + rect.h + MARGIN;
    if (top + height > window.innerHeight - MARGIN) {
      top = rect.y - height - MARGIN;
    }
    top = clamp(top, MARGIN, Math.max(MARGIN, window.innerHeight - height - MARGIN));
    el.style.left = left + 'px';
    el.style.top = top + 'px';
  }

  function clamp(value, min, max) {
    return Math.min(Math.max(value, min), max);
  }

  function hide() {
    const existing = document.querySelector('.mtr-panel');
    if (existing) existing.remove();
  }

  window.MangaOverlay = { show, showError, hide };
})();
