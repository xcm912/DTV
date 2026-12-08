'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { createRequire } = require('node:module');
const packedRuntime = process.env.DTV_CATPAW_TEST_RUNTIME;
const runtime = path.resolve(packedRuntime ?? path.join(__dirname, '../nodejs/catpaw'));
const requireRuntime = createRequire(path.join(runtime, 'server.cjs'));
const { startManager } = requireRuntime('./server.cjs');

const fixture = `module.exports = {
 meta: {key:'fixture',name:'猫爪验证源',type:3}, api: async app => {
 app.post('/init', async req => {await app.db.push('/config',req.body.ext,true);return {};});
 app.post('/home', async () => ({class:[{type_id:'1',type_name:'电影'}],filters:{'1':[{key:'year',name:'年份',value:[{n:'2026',v:'2026'}]}]},list:[{vod_id:'v1',vod_name:'验证电影'}]}));
 app.post('/category', async req => ({page:Number(req.body.page),pagecount:3,list:[{vod_id:'v'+req.body.page,vod_name:req.body.filters.year}]}));
 app.post('/search', async req => ({page:req.body.page,pagecount:2,list:[{vod_id:'search',vod_name:req.body.wd}]}));
 app.post('/detail', async req => ({list:[{vod_id:req.body.id,vod_name:'验证电影',vod_play_from:'高清$$$备用',vod_play_url:'第1集$ep1#第2集$ep2$$$正片$alt'}]}));
 app.post('/play', async req => ({parse:0,url:app.address().url+req.server.prefix+'/proxy/master.m3u8',header:{Referer:'https://fixture.test/'},episode:req.body.id}));
 app.get('/proxy/master.m3u8',async(req,reply)=>reply.type('application/vnd.apple.mpegurl').send('#EXTM3U\\n#EXT-X-STREAM-INF:BANDWIDTH=128000\\nmedia.m3u8\\n'));
 app.get('/proxy/media.m3u8',async(req,reply)=>reply.type('application/vnd.apple.mpegurl').send('#EXTM3U\\n#EXT-X-TARGETDURATION:10\\n#EXT-X-KEY:METHOD=AES-128,URI="key"\\n#EXTINF:10,\\nsegment.ts\\n#EXT-X-ENDLIST\\n'));
 app.get('/proxy/key',async(req,reply)=>reply.type('application/octet-stream').send(Buffer.alloc(16,5)));
 app.get('/proxy/segment.ts',async(req,reply)=>{const data=Buffer.alloc(188,0x47);if(req.headers.range){reply.code(206).header('Content-Range','bytes 0-15/188');return reply.send(data.subarray(0,16));}return reply.send(data);});
 app.get('/status',async()=>({config:await app.db.getObjectDefault('/config',{}),prefix:app.prefix}));
 }};`;

async function setup(t, options = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dtv-catpaw-test-'));
  const manager = await startManager({ root, ...options });
  t.after(async () => { await manager.app.close(); fs.rmSync(root, { recursive: true, force: true }); });
  const headers = { 'x-dtv-token': manager.token, 'content-type': 'application/json' };
  function add(code) {
    const id = crypto.createHash('sha256').update(code).digest('hex');
    fs.writeFileSync(path.join(root, id + '.js'), code); return id;
  }
  async function request(route, payload) {
    const response = await fetch(manager.origin + route, { method: 'POST', headers, body: JSON.stringify(payload) });
    return { status: response.status, data: await response.json() };
  }
  const id = add(fixture);
  const call = (operation, body = {}, config = {}) => request('/call', { id, operation, body, config });
  return { manager, headers, add, request, call, id };
}

test('CatPaw routes preserve config, categories, filters, page, search and detail', async t => {
  const env = await setup(t);
  const loaded = await env.request('/validate', { id: env.id, config: { site:'https://fixture.test' } });
  assert.equal(loaded.status, 200); assert.equal(loaded.data.meta.name, '猫爪验证源');
  const home = await env.call('home'); assert.equal(home.data.class[0].type_name, '电影');
  const category = await env.call('category', { id:'1',page:2,filters:{year:'2026'} });
  assert.equal(category.data.page, 2); assert.equal(category.data.list[0].vod_name, '2026');
  const search = await env.call('search', { wd:'猫爪',page:2 }); assert.equal(search.data.list[0].vod_name, '猫爪');
  const detail = await env.call('detail', { id:'v1' }); assert.match(detail.data.list[0].vod_play_url, /ep1/);
  const status = await env.call('status', {}, { cookie:'session=123' }); assert.equal(status.data.config.cookie, 'session=123');
  await env.request('/forget', { id:env.id });
  const again = await env.call('status', {}, { cookie:'session=123' }); assert.equal(again.data.config.cookie, 'session=123');
});

test('native proxy origin and prefix keep master, media, AES key and Range accessible', async t => {
  const env = await setup(t);
  const play = await env.call('play', { flag:'高清', id:'ep2' });
  assert.equal(play.data.episode, 'ep2'); assert.equal(play.data.header.Referer, 'https://fixture.test/');
  const master = new URL(play.data.url);
  assert.equal(master.hostname, '127.0.0.1'); assert.match(master.pathname, /\/source\/[a-f0-9]{64}\/proxy\/master/);
  const headers = await fetch(master, { method: 'HEAD' });
  assert.equal(headers.status, 200);
  assert.match(headers.headers.get('content-type'), /mpegurl/);
  assert.equal(await headers.text(), '');
  const playlist = await (await fetch(master)).text(); assert.match(playlist, /media.m3u8/);
  const media = new URL('media.m3u8', master); assert.match(await (await fetch(media)).text(), /URI="key"/);
  assert.equal((await (await fetch(new URL('key', media))).arrayBuffer()).byteLength, 16);
  const segment = await fetch(new URL('segment.ts', media), { headers:{Range:'bytes=0-15'} });
  assert.equal(segment.status, 206); assert.equal((await segment.arrayBuffer()).byteLength, 16);
});

test('invalid module, missing dependency and hung source cannot stop other sources', async t => {
  const env = await setup(t, { initTimeout:1500, callTimeout:500 });
  for (const code of ['module.exports={};', 'require("not-installed-catpaw-dependency");', 'while(true){}']) {
    const failed = await env.request('/validate', { id:env.add(code) }); assert.equal(failed.status, 500);
  }
  const hung = env.add(fixture.replace("app.post('/home', async () =>", "app.post('/home', async () => {while(true){};return").replace("list:[{vod_id:'v1',vod_name:'验证电影'}]}));", "list:[{vod_id:'v1',vod_name:'验证电影'}]});});"));
  const timeout = await env.request('/call', { id:hung, operation:'home' }); assert.equal(timeout.status, 500);
  assert.equal((await env.call('search',{wd:'仍可搜索'})).data.list[0].vod_name, '仍可搜索');
});

test('manager rejects unauthorized calls and path traversal identifiers', async t => {
  const env = await setup(t);
  const denied = await fetch(env.manager.origin + '/health'); assert.equal(denied.status, 401);
  assert.equal((await env.request('/validate', {id:'../escape'})).status, 500);
});

test('source import does not depend on an online init endpoint', async t => {
  const env = await setup(t);
  const id = env.add(fixture.replace("await app.db.push('/config',req.body.ext,true);return {};", "throw Error('上游暂不可用');"));
  const validated = await env.request('/validate', { id });
  assert.equal(validated.status, 200);
  assert.equal(validated.data.meta.name, '猫爪验证源');
  const initialized = await env.request('/call', { id, operation:'search', body:{wd:'电影'} });
  assert.equal(initialized.status, 500);
  assert.match(initialized.data.message, /上游暂不可用/);
  assert.equal((await env.call('search', { wd:'其他源仍可搜索' })).data.list[0].vod_name, '其他源仍可搜索');
});

test('concurrent searches share one initialized source worker', async t => {
  const env = await setup(t);
  const id = env.add(fixture.replace("await app.db.push('/config',req.body.ext,true);return {};", "await new Promise(resolve=>setTimeout(resolve,150));await app.db.push('/config',req.body.ext,true);return {};"));
  const results = await Promise.all(Array.from({length:6}, (_,index) =>
    env.request('/call', { id, operation:'search', body:{wd:'电影'+index} })));
  assert.ok(results.every(result => result.status === 200));
  assert.deepEqual(results.map(result => result.data.list[0].vod_name), ['电影0','电影1','电影2','电影3','电影4','电影5']);
  const health = await (await fetch(env.manager.origin + '/health', {headers:env.headers})).json();
  assert.equal(health.workers, 1);
});

test('source fetch works in the worker without a WebAssembly HTTP parser', async t => {
  const env = await setup(t);
  const id = env.add(fixture.replace("vod_name:req.body.wd", "vod_name:await (await fetch(app.address().url+req.server.prefix+'/proxy/master.m3u8')).text()"));
  const result = await env.request('/call', { id, operation:'search', body:{wd:'fetch'} });
  assert.equal(result.status, 200);
  assert.match(result.data.list[0].vod_name, /#EXTM3U/);
});

test('a source can import axios and request data in a jitless worker', async t => {
  const env = await setup(t);
  const id = env.add("const axios=require('axios');\n" + fixture.replace("vod_name:req.body.wd",
    "vod_name:(await axios.get(app.address().url+req.server.prefix+'/proxy/master.m3u8',{proxy:false})).data"));
  const validated = await env.request('/validate', { id });
  assert.equal(validated.status, 200);
  const result = await env.request('/call', { id, operation:'search', body:{wd:'axios'} });
  assert.equal(result.status, 200);
  assert.match(result.data.list[0].vod_name, /#EXTM3U/);
});

test('fetch compatibility preserves HTTP errors, binary data and aborts', async t => {
  const env = await setup(t);
  const fetchWithHttp = requireRuntime('node-fetch');
  const play = await env.call('play', { id:'ep1' });
  const master = new URL(play.data.url);
  const missing = await fetchWithHttp(new URL('missing', master));
  assert.equal(missing.status, 404);
  assert.equal(missing.ok, false);
  const binary = await fetchWithHttp(new URL('key', master));
  assert.equal((await binary.arrayBuffer()).byteLength, 16);
  const controller = new AbortController();
  controller.abort();
  await assert.rejects(fetchWithHttp(master, { signal:controller.signal }), { name:'AbortError' });
});

test('iOS Node reports startup failures before returning to the host', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dtv-catpaw-boot-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const entry = path.join(root, 'ios_bootstrap.cjs');
  const ready = path.join(root, 'ready.json');
  const host = path.join(root, 'host.cjs');
  fs.copyFileSync(path.join(runtime, 'ios_bootstrap.cjs'), entry);
  fs.writeFileSync(host, [
    "const fs = require('node:fs');",
    'const poll = setInterval(() => {',
    '  if (!fs.existsSync(' + JSON.stringify(ready) + ')) return;',
    "  console.log('host read the startup error');",
    '  clearInterval(poll);',
    '}, 10);',
  ].join('\n'));
  for (const [source, message] of [
    ["require('./missing.cjs')", /Cannot find module/],
    [[
      'exports.startManager = () => {',
      "  setImmediate(() => { throw Error('async boot failure'); });",
      '  return new Promise(() => {});',
      '};',
    ].join('\n'), /async boot failure/],
  ]) {
    fs.writeFileSync(path.join(root, 'server.cjs'), source);
    const result = spawnSync(process.execPath, [
      ...process.execArgv, '--require', host, entry, root, ready, 'fixture-token',
    ], { encoding: 'utf8', timeout: 10000 });
    assert.ifError(result.error);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stdout, /host read the startup error/);
    assert.match(JSON.parse(fs.readFileSync(ready, 'utf8')).error, message);
    assert.match(result.stderr, message);
    fs.unlinkSync(ready);
  }
});

test('packaged fast-uri works without Unicode property escapes', { skip: !packedRuntime }, () => {
  const requireAjv = createRequire(requireRuntime.resolve('ajv'));
  const base = 'https://example.test/dir/';
  for (const load of [requireRuntime, requireAjv]) {
    const entrypoint = load.resolve('fast-uri');
    const source = fs.readFileSync(entrypoint, 'utf8');
    assert.ok(!/\\[pP]\{/.test(source), entrypoint + ' uses unsupported Unicode property escapes');

    const uri = load('fast-uri');
    assert.equal(uri.resolve(base, '//ex%FFample.test/watch'), 'https://ex%FFample.test/watch');
    assert.equal(uri.resolve(base, '//bücher.test/watch'), 'https://xn--bcher-kva.test/watch');
    assert.throws(() => uri.resolve(base, '//bü%FFcher.test/watch'), /can not be converted to ASCII/);
  }
});

test('imports ES modules with host helpers and keeps catalog and recommendations separate', async t => {
  const env = await setup(t);
  const id = env.add([
    "import req from '../../util/req.js';",
    "import lodash from 'lodash';",
    'let config;',
    "export default {meta:{name:'ESM fixture'}, api:async app=>{",
    "  app.post('/init', async ({body})=>{",
    "    config = body.ext ?? {name:'default'};",
    "    local.set('fixture','visits',(local.get('fixture','visits') ?? 0) + 1);",
    '    return {};',
    '  });',
    "  app.post('/home',async()=>({class:[{type_id:'1',type_name:config.name}],visits:local.get('fixture','visits')}));",
    "  app.get('/fixture',async()=>({title:'Recommended movie'}));",
    "  app.post('/homeVod',async()=>{",
    "    const response = await req.get(app.address().url + app.prefix + '/fixture',{proxy:false});",
    "    return {list:[{vod_id:'v1',vod_name:lodash.get(response,'data.title')}]};",
    '  });',
    '}};',
  ].join('\n'));
  const validation = await env.request('/validate', { id });
  assert.equal(validation.status, 200, JSON.stringify(validation.data));
  assert.equal(validation.data.meta.name, 'ESM fixture');
  const call = (operation, config) => env.request('/call', { id, operation, config });

  const first = await call('home');
  assert.deepEqual(first.data, { class: [{ type_id: '1', type_name: 'default' }], visits: 1 });
  assert.equal((await call('homeVod')).data.list[0].vod_name, 'Recommended movie');
  assert.equal((await env.request('/forget', { id })).status, 200);
  const configured = await call('home', { name: 'configured' });
  assert.deepEqual(configured.data, { class: [{ type_id: '1', type_name: 'configured' }], visits: 2 });
});

test('catalog and recommendations are optional for a search-only source', async t => {
  const env = await setup(t);
  const id = env.add("module.exports={meta:{name:'search only'},api:app=>app.post('/search',async()=>({list:[]}))};");
  for (const operation of ['home', 'homeVod']) {
    const result = await env.request('/call', { id, operation });
    assert.equal(result.status, 200);
    assert.deepEqual(result.data, {});
  }
  assert.deepEqual((await env.request('/call', { id, operation: 'search' })).data, { list: [] });
});
