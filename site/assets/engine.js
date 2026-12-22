// Downloads ruby.wasm, runs it in a Web Worker, and replaces the worker when
// the code in it doesn't come back. No DOM here: the page is app.js.

export class DownloadError extends Error {}
export class TimeoutError extends Error {}
export class CrashError extends Error {}

const BOOT_LIMIT = 90_000; // a slow phone needs a while
const STALL_LIMIT = 30_000; // without a single byte, however slow the connection

export class Engine {
  #config;
  #createWorker;
  #onProgress;
  #stallLimit;
  #parts;
  #worker;
  #ranCode = false; // the worker ran the code in the editor, which can redefine anything in it
  #queue = Promise.resolve();

  // createWorker(sources) starts a worker from JavaScript sources.
  constructor(config, { createWorker, onProgress, stallLimit = STALL_LIMIT }) {
    this.#config = config;
    this.#createWorker = createWorker;
    this.#onProgress = onProgress;
    this.#stallLimit = stallLimit;
  }

  static get supported() {
    return typeof WebAssembly === 'object' && 'compileStreaming' in WebAssembly;
  }

  // Resolves to { version } when Ruby is ready; call it again after a failure.
  async start() {
    return (await this.#ready()).info;
  }

  // One request at a time. `wanted` is asked when its turn comes, so that a
  // newer edit replaces the ones still waiting; those resolve to null.
  call(op, source, { limit, wanted = () => true }) {
    const job = this.#queue.then(() => (wanted() ? this.#perform({ op, source }, limit) : null));
    this.#queue = job.catch(() => {});
    return job;
  }

  async #perform(request, limit) {
    // Code from a shared link must not choose what a later conversion prints: that is
    // code to take along. `lint` stays, after every render, with the worker that ran
    // the code: findings that it forges are about itself, and a new worker each time
    // would take 0.6 s and more, a second one another 250 MB.
    if (request.op === 'convert' && this.#ranCode) this.#drop((await this.#ready()).worker);
    const { worker } = await this.#ready();
    try {
      this.#ranCode ||= request.op === 'render';
      return await answer(worker, request, limit);
    } catch (error) {
      this.#drop(worker);
      this.#ready().catch(() => {}); // warm for the next call, which reports a failure
      throw error;
    }
  }

  #drop(worker) {
    worker.terminate();
    this.#worker = null;
    this.#ranCode = false;
  }

  #ready() {
    this.#worker ??= this.#boot().catch((error) => {
      this.#worker = null;
      throw error;
    });
    return this.#worker;
  }

  async #boot() {
    this.#parts ??= this.#download().catch((error) => {
      this.#parts = null;
      throw error;
    });
    const { runtime, script, bundle, module } = await this.#parts;
    const worker = this.#createWorker([runtime, '\n', script]);
    try {
      return { worker, info: await answer(worker, { module, bundle }, BOOT_LIMIT) };
    } catch (error) {
      worker.terminate();
      throw error;
    }
  }

  async #download() {
    const { runtime, wasm, worker, bundle } = this.#config;
    const text = async (url) => new Response(await this.#get(url)).text();
    try {
      const [runtimeBytes, script, bundleText, module] = await Promise.all([
        this.#get(runtime.url).then((body) => verified(body, runtime)), text(worker), text(bundle), this.#compile(wasm),
      ]);
      return { runtime: new TextDecoder().decode(runtimeBytes), script, bundle: bundleText, module };
    } catch (error) {
      throw new DownloadError(error.message);
    }
  }

  // The body of `url` as a stream. A connection can stall for good without an
  // error; then the request, or the reading of its body, fails here.
  async #get(url, onBytes = () => {}) {
    const stalled = new AbortController();
    const reason = new Error(`nothing arrived for ${this.#stallLimit / 1000} seconds`);
    let timer;
    const expectMore = () => {
      clearTimeout(timer);
      timer = setTimeout(() => stalled.abort(reason), this.#stallLimit);
    };
    expectMore();
    try {
      const response = await fetch(url, { credentials: 'omit', signal: stalled.signal });
      if (!response.ok) throw new Error(`${url} answered ${response.status}`);
      return response.body.pipeThrough(new TransformStream({
        transform(chunk, controller) {
          expectMore();
          onBytes(chunk.length);
          controller.enqueue(chunk);
        },
        flush: () => clearTimeout(timer),
      }));
    } catch (error) {
      clearTimeout(timer);
      throw error;
    }
  }

  // Compiles while it downloads; the digest is checked before the module is used.
  async #compile(file) {
    let received = 0;
    const body = await this.#get(file.url, (count) => {
      received += count;
      this.#onProgress(Math.min(received / file.bytes, 1));
    });
    const [toCompile, toCheck] = body.tee();
    const headers = { 'Content-Type': 'application/wasm' };
    const module = WebAssembly.compileStreaming(new Response(toCompile, { headers }));
    module.catch(() => {}); // a failed download is reported by the next line, which knows why
    await verified(toCheck, file);
    return module;
  }
}

// The bytes of a pinned file. Not with fetch's own `integrity` option: it hides
// the body until all of it has arrived, so there would be no progress to show,
// and no telling a slow connection from a stalled one.
async function verified(body, { url, integrity }) {
  const bytes = await new Response(body).arrayBuffer();
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-384', bytes));
  if (`sha384-${btoa(String.fromCharCode(...digest))}` !== integrity) throw new Error(`${url} has another checksum`);
  return bytes;
}

function answer(worker, message, limit) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new TimeoutError(`no answer after ${limit / 1000} seconds`)), limit);
    const settle = (callback) => (event) => { clearTimeout(timer); callback(event); };
    worker.onmessage = settle(({ data }) => ('result' in data ? resolve(data.result) : reject(new CrashError(data.crashed))));
    worker.onerror = settle((event) => reject(new CrashError(event.message ?? 'the worker did not start')));
    worker.postMessage(message);
  });
}
