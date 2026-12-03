package csv.rows

export Rows

# Projection and application callbacks stay in Sputnik; the native scanner
# only turns bounded byte chunks into untyped string records.
class Rows:
  attr headers
  attr header_snapshot

  def visit_headers():
    if @plain_headers and @max_rows == null and @skip_rows == 0 and @skip_footer == 0 and not @skip_blank_lines and @ragged == "allow" and @columns == null and @converters == null and @null_values.empty? and @headers == @header_snapshot:
      return @headers
    null

  def init(@options):
    @max_rows = @options.max_rows
    @skip_blank_lines = @options.skip_blank_lines
    @skip_rows = @options.skip_rows
    @skip_footer = @options.skip_footer
    @columns = @options.columns
    @converters = @options.converters
    @null_values = @options.null_values
    @ragged = @options.ragged
    @missing_value = @options.missing_value
    @rest_key = @options.rest_key
    @duplicate_headers = @options.duplicate_headers
    @header_transform = @options.header_transform
    @expected_columns = @options.expected_columns
    @header_mode = @options.headers
    @skipped = 0
    @accepted = 0
    @emitted = 0
    @tail = []
    @tail_index = 0
    @headers = if Array === @header_mode then @header_mode.copy else null
    @plain_headers = false
    @width = @expected_columns
    check_headers! unless @headers == null

  def done?(): @max_rows != null and @emitted >= @max_rows

  def check_headers!():
    callback = @header_transform
    @headers = @headers.map |name|: callback(name) unless (&callback) == null
    if @duplicate_headers == "error" and @headers.uniq.count != @headers.count:
      raise ValueError("CSV duplicate header")
    @width = @headers.count
    @positions = {}
    @headers.each.with_index |name, index|:
      @positions[name] = index
    @plain_headers = @headers.all? |name|: Str === name
    @header_snapshot = @headers.copy
    if @columns != null:
      @columns.each |column|:
        raise ValueError("CSV unknown column #{column}") unless (Int === column and column >= 0 and column < @headers.count) or @positions.has_key?(column)

  def accept!(row):
    return null if done?
    return null if @skip_blank_lines and row.empty?
    if @skipped < @skip_rows:
      @skipped += 1
      return null
    if @headers == null and true === @header_mode:
      @headers = row
      check_headers!
      return null
    if @skip_footer > 0:
      @tail.push!(row)
      return null if @tail.count - @tail_index <= @skip_footer
      row = @tail[@tail_index]
      @tail_index += 1
      if @tail_index >= 1024:
        @tail = @tail[@tail_index...@tail.count]
        @tail_index = 0
    @accepted += 1
    convert!(row)

  def convert!(row):
    if @headers == null and @columns == null and @converters == null and @null_values.empty? and @ragged == "allow":
      @emitted += 1
      return row
    width = @width
    @width = row.count if width == null and @ragged != "allow"
    width = @width
    if width != null and row.count != width:
      raise ValueError("CSV row #{@accepted}: expected #{width} fields, got #{row.count}") if @ragged == "error"
      if row.count < width and @ragged in ["pad", "truncate"]:
        row += Array.of(width - row.count): @missing_value
      if row.count > width and @ragged == "truncate": row = row[0...width]
    # The common fixed-width dictionary case needs neither per-field
    # converter dispatch nor a lookup of each header's position. Fall back
    # if callers changed the exposed header array or any conversion policy.
    if @plain_headers and @headers == @header_snapshot and row.count == @headers.count and @columns == null and @converters == null and @null_values.empty?:
      @emitted += 1
      return @headers.zip(row).to_map
    selected = @columns
    output = null
    if @headers == null:
      selected = Array.of(row.count): $it if selected == null
      output = selected.map |column|:
        raise ArgumentError("CSV columns require nonnegative indices without headers") unless Int === column and column >= 0
        value = if column < row.count then row[column] else @missing_value
        convert(value, column, column)
    else:
      selected = @headers if selected == null
      output = {}
      selected.each |column|:
        index = if Int === column then column else @positions[column]
        name = @headers[index]
        value = if index < row.count then row[index] else @missing_value
        output[name] = convert(value, name, index)
      if row.count > @headers.count and @rest_key != null:
        output[@rest_key] = row[@headers.count...row.count]
    @emitted += 1
    output

  def convert(value, name, index):
    return null if @null_values.include?(value)
    return value if @converters == null
    mapping = @converters
    converter = mapping.fetch(name, mapping.fetch(index, null))
    if (&converter) == null then value else converter(value)
