async function dtvDiscover(job, send) {
  const pause = () => new Promise(resolve => setTimeout(resolve, 140));
  let deadline = Date.now() + 8000;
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
      const uri = new URL(value, page.baseURI);
      return /^https?:$/.test(uri.protocol) ? uri.href : '';
    } catch (_) { return ''; }
  };
  let page = document;
  let vod, medium;
  function capture(view) {
    if (!view?.fm) return;
    view.fm.play = async (url, title, options = {}) => {
      medium = {url, title, headers: options.headers};
    };
    view.fm.vodInline = async value => { vod = value; };
  }
  capture(window);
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
    // Multi-section sources often keep their cinema application in a same-origin
    // iframe which is only loaded after the cinema tab has been selected.
    if (document.querySelector('#cinemaFrame') && target?.section !== 'music') {
      window.AQ?.go?.('cinema');
      const frame = document.querySelector('#cinemaFrame');
      await until(() => {
        try {
          const child = frame.contentDocument;
          if (!child || child.URL === 'about:blank') return null;
          if (child.querySelector('input[type=password]')) return true;
          if (child.querySelector('input[type=search],input[name=wd],input[name=query],input#query')) {
            page = child;
            // Iframes may copy the parent's bridge during startup. Capture the
            // bridge used by that document as well as the top-level bridge.
            capture(child.defaultView);
            return true;
          }
        } catch (_) {}
        return null;
      });
    }
    if (page === document && document.querySelector('#qInput')) window.AQ?.go?.('search');
    function cards() {
      return [...page.querySelectorAll('.movie-card,.vod-card,.movie-item,.video-card,.card,a[data-vod-id],.song,.detail-song-row')]
        .map(node => {
          const image = node.querySelector('img');
          const title = clean(node.querySelector('h2,h3,h4,.title,.name,.song-name,.detail-song-name')?.textContent || image?.alt || node.title);
          const searchable = node.matches('.song,.detail-song-row') ? node.textContent : title;
          if (!title || !searchable.toLowerCase().includes(query.toLowerCase())) return null;
          const href = node.matches('a[href]') ? absolute(node.getAttribute('href')) : '';
          return {node, title, href, poster: absolute(image?.getAttribute('data-src') || image?.getAttribute('src'))};
        }).filter(Boolean);
    }
    async function searchRows() {
      let rows = cards();
      if (rows.length) return rows;
      const input = page.querySelector('input[type=search],input[name=wd],input[name=query],input[name=keyword],input#query,input#qInput');
      if (!input) return [];
      Object.getOwnPropertyDescriptor(page.defaultView.HTMLInputElement.prototype, 'value').set.call(input, query);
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
        if (!submitted && !page.querySelector('#more:disabled,[aria-busy="true"]')) {
          submitted = true;
          submit();
        }
        return null;
      }) || [];
      return rows;
    }
    let rows = await searchRows();
    if (!rows.length && job.method === 'search' && page !== document && document.querySelector('#qInput')) {
      page = document;
      window.AQ?.go?.('search');
      deadline = Date.now() + 6000;
      rows = await searchRows();
    }
    if (job.method === 'search') {
      send(rows.slice(0, 100).map((row, index) => ({
        id: encode({query, title: row.title, index, ...(page === document && document.querySelector('#qInput') ? {section:'music'} : {})}),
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
    const episodes = () => [...page.querySelectorAll('#chapters .chapter,.episode-list button,.episode-list a,[data-episode],#episodes button[data-ep]')];
    const activeMedia = () => {
      const url = [...page.querySelectorAll('video,audio')]
        .map(node => absolute(node.currentSrc || node.getAttribute('src'))).find(Boolean);
      return medium || (url ? {url} : null);
    };
    await until(() => vod || episodes().length || activeMedia());
    if (job.method === 'detail') {
      send({
        id: job.id, title: row.title, poster: row.poster,
        episodes: episodes().length ? episodes().map((item, index) => ({
            id: encode({...target, episode: index}), name: clean(item.textContent) || '第 ' + (index + 1) + ' 集',
          })) : vod?.episodes || (activeMedia() ? [{name:'播放', ...activeMedia()}] : []),
      });
      return;
    }
    if (target.episode != null) episodes()[target.episode]?.click();
    await until(() => vod || activeMedia());
    const entry = vod?.episodes?.[target.episode ?? 0];
    if (entry) {
      const resolver = page.defaultView.__fmWebHomeInlineResolver;
      if (typeof resolver === 'function') { send(await resolver(entry)); return; }
      if (entry.url) { send(entry); return; }
    }
    send(await until(activeMedia));
  } catch (_) { send(null); }
}
