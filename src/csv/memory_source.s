package csv.memory_source

export MemorySource

class MemorySource:
  def init(@bytes): null

  def each_chunk(size: 65536, &block):
    offset = 0
    while offset < @bytes.count:
      count = Math.min(size, @bytes.count - offset)
      block(@bytes.slice(offset, count))
      offset += count
    null
