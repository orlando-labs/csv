package csv.bench_prepare
export main

def main():
  fs.mkdir_p("build")
  row = "123,alpha,\"hello, world\",Мир,\"quote \"\"value\"\"\",0.125,last\r\n"
  block = row * 1000
  fs.File.open("build/bench.csv", :write, create: true, truncate: true) |file|:
    100.times: file.write_all!(block.bytes)
  fs.File.open("build/bench-unique.csv", :write, create: true, truncate: true) |file|:
    100.times |group|:
      lines = Array.of(1000) |index|:
        id = 100000 + group * 1000 + index
        "#{id},alpha#{id},\"hello, #{id}\",Мир#{id},\"quote \"\"#{id}\"\"\",0.#{id},last#{id}\r\n"
      file.write_all!(lines.join("").bytes)
  print "100000 records"
  0
