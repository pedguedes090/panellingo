(() => {
  async function capture() {
    const response = await chrome.runtime.sendMessage({ type: 'capture' });
    if (!response || typeof response !== 'object' || !response.ok) {
      throw new Error('capture_failed');
    }
    return response.dataUrl;
  }

  async function translate(image) {
    const response = await chrome.runtime.sendMessage({ type: 'translate', image });
    if (!response || typeof response !== 'object') {
      throw new Error('bad_response');
    }
    if (response.ok === false) {
      throw new Error(response.error || 'request_failed');
    }
    return response.translation || '';
  }

  window.MangaApi = { capture, translate };
})();
