'use strict';

(() => {
  if (window.PanellingoCapture) return;

  const MIN_SIZE = 4;

  function loadImage(src) {
    return new Promise((resolve, reject) => {
      const image = new Image();
      image.onload = () => resolve(image);
      image.onerror = () => reject(new Error('decode_failed'));
      image.src = src;
    });
  }

  function clamp(value, min, max) {
    return Math.min(Math.max(value, min), max);
  }

  /**
   * Crop the visible-tab screenshot down to the selection.
   * The screenshot is captured at device pixels, the rect is in CSS pixels, so the
   * scale factor is derived from the image width rather than trusted from the DPR.
   */
  async function crop(dataUrl, rect) {
    const image = await loadImage(dataUrl);
    const scale = image.naturalWidth / Math.max(1, window.innerWidth);
    const sx = clamp(Math.round(rect.x * scale), 0, Math.max(0, image.naturalWidth - 1));
    const sy = clamp(Math.round(rect.y * scale), 0, Math.max(0, image.naturalHeight - 1));
    const sw = clamp(Math.round(rect.w * scale), 1, image.naturalWidth - sx);
    const sh = clamp(Math.round(rect.h * scale), 1, image.naturalHeight - sy);

    const canvas = document.createElement('canvas');
    canvas.width = sw;
    canvas.height = sh;
    const context = canvas.getContext('2d', { alpha: false });
    if (!context) throw new Error('decode_failed');
    context.drawImage(image, sx, sy, sw, sh, 0, 0, sw, sh);
    return { image: canvas.toDataURL('image/png').split(',')[1], width: sw, height: sh, scale };
  }

  window.PanellingoCapture = { crop, MIN_SIZE };
})();
