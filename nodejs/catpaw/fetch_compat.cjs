'use strict';

function install() {
  if (typeof WebAssembly !== 'undefined' && !process.execArgv.includes('--jitless')) return;
  // Replace the lazy undici globals BEFORE axios/Fastify or a source reads them.
  // Even reading Node 18/22's Request/Response can initialize its WASM parser.
  const fetch = require('node-fetch');
  for (const [name, value] of Object.entries({
    fetch, Headers: fetch.Headers, Request: fetch.Request, Response: fetch.Response,
    FormData: require('form-data'),
  })) {
    // Delete Node's lazy accessor first; redefining it directly can invoke it
    // through the global object's interceptor and initialize undici anyway.
    delete globalThis[name];
    Object.defineProperty(globalThis, name, { value, writable: true, configurable: true });
  }
  // Newer Node releases also lazily load undici through navigator. NodeMobile
  // 18 does not expose this browser global; keep that behavior for jitless CI.
  if (Object.getOwnPropertyDescriptor(globalThis, 'navigator')) {
    delete globalThis.navigator;
    Object.defineProperty(globalThis, 'navigator', { value: undefined, configurable: true });
  }
}

module.exports = { install };
