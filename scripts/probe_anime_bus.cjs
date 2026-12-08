'use strict';
// Streams two episodes through the fixed source and libmpv without saving media.
const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const {execFile}=require('node:child_process');
const {startManager}=require('../nodejs/catpaw/server.cjs');

async function main(){
  const filename=path.resolve(process.argv[2]||'sources/catpaw/动漫巴士.js');
  const root=path.resolve('build/anime-bus-verification');fs.mkdirSync(root,{recursive:true});
  const bytes=fs.readFileSync(filename);const id=crypto.createHash('sha256').update(bytes).digest('hex');
  fs.writeFileSync(path.join(root,id+'.js'),bytes);
  const manager=await startManager({root});
  const report={date:'2026-12-08',sha256:id,episodes:[]};
  async function request(route,payload){
    const response=await fetch(manager.origin+route,{method:'POST',headers:{'content-type':'application/json','x-dtv-token':manager.token},body:JSON.stringify(payload)});
    const data=await response.json();if(response.status>=400)throw Error(data.message);return data;
  }
  const call=(operation,body={})=>request('/call',{id,operation,body});
  try{
    report.source=(await request('/validate',{id})).meta.name;
    try{const search=await call('search',{wd:'一斩苍穹',page:1});report.search={query:'一斩苍穹',results:search.list?.length||0};console.log('search',JSON.stringify(report.search));}
    catch(error){report.searchError=error.message;console.log('search error',error.message);}
    const row=(await call('detail',{id:'6242'})).list?.[0];if(!row?.vod_play_url)throw Error('详情缺少选集');
    report.title=row.vod_name;
    const episodes=row.vod_play_url.split('$$$')[0].split('#');
    report.episodeCount=episodes.length;
    for(const entry of [episodes[0],episodes.at(-1)]){
      const separator=entry.indexOf('$');const record={episode:entry.slice(0,separator)};report.episodes.push(record);
      try{
        const play=await call('play',{flag:row.vod_play_from.split('$$$')[0],id:entry.slice(separator+1)});
        record.parse=play.parse;record.headers=Object.keys(play.header||{});
        if(play.parse!==0||!play.url)throw Error(play.msg||'未取得原生媒体地址');
        const response=await fetch(play.url,{headers:{...play.header,Range:'bytes=0-65535'},signal:AbortSignal.timeout(20000)});
        const reader=response.body.getReader();const first=await reader.read();await reader.cancel();
        if(!response.ok||!first.value?.length)throw Error('媒体 HTTP '+response.status);
        record.media={status:response.status,type:response.headers.get('content-type'),hls:Buffer.from(first.value).toString().includes('#EXTM3U')};
        if(!record.media.hls)throw Error('返回内容不是 HLS');
        if(process.env.DTV_CATPAW_MPV&&process.env.DTV_CATPAW_PYTHON){
          const stdout=await new Promise((resolve,reject)=>execFile(process.env.DTV_CATPAW_PYTHON,[path.resolve('scripts/probe_catpaw_media.py'),process.env.DTV_CATPAW_MPV,play.url,JSON.stringify(play.header||{})],{timeout:45000,windowsHide:true},(error,stdout)=>error?reject(error):resolve(stdout)));
          record.decoder=JSON.parse(stdout);if(!record.decoder.decoded)throw Error('媒体未成功解码');
        }
        console.log('episode',JSON.stringify(record));
      }catch(error){record.error=error.message;console.log('episode',JSON.stringify(record));}
    }
  }catch(error){report.error=error.message;console.log('failed',error.message);}
  finally{fs.writeFileSync(path.resolve('build/anime-bus-verification.json'),JSON.stringify(report,null,2));await manager.app.close();}
  if(report.error||report.episodes.length!==2||report.episodes.some(v=>v.error))process.exitCode=1;
}
main().catch(error=>{console.error(error);process.exitCode=1;});
