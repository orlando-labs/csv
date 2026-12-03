package csv.oracle_test
import csv
export main

def main():
  fixtures = Json.parse(fs.read_text("tests/oracle.json"))
  fixtures.each.with_index |fixture, index|:
    options = fixture["options"]
    actual = csv.parse(fixture["text"], chunk_size: fixture["chunk_size"], **options)
    raise ValueError("CSV oracle case #{index}: #{Json.generate(actual)}") unless actual == fixture["rows"]
  print "PASS #{fixtures.count} Python csv oracle cases"
  0
