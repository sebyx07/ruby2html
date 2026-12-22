// Downloads ruby.wasm, runs it in a Web Worker, and replaces the worker when
// the code in it doesn't come back. No DOM here: the page is app.js.

export class DownloadError extends Error {}
export class TimeoutError extends Error {}
export class CrashError extends Error {}

const BOOT_LIMIT = 90_000; // a slow phone needs a while

export class Engine {
  #config;
  #createWorker;
  #onProgress;
  #parts;
  #worker;
  #ranCode = false; // the worker ran the code in the editor, which can redefine anything in it
  #queue = Promise.resolve();

  // createWorker(sources) starts a worker from JavaScript sources.
  constructor(config, { createWorker, onProgress }) {
    this.#config = config;
    this.#createWorker = createWorker;
    this.#onProgress = onProgress;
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
    // Code from a shared link must not choose what a later conversion prints.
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
    const [runtimeText, script, bundleText, module] = await Promise.all([
      text(runtime.url, { integrity: runtime.integrity }), text(worker), text(bundle), this.#compile(wasm),
    ]);
    return { runtime: runtimeText, script, bundle: bundleText, module };
  }

  // fetch's own `integrity` option hides the body until all of it has arrived,
  // which leaves nothing to show for 8 MB. So the digest is checked here, before
  // the module is used, and it compiles while it downloads.
  async #compile({ url, bytes, integrity }) {
    const response = await get(url);
    let received = 0;
    const counted = response.body.pipeThrough(new TransformStream({
      transform: (chunk, controller) => {
        received += chunk.length;
        this.#onProgress(Math.min(received / bytes, 1));
        controller.enqueue(chunk);
      },
    }));
    const [toCompile, toCheck] = counted.tee();
    const headers = { 'Content-Type': 'application/wasm' };
    try {
      const [module, data] = await Promise.all([
        WebAssembly.compileStreaming(new Response(toCompile, { headers })), new Response(toCheck).arrayBuffer(),
      ]);
      const digest = new Uint8Array(await crypto.subtle.digest('SHA-384', data));
      if (`sha384-${btoa(String.fromCharCode(...digest))}` !== integrity) throw new Error(`${url} has another checksum`);
      return module;
    } catch (error) {
      throw new DownloadError(error.message);
    }
  }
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

async function get(url, options = {}) {
  try {
    const response = await fetch(url, { credentials: 'omit', ...options });
    if (!response.ok) throw new Error(`${url} answered ${response.status}`);
    return response;
  } catch (error) {
    throw new DownloadError(error.message);
  }
}

async function text(url, options) {
  return (await get(url, options)).text();
}
