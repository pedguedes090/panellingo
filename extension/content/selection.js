(() => {
  let overlay = null;
  let box = null;
  let selecting = false;
  let startX = 0;
  let startY = 0;
  let onSelectHandler = null;

  function begin(options) {
    end();
    onSelectHandler = (options && options.onSelect) || null;
    const el = document.createElement('div');
    el.className = 'mtr-overlay';
    const selectionBox = document.createElement('div');
    selectionBox.className = 'mtr-selection';
    selectionBox.hidden = true;
    el.appendChild(selectionBox);
    el.addEventListener('mousedown', onDown);
    el.addEventListener('contextmenu', (event) => event.preventDefault());
    document.documentElement.appendChild(el);
    overlay = el;
    box = selectionBox;
  }

  function end() {
    overlay = null;
    box = null;
    selecting = false;
  }

  function onDown(event) {
    if (event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    selecting = true;
    startX = event.clientX;
    startY = event.clientY;
    if (box) {
      box.hidden = false;
      sizeBox(event.clientX, event.clientY);
    }
    window.addEventListener('mousemove', onMove, true);
    window.addEventListener('mouseup', onUp, true);
  }

  function onMove(event) {
    if (!selecting) return;
    event.preventDefault();
    sizeBox(event.clientX, event.clientY);
  }

  function sizeBox(x, y) {
    if (!box) return;
    box.style.left = Math.min(x, startX) + 'px';
    box.style.top = Math.min(y, startY) + 'px';
    box.style.width = Math.abs(x - startX) + 'px';
    box.style.height = Math.abs(y - startY) + 'px';
  }

  function onUp(event) {
    if (event.button !== 0) return;
    window.removeEventListener('mousemove', onMove, true);
    window.removeEventListener('mouseup', onUp, true);
    const rect = {
      x: Math.min(event.clientX, startX),
      y: Math.min(event.clientY, startY),
      w: Math.abs(event.clientX - startX),
      h: Math.abs(event.clientY - startY)
    };
    if (rect.w < 4 || rect.h < 4) return;
    if (onSelectHandler) onSelectHandler(rect);
  }

  window.MangaSelection = { begin, end };
})();
