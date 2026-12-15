(() => {
  if (window.__mangaTranslator) {
    window.__mangaTranslator.toggle();
    return;
  }

  const state = { active: false };

  function toggle() {
    if (state.active) {
      state.active = false;
      return;
    }
    state.active = true;
    window.MangaSelection.begin({ onSelect: handleSelect });
  }

  async function handleSelect(rect) {
    try {
      const dataUrl = await window.MangaApi.capture();
      const image = await window.MangaCapture.crop(dataUrl, rect);
      const translation = await window.MangaApi.translate(image);
      window.MangaOverlay.show(rect, translation || '(no translation)');
    } catch (error) {
      window.MangaOverlay.showError(rect, error);
    }
  }

  window.__mangaTranslator = { toggle };
})();
