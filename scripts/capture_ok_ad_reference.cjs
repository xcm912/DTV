// Capture expected results from the user-provided archived JavaScript detector.
// Usage: node scripts/capture_ok_ad_reference.cjs <archived adfilter.js>
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const reference = process.argv[2];
if (!reference) throw new Error('Pass the archived merged adfilter.js path');
require(path.resolve(reference));
const detector = globalThis.OKAdDetector;
const group = (count, prefix = '/movie/seg_', duration = 6, offset = 0) =>
  Array.from({length: count}, (_, i) => ({
    uri: 'https://cdn.example' + prefix + String(offset + i).padStart(4, '0') + '.ts', duration,
  }));
const cases = [];
function capture(name, groups) {
  let ordinal = 0;
  const parsed = {groups: groups.map(g => g.map(s => ({...s, ordinal: ordinal++})))};
  parsed.segments = parsed.groups.flat();
  const result = detector.detect(parsed, 'https://cdn.example/movie/index.m3u8', 'enhanced');
  cases.push({name, groups, removed: result.remove.sort((a, b) => a - b),
    strategy: result.strategy, guard: result.guard});
}
capture('trailing URL family', [group(20), group(2, '/insert/clip_', 5)]);
capture('leading URL family', [group(2, '/insert/clip_', 5), group(20)]);
capture('same directory short group', [group(20), group(2, '/movie/x9z8', 5), group(20, '/movie/seg_', 6, 20)]);
capture('same directory length jump', [group(20), group(2, '/movie/randomclip_x9z8q7_', 5), group(20, '/movie/seg_', 6, 20)]);
const basic = [group(20), group(2, '/insert/clip_', 5)];
const mapped = fn => basic.map(g => g.map(s => ({...s, uri: fn(s.uri)})));
capture('signed Cinema proxy', mapped(uri => 'https://site.example/cinema.php?action=media&u=' +
  Buffer.from(JSON.stringify({url: uri + '?token=preserved', headers: {Referer:'https://example.test'}})).toString('base64url') + '&s=unchanged'));
capture('collection relay', mapped(uri => 'https://site.example/__cjjh/media?url=' + encodeURIComponent(uri) + '&signature=unchanged'));
capture('signed query changes', [group(20), group(20, '/movie/seg_', 6, 20)].map(g => g.map(s => ({...s, uri: s.uri + '?auth=' + Buffer.from(s.uri).toString('base64url')}))));
capture('continuous feature', [group(40)]);
capture('equal length chapters', [group(20), group(20, '/movie/seg_', 6, 20), group(20, '/movie/seg_', 6, 40)]);
const repeated = [group(20), group(2, '/movie/x9z8', 5), group(20, '/movie/seg_', 6, 20)];
repeated[2][0].uri = repeated[0][0].uri;
capture('repeated URI guard', repeated);
capture('long group guard', [group(100), group(13, '/insert/clip_', 4)]);
capture('count ratio guard', [group(10), group(5, '/insert/clip_', 5)]);
capture('insufficient main guard', [group(2), group(1, '/insert/clip_', 1)]);
capture('main group guard', [group(4), group(20, '/insert/clip_', 6)]);
capture('duration limit guard', [group(100), ...Array.from({length: 4}, (_, i) => group(10, '/movie/x9z8', 5, i * 10)), group(100, '/movie/seg_', 6, 100)]);
capture('long playlist', [group(1500), group(2, '/insert/clip_', 5), group(1500, '/movie/seg_', 6, 1500)]);
capture('URL length guard', [group(20), group(2, '/' + 'x'.repeat(1100), 5)]);
for (let i = 0; i < 24; i++) {
  capture('varied insertion ' + i, [group(30 + i), group(1 + i % 5, i % 2 ? '/movie/x9z8' : '/insert/clip_', 3 + i % 4), group(30 + i, '/movie/seg_', 6, 30 + i)]);
}
let seed = 516;
const next = () => seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
const distances = [];
for (let i = 0; i < 150; i++) {
  const random = () => Array.from({length: next() % 35}, () => String.fromCharCode(97 + next() % 6)).join('');
  const a = random(), b = random();
  for (const cap of [3, 64]) distances.push({a, b, cap, expected: detector.distance(a, b, cap)});
}
const report = {referenceSHA256: crypto.createHash('sha256').update(fs.readFileSync(reference)).digest('hex'),
  referenceVersion: detector.version, mode: 'enhanced', cases, distances};
const target = path.resolve(__dirname, '../test/fixtures/ok_ad_reference.json');
fs.mkdirSync(path.dirname(target), {recursive:true});
fs.writeFileSync(target, JSON.stringify(report));
console.log(JSON.stringify({cases:cases.length, positive:cases.filter(c => c.removed.length).length, distanceChecks:distances.length, referenceSHA256:report.referenceSHA256}));
