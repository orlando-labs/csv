package csv.options

export Options

class Options:
  attr delimiter
  attr quote
  attr escape
  attr headers
  attr columns
  attr converters
  attr null_values
  attr skip_rows
  attr skip_footer
  attr max_rows
  attr chunk_size
  attr skip_blank_lines
  attr header_transform
  attr duplicate_headers
  attr ragged
  attr expected_columns
  attr missing_value
  attr rest_key

  def init(delimiter: null, quote: "\"", escape: null, double_quote: true,
      quoting: true, skip_initial_space: false, strip: false, strict: false,
      newline: "auto", normalize_newlines: false, encoding: "utf-8",
      encoding_errors: "strict", bom: "auto", comment: null, dialect: "excel",
      headers: false, columns: null, converters: null, null_values: [],
      skip_rows: 0, skip_footer: 0, max_rows: null, chunk_size: 65536,
      skip_blank_lines: false, duplicate_headers: "error", ragged: "allow",
      expected_columns: null, missing_value: null, rest_key: null, header_transform: null,
      max_field_bytes: 64 * 1024 * 1024, max_record_bytes: 128 * 1024 * 1024,
      max_columns: 1000000):
    raise ArgumentError("unknown CSV dialect") unless dialect in ["excel", "excel_tab", "unix", "rfc4180"]
    @delimiter = if delimiter == null then (if dialect == "excel_tab" then "\t" else ",") else delimiter
    @quote = if quote == null then "" else quote
    @escape = if escape == null then "" else escape
    @comment = if comment == null then "" else comment
    [@delimiter, @quote, @escape, @comment].each.with_index |token, index|:
      raise ArgumentError("CSV delimiter/quote/escape/comment must be one Unicode character") unless Str === token and (token.length == 1 or (index > 0 and token == ""))
      raise ArgumentError("CSV structural tokens cannot be CR, LF or NUL") if token in ["\r", "\n", Hex.decode("00").to_str]
    active = [@delimiter]
    active.push!(@quote) if quoting and @quote != ""
    active.push!(@escape) if @escape != ""
    active.push!(@comment) if @comment != ""
    raise ArgumentError("CSV structural tokens must differ") unless active.uniq.count == active.count
    raise ArgumentError("newline must be auto, LF, CRLF or CR") unless newline in ["auto", "\n", "\r\n", "\r"]
    raise ArgumentError("bom must be auto, strip, keep or require") unless bom in ["auto", "strip", "keep", "require"]
    raise ArgumentError("encoding_errors must be strict, replace or ignore") unless encoding_errors in ["strict", "replace", "ignore"]
    raise ArgumentError("encoding must be a nonempty string") unless Str === encoding and encoding != ""
    [skip_rows, skip_footer, chunk_size, max_field_bytes, max_record_bytes, max_columns].each |value|:
      raise ArgumentError("CSV sizes must be nonnegative integers") unless Int === value and value >= 0
    raise ArgumentError("chunk_size must be positive") if chunk_size == 0
    raise ArgumentError("max_rows must be null or a nonnegative integer") unless max_rows == null or (Int === max_rows and max_rows >= 0)
    raise ArgumentError("expected_columns must be null or a nonnegative integer") unless expected_columns == null or (Int === expected_columns and expected_columns >= 0)
    raise ArgumentError("headers must be false, true or an Array") unless headers in [false, true] or Array === headers
    raise ArgumentError("columns must be an Array or null") unless columns == null or Array === columns
    raise ArgumentError("converters must be a Map or null") unless converters == null or Map === converters
    raise ArgumentError("null_values must be an Array") unless Array === null_values
    raise ArgumentError("duplicate_headers must be error or last") unless duplicate_headers in ["error", "last"]
    raise ArgumentError("ragged must be allow, error, pad or truncate") unless ragged in ["allow", "error", "pad", "truncate"]
    @headers = headers
    @columns = columns
    @converters = converters
    @null_values = null_values
    @skip_rows = skip_rows
    @skip_footer = skip_footer
    @max_rows = max_rows
    @chunk_size = chunk_size
    @skip_blank_lines = skip_blank_lines
    @duplicate_headers = duplicate_headers
    @ragged = ragged
    @expected_columns = expected_columns
    @missing_value = missing_value
    @rest_key = rest_key
    @header_transform = (&header_transform)
    @config = [@delimiter, @quote, @escape, double_quote, quoting and @quote != "",
      skip_initial_space, strict or dialect == "rfc4180", newline, normalize_newlines,
      encoding, encoding_errors, bom, @comment, strip, max_field_bytes, max_record_bytes, max_columns]

  def native_config(): @config.copy

  def raw?():
    false === @headers and @columns == null and @converters == null and @null_values.empty? and @skip_rows == 0 and @skip_footer == 0 and @max_rows == null and not @skip_blank_lines and @ragged == "allow"
