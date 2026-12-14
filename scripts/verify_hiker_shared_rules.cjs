// Verify the shipped disposable browser worker with real shared-rule fixtures.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const playwright = require(path.resolve(path.dirname(process.execPath), '../node_modules/playwright'));

async function main() {
  const browser = await playwright.chromium.launch({
    executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: true,
  });
  const results = [];
  try {
    const page = await browser.newPage();
    await page.setContent(fs.readFileSync('assets/hiker_evaluator.html', 'utf8'));
    const bootstrap = fs.readFileSync('assets/hiker_runtime.js', 'utf8');
    for (const id of ['085xwrrlcpagpbwg', 'trcllauhujwvmlyi', 'ze3fpny59058swbv']) {
      const rule = JSON.parse(fs.readFileSync(`test/fixtures/hiker_shares/${id}-rule.json`, 'utf8'));
      rule.pages = JSON.parse(rule.pages);
      for (const action of ['home', 'search']) {
        const cassette = JSON.parse(fs.readFileSync(`test/fixtures/hiker_shares/${id}-${action}.json`, 'utf8'));
        const url = (action === 'home' ? rule.url : rule.search_url).replaceAll('fypage', '1')
          .replaceAll('fyclass', (rule.class_url || '').split('&')[0]).replaceAll('**', encodeURIComponent('三体'));
        const spec = {rule, code: action === 'home' ? rule.find_rule : rule.searchFind,
          url, action, page: 1, state: {}, host: '', keyword: action === 'search' ? '三体' : '',
          now: Date.now(), seed: 516, responses: {}};
        let output;
        for (let attempt = 0; attempt < 32; attempt++) {
          const source = bootstrap + '\nhikerRun(' + JSON.stringify(spec) + ');';
          output = JSON.parse(await page.evaluate(source => globalThis.dtvEvaluate(source, 4000, 3000), source));
          if (!output.pending) break;
          for (const request of output.pending) {
            const matched = Object.entries(cassette.responses).find(([key]) => {
              const record = JSON.parse(key);
              return record[0] === request.method && record[1] === request.url;
            });
            spec.responses[request.key] = matched?.[1] ?? 'error';
          }
        }
        assert(!output.error, `${rule.title} ${action}: ${output.error}`);
        assert(!output.pending, `${rule.title} ${action}: incomplete requests`);
        assert(output.items?.length > 0, `${rule.title} ${action}: no content`);
        results.push({id, title: rule.title, action, items: output.items.length});
      }
    }
  } finally {
    await browser.close();
  }
  const report = {checkedOn: '2026-12-14', engine: 'Chrome disposable worker',
    network: 'recorded real HTTP responses; worker network APIs disabled', results};
  fs.writeFileSync('validation/hiker-browser-runtime.json', JSON.stringify(report, null, 2));
  console.log(JSON.stringify(report));
}
main().catch(error => {console.error(error); process.exitCode = 1;});
