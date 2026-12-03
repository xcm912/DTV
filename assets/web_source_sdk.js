(() => {
  const token = __DTV_TOKEN__;
  const storage = new Map(Object.entries(__DTV_STORAGE__));
  const pending = new Map();
  let sequence = 0;
  function call(action, args) {
    if (pending.size >= 32) return Promise.reject(Error('网页请求过多'));
    const id = ++sequence;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(Error('网页请求超时'));
      }, 22000);
      pending.set(id, { resolve, reject, timer });
      const message = JSON.stringify({ token, id, action, args });
      if (window.DtvWebSource) window.DtvWebSource.postMessage(message);
      else window.chrome?.webview?.postMessage(message);
    });
  }
  window.__dtvWebReply = (id, reply) => {
    const job = pending.get(id);
    if (!job) return;
    pending.delete(id);
    clearTimeout(job.timer);
    if (reply.error) job.reject(Error(reply.error));
    else job.resolve(reply.value);
  };
  const updateStorage = (key, value) => {
    if (value === null) storage.delete(key);
    else storage.set(key, value);
    return call('store', { key, value });
  };
  const local = {
    get length() { return storage.size; },
    key: index => Array.from(storage.keys())[index] ?? null,
    getItem: key => storage.get(String(key)) ?? null,
    setItem: (key, value) => { updateStorage(String(key), String(value)).catch(() => {}); },
    removeItem: key => { updateStorage(String(key), null).catch(() => {}); },
    clear: () => { for (const key of storage.keys()) local.removeItem(key); },
  };
  Object.defineProperty(window, 'localStorage', { configurable: true, value: local });
  window.fm = {
    req: async (url, options = {}) => {
      try {
        const response = await call('req', { url, options });
        if (options.responseType === 'arraybuffer' && response.ok) {
          response.body = Uint8Array.from(atob(response.body), char => char.charCodeAt(0)).buffer;
        }
        return response;
      } catch (error) { return { ok: false, status: 0, error: error.message, body: '' }; }
    },
    play: (url, title, options = {}) => call('play', { url, title, headers: options.headers }),
    cache: {
      get: async (key, namespace = '') => local.getItem(namespace + ':' + key),
      set: (key, value, namespace = '') => updateStorage(namespace + ':' + key, String(value)),
      remove: (key, namespace = '') => updateStorage(namespace + ':' + key, null),
    },
    ui: { getViewport: async () => ({ width: innerWidth, height: innerHeight }), back: () => history.back() },
  };
  queueMicrotask(() => window.dispatchEvent(new Event('fmsdk')));
})();
