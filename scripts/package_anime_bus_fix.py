"""Deliver the tested single-file source and verify all archive bytes."""
import hashlib
import json
from pathlib import Path
import zipfile

SOURCE = Path(__file__).resolve().parents[1]
OUTPUT = SOURCE.parent
script = (SOURCE / 'sources/catpaw/动漫巴士.js').read_bytes()
digest = hashlib.sha256(script).hexdigest()
report_bytes = (SOURCE / 'build/anime-bus-verification.json').read_bytes()
report = json.loads(report_bytes)
assert report['sha256'] == digest
assert report['search']['results'] > 0
assert len(report['episodes']) == 2
assert all(row['decoder']['decoded'] and not row.get('error') for row in report['episodes'])
regression = (SOURCE / 'build/anime-bus-regression.log').read_text(encoding='utf-8')
assert '# pass 14' in regression and '# fail 0' in regression

single = OUTPUT / '动漫巴士_播放修复.js'
with single.open('xb') as stream:
    stream.write(script)
entries = {
    '动漫巴士.js': script,
    '使用说明.md': (SOURCE / 'sources/catpaw/README.md').read_bytes(),
    '验证记录.json': report_bytes,
}
destination = OUTPUT / '动漫巴士_播放修复.zip'
with zipfile.ZipFile(destination, 'x', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for name, data in entries.items():
        info = zipfile.ZipInfo(name, date_time=(2026, 12, 8, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        archive.writestr(info, data)
with zipfile.ZipFile(destination) as archive:
    assert archive.testzip() is None
    assert set(archive.namelist()) == set(entries)
    assert all(archive.read(name) == data for name, data in entries.items())
assert single.read_bytes() == script
(SOURCE / 'validation/anime-bus-playback-2026-12-08.json').write_bytes(report_bytes)
(OUTPUT / '动漫巴士_播放修复-SHA256SUMS.txt').write_text(''.join(
    hashlib.sha256(file.read_bytes()).hexdigest() + '  ' + file.name + '\n'
    for file in [single, destination]), encoding='utf-8')
print(json.dumps({'source_sha256': digest, 'js_bytes': single.stat().st_size,
                  'zip_bytes': destination.stat().st_size, 'verified': True}))
