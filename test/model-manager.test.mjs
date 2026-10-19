import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { once } from 'node:events';
import { endpoint, main, pullModel, readProgress, selectModel } from '../scripts/model-manager.mjs';

async function* chunks(...parts) {
  for (const part of parts) yield new TextEncoder().encode(part);
}

test('recommendation respects both budgets and falls back on small machines', () => {
  assert.equal(selectModel('auto', 8, 10).name, 'gemma4:e2b');
  assert.equal(selectModel('auto', 12, 12).name, 'gemma4:e4b');
  assert.equal(selectModel('auto', 16, 16).name, 'gemma4:12b');
  assert.equal(selectModel('auto', 16, 3).name, 'llama3.2:1b');
  assert.throws(() => selectModel('auto', 2, 20), /No catalogue model/);
  assert.throws(() => selectModel('gemma4:e2b', 7, 10), /exceeds/);
});

test('invalid budgets and arbitrary or cloud model names are rejected', async () => {
  for (const value of [0, -1, NaN, Infinity, undefined]) {
    assert.throws(() => selectModel('auto', value, 20), /positive number/);
    assert.throws(() => selectModel('auto', 20, value), /positive number/);
  }
  assert.throws(() => selectModel('gemma4:cloud', 100, 100), /Unknown model/);
  await assert.rejects(main(['pull', 'auto']), /memory-gib/);
  await assert.rejects(main(['pull', 'auto', '--memory-gib', '8']), /disk-gib/);
  await assert.rejects(main(['recommend', 'ignored']), /Robolog local model manager/);
  await assert.rejects(pullModel('http://127.0.0.1:1', 'gemma4:cloud'), /Unknown local model/);
});

test('only HTTP origins are accepted', () => {
  assert.equal(endpoint('http://localhost:11434/'), 'http://localhost:11434');
  assert.equal(endpoint('http://ollama:11434'), 'http://ollama:11434');
  for (const url of ['file:///tmp/models', 'http://u:p@localhost', 'http://localhost/api', 'http://localhost/?key=x', 'http://localhost/#x']) {
    assert.throws(() => endpoint(url), /HTTP\(S\) origin/);
  }
});

test('progress handles split records, CRLF, UTF-8, and no final newline', async () => {
  const events = [];
  const bytes = new TextEncoder().encode('{"status":"téléchargement"}\r\n{"status":"success"}');
  async function* split() { for (const byte of bytes) yield Uint8Array.of(byte); }
  await readProgress(split(), event => events.push(event));
  assert.deepEqual(events.map(event => event.status), ['téléchargement', 'success']);
});

test('HTTP-200 errors, truncated streams, invalid and oversized records fail', async () => {
  for (const [body, error] of [
    ['{"error":"not enough space"}\n', /not enough space/],
    ['{"status":"pulling manifest"}\n', /without confirmation/],
    ['', /without confirmation/],
    ['{"status":', /JSON/],
    ['{}\n', /Invalid Ollama/],
    ['x'.repeat(1024 * 1024 + 1), /Oversized/],
  ]) await assert.rejects(readProgress(chunks(body), () => {}), error);
});

test('pull uses the Ollama API and reports errors and cancellation', async t => {
  let request;
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const part of req) body += part;
    request = { method: req.method, path: req.url, body: JSON.parse(body) };
    res.setHeader('Content-Type', 'application/x-ndjson');
    if (request.body.model === 'gemma4:e4b') {
      res.writeHead(500).end('unsupported version');
    } else if (request.body.model === 'gemma4:12b') {
      res.write('{"status":"pulling manifest"}\n'); // deliberately never finishes
    } else {
      res.write('{"status":"pulling manifest"}\n{"sta');
      res.end('tus":"success"}\n');
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => { server.closeAllConnections(); server.close(); });
  const url = `http://127.0.0.1:${server.address().port}`;
  const events = [];
  await pullModel(url, 'gemma4:e2b', { onProgress: event => events.push(event.status) });
  assert.deepEqual(request, { method: 'POST', path: '/api/pull', body: { model: 'gemma4:e2b', stream: true } });
  assert.deepEqual(events, ['pulling manifest', 'success']);
  await assert.rejects(pullModel(url, 'gemma4:e4b'), /HTTP 500/);
  const controller = new AbortController();
  await assert.rejects(pullModel(url, 'gemma4:12b', {
    signal: controller.signal,
    onProgress: () => controller.abort(),
  }), /abort/i);
});
