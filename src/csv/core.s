package csv.core

export ParserCore, create

native class ParserCore from "csv.ParserCore" collected:
  def destroy!() from "csv_free"
  def feed!(bytes, final as Bool) from "csv_feed"
  def lines() from "csv_lines"
  def count() from "csv_count"
  def stop!() from "csv_stop"
  def set_count!(count as Int) from "csv_set_count"
  def visit!(rows, keys, snapshot, callback, index as Int) from "csv_visit"

native def create(config) from "csv_create"
