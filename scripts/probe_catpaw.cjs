'use strict';
// Usage: node scripts/probe_catpaw.cjs <directory containing user JS sources>
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { startManager } = require('../nodejs/catpaw/server.cjs');
async function main() {
  const folder = path.resolve(process.argv[2]);
  const root = path.resolve('build/catpaw-live-probe');
  const manager = await startManager({ root });
  const report = [];
  async function request(route, payload) {
    const response = await fetch(manager.origin + route, { method:'POST',
      headers:{'content-type':'application/json','x-dtv-token':manager.token}, body:JSON.stringify(payload) });
    const data = await response.json();
    if (response.status >= 400) throw Error(data.message || JSON.stringify(data));
    return data;
  }
  try {
    const selection = process.env.DTV_CATPAW_PROBE_FILES?.split('|');
    await Promise.all(fs.readdirSync(folder).filter(name => name.endsWith('.js') && (!selection || selection.includes(name))).map(async name => {
      const record = { file:name };
      report.push(record);
      const bytes = fs.readFileSync(path.join(folder,name));
      const id = crypto.createHash('sha256').update(bytes).digest('hex');
      fs.writeFileSync(path.join(root,id+'.js'),bytes);
      const call = (operation,body={}) => request('/call',{id,operation,body});
      try {
        const loaded = await request('/validate',{id});
        record.meta = loaded.meta;
        record.import = 'passed';
        console.log(name, 'loaded');
        const home = await call('home');
        record.home = {categories:home.class?.length || 0, videos:home.list?.length || 0, warning:home.warning};
        console.log(name, 'home', JSON.stringify(record.home));
        let items = home.list || [];
        if (home.class?.length) {
          const category = await call('category',{id:home.class[0].type_id,page:1,filters:{}});
          record.category = {videos:category.list?.length || 0,page:category.page,pagecount:category.pagecount};
          if (category.list?.length) items = category.list;
        }
        const errors=[];
        for (const video of items.slice(0,3)) {
          try {
            const detail = await call('detail',{id:video.vod_id});
            const row = detail.list?.[0];
            if (!row?.vod_play_url) throw Error('详情无播放线路');
            record.detail = {title:row.vod_name, lines:row.vod_play_from?.split('$$$').length || 0};
            const episode = row.vod_play_url.split('$$$')[0].split('#')[0];
            const play = await call('play',{flag:row.vod_play_from?.split('$$$')[0],id:episode.slice(episode.indexOf('$')+1)});
            record.play = {parse:play.parse,headers:Object.keys(play.header || {}),urls:Array.isArray(play.url)?play.url.length/2:play.url?1:0};
            const address = Array.isArray(play.url) ? play.url.find(v=>typeof v==='string'&&/^https?:/.test(v)) : play.url;
            if (!address || Number(play.parse) !== 0) throw Error('需要网页解析或媒体地址为空');
            const response = await fetch(address,{headers:{...(play.header || {}),Range:'bytes=0-65535'},signal:AbortSignal.timeout(20000)});
            const reader=response.body.getReader(); const first=await reader.read(); await reader.cancel();
            if (!response.ok || !first.value?.length) throw Error('媒体 HTTP '+response.status);
            record.media={status:response.status,type:response.headers.get('content-type'),bytes:first.value.length,hls:Buffer.from(first.value).toString('utf8').includes('#EXTM3U')};
            record.playbackAddress = address;
            if (process.env.DTV_CATPAW_MPV && process.env.DTV_CATPAW_PYTHON) {
              const { execFile } = require('node:child_process');
              const decoded = await new Promise((resolve,reject) => execFile(process.env.DTV_CATPAW_PYTHON,
                [path.resolve('scripts/probe_catpaw_media.py'),process.env.DTV_CATPAW_MPV,address,JSON.stringify(play.header || {})],
                {timeout:45000,windowsHide:true},(error,stdout)=>error?reject(error):resolve(stdout)));
              record.decoder = JSON.parse(decoded);
              console.log(name,'decoder',JSON.stringify(record.decoder));
            }
            console.log(name,'media',JSON.stringify(record.media));
            break;
          } catch(error) { errors.push(error.message); }
        }
        if (!record.media) record.playbackErrors=errors.length?errors:['没有可验证的影片'];
        if (errors.length) record.attemptErrors = errors;
        try {
          const query = record.detail?.title || '斗罗大陆';
          const search = await call('search',{wd:query,page:1});
          record.search={query,videos:search.list?.length || 0};
        } catch(error) { record.searchError=error.message; }
      } catch(error) { record.error=error.message; console.log(name,'ERROR',error.message); }
    }));
    const destination = path.resolve('build/catpaw-live-report.json');
    fs.writeFileSync(destination,JSON.stringify(report,null,2));
    console.log('Report:',destination);
  } finally { await manager.app.close(); }
}
main().catch(error=>{console.error(error);process.exitCode=1;});
