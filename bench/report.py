"""Optional external benchmark summary, kept separate from package tools."""
import hashlib
import json
from pathlib import Path
import statistics
import sys
import platform
import datetime
import os

root = Path(__file__).resolve().parents[1]
build = root / 'build'
report = json.loads((build / 'native-build.json').read_text())
if report['status'] != 'ok' or not report['native_graph_vm_independent'] or not report['native_graph_full_coverage']:
    raise ValueError('full native verification required')
results = {'measured_at': datetime.datetime.fromtimestamp(max(p.stat().st_mtime for p in build.glob('bench-*-3.log')), datetime.timezone.utc).isoformat(),
           'reported_at': datetime.datetime.now(datetime.timezone.utc).isoformat(),
           'host': platform.platform(), 'python': sys.version, 'rows': 100000, 'file_bytes': (build/'bench.csv').stat().st_size,
           'processes': 3, 'repeats_per_process': 3, 'warmup_per_process': 1,
           'native_code_bodies': report['native_graph_native_code_count'], 'native_fallback': 0,
           'profiles': {}, 'peak_rss_bytes': {},
           'sputnik_sha256': hashlib.sha256(Path(os.environ.get('SPUTNIK_BIN', root.parent/'sputnik-lang/build/sputnik')).read_bytes()).hexdigest(),
           'input_sha256': hashlib.sha256((build/'bench.csv').read_bytes()).hexdigest(),
           'native_binary_sha256': hashlib.sha256((build/'native/csv.tests').read_bytes()).hexdigest(),
           'benchmark_sha256': {name: hashlib.sha256((root/name).read_bytes()).hexdigest() for name in
                                ['tests/main.s', 'tests/sputnik.build.json', 'bench/reference.py',
                                 'bench/prepare.s', 'bench/memory.py', 'bench/report.py', 'tools/compare']},
           'source_sha256': {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
                             for directory in ['src', 'native'] for p in (root/directory).rglob('*') if p.is_file()}}
def load_profile(prefix):
  profiles = {}
  for mode in ['eager', 'stream', 'batches', 'parser', 'eager_fields', 'stream_fields', 'headers']:
    rows = {}
    for lane in ['python', 'vm', 'native']:
        if lane == 'python' and mode in ['parser', 'batches']:
            continue
        groups = []
        for process in range(1, 4):
            lines = (build/f'{prefix}-{lane}-{mode}-{process}.log').read_text().splitlines()
            row = json.loads(next(line[len('CSV_BENCH '):] for line in lines if line.startswith('CSV_BENCH ')))
            if row['rows'] != 100000 or len(row['seconds']) != 3:
                raise ValueError('invalid benchmark')
            groups.append(row['seconds'])
        rows[lane] = {'seconds': statistics.median(statistics.median(g) for g in groups), 'samples': groups}
    profiles[mode] = rows
  return profiles

results['profiles'] = load_profile('bench')
results['unique_profiles'] = load_profile('bench-unique')
results['unique_file_bytes'] = (build/'bench-unique.csv').stat().st_size
results['unique_input_sha256'] = hashlib.sha256((build/'bench-unique.csv').read_bytes()).hexdigest()
for mode in ['stream', 'batches', 'eager', 'stream_vm', 'stream_10x', 'stream_vm_10x']:
    row = json.loads((build/f'memory-{mode}.log').read_text().splitlines()[-1])
    if row['returncode'] != 0:
        raise ValueError('memory probe failed')
    results['peak_rss_bytes'][mode] = row['peak_rss_bytes']
(build/'results.json').write_text(json.dumps(results,indent=2)+'\n')
print(json.dumps({mode:{lane:round(v['seconds']*1000,1) for lane,v in rows.items()} for mode,rows in results['profiles'].items()}, indent=2))
print('Unique fields:')
print(json.dumps({mode:{lane:round(v['seconds']*1000,1) for lane,v in rows.items()} for mode,rows in results['unique_profiles'].items()}, indent=2))
print(results['peak_rss_bytes'])
