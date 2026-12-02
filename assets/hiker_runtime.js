// Each attempt has its own globals. Dart mediates requests and supplies cached responses.
function hikerRun(spec) {
  const NativeDate = globalThis.Date;
  function Date(...args) {
    if (!new.target) return new NativeDate(spec.now).toString();
    return new NativeDate(...(args.length ? args : [spec.now]));
  }
  Date.prototype = NativeDate.prototype;
  Date.now = () => spec.now;
  Date.parse = NativeDate.parse;
  Date.UTC = NativeDate.UTC;
  const Math = Object.create(globalThis.Math);
  let seed = spec.seed;
  Math.random = () => (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296;

  const own = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
  const MY_URL = spec.url, MY_PAGE = spec.page, MY_RULE = spec.rule;
  const MY_PARAMS = { url: spec.url, keyword: spec.keyword };
  const HOST = spec.host, KEY = spec.keyword, MY_KEYWORD = KEY, MY_TITLE = MY_RULE.title, input = spec.url;
  const getParam = key => {
    for (const pair of (MY_URL.split('?')[1] || '').split('#')[0].split('&')) {
      const separator = pair.indexOf('=');
      if (separator >= 0 && pair.slice(0, separator) === key) {
        return decodeURIComponent(pair.slice(separator + 1));
      }
    }
    return '';
  };
  const MOBILE_UA = 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36';
  const PC_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36';
  const state = Object.assign(Object.create(null), spec.state);
  const getMyVar = (key, fallback = '') => own(state, key) ? state[key] : fallback;
  const putMyVar = (key, value) => {
    key = String(key);
    if (key.length <= 160 && JSON.stringify(value)?.length <= 280000 &&
        (own(state, key) || Object.keys(state).length < 160)) state[key] = value;
  };
  const clearMyVar = key => delete state[key];
  const getVar = getMyVar, clearVar = clearMyVar;
  const putVar = (key, value) => putMyVar(key,
    typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value));
  const getItem = getMyVar, setItem = putMyVar, clearItem = clearMyVar;
  const storage0 = { getItem, setItem, removeItem: clearItem };
  const refreshPage = () => {};
  const log = () => {}, print = log, logError = log;
  const addListener = () => {}, setPageTitle = () => {};
  const getHome = url => String(url).match(/^https?:\/\/[^/]+/i)?.[0] || '';
  const path = url => String(url).replace(/^hiker:\/\/page\//, '').split(/[?#]/, 1)[0];
  const js = code => String(code).replace(/^\s*(?:js:|@js:)/, '');

  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function base64Decode(value) {
    const source = String(value).replace(/[\s=]/g, '').replace(/-/g, '+').replace(/_/g, '/');
    let bits = 0, accumulator = 0, result = '';
    for (const ch of source) {
      const n = alphabet.indexOf(ch);
      if (n < 0) throw Error('无效的 Base64');
      accumulator = (accumulator << 6) | n;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        result += '%' + ((accumulator >> bits) & 255).toString(16).padStart(2, '0');
      }
    }
    return decodeURIComponent(result);
  }
  function base64Encode(value) {
    const bytes = encodeURIComponent(value).replace(/%([0-9A-F]{2})/g,
      (_, hex) => String.fromCharCode(parseInt(hex, 16)));
    let result = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const a = bytes.charCodeAt(i), b = bytes.charCodeAt(i + 1), c = bytes.charCodeAt(i + 2);
      result += alphabet[a >> 2] + alphabet[((a & 3) << 4) | (b >> 4)];
      result += i + 1 < bytes.length ? alphabet[((b & 15) << 2) | (c >> 6)] : '=';
      result += i + 2 < bytes.length ? alphabet[c & 63] : '=';
    }
    return result;
  }
  const atob = base64Decode, btoa = base64Encode;
  const hexToBytes = value => {
    const hex = String(value).replace(/\s+/g, '');
    if (hex.length % 2 || !/^[\da-f]*$/i.test(hex)) return [];
    const bytes = [];
    for (let i = 0; i < hex.length; i += 2) bytes.push(parseInt(hex.slice(i, i + 2), 16));
    return bytes;
  };

  const pending = [];
  const pause = {};
  function fetchOne(address, options, batch) {
    const method = String(options?.method || 'GET').toUpperCase();
    const url = String(address || '');
    let headers = options?.headers;
    const value = options?.body;
    const body = value == null ? null : typeof value === 'string' ? value : JSON.stringify(value);
    if (value && typeof value === 'object' &&
        !Object.keys(headers || {}).some(name => name.toLowerCase() === 'content-type')) {
      headers = { ...headers, 'Content-Type': 'application/json' };
    }
    const toHex = options?.toHex === true;
    const key = JSON.stringify([method, url, headers || null, body, toHex]);
    if (own(spec.responses, key)) return spec.responses[key];
    if (key.length <= 32768 && pending.length < 24 && (batch || !pending.length)) {
      if (!pending.some(request => request.key === key)) {
        pending.push({ key, url, method, headers, body, toHex, timeout: Number(options?.timeout) });
      }
    }
    throw pause;
  }
  const fetch = (url, options) => fetchOne(url, options, false);
  const request = fetch, fetchPC = fetch;
  const post = (url, options) => fetch(url, { ...options, method: 'POST' });
  function batchFetch(requests) {
    if (pending.length) throw pause;
    const results = requests.slice(0, 24).map(r => {
      try { return fetchOne(r.url || r, r.options || r, true); }
      catch (error) { if (error !== pause) throw error; return ''; }
    });
    if (pending.length) throw pause;
    return results;
  }

  let items = [];
  const setResult = value => { items = Array.isArray(value) ? value : value?.data || []; };
  const setHomeResult = setResult, setSearchResult = setResult;
  const modules = Object.create(null);
  const pages = Object.fromEntries((MY_RULE.pages || []).map(page => [page.path, page.rule]));
  function require(name) {
    const moduleName = path(name);
    if (own(modules, moduleName)) return modules[moduleName].exports;
    const code = own(pages, moduleName) ? pages[moduleName] : undefined;
    if (typeof code !== 'string') throw Error('规则未附带模块 ' + moduleName);
    const module = { exports: {} };
    modules[moduleName] = module;
    const scope = Object.assign((...args) => $(...args), $);
    Object.defineProperty(scope, 'exports', {
      get: () => module.exports,
      set: value => { module.exports = value; },
    });
    try {
      const returned = evaluateModule(scope, module, code);
      if (returned && typeof returned === 'object' && !Object.keys(module.exports || {}).length) {
        module.exports = returned;
      }
      return module.exports;
    } catch (error) {
      delete modules[moduleName];
      throw error;
    }
  }
  function evaluateModule($, module, code) {
    const exports = module.exports;
    return eval(js(code));
  }
  const call = (fn, args) => '(' + String(fn) + ').apply(null,' + JSON.stringify(args) + ')';
  const $ = (url = 'hiker://empty') => ({
    lazyRule: (fn, ...args) => url + '@lazyRule=.js:' + call(fn, args),
    rule: (fn, ...args) => url + '@rule=js:' + call(fn, args),
  });
  $.require = require;
  $.toString = call;

  let result, error;
  try {
    const code = js(spec.code);
    if (spec.action !== 'lazy' && MY_RULE.preRule) {
      // The page reads definitions from the pre-rule in its own declaration scope.
      result = eval(js(MY_RULE.preRule) + '\n;(() => eval(' + JSON.stringify(code) + '))();');
    } else {
      result = eval(code);
    }
  } catch (e) {
    if (e !== pause) error = String(e).slice(0, 500);
  }
  if (pending.length) return JSON.stringify({ pending });
  if (error) return JSON.stringify({ error });
  if (Array.isArray(result) && !items.length) items = result;
  items = Array.isArray(items) ? items.slice(0, 500).flatMap(item => {
    if (!item || typeof item !== 'object') return [];
    const out = {};
    for (const key of ['title', 'desc', 'img', 'pic', 'pic_url', 'url', 'col_type']) {
      if (typeof item[key] === 'string' && item[key].length <= (key === 'url' ? 65536 : 16384)) out[key] = item[key];
    }
    if (Number.isFinite(item.title)) out.title = String(item.title);
    if (!out.col_type && (spec.action === 'home' || spec.action === 'search') &&
        typeof MY_RULE.col_type === 'string' && MY_RULE.col_type.startsWith('movie')) {
      out.col_type = MY_RULE.col_type;
    }
    if (item.extra && typeof item.extra.headers === 'object') out.headers = item.extra.headers;
    return [out];
  }) : [];
  return JSON.stringify({ items, result: typeof result === 'string' || !Array.isArray(result) ? result : null, state });
}
