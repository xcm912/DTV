'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const Module = require('node:module');
const Fastify = require('../nodejs/catpaw/node_modules/fastify');
const filename = path.resolve(__dirname,'../sources/catpaw/动漫巴士.js');
const episode = 'dbs:'+Buffer.from('/p/6242-1-1.html').toString('base64url');

async function setup(t, options={}) {
  const requests=[];
  let origin;
  const server=http.createServer(async(req,res)=>{
    let body='';for await(const chunk of req)body+=chunk;
    requests.push({url:req.url,body:body?JSON.parse(body):null});
    if(req.url==='/p/6242-1-1.html'){
      res.statusCode=options.pageStatus||200;
      res.end(`<iframe src="${origin}/parser"></iframe>`);
    } else if(req.url==='/parser'){
      res.end(options.noBootstrap?'changed player':`<script>window.__HHJX_BOOTSTRAP__={"url":"encrypted-input","t":123,"key":"fixture-key"};</script>`);
    } else if(req.url==='/api/parse'){
      res.statusCode=options.parseStatus||200;
      res.setHeader('content-type','application/json');
      res.end(JSON.stringify(options.result||{code:200,url:origin+'/media.m3u8'}));
    } else if (/^\/list-[1-4]\.html$/.test(req.url)) {
      res.statusCode = req.url === '/list-1.html' ? 200 : 503;
      res.end('<a href="/show-1--time-action--2026-.html">Action</a>');
    } else {res.statusCode=404;res.end();}
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  origin='http://127.0.0.1:'+server.address().port;
  const source=new Module(filename,module);
  source.filename=filename;source.paths=module.paths;
  source._compile(fs.readFileSync(filename,'utf8').replace('var W2 = "https://dmbus.cc";',`var W2 = ${JSON.stringify(origin)};`),filename);
  const app=Fastify();
  await source.exports.api(app);
  await app.ready();
  t.after(async()=>{await app.close();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
  async function play(id=episode){return (await app.inject({method:'POST',url:'/play',payload:{id,flag:'线路1'}})).json();}
  async function home() { return (await app.inject({method:'POST',url:'/home',payload:{}})).json(); }
  return {origin,play,home,requests};
}

test('keeps categories and working filters when some upstream filter pages fail', async t => {
  const env = await setup(t);
  const result = await env.home();
  assert.deepEqual(result.class.map(category => category.type_id), ['1', '2', '3', '4']);
  assert.deepEqual(Object.keys(result.filters), ['1']);
  assert.match(result.warning, /筛选暂时不可用/);
});

test('requests the native fallback and returns its HLS URL with playback headers',async t=>{
  const env=await setup(t);const result=await env.play();
  assert.equal(result.parse,0);assert.equal(result.url,env.origin+'/media.m3u8');
  assert.equal(result.header.Referer,env.origin+'/');assert.match(result.header['User-Agent'],/Mozilla/);
  const body=env.requests.find(v=>v.url==='/api/parse').body;
  assert.deepEqual(body,{url:'encrypted-input',t:123,key:'fixture-key',client_fallback:true});
});

for(const result of [{code:200,url:'XNjU1MDAxMDYzMg==',ext:'youku'},{code:200,url:'XNjU1MDAxMDYzMg=='}]){
  test('a video identifier '+(result.ext||'without ext')+' returns the parser page instead of a fake media URL',async t=>{
    const env=await setup(t,{result});const play=await env.play();
    assert.equal(play.parse,1);assert.equal(play.url,env.origin+'/parser');assert.match(play.msg,/浏览器播放指令/);
  });
}

test('parser API failure retains the real playback page and explains the error',async t=>{
  const env=await setup(t,{parseStatus:503});const result=await env.play();
  assert.equal(result.parse,1);assert.equal(result.url,env.origin+'/parser');assert.match(result.msg,/503/);
});

test('upstream rejection keeps its error message and a usable browser fallback',async t=>{
  const env=await setup(t,{result:{code:500,msg:'线路维护'}});const result=await env.play();
  assert.equal(result.url,env.origin+'/parser');assert.equal(result.parse,1);assert.match(result.msg,/线路维护/);
});

test('changed parser HTML and site HTTP errors retain their correct fallback pages',async t=>{
  const changed=await setup(t,{noBootstrap:true});const first=await changed.play();
  assert.equal(first.url,changed.origin+'/parser');assert.match(first.msg,/格式已变化/);
  const failed=await setup(t,{pageStatus:503});const second=await failed.play();
  assert.equal(second.url,failed.origin+'/p/6242-1-1.html');assert.equal(second.parse,1);assert.match(second.msg,/503/);
});

test('browser-only segment rewriting is handed back to the parser page',async t=>{
  const env=await setup(t,{result:{code:200,url:'https://fixture.test/master.m3u8',ext:'hls_rewrite'}});
  const result=await env.play();assert.equal(result.parse,1);assert.equal(result.url,env.origin+'/parser');
});

test('invalid episode paths are rejected without any upstream request',async t=>{
  const env=await setup(t);
  for(const value of ['invalid','dbs:'+Buffer.from('/../secret').toString('base64url')]){
    const result=await env.play(value);assert.equal(result.url,'');assert.match(result.msg,/无效的选集/);
  }
  assert.equal(env.requests.length,0);
});
