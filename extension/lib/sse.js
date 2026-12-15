'use strict';

// Incremental text/event-stream parser. Kept free of DOM and chrome APIs so the
// service worker can importScripts() it and node can unit-test it directly.
(function (root) {
  const EVENT_LINE = /^event:\s*(.*)$/;
  const DATA_LINE = /^data:\s?(.*)$/;
  const ID_LINE = /^id:\s*(.*)$/;

  function parseBlock(block) {
    const message = { event: 'message', data: '', id: null };
    let hasData = false;
    for (const line of block.split('\n')) {
      if (line === '' || line.startsWith(':')) continue; // comment / keepalive
      const event = EVENT_LINE.exec(line);
      if (event) {
        message.event = event[1] || 'message';
        continue;
      }
      const data = DATA_LINE.exec(line);
      if (data) {
        message.data = hasData ? `${message.data}\n${data[1]}` : data[1];
        hasData = true;
        continue;
      }
      const id = ID_LINE.exec(line);
      if (id) message.id = id[1];
    }
    if (!hasData) return null; // a block carrying only comments or an id is not an event
    return message;
  }

  function createParser(onEvent) {
    let buffer = '';

    function drain(final) {
      // Frames are separated by a blank line; tolerate CRLF from proxies.
      buffer = buffer.replace(/\r\n/g, '\n');
      let cut = buffer.indexOf('\n\n');
      while (cut !== -1) {
        const block = buffer.slice(0, cut);
        buffer = buffer.slice(cut + 2);
        const message = parseBlock(block);
        if (message) onEvent(message);
        cut = buffer.indexOf('\n\n');
      }
      if (final && buffer.trim() !== '') {
        const message = parseBlock(buffer);
        buffer = '';
        if (message) onEvent(message);
      }
    }

    return {
      feed(chunk) {
        if (typeof chunk !== 'string' || chunk === '') return;
        buffer += chunk;
        drain(false);
      },
      end() {
        drain(true);
      },
      get pending() {
        return buffer.length;
      }
    };
  }

  const api = { createParser, parseBlock };

  if (typeof module === 'object' && module && module.exports) {
    module.exports = api;
  } else {
    root.PanellingoSse = api;
  }
})(typeof self !== 'undefined' ? self : this);
