package csv.reader

from csv.options import Options
from csv.rows import Rows
from csv.core import create
from fs import Path

export Reader

class Reader:
  attr headers
  def rows_read():
    if @visiting then @core.count else @rows_read

  def init(@source, **kwargs):
    @options = Options(**kwargs)
    # A caller may mutate an explicitly supplied null_values array from a
    # callback. Keep those readers on the policy path, even if it starts empty.
    @raw = @options.raw? and not kwargs.has_key?(:null_values) and not kwargs.has_key?("null_values")
    @visit_headers = not kwargs.has_key?(:null_values) and not kwargs.has_key?("null_values")
    @closed = true
    @active = false
    @headers = null
    @rows_read = 0
    @collecting = false
    @batching = false
    @visiting = false

  def closed?(): @closed

  def stop!():
    @stopped = true
    @core.stop! if @visiting
    null

  def each(&block):
    raise IOError("CSV reader is already being iterated") if @active
    @active = true
    @closed = false
    @stopped = false
    @rows_read = 0
    @rows = Rows(@options)
    core = create(@options.native_config)
    @core = core
    try:
      if Str === @source or Path === @source:
        fs.File.open(@source, :read) |file|: consume(file, core, (&block))
      else:
        consume(@source, core, (&block))
      @headers = @rows.headers
      self
    ensure:
      core.destroy!
      @closed = true
      @active = false

  def consume(source, core, callback):
    return self if @rows.done?
    source.each_chunk(size: @options.chunk_size) |chunk|:
      return self if @stopped or @rows.done?
      emit(core.feed!(chunk, false), (&callback))
      return self if @stopped or @rows.done?
    emit(core.feed!("".bytes, true), (&callback)) unless @stopped or @rows.done?
    self

  def emit(batch, callback):
    if @collecting and @raw:
      @collected.push!(batch)
      @rows_read += batch.count
      return null
    if @batching and @raw:
      accounted = @batch_buffer.count
      @batch_buffer += batch
      while @batch_buffer.count >= @batch_size and not @stopped:
        value = @batch_buffer[0...@batch_size]
        @batch_buffer = if @batch_buffer.count == @batch_size then [] else @batch_buffer[@batch_size...@batch_buffer.count]
        @rows_read += @batch_size - accounted
        accounted = 0
        callback(value)
      @rows_read += @batch_buffer.count - accounted unless @stopped
      return null
    if @raw:
      index = visit(batch, null, null, (&callback), 0)
      count = batch.count
      while index < count:
        return null if @stopped
        @rows_read += 1
        callback(batch[index])
        index += 1
      return null
    index = 0
    while index < batch.count:
      return null if @stopped or @rows.done?
      keys = if @visit_headers then @rows.visit_headers else null
      unless keys == null:
        index = visit(batch, keys, @rows.header_snapshot, (&callback), index)
        return null if @stopped
        if index == batch.count:
          @headers = @rows.headers
          return null
      value = @rows.accept!(batch[index])
      unless value == null:
        @rows_read += 1
        callback(value)
      index += 1
    @headers = @rows.headers
    null

  def visit(batch, keys, snapshot, callback, index):
    @core.set_count!(@rows_read)
    @visiting = true
    try:
      return @core.visit!(batch, keys, snapshot, (&callback), index)
    ensure:
      @rows_read = @core.count
      @visiting = false

  def to_a():
    if @raw:
      @collecting = true
      @collected = []
      try:
        self.each |row|: null
        return @collected.flat_map: $it
      ensure:
        @collecting = false
        @collected = []
    rows = []
    self.each |row|: rows.push!(row)
    rows

  def batches(size: 1024, &block):
    raise ArgumentError("batch size must be a positive integer") unless Int === size and size > 0
    if @raw:
      @batching = true
      @batch_size = size
      @batch_buffer = []
      try:
        self.each(&block)
        block(@batch_buffer) unless @batch_buffer.empty? or @stopped
        return self
      ensure:
        @batching = false
        @batch_buffer = []
    buffer = []
    self.each |row|:
      buffer.push!(row)
      if buffer.count == size:
        block(buffer)
        buffer = []
    block(buffer) unless buffer.empty?
    self
