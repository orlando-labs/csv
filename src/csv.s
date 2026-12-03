package csv

from csv.reader import Reader
from csv.sniff import sniff
from csv.parser import Parser
from csv.options import Options
from csv.memory_source import MemorySource

export Reader, Parser, Options, read, each, batches, parse, parse_bytes, sniff

def read(source, **options): Reader(source, **options).to_a

def each(source, **options, &block): Reader(source, **options).each(&block)

def batches(source, size: 1024, **options, &block): Reader(source, **options).batches(size:, &block)

def parse(text, **options): read(MemorySource(text.bytes), **options)

def parse_bytes(bytes, **options): read(MemorySource(bytes), **options)
