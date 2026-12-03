"""Optional external audit against Python csv; not a build/test dependency."""
import csv
import io
import json
from pathlib import Path
import random

rng = random.Random(261203)
cases = []
for delimiter, quote, escape, double in [(d, q, e, double) for d in [',', ';', '\t', '|', '§'] for q in ['"', "'"] for e in [None, '\\'] for double in [True, False]]:
    if escape is None and not double:
        continue
    for _ in range(10):
        rows = [[rng.choice(['', 'abc', 'a'+delimiter+'b', 'Мир😀', 'line\r\nline', 'q'+quote+'q', '\\', ' space ']) for _ in range(rng.randrange(1, 7))] for _ in range(rng.randrange(1, 6))]
        stream = io.StringIO(newline='')
        writer = csv.writer(stream, delimiter=delimiter, quotechar=quote, escapechar=escape, doublequote=double, lineterminator=rng.choice(['\r\n', '\n', '\r']))
        writer.writerows(rows)
        text = stream.getvalue()
        for chunk in [1, 7, 65536]:
            cases.append({'text': text, 'options': {'delimiter': delimiter, 'quote': quote, 'escape': escape, 'double_quote': double}, 'chunk_size': chunk, 'rows': list(csv.reader(io.StringIO(text, newline=''), delimiter=delimiter, quotechar=quote, escapechar=escape, doublequote=double))})
Path(__file__).resolve().parents[1].joinpath('tests/oracle.json').write_text(json.dumps(cases, ensure_ascii=False)+'\n')
print(len(cases))
