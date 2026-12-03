"""Optional external process RSS probe; no runtime/build dependency."""
import json
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
native = [str(root/'build/native/csv.tests')]
vm = [str(root.parent/'sputnik-lang/build/sputnik'), 'run', 'tests/sputnik.build.json',
      '--grant', 'ffi', '--grant', 'fs.read', '--grant', 'fs.write', '--']
large = root/'build/bench-memory.csv'
with large.open('wb') as stream:
    data = (root/'build/bench.csv').read_bytes()
    for _ in range(10):
        stream.write(data)

def probe(name, command, expected):
    code = ('import subprocess,resource,json,sys; '
            f'r=subprocess.run({command!r},capture_output=True,text=True); '
            'print(r.stdout); '
            'rss=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss; '
            'print(json.dumps({"peak_rss_bytes":rss if sys.platform=="darwin" else rss*1024,"returncode":r.returncode}))')
    result = subprocess.run([sys.executable, '-c', code], cwd=root, capture_output=True, text=True, check=True)
    (root/'build'/f'memory-{name}.log').write_text(result.stdout)
    if json.loads(result.stdout.splitlines()[-1])['returncode']:
        raise ValueError(f'RSS probe failed: {name}')
    row = json.loads(next(line[len('CSV_BENCH '):] for line in result.stdout.splitlines() if line.startswith('CSV_BENCH ')))
    if row['rows'] != expected:
        raise ValueError(f'RSS probe row count: {name}')

try:
    for mode in ['stream', 'batches', 'eager']:
        probe(mode, native + ['--mode', mode], 100000)
    probe('stream_vm', vm + ['--mode', 'stream'], 100000)
    probe('stream_10x', native + ['--mode', 'stream', '--input', str(large)], 1000000)
    probe('stream_vm_10x', vm + ['--mode', 'stream', '--input', str(large)], 1000000)
finally:
    large.unlink(missing_ok=True)
