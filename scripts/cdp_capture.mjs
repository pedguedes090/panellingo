#!/usr/bin/env node
// Drive a running Chrome over CDP. Three jobs, no dependencies (Node's global fetch + WebSocket):
//
//   node scripts/cdp_capture.mjs --port 9223 --load-unpacked <path>
//       load an unpacked extension through CDP and print its id (needs Chrome started with
//       --enable-unsafe-extension-debugging). This is the only reliable way to learn the id:
//       the path hash is not it, and Chrome's component extensions also ship a background.js.
//
//   node scripts/cdp_capture.mjs --port 9223 --find Panellingo
//       print the id of the loaded extension whose manifest name matches
//
//   node scripts/cdp_capture.mjs --port 9223 --via-sw --name Panellingo \
//        --html out/options.html --png out/options.png [--wait 2000] [--size 900x1240]
//       have that extension's service worker open its options page, then dump the rendered DOM
//       and a screenshot. The service worker is the only context allowed to create the page:
//       headless refuses ("Could not create an options page") and a web tab navigating to
//       chrome-extension:// gets ERR_FILE_NOT_FOUND.
//
//   node scripts/cdp_capture.mjs --port 9223 --url https://example.com --html out.html
//       plain navigation, for ordinary pages
//
//   add --eval "<expression>" to any of the above to run JS in the resolved page and print
//   "EVAL {json}"; awaitPromise is on, so an async expression resolves before it prints.
//
// Why --find exists: component extensions (Gemini in Chrome and friends) also register a
// background.js service worker, so matching on "/background.js" picks the wrong extension.
// The manifest name is the only reliable discriminator.

import { writeFileSync } from 'node:fs';

// --key value pairs, plus bare flags
const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const token = process.argv[i];
  if (!token.startsWith('--')) continue;
  const key = token.slice(2);
  const next = process.argv[i + 1];
  if (next !== undefined && !next.startsWith('--')) {
    args.set(key, next);
    i += 1;
  } else {
    args.set(key, true);
  }
}

const port = args.get('port') || '9222';
const wantName = args.get('name') || 'Panellingo';
const url = args.get('url');
const outHtml = args.get('html');
const outPng = args.get('png');
const settle = Number(args.get('wait') || 2000);
const [width, height] = (args.get('size') || '900x1240').split('x').map(Number);
const viaSw = args.get('via-sw') === true;
const findOnly = typeof args.get('find') === 'string' ? args.get('find') : null;
const loadPath = typeof args.get('load-unpacked') === 'string' ? args.get('load-unpacked') : null;
const evalJs = typeof args.get('eval') === 'string' ? args.get('eval') : null;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class Connection {
  constructor(wsUrl) {
    this.ws = new WebSocket(wsUrl);
    this.nextId = 1;
    this.pending = new Map();
    this.listeners = new Map();
  }

  async ready() {
    await new Promise((resolve, reject) => {
      this.ws.addEventListener('open', resolve, { once: true });
      this.ws.addEventListener('error', reject, { once: true });
    });
    this.ws.addEventListener('message', (event) => {
      const message = JSON.parse(event.data);
      if (message.id && this.pending.has(message.id)) {
        const { resolve, reject } = this.pending.get(message.id);
        this.pending.delete(message.id);
        if (message.error) reject(new Error(message.error.message));
        else resolve(message.result);
        return;
      }
      for (const handler of this.listeners.get(message.method) || []) handler(message.params);
    });
    return this;
  }

  send(method, params = {}) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  once(method, timeoutMs = 15000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`timeout waiting for ${method}`)), timeoutMs);
      const handler = (params) => {
        clearTimeout(timer);
        this.listeners.set(
          method,
          (this.listeners.get(method) || []).filter((entry) => entry !== handler)
        );
        resolve(params);
      };
      this.listeners.set(method, [...(this.listeners.get(method) || []), handler]);
    });
  }

  close() {
    try {
      this.ws.close();
    } catch {
      /* already gone */
    }
  }
}

async function browserConnection() {
  const version = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
  return new Connection(version.webSocketDebuggerUrl).ready();
}

async function loadUnpacked(path) {
  const connection = await browserConnection();
  try {
    const { id } = await connection.send('Extensions.loadUnpacked', { path });
    return id;
  } finally {
    connection.close();
  }
}

async function listTargets() {
  const response = await fetch(`http://127.0.0.1:${port}/json/list`);
  if (!response.ok) throw new Error(`could not list targets: ${response.status}`);
  return response.json();
}

async function manifestName(target) {
  const connection = await new Connection(target.webSocketDebuggerUrl).ready();
  try {
    await connection.send('Runtime.enable');
    const { result } = await connection.send('Runtime.evaluate', {
      expression: 'chrome.runtime.getManifest().name',
      returnByValue: true
    });
    return result.value;
  } finally {
    connection.close();
  }
}

async function findExtension(name) {
  for (const target of await listTargets()) {
    if (target.type !== 'service_worker' || !target.url.startsWith('chrome-extension://')) continue;
    try {
      if ((await manifestName(target)) === name) return target;
    } catch {
      /* a worker that is already gone: try the next one */
    }
  }
  return null;
}

async function openTarget(targetUrl) {
  const endpoint = `http://127.0.0.1:${port}/json/new?${encodeURIComponent(targetUrl)}`;
  let response = await fetch(endpoint, { method: 'PUT' });
  if (!response.ok) response = await fetch(endpoint);
  if (!response.ok) throw new Error(`could not open target: ${response.status}`);
  return response.json();
}

async function openOptionsPage(worker, pageName) {
  const connection = await new Connection(worker.webSocketDebuggerUrl).ready();
  try {
    await connection.send('Runtime.enable');
    const { result } = await connection.send('Runtime.evaluate', {
      expression: 'chrome.runtime.openOptionsPage().then(() => "opened").catch((e) => "err:" + e.message)',
      awaitPromise: true,
      returnByValue: true
    });
    if (result.value !== 'opened') throw new Error(String(result.value));
  } finally {
    connection.close();
  }
  for (let attempt = 0; attempt < 40; attempt += 1) {
    await sleep(250);
    const page = (await listTargets()).find(
      (entry) => entry.type === 'page' && entry.url.endsWith(pageName)
    );
    if (page) return page;
  }
  throw new Error(`service worker did not open ${pageName}`);
}

async function main() {
  if (loadPath) {
    const id = await loadUnpacked(loadPath);
    console.log(id);
    return;
  }

  if (findOnly) {
    const worker = await findExtension(findOnly);
    if (!worker) {
      console.error(`extension "${findOnly}" is not loaded`);
      process.exit(1);
    }
    console.log(worker.url.split('/')[2]);
    return;
  }

  let target;
  let pageName = '';
  if (viaSw) {
    pageName = typeof args.get('page') === 'string' ? args.get('page') : 'options.html';
    const worker = await findExtension(wantName);
    if (!worker) throw new Error(`extension "${wantName}" is not loaded`);
    target = await openOptionsPage(worker, pageName);
  } else {
    if (!url) {
      console.error('usage: --url <url> [--html f] [--png f] | --find <name> | --via-sw [--page options.html]');
      process.exit(2);
    }
    target = await openTarget(url);
  }

  const connection = await new Connection(target.webSocketDebuggerUrl).ready();
  try {
    await connection.send('Page.enable');
    await connection.send('Runtime.enable');
    if (!viaSw) {
      const loaded = connection.once('Page.loadEventFired').catch(() => null);
      await connection.send('Page.navigate', { url });
      await loaded;
    }
    await sleep(settle);

    if (outHtml) {
      const { result } = await connection.send('Runtime.evaluate', {
        expression: 'document.documentElement.outerHTML',
        returnByValue: true
      });
      writeFileSync(outHtml, result.value || '', 'utf8');
    }

    if (outPng) {
      await connection.send('Emulation.setDeviceMetricsOverride', {
        width,
        height,
        deviceScaleFactor: 1,
        mobile: false
      });
      const { data } = await connection.send('Page.captureScreenshot', {
        format: 'png',
        captureBeyondViewport: true
      });
      writeFileSync(outPng, Buffer.from(data, 'base64'));
    }

    if (evalJs) {
      // Escape hatch for tests: run an expression in the page and print its JSON.
      const { result = {} } = await connection.send('Runtime.evaluate', {
        expression: evalJs,
        awaitPromise: true,
        returnByValue: true
      });
      const payload = result.exceptionDetails
        ? { error: result.exceptionDetails.text || 'exception' }
        : { value: result.value === undefined ? null : result.value };
      console.log(`EVAL ${JSON.stringify(payload)}`);
    }

    const title = await connection.send('Runtime.evaluate', {
      expression: 'document.title',
      returnByValue: true
    });
    console.log(`ok ${target.url} — title="${title.result.value}"`);
  } finally {
    connection.close();
    await fetch(`http://127.0.0.1:${port}/json/close/${target.id}`).catch(() => {});
  }
}

await main();
