package csv.sniff

from csv.reader import Reader
from csv.memory_source import MemorySource

export sniff

# An explicit heuristic over a bounded caller-supplied sample, never a hidden
# file read. Ties follow candidate order; ambiguous/one-column samples fail.
def sniff(sample, delimiters: [",", "\t", ";", "|", ":"], **options):
  best = null
  score = 0.0
  delimiters.each |delimiter|:
    rows = Reader(MemorySource(sample.bytes), delimiter:, max_rows: 25, **options).to_a
    rows = rows.select: not $it.empty?
    next if rows.empty?
    counts = {}
    rows.each |row|:
      counts[row.count] = counts.fetch(row.count, 0) + 1
    width = counts.keys.max |key|: counts[key]
    candidate = if width > 1 then counts[width].float / rows.count else 0.0
    if candidate > score:
      best = delimiter
      score = candidate
  raise ValueError("cannot determine CSV delimiter from sample") if best == null
  {"delimiter": best}
