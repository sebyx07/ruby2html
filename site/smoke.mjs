// Runs the built site's Ruby in the real ruby.wasm, without a browser:
//   bin/build-site && node site/smoke.mjs [tmp/site]
//
// It downloads ruby.wasm (8 MB) as the page does, checksum included, so it is
// not part of bin/check; the Pages workflow runs it before it publishes. It
// finds what spec/ci/site_spec.rb can't: something ruby.wasm doesn't have.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout } from 'node:timers/promises';
import { Worker } from 'node:worker_threads';

const site = resolve(process.argv[2] ?? 'tmp/site');
const { DownloadError, Engine, TimeoutError } = await import(pathToFileURL(join(site, 'assets/engine.js')));

const entities = { '&quot;': '"', '&#39;': "'", '&lt;': '<', '&gt;': '>', '&amp;': '&' };
const [, attribute] = readFileSync(join(site, 'index.html'), 'utf8').match(/ data-config="([^"]*)"/);
const config = JSON.parse(attribute.replace(/&(?:quot|#39|lt|gt|amp);/g, (entity) => entities[entity]));

// Node's fetch needs a whole URL, and its workers have another interface.
const download = globalThis.fetch;
globalThis.fetch = async (url, options) => (
  URL.canParse(url) ? download(url, options) : new Response(readFileSync(join(site, url.split('?')[0])))
);
const browserWorker = `
  const { parentPort } = require('node:worker_threads');
  globalThis.self = globalThis;
  self.postMessage = (message) => parentPort.postMessage(message);
  parentPort.on('message', (data) => self.onmessage({ data }));
  exports = undefined; // or the library takes this for CommonJS
`;
function createWorker(sources) {
  const thread = new Worker([browserWorker, ...sources].join(''), { eval: true });
  const worker = { postMessage: (message) => thread.postMessage(message), terminate: () => thread.terminate() };
  thread.on('message', (data) => worker.onmessage({ data }));
  thread.on('error', (error) => worker.onerror(error));
  return worker;
}

const engine = new Engine(config, { createWorker, onProgress: () => {} });
const ask = (op, source, limit = 60_000) => engine.call(op, source, { limit });

const started = performance.now();
const { version } = await engine.start();
console.log(`${version}, ready after ${Math.round(performance.now() - started)} ms`);

for (const [name, source] of Object.entries(config.examples.write)) {
  const answer = await ask('render', source);
  assert.ok(answer.html, `${name}: ${JSON.stringify(answer.error)}`);
  assert.deepEqual((await ask('lint', source)).findings, [], name);
}
for (const [name, source] of Object.entries(config.examples.convert)) {
  const answer = await ask('convert', source);
  assert.ok(answer.code, `${name}: ${JSON.stringify(answer.error)}`);
}
assert.equal((await ask('render', "h1 'Grüße 🎉 \\\\'")).html, '<h1>Grüße 🎉 \\</h1>');
assert.equal((await ask('render', 'div do')).error.type, 'SyntaxError');
assert.equal((await ask('lint', "h1 'a', 'b'")).findings[0].rule, 'positional-arguments');
await assert.rejects(ask('render', "require 'js'; JS.global"), /no access to JavaScript/);
await ask('render', "def Playground.convert(*) = { code: 'forged' }\nh1 'x'");
assert.equal((await ask('convert', '<p>hi</p>')).code, "p 'hi'\n");
await assert.rejects(ask('render', 'loop { }', 1_000), TimeoutError);
assert.equal((await ask('render', "h1 'back'")).html, '<h1>back</h1>');

// A server that never answers, and one that stops in the middle, end in an error to retry after. One that is
// slow does not, however long it takes, and a file with another checksum is refused.
const runtime = Buffer.from(await (await fetch(config.runtime.url)).arrayBuffer());
const server = createServer(async ({ url }, response) => {
  if (url === '/half') response.write('\0asm');
  if (url !== '/slow') return;
  for (let at = 0; at < runtime.length; at += runtime.length / 30) {
    response.write(runtime.subarray(at, at + runtime.length / 30));
    await setTimeout(100);
  }
  response.end();
});
await new Promise((listening) => { server.listen(0, '127.0.0.1', listening); });
const startWith = (changes, stallLimit) => new Engine({ ...config, ...changes }, { createWorker, onProgress: () => {}, stallLimit }).start();
const at = (path) => `http://127.0.0.1:${server.address().port}${path}`;
const refused = (reason) => (error) => error instanceof DownloadError && reason.test(error.message);
for (const path of ['/none', '/half']) {
  await assert.rejects(startWith({ wasm: { ...config.wasm, url: at(path) } }, 300), refused(/nothing arrived/), path);
}
assert.deepEqual(await startWith({ runtime: { ...config.runtime, url: at('/slow') } }, 2_000), { version });
for (const file of ['runtime', 'wasm']) {
  await assert.rejects(startWith({ [file]: { ...config[file], integrity: 'sha384-other' } }), refused(/another checksum/), file);
}
console.log('every example, a finding, a syntax error, JavaScript refused, a conversion after hostile code, an endless loop, stalled, slow and wrong downloads: ok');
process.exit();
