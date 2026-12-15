(() => {
  const MIN_SIZE = 4;

  async function crop(dataUrl, rect) {
    const img = await loadImage(dataUrl);
    const scale = img.naturalWidth / Math.max(1, window.innerWidth);
    const sx = clamp(Math.round(rect.x * scale), 0, img.naturalWidth - 1);
    const sy = clamp(Math.round(rect.y * scale), 0, img.naturalHeight - 1);
    const sw = clamp(Math.round(rect.w * scale), 1, img.naturalWidth - sx);
    const sh = clamp(Math.round(rect.h * scale), 1, img.naturalHeight - sy);
    const canvas = document.createElement('canvas');
    canvas.width = sw;
    canvas.height = sh;
    canvas.getContext('2d').drawImage(img, sx, sy, sw, sh, 0, 0, sw, sh);
    return canvas.toDataURL('image/png').split(',')[1];
  }

  function loadImage(src) {
    return new Promise((resolve, reject) => {
      const img = new Image();
      img.onload = () => resolve(img);
      img.onerror = () => reject(new Error('decode_failed'));
      img.src = src;
    });
  }

  function clamp(value, min, max) {
    return Math.min(Math.max(value, min), max);
  }

  window.MangaCapture = { crop, MIN_SIZE };
})();
