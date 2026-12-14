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
  const HOST = spec.host, KEY = spec.keyword, KEYWORD = KEY, MY_KEYWORD = KEY, MY_TITLE = MY_RULE.title;
  const input = spec.action === 'search' ? KEY : spec.url;
  const getParam = key => {
    for (const pair of (MY_URL.split('?')[1] || '').split('#')[0].split('&')) {
      const separator = pair.indexOf('=');
      if (separator >= 0 && pair.slice(0, separator) === key) {
        return decodeURIComponent(pair.slice(separator + 1));
      }
    }
    return '';
  };
  const MY_CLASS_URL = getParam('class') || String(MY_RULE.class_url || '').split('&')[0];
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
  const config = {};
  const initConfig = value => Object.assign(config, value || {});
  const confirm = () => null;
  const getVar = getMyVar, clearVar = clearMyVar;
  const putVar = (key, value) => putMyVar(key,
    typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value));
  const getItem = getMyVar, setItem = putMyVar, clearItem = clearMyVar;
  const storage0 = { getItem, setItem, removeItem: clearItem };
  const getPath = value => String(value);
  const readFile = name => getMyVar('file:' + String(name), '');
  const saveFile = (name, text) => {
    name = String(name);
    text = String(text);
    putMyVar('file:' + name, text);
    if (text.trimStart().startsWith('#EXTM3U')) {
      // The host player can use the original playlist URL with its request
      // headers. Keep a bounded virtual file for rules written for Java I/O.
      for (const [key, body] of Object.entries(spec.responses)) {
        if (!String(body).trimStart().startsWith('#EXTM3U')) continue;
        try {
          const request = JSON.parse(key);
          if (request[0] === 'GET') putMyVar('mediafile:' + name, {url: request[1], headers: request[2] || {}});
        } catch (_) {}
      }
    }
  };
  const refreshPage = () => {};
  const startProxyServer = code => {
    // This media protocol is handled by the native range proxy. The rule still
    // supplies its own URL and key; arbitrary Java server code is not executed.
    if (String(code).includes('ccDecryptRangeWin') && String(code).includes('AES/CTR/NoPadding')) {
      return 'http://127.0.0.1:0/dtv-hiker-cenc';
    }
    throw Error('此规则的代理格式暂不支持');
  };
  const log = () => {}, print = log, logError = log;
  const addListener = () => {}, setPageTitle = () => {};
  const getHome = url => String(url).match(/^https?:\/\/[^/]+/i)?.[0] || '';
  const path = url => String(url).replace(/^hiker:\/\/page\//, '').split(/[?#]/, 1)[0];
  const js = code => String(code).replace(/^\s*(?:js:|@js:)/, '');

  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function decodeBytes(value) {
    const source = String(value).replace(/[\s=]/g, '').replace(/-/g, '+').replace(/_/g, '/');
    let bits = 0, accumulator = 0;
    const result = [];
    for (const ch of source) {
      const n = alphabet.indexOf(ch);
      if (n < 0) throw Error('无效的 Base64');
      accumulator = (accumulator << 6) | n;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        result.push((accumulator >> bits) & 255);
      }
    }
    return result;
  }
  function encodeBytes(bytes) {
    let result = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const a = bytes[i] & 255, b = bytes[i + 1] & 255, c = bytes[i + 2] & 255;
      result += alphabet[a >> 2] + alphabet[((a & 3) << 4) | (b >> 4)];
      result += i + 1 < bytes.length ? alphabet[((b & 15) << 2) | (c >> 6)] : '=';
      result += i + 2 < bytes.length ? alphabet[c & 63] : '=';
    }
    return result;
  }
  const base64Decode = value => decodeURIComponent(
    decodeBytes(value).map(byte => '%' + byte.toString(16).padStart(2, '0')).join(''));
  const base64Encode = value => encodeBytes(Array.from(encodeURIComponent(value)
    .replace(/%([0-9A-F]{2})/g, (_, hex) => String.fromCharCode(parseInt(hex, 16))),
    byte => byte.charCodeAt(0)));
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
  let lastHttpUrl = /^https?:\/\//i.test(MY_URL) ? MY_URL : '';
  function htmlQuery(mode, source, selector, base) {
    const args = [mode, String(source || ''), String(selector || ''),
      String(base || config.host || lastHttpUrl || MY_URL)];
    const key = JSON.stringify(['dom', ...args]);
    if (own(spec.responses, key)) return JSON.parse(spec.responses[key]);
    if (key.length > 1024 * 1024) throw Error('HTML 选择器输入过大');
    if (!pending.length) pending.push({key, kind:'dom', args});
    throw pause;
  }
  const pdfa = (source, selector) => htmlQuery('array', source, selector);
  const pdfh = (source, selector) => htmlQuery('value', source, selector);
  const pd = (source, selector, base) => htmlQuery('url', source, selector, base);
  const parseDomForArray = pdfa, parseDomForHtml = pdfh, parseDom = pd;
  function codec(operation, bytes, ...options) {
    if (!bytes || bytes.length > 192 * 1024) throw Error('规则数据过大');
    const args = [operation, encodeBytes(bytes), ...options];
    const key = JSON.stringify(['codec', ...args]);
    if (own(spec.responses, key)) {
      const response = spec.responses[key];
      if (response === 'error') throw Error('规则数据处理失败');
      return Int8Array.from(decodeBytes(response));
    }
    if (!pending.length) pending.push({ key, kind: 'codec', args });
    throw pause;
  }
  const byteType = Symbol('byte');
  class Inflater {
    setInput(bytes) { this.input = bytes; this.output = null; this.offset = 0; }
    finished() { return this.output !== null && this.offset >= this.output.length; }
    inflate(buffer) {
      this.output ??= codec('inflate', this.input);
      const part = this.output.subarray(this.offset, this.offset + buffer.length);
      for (let i = 0; i < part.length; i++) buffer[i] = part[i];
      this.offset += part.length;
      return part.length;
    }
    end() { this.input = null; this.output = null; }
  }
  class ByteArrayOutputStream {
    constructor() { this.bytes = []; }
    write(bytes, offset = 0, length = bytes.length - offset) {
      if (typeof bytes === 'number') bytes = [bytes & 255], offset = 0, length = 1;
      if (this.bytes.length + length > 256 * 1024) throw Error('规则文件过大');
      for (let i = offset; i < offset + length; i++) this.bytes.push(bytes[i] & 255);
    }
    toByteArray() { return Int8Array.from(this.bytes); }
    close() {}
  }
  class ByteArrayInputStream {
    constructor(bytes) { this.bytes = bytes; this.offset = 0; }
    read(buffer) {
      if (this.offset >= this.bytes.length) return -1;
      const count = Math.min(buffer.length, this.bytes.length - this.offset);
      for (let i = 0; i < count; i++) buffer[i] = this.bytes[this.offset++];
      return count;
    }
    close() {}
  }
  const encoder = (url = false, padding = true) => ({
    encodeToString(bytes) {
      let result = encodeBytes(bytes);
      if (url) result = result.replace(/\+/g, '-').replace(/\//g, '_');
      return padding ? result : result.replace(/=+$/, '');
    },
    withoutPadding: () => encoder(url, false),
  });
  const decoder = () => ({ decode: value => Int8Array.from(decodeBytes(value)) });
  const java = {
    lang: { String: class {
      constructor(value) {
        this.value = Array.isArray(value) || ArrayBuffer.isView(value)
          ? base64Decode(encodeBytes(value)) : String(value);
      }
      getBytes() { return Int8Array.from(decodeBytes(base64Encode(this.value))); }
      toString() { return this.value; }
    }, Byte: { TYPE: byteType }, reflect: { Array: { newInstance(type, length) {
      if (type !== byteType || !Number.isInteger(length) || length < 0 || length > 262144) {
        throw Error('规则字节数组大小无效');
      }
      return new Int8Array(length);
    } } } },
    security: { MessageDigest: { getInstance(name) {
      if (name !== 'MD5') throw Error('不支持的摘要算法');
      return { digest: bytes => codec('md5', bytes) };
    } } },
    util: { Base64: {
      getEncoder: () => encoder(), getUrlEncoder: () => encoder(true),
      getDecoder: decoder, getUrlDecoder: decoder,
    }, zip: {
      Inflater,
      GZIPOutputStream: class extends ByteArrayOutputStream {
        constructor(output) { super(); this.output = output; }
        close() { this.output.write(codec('gzip', this.toByteArray())); }
      },
      GZIPInputStream: class extends ByteArrayInputStream {
        constructor(input) { super(codec('gunzip', input.bytes)); }
      },
    } },
    io: {
      ByteArrayOutputStream, ByteArrayInputStream,
      File: class { constructor(name) { this.name = String(name); } mkdirs() { return true; } toString() { return this.name; } },
      FileOutputStream: class {
        constructor(name) { this.name = String(name); this.bytes = []; }
        write(bytes) {
          if (this.bytes.length + bytes.length > 256 * 1024) throw Error('规则文件过大');
          for (const byte of bytes) this.bytes.push(byte & 255);
        }
        close() { saveFile(this.name, base64Decode(encodeBytes(this.bytes))); }
      },
    },
  };
  const javax = { crypto: {
    spec: {
      SecretKeySpec: class { constructor(bytes, name) { this.bytes = name === 'AES' ? bytes : []; } },
      IvParameterSpec: class { constructor(bytes) { this.bytes = bytes; } },
    },
    Cipher: {
      ENCRYPT_MODE: 1, DECRYPT_MODE: 2, getInstance(name) {
        let mode, key, iv;
        return {
          init(operation, secret, params) {
            mode = operation;
            key = encodeBytes(secret.bytes);
            iv = encodeBytes(params?.bytes || []);
          },
          doFinal: bytes => codec('aes', bytes, name, key, iv, mode === 1),
        };
      },
    },
  } };
  function fetchOne(address, options, batch) {
    const method = String(options?.method || 'GET').toUpperCase();
    const url = String(address || '');
    if (url.startsWith('hiker://page/')) {
      const page = (MY_RULE.pages || []).find(page => page.path === path(url));
      if (!page) throw Error('规则未附带此子页面');
      return JSON.stringify(page);
    }
    let headers = options?.headers;
    const value = options?.body;
    const body = value == null ? null : typeof value === 'string' ? value : JSON.stringify(value);
    if (value && typeof value === 'object' &&
        !Object.keys(headers || {}).some(name => name.toLowerCase() === 'content-type')) {
      headers = { ...headers, 'Content-Type': 'application/json' };
    }
    const toHex = options?.toHex === true;
    const withStatus = options?.withStatusCode === true;
    const onlyHeaders = options?.onlyHeaders === true;
    const key = JSON.stringify([method, url, headers || null, body, toHex, withStatus, ...(onlyHeaders ? [true] : [])]);
    if (own(spec.responses, key)) {
      if (/^https?:\/\//i.test(url)) lastHttpUrl = url;
      return spec.responses[key];
    }
    if (key.length <= 32768 && pending.length < 24 && (batch || !pending.length)) {
      if (!pending.some(request => request.key === key)) {
        pending.push({ key, url, method, headers, body, toHex, withStatus, onlyHeaders, timeout: Number(options?.timeout) });
      }
    }
    throw pause;
  }
  const fetch = (url, options) => fetchOne(url, options, false);
  const request = fetch, fetchPC = fetch;
  const getResCode = () => /^https?:\/\//i.test(MY_URL) ? fetch(MY_URL) : '';
  const post = (url, options) => fetch(url, { ...options, method: 'POST' });
  function batchFetch(requests, options) {
    if (pending.length) throw pause;
    const results = requests.slice(0, 24).map(r => {
      const entry = typeof r === 'string' ? undefined : r.options || r;
      const merged = { ...options, ...entry, headers: { ...options?.headers, ...entry?.headers } };
      try { return fetchOne(r.url || r, merged, true); }
      catch (error) { if (error !== pause) throw error; return ''; }
    });
    if (pending.length) throw pause;
    return results;
  }

  let items = [];
  const setResult = value => { items = Array.isArray(value) ? value : value?.data || []; };
  const setHomeResult = setResult, setSearchResult = setResult;
  const setError = message => { throw Error(String(message)); };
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
    var exports = module.exports;
    return eval(js(code));
  }
  // Give rule declarations their own function scope. A rule may legitimately
  // declare `var items`, `state`, `result`, or `error`; these must not collide
  // with the host bridge's lexical bindings. Direct eval retains API access,
  // completion values and pre-rule definitions used by the page.
  function evaluateRule(code, MY_URL) {
    return eval(code);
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
      result = evaluateRule(js(MY_RULE.preRule) + '\n;((MY_URL) => eval(' + JSON.stringify(code) + '))(MY_URL);', MY_URL);
    } else {
      result = evaluateRule(code, MY_URL);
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
    const headers = item.extra?.headers ?? item.headers;
    if (headers && typeof headers === 'object') out.headers = headers;
    return [out];
  }) : [];
  return JSON.stringify({ items, result: typeof result === 'string' || !Array.isArray(result) ? result : null, state });
}
