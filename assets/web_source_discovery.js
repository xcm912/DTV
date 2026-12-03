async function dtvDiscover(job, send) {
  const pause = () => new Promise(resolve => setTimeout(resolve, 140));
  const deadline = Date.now() + 8000;
  async function until(read) {
    while (Date.now() < deadline) {
      const value = read();
      if (value) return value;
      await pause();
    }
    return null;
  }
  const clean = value => String(value ?? '').trim();
  const absolute = value => {
    if (!value || /(?:^|\/)(?:undefined|null)(?:[?#]|$)/i.test(value)) return '';
    try {
      const uri = new URL(value, document.baseURI);
      return /^https?:$/.test(uri.protocol) ? uri.href : '';
    } catch (_) { return ''; }
  };
  let vod, medium;
  if (window.fm) {
    window.fm.play = async (url, title, options = {}) => {
      medium = {url, title, headers: options.headers};
    };
    window.fm.vodInline = async value => { vod = value; };
  }
  const api = window.MiniPlaySource || window.spider;
  try {
    if (typeof api?.[job.method] === 'function' && !String(job.id ?? '').startsWith('dom:')) {
      send(await api[job.method]({id: job.id, query: job.query, keyword: job.query, page: 1}));
      return;
    }
    const encode = value => 'dom:' + JSON.stringify(value);
    const target = job.id?.startsWith('dom:') ? JSON.parse(job.id.slice(4)) : null;
    const query = clean(job.query ?? target?.query);
    if (!query) { send([]); return; }
    function cards() {
      return [...document.querySelectorAll('.movie-card,.vod-card,.movie-item,.video-card,.card,a[data-vod-id]')]
        .map(node => {
          const image = node.querySelector('img');
          const title = clean(node.querySelector('h2,h3,h4,.title,.name')?.textContent || image?.alt || node.title);
          if (!title || !title.toLowerCase().includes(query.toLowerCase())) return null;
          const href = node.matches('a[href]') ? absolute(node.getAttribute('href')) : '';
          return {node, title, href, poster: absolute(image?.getAttribute('data-src') || image?.getAttribute('src'))};
        }).filter(Boolean);
    }
    let rows = cards();
    if (!rows.length) {
      const input = document.querySelector('input[type=search],input[name=wd],input[name=query],input[name=keyword],input#query');
      if (!input) { send([]); return; }
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, query);
      input.dispatchEvent(new Event('input', {bubbles: true}));
      const form = input.closest('form');
      const submit = () => {
        if (!form) {
          input.dispatchEvent(new KeyboardEvent('keydown', {bubbles: true, key: 'Enter', code: 'Enter'}));
          return;
        }
        const stop = event => event.preventDefault();
        form.addEventListener('submit', stop, {once: true});
        form.requestSubmit();
        form.removeEventListener('submit', stop);
      };
      // Some pages ignore search while their first catalogue request is active.
      let submitted = false;
      rows = await until(() => {
        const found = cards();
        if (found.length) return found;
        if (!submitted && !document.querySelector('#more:disabled,[aria-busy="true"]')) {
          submitted = true;
          submit();
        }
        return null;
      }) || [];
    }
    if (job.method === 'search') {
      send(rows.slice(0, 100).map((row, index) => ({
        id: encode({query, title: row.title, index}),
        title: row.title, poster: row.poster,
        ...(/\.(m3u8|mp4|m4a|mp3|webm)(?:[?#]|$)/i.test(row.href) ? {url: row.href} : {}),
      })));
      return;
    }
    if (!target) { send(null); return; }
    const row = rows[target.index]?.title === target.title ? rows[target.index] : rows.find(value => value.title === target.title);
    if (!row) { send([]); return; }
    row.node.addEventListener('click', event => { if (row.href) event.preventDefault(); }, {once: true});
    row.node.click();
    const episodes = () => [...document.querySelectorAll('#chapters .chapter,.episode-list button,.episode-list a,[data-episode]')];
    const activeMedia = () => {
      const url = [...document.querySelectorAll('video,audio')]
        .map(node => absolute(node.currentSrc || node.getAttribute('src'))).find(Boolean);
      return medium || (url ? {url} : null);
    };
    await until(() => vod || episodes().length || activeMedia());
    if (job.method === 'detail') {
      send({
        id: job.id, title: row.title, poster: row.poster,
        episodes: vod?.episodes || (activeMedia() ? [{name:'播放', ...activeMedia()}] :
          episodes().map((item, index) => ({
            id: encode({...target, episode: index}), name: clean(item.textContent) || '第 ' + (index + 1) + ' 集',
          }))),
      });
      return;
    }
    const entry = vod?.episodes?.[target.episode];
    if (entry?.url) { send(entry); return; }
    episodes()[target.episode]?.click();
    send(await until(activeMedia));
  } catch (_) { send(null); }
}
