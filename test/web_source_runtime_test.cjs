// Run with Node.js and Playwright; CHROME_PATH can select a local browser.
const {chromium} = require('playwright');
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const assets = path.join(__dirname, '../assets');
const sdk = fs.readFileSync(path.join(assets, 'web_source_sdk.js'), 'utf8')
  .replace('__DTV_TOKEN__', '"fixture"').replace('__DTV_STORAGE__', '{}');
const discovery = fs.readFileSync(path.join(assets, 'web_source_discovery.js'), 'utf8');
(async () => {
  const browser = await chromium.launch({headless:true,
    ...(process.env.CHROME_PATH ? {executablePath:process.env.CHROME_PATH} : {})});
  try {
    const page = await browser.newPage();
    const errors = [], requests = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.exposeFunction('nativeRequest', async raw => {
      const job = JSON.parse(raw);
      requests.push(job);
      await page.evaluate(({id}) => window.__dtvWebReply(id, {value:{ok:true,status:200,
        body:btoa(String.fromCharCode(0,255,128)),headers:{'content-type':'application/octet-stream'}}}), job);
    });
    await page.addInitScript('window.__dtvKeepOriginStorage=true;window.DtvWebSource={postMessage:nativeRequest};\n'+sdk);
    const movie = '<form><input type="search"></form><div class="movie-card"><h3>样片</h3></div><div id="episodes"></div>'+
      '<script>document.querySelector(".movie-card").onclick=()=>{document.querySelector("#episodes").innerHTML="<button data-ep=0>第一集</button><button data-ep=1>第二集</button>";document.querySelectorAll("#episodes button").forEach((b,i)=>b.onclick=()=>{window.__fmWebHomeInlineResolver=async e=>({url:e.url,headers:{Referer:location.href}});fm.vodInline({episodes:[{url:"https://media.test/1.mp4"},{url:"https://media.test/2.mp4"}]});});};</script>';
    await page.route('http://fixture.test/**', route => route.fulfill({contentType:'text/html; charset=utf-8',body:
      route.request().url().endsWith('cinema/page') ? movie : '<iframe id="cinemaFrame" src="/cinema/page"></iframe><input id="qInput" type="search"><div class="song"><div class="song-name">另一首歌</div><span>歌手</span></div><script>document.querySelector(".song").onclick=()=>fm.play("https://media.test/song.mp3","另一首歌");</script>'}));
    await page.goto('http://fixture.test/');
    await page.waitForFunction(() => document.querySelector('iframe').contentWindow.fm);
    assert.deepEqual(await page.evaluate(async () => [...new Uint8Array(await (await fetch(new Request('https://api.test/search',
      {method:'POST',body:'关键词',headers:{'content-type':'text/plain'}}))).arrayBuffer())]), [0,255,128]);
    assert.equal(requests[0].args.options.body, '关键词');
    await page.locator('iframe').evaluate(async frame => frame.contentWindow.fm.req('api', {}));
    assert.equal(requests.at(-1).args.url, 'http://fixture.test/cinema/api');
    assert(await page.evaluate(async () => (await Promise.all(Array.from({length:48}, (_,i)=>fm.req('https://api.test/'+i)))).every(r=>r.ok)));
    await page.addScriptTag({content:discovery});
    const discover = job => page.evaluate(job => new Promise(resolve => dtvDiscover(job, resolve)), job);
    const search = await discover({method:'search',query:'样片'});
    assert(search?.length, JSON.stringify({search,errors,html:await page.locator('iframe').evaluate(f=>f.contentDocument.body.innerHTML)}));
    const detail = await discover({method:'detail',id:search[0].id});
    assert.equal(detail.episodes.length, 2);
    const second = await discover({method:'play',id:detail.episodes[1].id});
    assert.equal(second.url, 'https://media.test/2.mp4');
    assert.equal(second.headers.Referer, 'http://fixture.test/cinema/page');
    const songs = await discover({method:'search',query:'歌手'});
    assert.equal(JSON.parse(songs[0].id.slice(4)).section, 'music');
    const song = await discover({method:'detail',id:songs[0].id});
    assert.equal(song.episodes[0].url, 'https://media.test/song.mp3');
    assert.deepEqual(errors, []);
    console.log('PASS: iframe bridge, relative requests, POST body, binary fetch, search, episodes and second-episode playback');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode=1; });
