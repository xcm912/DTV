(() => {
  const token = __DTV_TOKEN__;
  if (window.top !== window || window.__dtvWebToken === token) return;
  window.__dtvWebToken = token;
  const storage = new Map(Object.entries(__DTV_STORAGE__));
  const pending = new Map();
  const queued = [];
  let sequence = 0;
  function drain() {
    while (pending.size < 24 && queued.length) {
      const job = queued.shift();
      const {id, action, args, resolve, reject} = job;
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(Error('网页请求超时'));
        drain();
      }, 22000);
      pending.set(id, {resolve, reject, timer});
      const message = JSON.stringify({token, id, action, args});
      if (window.DtvWebSource) window.DtvWebSource.postMessage(message);
      else window.chrome?.webview?.postMessage(message);
    }
  }
  function call(action, args) {
    if (queued.length >= 256) return Promise.reject(Error('网页请求过多'));
    const id = ++sequence;
    return new Promise((resolve, reject) => {
      const job = {id, action, args, resolve, reject};
      if (action === 'play') queued.unshift(job);
      else queued.push(job);
      drain();
    });
  }
  window.__dtvWebReply = (id, reply) => {
    const job = pending.get(id);
    if (!job) return;
    pending.delete(id);
    clearTimeout(job.timer);
    if (reply.error) job.reject(Error(reply.error));
    else job.resolve(reply.value);
    drain();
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
  if (!window.__dtvKeepOriginStorage) {
    try { Object.defineProperty(window, 'localStorage', { configurable: true, value: local }); } catch (_) {}
  }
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
    play: (url, title, options = {}) => call('play', {
      url, title, headers: options.headers,
      fullscreen: options.fullscreen === true,
      position: options.position,
      episodes: options.episodes, index: options.index,
    }),
    // vodInline multi-episode push (bili-1k4 and other FongMi
    // web sources): episodes carry mediaUrl when already
    // resolved (often a data: DASH manifest) and resolve:true
    // plus a page url otherwise, resolved lazily through
    // window.__fmWebHomeInlineResolver. Convert to fm.play
    // with the resolved episodes; resolve the marked episode
    // first when it has no mediaUrl yet.
    vodInline: async (payload = {}) => {
      const eps = Array.isArray(payload.episodes) ? payload.episodes : [];
      const playable = ep => ep && (ep.mediaUrl || (ep.resolve === false && ep.url));
      let index = eps.findIndex(ep => payload.mark && (ep.name === payload.mark || ep.title === payload.mark));
      if (index < 0) index = eps.findIndex(playable);
      if (index < 0) index = 0;
      const resolveEp = async ep => {
        if (playable(ep)) return { url: ep.mediaUrl || ep.url, headers: ep.headers };
        const resolver = window.__fmWebHomeInlineResolver;
        if (typeof resolver === 'function') {
          const hit = await resolver(ep);
          if (hit && hit.url) return { url: hit.url, headers: hit.headers };
        }
        return null;
      };
      const current = eps[index] ? await resolveEp(eps[index]) : null;
      if (!current) throw Error('网页未返回可播放的 HTTP(S) 地址');
      const episodes = [];
      let currentIndex = 0;
      for (let i = 0; i < eps.length; i++) {
        const ep = eps[i];
        if (!playable(ep) && i !== index) continue;
        if (i === index) currentIndex = episodes.length;
        episodes.push({
          url: i === index ? current.url : (ep.mediaUrl || ep.url),
          title: ep.name || ep.title || ('第' + (i + 1) + '集'),
          headers: i === index ? current.headers : ep.headers,
        });
      }
      return window.fm.play(current.url,
        payload.vod_name || payload.title || document.title,
        { headers: current.headers, episodes, index: currentIndex, fullscreen: true });
    },
    cache: {
      get: async (key, namespace = '') => local.getItem(namespace + ':' + key),
      set: (key, value, namespace = '') => updateStorage(namespace + ':' + key, String(value)),
      remove: (key, namespace = '') => updateStorage(namespace + ':' + key, null),
    },
    ui: { getViewport: async () => ({ width: innerWidth, height: innerHeight }), back: () => history.back() },
  };
  // Preserve cookies and same-origin requests; route cross-origin fetches through
  // the native bridge so web sources can call their media APIs without CORS.
  const fetch = window.fetch?.bind(window);
  if (fetch) window.fetch = async (input, options = {}) => {
    const address = new URL(input instanceof Request ? input.url : String(input), document.baseURI);
    if (address.origin === location.origin || !/^https?:$/.test(address.protocol)) return fetch(input, options);
    if (options.signal?.aborted) throw new DOMException('Aborted', 'AbortError');
    const request = new Request(input instanceof Request ? input : address.href, options);
    const headers = Object.fromEntries(request.headers);
    const body = request.method === 'GET' || request.method === 'HEAD' ? undefined : await request.text();
    const value = await window.fm.req(address.href, {headers, body, method: request.method, responseType:'arraybuffer'});
    if (!value.status) throw Error(value.error || '网页请求失败');
    return new Response([204,205,304].includes(value.status) ? null : value.body, {status: value.status, headers: value.headers});
  };
  const frames = new WeakSet();
  function connectFrame(frame) {
    if (!frames.has(frame)) {
      frames.add(frame);
      frame.addEventListener('load', () => connectFrame(frame));
    }
    try {
      const view = frame.contentWindow;
      if (!view || view.location.origin !== location.origin) return;
      if (view.__dtvFrameBridge === token) return;
      view.__dtvFrameBridge = token;
      view.fm = {
        ...window.fm,
        req: (url, options) => window.fm.req(new URL(url, view.document.baseURI).href, options),
      };
      view.dispatchEvent(new view.Event('fmsdk'));
    } catch (_) {}
  }
  const connectFrames = () => document.querySelectorAll('iframe').forEach(connectFrame);
  new MutationObserver(connectFrames).observe(document, {childList: true, subtree: true});
  connectFrames();
  queueMicrotask(() => window.dispatchEvent(new Event('fmsdk')));
})();
