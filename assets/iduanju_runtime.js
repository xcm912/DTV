function iduanjuRun(spec, load) {
  const state = Object.assign(Object.create(null), spec.state);
  const pending = [];
  let stopWaiting;
  const waiting = new Promise(resolve => { stopWaiting = resolve; });
  let checkpointScheduled = false;
  const base = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const fromHex = hex => (String(hex).match(/.{2}/g) || []).map(x => parseInt(x, 16));
  const hex = data => data.map(x => x.toString(16).padStart(2,'0')).join('');
  const utf8 = s => Array.from(encodeURIComponent(String(s)).replace(/%([0-9A-F]{2})/g,
    (_, x) => String.fromCharCode(parseInt(x, 16))), c => c.charCodeAt(0));
  const unutf8 = b => decodeURIComponent(b.map(x => '%' + x.toString(16).padStart(2, '0')).join(''));
  const from64 = s => {
    let v = 0, bits = 0;
    const out = [];
    for (const c of String(s).replace(/[\s=]/g, '').replace(/-/g, '+').replace(/_/g, '/')) {
      const a = base.indexOf(c);
      if (a < 0) throw Error('Base64 无效');
      v = (v << 6) | a;
      bits += 6;
      if (bits >= 8) { bits -= 8; out.push(v >> bits & 255); }
    }
    return out;
  };
  const to64 = b => {
    let out = '';
    for (let i=0; i<b.length; i+=3) {
      const a=b[i], x=b[i+1] || 0, y=b[i+2] || 0;
      out += base[a>>2]+base[(a&3)*16+(x>>4)]+(i+1<b.length?base[(x&15)*4+(y>>6)]:'=')+(i+2<b.length?base[y&63]:'=');
    }
    return out;
  };
  const decode = (value, encoding) => encoding === 'hex' ? fromHex(value) :
    encoding === 'base64' ? from64(value) : utf8(value);
  const encode = (value, encoding) => encoding === 'hex' ? hex(value) :
    encoding === 'base64' ? to64(value) : unutf8(value);
  let now = spec.now;
  const exchange = (kind, data) => {
    const key = JSON.stringify([kind, data]);
    if (Object.hasOwn(spec.responses, key)) {
      const result = spec.responses[key];
      if (kind === 'http' && typeof result.elapsedMs === 'number') {
        now = Math.max(now, spec.now + result.elapsedMs);
      }
      if (result.error) throw Error(result.error);
      return result.value;
    }
    if (pending.length < 32 && !pending.some(x => x.key === key)) pending.push({key, kind, data});
    if (kind === 'http') {
      // An unanswered request remains pending. Throw only after the host
      // really returns an error, so fallback branches cannot run early.
      if (!checkpointScheduled) {
        checkpointScheduled = true;
        let count = -1, idle = 0;
        const checkpoint = () => {
          idle = count === pending.length ? idle + 1 : 0;
          count = pending.length;
          if (idle >= 4) stopWaiting(null);
          else Promise.resolve().then(checkpoint);
        };
        Promise.resolve().then(checkpoint);
      }
      return new Promise(() => {});
    }
    throw Error('等待宿主');
  };
  let seed = spec.seed;
  Math.random = () => (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296;
  const RealDate = Date;
  globalThis.Date = class extends RealDate {
    constructor(...args) { super(...(args.length ? args : [now])); }
    static now() { return now; }
  };
  for (const fn of [function(){}, async function(){}, function*(){}, async function*(){}]) {
    Object.defineProperty(Object.getPrototypeOf(fn), 'constructor', {value: undefined});
  }
  for (const key of ['eval', 'Function', 'fetch', 'XMLHttpRequest', 'WebSocket', 'Worker']) {
    Object.defineProperty(globalThis, key, {value: undefined});
  }
  let entropyOffset = 0;
  const randomHex = size => {
    size = Math.min(256, Number(size) || 0);
    const end = entropyOffset + size * 2;
    if (size < 0 || end > spec.entropy.length) throw Error('随机数据超出限制');
    const value = spec.entropy.slice(entropyOffset, end);
    entropyOffset = end;
    return value;
  };
  const host = Object.freeze({
    http: Object.freeze({
      request: async o => exchange('http', o || {}),
      get: async (url, o) => exchange('http', {...o, url, method:'GET'}),
      post: async (url, body, o) => exchange('http', {...o, url, body, method:'POST'}),
      allowed: url => exchange('allowed', String(url))
    }),
    storage: Object.freeze({
      get: key => spec.storage ? state[String(key)] : undefined,
      set: (key, value) => { if (spec.storage && String(key).length <= 200) state[String(key)] = value; },
      remove: key => { if (spec.storage) delete state[String(key)]; }
    }),
    crypto: Object.freeze({
      md5: (text, opt) => exchange('digest', ['md5', text, opt]),
      sha1: (text, opt) => exchange('digest', ['sha1', text, opt]),
      sha256: (text, opt) => exchange('digest', ['sha256', text, opt]),
      sha512: (text, opt) => exchange('digest', ['sha512', text, opt]),
      aes: options => exchange('aes', options),
      hmac: (alg, key, data, opt) => exchange('hmac', [alg, key, data, opt]),
      randomHex
    }),
    codec: Object.freeze({
      convert: (data, from, to) => encode(decode(data, from), to),
      base64Encode: (data, opt) => to64(decode(data, opt?.from)),
      base64Decode: (data, opt) => encode(from64(data), opt?.to),
      hexEncode: (data, opt) => hex(decode(data, opt?.from)),
      hexDecode: data => unutf8(fromHex(data))
    }),
    html: Object.freeze({
      parse: text => {
        const wrap = html => ({
          text: () => exchange('html', [html, '', 'text']),
          html: () => exchange('html', [html, '', 'inner']),
          outerHtml: () => html,
          attr: attr => exchange('html', [html, '', String(attr)]),
          select: css => exchange('html', [html, String(css), 'select']).map(wrap),
          selectFirst: css => exchange('html', [html, String(css), 'select']).slice(0,1).map(wrap)[0] || null
        });
        return wrap(String(text));
      }
    }),
    url: Object.freeze({
      resolve: (base, relative) => exchange('url', [base, relative]),
      encodeForm: obj => Object.keys(obj || {}).map(k =>
        encodeURIComponent(k) + '=' + encodeURIComponent(obj[k] ?? '')).join('&')
    }),
    settings: Object.freeze({...spec.settings, get: key => spec.settings[String(key)]}),
    log() {},
    error(code, message) { return Error(String(message ?? code)); }
  });
  globalThis.console = Object.freeze({log: host.log, info: host.log, warn: host.log, error: host.log});
  const action = (async () => {
    let value, error;
    try {
      const plugin = load(host);
      if (typeof plugin?.init === 'function') await plugin.init({});
      if (!Object.hasOwn(plugin, spec.action) || typeof plugin[spec.action] !== 'function') {
        throw Error('插件未实现 ' + spec.action);
      }
      value = await plugin[spec.action](spec.args);
    } catch (e) { error = String(e.message || e).slice(0, 500); }
    return {value, error, state};
  })();
  return Promise.race([action, waiting]).then(result => {
    const synchronous = pending.filter(request => request.kind !== 'http');
    return JSON.stringify(synchronous.length ? {pending: synchronous} :
      result === null ? {pending} : result);
  });
}
