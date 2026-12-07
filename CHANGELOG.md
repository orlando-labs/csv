# Changelog

## 0.1.1 — 2026-12-07

- Store decoded fields in a shared byte buffer with field offsets.
- Scan simple unquoted fields in spans and preserve partial records between feeds.
- Reuse ABI string views for batch delivery. Returned rows and fields keep
  independent lifetimes.

## 0.1.0 — 2026-12-03

- Eager, streaming, batched and incremental CSV/TSV/DSV readers.
- Unicode delimiters, quoting, escaping, BOM and iconv encodings.
- Headers, projection, converters, nulls, ragged-row and resource policies.
- Bounded memory and immediate stop with ordinary independent arrays/maps.
- Sputnik 1.1.3 batch ABI and VM callback/string optimizations.
- 900 Python csv oracle cases plus encoding, callback and lifecycle regressions.
- Reproducible Python/VM/full-native benchmark on repeated and unique values.
- Source and prebuilt variants for macOS arm64 and Linux x86-64; both binary
  variants pass the same 900 oracle cases in VM and full native execution.
