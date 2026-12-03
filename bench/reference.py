"""Optional external benchmark; csv package and tests never require Python."""
import argparse
import csv
import json
import time

parser = argparse.ArgumentParser()
parser.add_argument('--mode', choices=['eager', 'stream', 'eager_fields', 'stream_fields', 'headers'], required=True)
parser.add_argument('--input', default='build/bench.csv')
parser.add_argument('--field-score', type=int, default=18)
args = parser.parse_args()
timings = []
for iteration in range(4):
    start = time.perf_counter()
    with open(args.input, encoding='utf-8', newline='') as stream:
        rows = csv.DictReader(stream, fieldnames=['id', 'name', 'text', 'language', 'quote', 'value', 'last']) if args.mode == 'headers' else csv.reader(stream)
        checksum = 0
        if args.mode == 'eager':
            rows = list(rows)
            count = len(rows)
            rows.clear()
        elif args.mode == 'stream':
            count = sum(1 for _ in rows)
        else:
            if args.mode == 'eager_fields':
                rows = list(rows)
            count = 0
            for row in rows:
                count += 1
                checksum += (len(row['id']) + len(row['text']) + len(row['language'])) if args.mode == 'headers' else (len(row[0]) + len(row[2]) + len(row[3]))
            if args.mode == 'eager_fields':
                rows.clear()
    elapsed = time.perf_counter() - start
    if count != 100000:
        raise ValueError(f'wrong row count {count}')
    if args.mode.endswith('_fields') or args.mode == 'headers':
        if checksum != count * args.field_score:
            raise ValueError(f'wrong decoded fields {checksum}')
    if iteration:
        timings.append(elapsed)
print('CSV_BENCH ' + json.dumps(dict(mode=args.mode, rows=count, seconds=timings)))
