'use strict';

// Plain node test for the SSE frame parser used by the service worker stream.
// Run: node extension/tests/sse.test.js

const assert = require('node:assert');
const { createParser, parseBlock } = require('../lib/sse.js');

let passed = 0;
const failures = [];

function check(name, fn) {
  try {
    fn();
    passed += 1;
  } catch (error) {
    failures.push(`${name}: ${error.message}`);
  }
}

function collect() {
  const seen = [];
  const parser = createParser((message) => seen.push(message));
  return { seen, parser };
}

check('a frame split mid-field still fires once', () => {
  const { seen, parser } = collect();
  parser.feed('event: seg');
  assert.strictEqual(seen.length, 0);
  parser.feed('ment\ndata: {"a":1}');
  assert.strictEqual(seen.length, 0);
  parser.feed('\n\n');
  assert.deepStrictEqual(seen, [{ event: 'segment', data: '{"a":1}', id: null }]);
});

check('two frames in one chunk both fire', () => {
  const { seen, parser } = collect();
  parser.feed('event: a\ndata: 1\n\nevent: b\ndata: 2\n\n');
  assert.deepStrictEqual(
    seen.map((message) => message.event),
    ['a', 'b']
  );
  assert.deepStrictEqual(
    seen.map((message) => message.data),
    ['1', '2']
  );
});

check('a keepalive comment is not an event', () => {
  const { seen, parser } = collect();
  parser.feed(': ping\n\n');
  assert.strictEqual(seen.length, 0);
});

check('multi-line data is joined with newlines', () => {
  const { seen, parser } = collect();
  parser.feed('event: x\ndata: line1\ndata: line2\n\n');
  assert.strictEqual(seen[0].data, 'line1\nline2');
});

check('a blank data field is preserved', () => {
  const { seen, parser } = collect();
  parser.feed('event: x\ndata:\n\n');
  assert.strictEqual(seen.length, 1);
  assert.strictEqual(seen[0].data, '');
});

check('CRLF frames parse the same as LF', () => {
  const { seen, parser } = collect();
  parser.feed('event: x\r\ndata: {"ok":true}\r\n\r\n');
  assert.deepStrictEqual(seen, [{ event: 'x', data: '{"ok":true}', id: null }]);
});

check('end() flushes a trailing frame with no blank line', () => {
  const { seen, parser } = collect();
  parser.feed('event: tail\ndata: {"n":1}');
  assert.strictEqual(seen.length, 0);
  parser.end();
  assert.deepStrictEqual(seen, [{ event: 'tail', data: '{"n":1}', id: null }]);
});

check('event and id default sensibly', () => {
  assert.deepStrictEqual(parseBlock('data: 1'), { event: 'message', data: '1', id: null });
  assert.strictEqual(parseBlock('id: 7'), null);
  assert.strictEqual(parseBlock(''), null);
});

check('pending reports the unparsed tail', () => {
  const { parser } = collect();
  parser.feed('event: x\ndata: 1');
  assert.strictEqual(parser.pending, 'event: x\ndata: 1'.length);
  parser.feed('\n\n');
  assert.strictEqual(parser.pending, 0);
});

if (failures.length > 0) {
  console.error(`sse parser: ${failures.length} failing\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log(`sse parser: ${passed} passed`);
