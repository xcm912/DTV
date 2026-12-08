'use strict';
require('./fetch_compat.cjs').install();
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const Module = require('node:module');
const { pathToFileURL } = require('node:url');
const { compileFunction } = require('node:vm');
const { Worker, isMainThread, parentPort, workerData } = require('node:worker_threads');
const Fastify = require('fastify');
const MAX_SCRIPT = 4 * 1024 * 1024;
const validId = id => typeof id === 'string' && /^[a-f0-9]{64}$/.test(id);

function database(filename) {
  let data = {};
  try { data = JSON.parse(fs.readFileSync(filename, 'utf8')); } catch {}
  function save(next) {
    fs.writeFileSync(filename + '.tmp', JSON.stringify(next));
    fs.renameSync(filename + '.tmp', filename);
    data = next;
  }
  function set(key, value, override = true) {
    save({ ...data, [key]: override ? value : { ...data[key], ...value } });
  }
  const localKey = (scope, key) => 'local:' + JSON.stringify([scope, key]);
  return {
    async getObjectDefault(key, fallback) { return data[key] ?? fallback; },
    async push(key, value, override = true) { set(key, value, override); },
    async delete(key) {
      const next = { ...data };
      delete next[key];
      save(next);
    },
    local: {
      get(scope, key) { return data[localKey(scope, key)]; },
      set(scope, key, value) { set(localKey(scope, key), value); },
    },
  };
}

function canCompileCommonJs(code, filename) {
  try {
    // Parse without running the source so errors in its dependencies cannot
    // make a CommonJS source execute twice.
    compileFunction(code, ['exports', 'require', 'module', '__filename', '__dirname'], { filename });
    return true;
  } catch (error) {
    if (!(error instanceof SyntaxError)) throw error;
    return false;
  }
}

async function runSource({ id, root, config, token, initialize, moduleDirectory }) {
  const filename = path.join(root, id + '.js');
  if (fs.statSync(filename).size > MAX_SCRIPT) throw Error('JS 文件超过 4 MB');
  const db = database(path.join(root, id + '.db.json'));
  globalThis.local = db.local;
  const code = fs.readFileSync(filename, 'utf8').replace(/^\uFEFF/, '');
  const esm = !canCompileCommonJs(code, filename);
  let exported;
  if (esm) {
    // Stage under the runtime for package resolution and CatPaw's
    // ../../util imports, then let Node load the ES module normally.
    const entrypoint = path.join(moduleDirectory, 'source.mjs');
    fs.mkdirSync(moduleDirectory, { recursive: true });
    fs.writeFileSync(entrypoint, code);
    exported = await import(pathToFileURL(entrypoint).href);
  } else {
    const source = new Module(filename, module);
    source.filename = filename;
    source.paths = [...Module._nodeModulePaths(__dirname), ...Module._nodeModulePaths(root)];
    source._compile(code, filename);
    exported = source.exports;
  }
  const plugin = exported?.default ?? exported;
  if (!plugin?.meta?.name || typeof plugin.api !== 'function') {
    throw Error('需要导出 meta 和 api(fastify) 的猫爪 JS 单文件源');
  }
  const app = Fastify({ logger: false, bodyLimit: MAX_SCRIPT, requestTimeout: 65000 });
  const prefix = '/source/' + id;
  let origin;
  app.decorate('db', db);
  app.decorate('cache', new Map());
  app.decorate('config', config || {});
  app.decorate('address', () => ({ url: origin }));
  const routes = new Set();
  app.addHook('onRoute', route => {
    if ([].concat(route.method).includes('POST')) routes.add(route.url);
  });
  app.addHook('onRequest', async (req, reply) => {
    if (req.method !== 'GET' && req.method !== 'HEAD' && req.headers['x-dtv-token'] !== token) {
      return reply.code(401).send({ message: '未授权的运行环境请求' });
    }
  });
  await app.register(async scoped => { await plugin.api(scoped); }, { prefix });
  await app.listen({ host: '127.0.0.1', port: 0 });
  origin = 'http://127.0.0.1:' + app.server.address().port;
  if (initialize && routes.has(prefix + '/init')) {
    const payload = { config: config || {} };
    // Module sources may use the absence of ext to select their own defaults.
    if (!esm || Object.keys(payload.config).length) payload.ext = payload.config;
    const initialized = await app.inject({ method: 'POST', url: prefix + '/init',
      headers: { 'x-dtv-token': token }, payload });
    if (initialized.statusCode >= 400) { await app.close(); throw Error(initialized.json().message || '站源初始化失败'); }
  }
  const catalog = ['home', 'homeVod'].filter(operation => routes.has(prefix + '/' + operation));
  parentPort.postMessage({ origin, prefix, meta: plugin.meta, catalog });
  parentPort.on('message', async message => {
    if (message === 'close') { await app.close(); process.exit(0); }
  });
}

async function startManager(options) {
  const root = path.resolve(options.root);
  fs.mkdirSync(root, { recursive: true });
  const token = options.token || crypto.randomBytes(32).toString('hex');
  const workers = new Map();
  const loading = new Map();
  const app = Fastify({ logger: false, bodyLimit: MAX_SCRIPT * 2 });
  app.addHook('onRequest', async (req, reply) => {
    if (req.headers['x-dtv-token'] !== token) return reply.code(401).send({ message: '未授权' });
  });
  async function forget(id) {
    const item = workers.get(id);
    workers.delete(id);
    if (item) await item.worker.terminate();
  }
  async function loadSource(id, config, initialize) {
    if (!validId(id)) throw Error('无效源标识');
    const signature = JSON.stringify([config, initialize]);
    const previous = workers.get(id);
    if (previous && previous.signature === signature) return previous.ready;
    await forget(id);
    const moduleDirectory = path.join(__dirname, '.catpaw-imports', crypto.randomUUID());
    const worker = new Worker(__filename, { workerData: { id, root, config, token, initialize, moduleDirectory },
      resourceLimits: { maxOldGenerationSizeMb: 192 } });
    const entry = { worker, signature };
    workers.set(id, entry);
    entry.ready = new Promise((resolve, reject) => {
      const timer = setTimeout(() => { worker.terminate(); reject(Error(initialize ? '站源初始化超时' : '站源加载超时')); }, options.initTimeout || (initialize ? 45000 : 20000));
      worker.once('message', data => { clearTimeout(timer); resolve(data); });
      worker.once('error', error => { clearTimeout(timer); reject(error); });
      worker.once('exit', code => {
        clearTimeout(timer);
        try {
          fs.unlinkSync(path.join(moduleDirectory, 'source.mjs'));
          fs.rmdirSync(moduleDirectory);
        } catch {}
        if (workers.get(id) === entry) workers.delete(id);
        reject(Error('站源运行进程已退出 (' + code + ')'));
      });
    });
    try { return await entry.ready; } catch (error) { await forget(id); throw error; }
  }
  function load(id, config = {}, initialize = true) {
    // Serialize loading per source: quick repeated searches must share one
    // worker rather than leaving an orphaned worker after concurrent startup.
    const previous = loading.get(id) || Promise.resolve();
    const current = previous.catch(() => {}).then(() => loadSource(id, config, initialize));
    loading.set(id, current);
    const done = () => { if (loading.get(id) === current) loading.delete(id); };
    current.then(done, done);
    return current;
  }
  app.get('/health', async () => ({ node: process.version, workers: workers.size }));
  // Validate code and dependencies offline. Network-dependent initialization
  // belongs to browsing/searching so an unavailable site does not block import.
  app.post('/validate', async req => { const { id, config } = req.body || {}; return load(id, config, false); });
  app.post('/forget', async req => { if (!validId(req.body?.id)) throw Error('无效源标识'); await forget(req.body.id); return {}; });
  app.post('/call', async (req, reply) => {
    const { id, config, operation, body } = req.body || {};
    if (!['home', 'homeVod', 'category', 'search', 'detail', 'play', 'status'].includes(operation)) throw Error('不支持的操作');
    const ready = await load(id, config);
    if (['home', 'homeVod'].includes(operation) && !ready.catalog.includes(operation)) return {};
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), options.callTimeout || (operation === 'detail' || operation === 'play' ? 60000 : 45000));
    try {
      const response = await fetch(ready.origin + ready.prefix + '/' + operation, {
        method: operation === 'status' ? 'GET' : 'POST',
        headers: { 'content-type': 'application/json', 'x-dtv-token': token },
        body: operation === 'status' ? undefined : JSON.stringify(body || {}), signal: controller.signal
      });
      const raw = await response.text();
      if (raw.length > 12 * 1024 * 1024) throw Error('站源返回数据过大');
      let result;
      try { result = JSON.parse(raw); if (typeof result === 'string') result = JSON.parse(result); }
      catch { throw Error('站源没有返回 JSON 数据'); }
      return reply.code(response.status).send(result);
    } catch (error) {
      if (controller.signal.aborted) { await forget(id); throw Error('站源请求超时，请重试'); }
      throw error;
    } finally { clearTimeout(timer); }
  });
  app.addHook('onClose', async () => { await Promise.all([...workers.keys()].map(forget)); });
  await app.listen({ host: '127.0.0.1', port: options.port || 0 });
  const origin = 'http://127.0.0.1:' + app.server.address().port;
  if (options.readyFile) {
    fs.writeFileSync(options.readyFile + '.tmp', JSON.stringify({ origin, token, node: process.version }));
    fs.renameSync(options.readyFile + '.tmp', options.readyFile);
  }
  return { app, origin, token };
}

if (!isMainThread) { runSource(workerData).catch(error => { throw error; }); }
else if (require.main === module) {
  const [root, readyFile, token] = process.argv.slice(2);
  startManager({ root, readyFile, token }).then(({ app }) => {
    process.on('SIGTERM', () => app.close().then(() => process.exit(0)));
    process.on('SIGINT', () => app.close().then(() => process.exit(0)));
  }).catch(error => { console.error(error.message); process.exitCode = 1; });
}
module.exports = { startManager, MAX_SCRIPT };
