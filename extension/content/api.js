'use strict';

(() => {
  if (window.PanellingoApi) return;

  function fail(response) {
    const error = new Error(response && response.error ? response.error : 'request_failed');
    error.detail = response && response.detail ? response.detail : '';
    return error;
  }

  async function send(message) {
    let response;
    try {
      response = await chrome.runtime.sendMessage(message);
    } catch (error) {
      const wrapped = new Error('extension_reloaded');
      wrapped.detail = String(error);
      throw wrapped;
    }
    if (!response || typeof response !== 'object') throw new Error('bad_response');
    if (response.ok === false) throw fail(response);
    return response;
  }

  const capture = () => send({ type: 'capture' });

  const fetchImage = (url) => send({ type: 'image:fetch', url });

  const badge = (text) => send({ type: 'badge', text }).catch(() => {});

  const translate = async (image, options = {}) => {
    const response = await send({
      type: 'translate',
      image,
      series: options.series,
      chapter: options.chapter,
      page: options.page
    });
    return { ...response.data, cached: Boolean(response.data.cached) };
  };

  const updateSegment = async (id, translation, version) => {
    const response = await send({ type: 'segment:update', id, translation, version });
    return response.data.segment;
  };

  const getSettings = async () => (await send({ type: 'settings:get' })).settings;
  const setSettings = async (patch) => (await send({ type: 'settings:set', patch })).settings;
  const ping = () => send({ type: 'ping' });

  const refine = async (options = {}) => {
    const response = await send({
      type: 'refine',
      series: options.series,
      chapter: options.chapter,
      force: Boolean(options.force)
    });
    return { updated: response.updated, candidates: response.candidates };
  };

  const startEvents = () => send({ type: 'events:start' });
  const stopEvents = () => send({ type: 'events:stop' });

  window.PanellingoApi = {
    capture,
    fetchImage,
    badge,
    translate,
    updateSegment,
    getSettings,
    setSettings,
    ping,
    refine,
    startEvents,
    stopEvents
  };
})();
