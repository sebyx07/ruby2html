// The Web Worker: Ruby, and nothing else. engine.js puts ruby.wasm's
// JavaScript in front of this file and starts both from a blob: URL, so the
// worker has the page's Content-Security-Policy.
//
// First message: { module, bundle }, the compiled interpreter and the gem's Ruby code.
// Every later one is a request for Playground.call (site/playground.rb).
// Answers: { result }, or { crashed } when this worker can't be used any more.
'use strict';

// ruby.wasm lets Ruby call JavaScript (`require 'js'`). The code run here may be
// somebody else's, so those imports are replaced: Ruby computes, and reaches
// neither the network nor the page. There is no option for it in the library.
const instantiate = WebAssembly.instantiate;
WebAssembly.instantiate = (module, imports) => {
  const bridge = imports['rb-js-abi-host'];
  for (const name of Object.keys(bridge)) {
    bridge[name] = () => { throw new Error('Ruby has no access to JavaScript on this page'); };
  }
  return instantiate.call(WebAssembly, module, imports);
};

let vm;

async function boot({ module, bundle }) {
  ({ vm } = await self['ruby-wasm-wasi'].DefaultRubyVM(module, { consolePrint: false }));
  vm.eval(bundle);
  return { version: vm.eval('"ruby2html #{Ruby2html::VERSION} on Ruby #{RUBY_VERSION}"').toString() };
}

// JSON is a valid single-quoted Ruby string once \ and ' are escaped, and
// plain ASCII once everything else is written as \uXXXX.
function rubyString(value) {
  const json = JSON.stringify(value)
    .replace(/[^\x20-\x7e]/g, (char) => `\\u${char.charCodeAt(0).toString(16).padStart(4, '0')}`);
  return `'${json.replace(/[\\']/g, '\\$&')}'`;
}

self.onmessage = async ({ data }) => {
  try {
    const result = vm ? JSON.parse(vm.eval(`Playground.call(${rubyString(data)})`).toString()) : await boot(data);
    self.postMessage({ result });
  } catch (error) {
    self.postMessage({ crashed: String(error?.message ?? error) });
  }
};
