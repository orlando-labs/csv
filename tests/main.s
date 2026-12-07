package csv.tests
import csv
from csv.memory_source import MemorySource
from csv.oracle_test import main as oracle_tests
export main

def check(value, message): raise ValueError(message) unless value

def expect_error(callback, message):
  failed = false
  try:
    callback()
  rescue ValueError:
    failed = true
  rescue ArgumentError:
    failed = true
  check(failed, message)

class CountingSource:
  attr chunks
  def init(@text): @chunks = 0

  def each_chunk(size: 65536, &block):
    1000.times:
      @chunks += 1
      block(@text.bytes)

class BrokenSource:
  def each_chunk(size: 65536, &block):
    block("a,b\n".bytes)
    raise IOError("source failed")

def return_from_rows(reader):
  reader.each |row|: return row
  null

def throw_from_rows(reader):
  catch :csv_stop:
    reader.each |row|: throw :csv_stop, row

def callback_checks():
  [false, ["name", "value"]].each |headers|:
    reader = csv.Reader(MemorySource("a,1\nb,2\nc,3\n".bytes), headers:)
    seen = []
    reader.each |row|:
      seen.push!([row, reader.rows_read])
      reader.stop! if reader.rows_read == 2
    check(seen.count == 2 and seen[0][1] == 1 and seen[1][1] == 2 and reader.rows_read == 2 and reader.closed?, "visitor immediate stop and count")
    reader = csv.Reader(MemorySource("a,1\nb,2\n".bytes), headers:)
    check(return_from_rows(reader) == (if headers == false then ["a", "1"] else {"name": "a", "value": "1"}), "visitor nonlocal return")
    check(reader.closed? and reader.rows_read == 1, "visitor return closes reader")
    reader = csv.Reader(MemorySource("a,1\nb,2\n".bytes), headers:)
    check(throw_from_rows(reader) == (if headers == false then ["a", "1"] else {"name": "a", "value": "1"}), "visitor catch and throw")
    check(reader.closed? and reader.rows_read == 1, "visitor throw closes reader")
    reader = csv.Reader(MemorySource("a,1\nb,2\n".bytes), headers:)
    failed = false
    try:
      reader.each |row|: raise ValueError("visitor callback")
    rescue ValueError:
      failed = true
    check(failed and reader.closed? and reader.rows_read == 1, "visitor exception closes without extra rows")
    totals = []
    2.times:
      count = 0
      reader.each |row|: count += 1
      totals.push!(count)
    check(totals == [2, 2] and reader.rows_read == 2, "visitor reader can be reused after exception")
  check(csv.parse("a,a\nx,y\nz,w\n", headers: true, duplicate_headers: "last") == [{"a": "y"}, {"a": "w"}], "visitor duplicate last preserves keys and values")
  check(csv.parse("x,y\na,b\nc\nd,e,f\ng,h\n", headers: true, rest_key: "rest") == [{"x": "a", "y": "b"}, {"x": "c", "y": null}, {"x": "d", "y": "e", "rest": ["f"]}, {"x": "g", "y": "h"}], "visitor leaves ragged records to policy and resumes")
  nested = []
  csv.each(MemorySource("a,b\nc,d\n".bytes)) |row|:
    nested.push!(csv.parse("x,y\nz,w\n", headers: true))
  check(nested.count == 2 and nested[0] == nested[1], "nested parser callbacks keep independent state")
  calls = 0
  total = 0
  callback = |row|:
    calls += 1
    total += row[0].length
  callback(["😀é"])
  try:
    callback([])
  rescue IndexError:
    null
  check(calls == 2 and total == 2, "guard fallback preserves preceding capture writes on error")
  calls = 0
  total = 9223372036854775807
  try:
    callback(["x"])
  rescue OverflowError:
    null
  check(calls == 1 and total == 9223372036854775807, "multi capture overflow preserves earlier store exactly once")
  nulls = []
  seen = []
  csv.each(MemorySource("a,1\nb,2\n".bytes), headers: ["name", "value"], null_values: nulls) |row|:
    seen.push!(row)
    nulls.push!("b")
  check(seen == [{"name": "a", "value": "1"}, {"name": null, "value": "2"}], "header visitor observes null policy mutation")
  reader = csv.Reader(MemorySource("x,y\na,b\nc,d\ne,f\n".bytes), headers: true, chunk_size: 8)
  seen = []
  failed = false
  try:
    reader.each |row|:
      seen.push!(row)
      reader.headers[0] = "changed" unless reader.headers == null
  rescue KeyError:
    failed = true
  check(failed and reader.closed? and seen == [{"x": "a", "y": "b"}, {"x": "c", "y": "d"}], "header mutation during visitor preserves original position error")
  0

def main():
  parser_args = ArgParser(name: "CSV verification and performance")
  parser_args.arg("--mode", choices: ["tests", "eager", "stream", "parser", "batches", "eager_fields", "stream_fields", "headers"], default: "tests")
  parser_args.arg("--input", default: "build/bench.csv")
  parser_args.arg("--field-score", default: "18")
  args = parser_args.parse_or_raise
  return benchmark(args["mode"], args["input"], args["field_score"].int) unless args["mode"] == "tests"
  fixtures = [
    ["", []], ["\n", [[]]], ["\"\"", [[""]]], [",", [["", ""]]],
    ["a,b\r\n1,\"hello, world\"\r\n", [["a", "b"], ["1", "hello, world"]]],
    ["a,b\rc,d\r", [["a", "b"], ["c", "d"]]],
    ["a,\"b\"\"c\"\n", [["a", "b\"c"]]],
    ["a,\"b\r\nc\nd\re\"\r\n", [["a", "b\r\nc\nd\re"]]],
    ["α,\"😀\r\nмир\"\r\nz,\"a\"\"b\"", [["α", "😀\r\nмир"], ["z", "a\"b"]]],
    ["a,\"unterminated", [["a", "unterminated"]]],
    ["a,\"b\"tail", [["a", "btail"]]]]
  [1, 2, 3, 7, 65536].each |chunk_size|:
    fixtures.each |fixture|:
      actual = csv.parse(fixture[0], chunk_size:)
      check(actual == fixture[1], "CSV boundary #{chunk_size}: #{Json.generate(actual)}")
  check(csv.parse("a; b;\"c;d\"\n", delimiter: ";", skip_initial_space: true) == [["a", "b", "c;d"]], "separator and initial space")
  check(csv.parse("a\t'b\tc'\n", dialect: "excel_tab", quote: "'") == [["a", "b\tc"]], "tab dialect and quote")
  check(csv.parse("a§«b§c«\n", delimiter: "§", quote: "«", chunk_size: 1) == [["a", "b§c"]], "Unicode delimiter and quote")
  check(csv.parse("a,\"b,c\"\n", quoting: false) == [["a", "\"b", "c\""]], "QUOTE_NONE")
  check(csv.parse("a,b\\,c,\"d\\\"e\"\n", escape: "\\") == [["a", "b,c", "d\"e"]], "escaped quote and delimiter")
  check(csv.parse("a,b\\\nc\n", escape: "\\", chunk_size: 1) == [["a", "b\nc"]], "escaped newline")
  check(csv.parse(" a , \" b \" \n", strip: true, skip_initial_space: true) == [["a", "b"]], "field strip")
  check(csv.parse("\"a\r\nb\rc\"\n", normalize_newlines: true, chunk_size: 1) == [["a\nb\nc"]], "normalized quoted newlines")
  check(csv.parse("a,b\r\nc,d\n", newline: "\n") == [["a", "b\r"], ["c", "d"]], "LF-only records")
  check(csv.parse("#ignored\na,\"#data\"\n\n", comment: "#", skip_blank_lines: true) == [["a", "#data"]], "comments and blank lines")
  check(csv.parse("name,age\na,2\nb\n", headers: true) == [{"name": "a", "age": "2"}, {"name": "b", "age": null}], "headers and missing values")
  check(csv.parse("a,1\nb,2\n", headers: ["name", "age"], columns: ["age"]) == [{"age": "1"}, {"age": "2"}], "explicit headers and named projection")
  check(csv.parse("a,b,c\n", columns: [2, 0]) == [["c", "a"]], "indexed projection")
  check(csv.parse("a,a\n1,2\n", headers: true, duplicate_headers: "last") == [{"a": "2"}], "duplicate headers last")
  check(csv.parse("x\n1,2,3\n", headers: true, rest_key: "extra") == [{"x": "1", "extra": ["2", "3"]}], "extra header fields")
  integer = |value|: value.int
  upcase = |name|: name.upcase
  check(csv.parse("name,age\na,2\nb,NA\n", headers: true, header_transform: (&upcase), converters: {"AGE": (&integer)}, null_values: ["NA"]) == [{"NAME": "a", "AGE": 2}, {"NAME": "b", "AGE": null}], "header transform, converters and nulls")
  check(csv.parse("skip\nhead\na\nb\nfooter\n", headers: true, skip_rows: 1, skip_footer: 1, max_rows: 1) == [{"head": "a"}], "skip/header/footer/limit")
  check(csv.parse("a,b\nc\n", ragged: "pad", missing_value: "M") == [["a", "b"], ["c", "M"]], "ragged padding")
  check(csv.parse("a,b,c\n", expected_columns: 2, ragged: "truncate") == [["a", "b"]], "ragged truncate")
  expect_error((||: csv.parse("\"bad", strict: true)), "strict unterminated quotes")
  expect_error((||: csv.parse("\"a\"x", strict: true)), "strict quote suffix")
  expect_error((||: csv.parse("a,a\n1,2\n", headers: true)), "duplicate headers error")
  expect_error((||: csv.parse("a,b\nc\n", ragged: "error")), "ragged error")
  expect_error((||: csv.parse("abcd", max_field_bytes: 3)), "field limit")
  expect_error((||: csv.parse("a,b", max_record_bytes: 2)), "record limit")
  expect_error((||: csv.parse("a,b", max_columns: 1)), "column limit")
  expect_error((||: csv.parse("a", delimiter: "xx")), "invalid delimiter")
  expect_error((||: csv.parse("a", delimiter: "\"")), "conflicting quote/delimiter")
  expect_error((||: csv.parse("a", chunk_size: 0)), "invalid buffer size")
  encoded = [
    ["efbbbf612cd09cd0b8d1800a", "auto", [["a", "Мир"]]],
    ["fffe61002c003c04380440040a00", "auto", [["a", "мир"]]],
    ["feff0061002c043c04380440000a", "auto", [["a", "мир"]]],
    ["fffe0000610000002c00000000f601000a000000", "auto", [["a", "😀"]]],
    ["0000feff000000610000002c0001f6000000000a", "auto", [["a", "😀"]]],
    ["612ccce8f00a", "CP1251", [["a", "Мир"]]],
    ["612ce90a", "ISO-8859-1", [["a", "é"]]],
    ["612c93fa967b0a", "SHIFT_JIS", [["a", "日本"]]]]
  [1, 2, 3, 65536].each |chunk_size|:
    encoded.each |fixture|:
      check(csv.parse_bytes(Hex.decode(fixture[0]), encoding: fixture[1], chunk_size:) == fixture[2], "encoding #{fixture[1]} chunk #{chunk_size}")
  expect_error((||: csv.parse_bytes(Hex.decode("612cff"))), "bad UTF-8 rejected")
  expect_error((||: csv.parse("a", bom: "require")), "BOM required")
  expect_error((||: csv.parse_bytes(Hex.decode("fffe6100"), encoding: "utf-8")), "BOM encoding conflict")
  check(csv.parse_bytes(Hex.decode("612cff"), encoding_errors: "replace") == [["a", "�"]], "invalid bytes replaced")
  check(csv.parse_bytes(Hex.decode("612cff"), encoding_errors: "ignore") == [["a", ""]], "invalid bytes ignored")
  check(csv.parse_bytes(Hex.decode("efbbbf610a"), bom: "keep") == [["﻿a"]], "keep BOM")
  parser = csv.Parser(strict: true)
  check(parser.feed!("a,\"b".bytes).empty?, "incremental incomplete record")
  check(parser.feed!("\"\n".bytes) == [["a", "b"]], "incremental record")
  check(parser.finish!.empty? and parser.closed?, "incremental finish closes")
  parser.close!
  source = CountingSource("a,b\n")
  reader = csv.Reader(source, max_rows: 2)
  check(reader.to_a == [["a", "b"], ["a", "b"]] and source.chunks == 2 and reader.closed?, "stream limit stops source without reading rest")
  source = CountingSource("a,b\n")
  reader = csv.Reader(source)
  reader.each |row|: reader.stop!
  check(source.chunks == 1 and reader.closed?, "explicit stop closes iteration")
  reader = csv.Reader(BrokenSource())
  failed = false
  try:
    reader.to_a
  rescue IOError:
    failed = true
  check(failed and reader.closed?, "input failure closes parser")
  reader = csv.Reader(MemorySource("a,b\n".bytes))
  failed = false
  try:
    reader.each |row|: raise ValueError("callback failed")
  rescue ValueError:
    failed = true
  check(failed and reader.closed?, "callback failure closes reader")
  groups = []
  csv.Reader(MemorySource("a\nb\nc\n".bytes)).batches(size: 2) |rows|: groups.push!(rows)
  check(groups == [[["a"], ["b"]], [["c"]]], "batch iteration")
  [1, 2, 4].each |size|:
    groups = []
    csv.Reader(MemorySource(("a\n" * 8).bytes), chunk_size: 4).batches(size:) |rows|: groups.push!(rows)
    check(groups.count == 8 // size and groups.all? |batch|: batch.count == size, "exact batch/chunk boundaries #{size}")
  fs.mkdir_p("build")
  fs.write_text("build/sample.csv", "a,b\n1,2\n")
  check(csv.read("build/sample.csv", headers: true) == [{"a": "1", "b": "2"}], "file eager read")
  check(csv.sniff("a;b\n1;2\n") == {"delimiter": ";"}, "explicit delimiter inference")
  check(csv.parse("a,b\n", **csv.sniff("a,b\n")) == [["a", "b"]], "sniff options can be forwarded")
  check(csv.parse_bytes(Hex.decode("612ce282"), encoding_errors: "replace", chunk_size: 1) == [["a", "�"]], "one replacement for truncated Unicode sequence")
  check(csv.parse_bytes(Hex.decode("efbbbf610a"), encoding: "utf-8-sig") == [["a"]], "UTF-8-SIG alias")
  parser = csv.Parser()
  first = parser.feed!("a,b\n\nc,d\n".bytes)
  later = parser.feed!("e,f\n".bytes)
  first[0][0] = "changed"
  first[1].push!("own empty row")
  check(first[2] == ["c", "d"] and later == [["e", "f"]], "batches and rows own their storage")
  parser.finish!
  parser = csv.Parser()
  first = parser.feed!("same,same\nsame,\"long".bytes)
  middle = parser.feed!("\nline\"\nsame,".bytes)
  last = parser.feed!("last\n".bytes)
  parser.finish!
  parser.close!
  check(first == [["same", "same"]] and middle == [["same", "long\nline"]] and last == [["same", "last"]], "retained rows across partial fields and completed batches")
  nulls = []
  reader = csv.Reader(MemorySource("a\na\n".bytes), null_values: nulls)
  values = []
  reader.each |row|:
    values.push!(row)
    nulls.push!("a")
  check(values == [["a"], [null]], "callback can change explicitly supplied null values")
  reader = csv.Reader(MemorySource(("a\n" * 12).bytes), chunk_size: 10)
  counts = []
  reader.batches(size: 3) |rows|:
    counts.push!(reader.rows_read)
    reader.stop! if counts.count == 2
  check(counts == [3, 6] and reader.rows_read == 6, "batch callback sees exact accepted count and stops immediately")
  wide_fields = Array.of(80) |index|: "field#{index}"
  wide = csv.parse((wide_fields.join(",") + "\n") * 4)
  check(wide == [wide_fields, wide_fields, wide_fields, wide_fields], "wide records cross the bounded string cache")
  long = "мир" * 40
  check(csv.parse("#{long},x\n#{long},y\n") == [[long, "x"], [long, "y"]], "long values and cache misses")
  ["c080", "eda080", "f4908080", "f5808080", "e228a1", "80", "e282"].each |hex|:
    [1, 2, 3, 65536].each |chunk_size|:
      expect_error((||: csv.parse_bytes(Hex.decode(hex), chunk_size:)), "malformed UTF-8 #{hex} at #{chunk_size}")
  ["ignore", "replace"].each |encoding_errors|:
    check(csv.parse_bytes(Hex.decode("e282"), encoding_errors:, chunk_size: 1) == (if encoding_errors == "ignore" then [] else [["�"]]), "truncated UTF-8 recovery #{encoding_errors}")
  oracle_tests()
  callback_checks()
  print "PASS CSV dialects, encodings, streaming, headers, projection, errors and resource lifetime"
  0

def benchmark(mode, input, field_score):
  timings = []
  expected = null
  4.times |iteration|:
    start = Time.monotonic
    count = 0
    checksum = 0
    if mode == "eager":
      loaded = csv.read(input)
      count = loaded.count
      loaded.clear!
    elif mode == "stream":
      csv.each(input) |row|:
        count += 1
    elif mode == "batches":
      csv.batches(input, size: 4096) |rows|:
        count += rows.count
    elif mode == "eager_fields":
      loaded = csv.read(input)
      loaded.each |row|:
        count += 1
        checksum += row[0].length + row[2].length + row[3].length
      loaded.clear!
    elif mode == "stream_fields":
      csv.each(input) |row|:
        count += 1
        checksum += row[0].length + row[2].length + row[3].length
    elif mode == "headers":
      csv.each(input, headers: ["id", "name", "text", "language", "quote", "value", "last"]) |row|:
        count += 1
        checksum += row["id"].length + row["text"].length + row["language"].length
    else:
      parser = csv.Parser()
      try:
        fs.File.open(input, :read) |file|:
          file.each_chunk(size: 65536) |chunk|:
            count += parser.feed!(chunk).count
        count += parser.finish!.count
      ensure:
        parser.close!
    duration = (Time.monotonic - start).total_nanoseconds.float / 1e9
    expected = count if expected == null
    check(count == expected, "benchmark repeated row counts")
    check(checksum == count * field_score, "benchmark decoded field checksum") if mode in ["eager_fields", "stream_fields", "headers"]
    timings.push!(duration) unless iteration == 0
  print "CSV_BENCH #{Json.generate({mode:, rows: expected, seconds: timings})}"
  0
