package csv.parser

from csv.options import Options
from csv.core import create

export Parser

# Incremental, encoding-aware scanner. Returned batches own their strings.
class Parser:
  def init(**kwargs):
    @options = Options(**kwargs)
    @core = create(@options.native_config)
    @closed = false

  def feed!(bytes):
    raise IOError("CSV parser is closed") if @closed
    try:
      @core.feed!(bytes, false)
    rescue ValueError |error|:
      close!
      raise error
    rescue ArgumentError |error|:
      close!
      raise error

  def finish!():
    raise IOError("CSV parser is closed") if @closed
    try:
      @core.feed!("".bytes, true)
    ensure:
      close!

  def lines():
    raise IOError("CSV parser is closed") if @closed
    @core.lines

  def close!():
    unless @closed:
      @core.destroy!
      @closed = true
    null

  def closed?(): @closed
