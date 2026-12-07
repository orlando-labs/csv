#include "runtime/sputnik_ext.h"
#include <iconv.h>
#include <cerrno>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>
#include <memory>
#include <stdexcept>
#include <algorithm>
#include <limits>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <array>

#if defined(SPUTNIK_STR_TABLE_ABI_VERSION) && defined(__GNUC__)
extern "C" SputnikValue sputnik_make_str_table(SputnikCtx *, const SputnikStrView *,
    size_t, const size_t *, size_t)
#ifdef __APPLE__
    __attribute__((weak_import));
#else
    __attribute__((weak));
#endif
#endif

#if defined(SPUTNIK_ROW_VISIT_ABI_VERSION) && defined(__GNUC__)
extern "C" SputnikStatus sputnik_visit_rows(SputnikCtx *, SputnikValue, SputnikValue,
    SputnikValue, SputnikValue, SputnikRowCursor *, size_t *)
#ifdef __APPLE__
    __attribute__((weak_import));
#else
    __attribute__((weak));
#endif
#endif

namespace {
struct Error : std::runtime_error { const char *kind; Error(const char *k, const std::string &m) : std::runtime_error(m), kind(k) {} };
void check(bool good, const char *kind, const std::string &message) { if (!good) throw Error(kind, message); }
void check(bool good, const char *kind, const char *message) { if (!good) throw Error(kind, message); }
std::string str(SputnikCtx *cx, SputnikValue v) { const char *p; size_t n; check(sputnik_str_view(cx,v,&p,&n),"TypeError","expected Str"); return {p,n}; }
bool boolean(SputnikCtx *cx, SputnikValue v) { int b; check(sputnik_as_bool(cx,v,&b),"TypeError","expected Bool"); return b; }
int64_t integer(SputnikCtx *cx, SputnikValue v) { int64_t n; check(sputnik_as_int(cx,v,&n),"TypeError","expected Int"); return n; }
std::string key(std::string s) { std::string out; for (unsigned char c:s) if (c!='-' && c!='_' && c!=' ') out+=char(std::tolower(c)); return out; }
struct Parser {
  using Clock=std::chrono::steady_clock;
  bool profile=std::getenv("CSV_PROFILE")!=nullptr;
  int64_t parse_ns=0, marshal_ns=0, decode_ns=0;
  size_t profile_bytes=0, profile_rows=0, profile_fields=0;
  size_t profile_row_grows=0;
  bool scalar_abi=std::getenv("CSV_SCALAR_ABI")!=nullptr;
#ifdef SPUTNIK_ROW_VISIT_ABI_VERSION
  SputnikRowCursor cursor{0,0};
#else
  struct { int64_t rows_read=0; int stopped=0; } cursor;
#endif
  std::string delimiter, quote, escape, comment, newline, encoding, errors, bom;
  bool double_quote, quoting, initial_space, strict, normalize, strip;
  size_t field_limit, record_limit, column_limit;
  iconv_t codec = (iconv_t)-1;
  std::string undecoded, text;
  std::string structural;
  std::array<unsigned char,256> structural_bytes{};
  bool ascii_tokens=false;
  char delim_byte=0,quote_byte=0,escape_byte=0,comment_byte=0;
  // Offsets stay valid while a field grows or a record crosses feed calls.
  // Only completed records are passed to the ABI.
  std::vector<size_t> field_ends;
#ifdef SPUTNIK_STR_TABLE_ABI_VERSION
  std::vector<SputnikStrView> views;
#endif
  std::vector<size_t> ready_ends;
  enum State { Start, Bare, Quoted, Closed } state=Start;
  bool initialized=false, finished=false, escaped=false, pending_cr=false, commented=false, touched=false, utf8=false;
  size_t record_bytes=0, line=1, record=1;
  explicit Parser(SputnikCtx *cx, SputnikValue config) {
    check(sputnik_is_list(cx,config) && sputnik_list_len(cx,config)==17,"ArgumentError","invalid CSV parser configuration");
    auto at=[&](size_t i){return sputnik_list_at(cx,config,i);};
    delimiter=str(cx,at(0)); quote=str(cx,at(1)); escape=str(cx,at(2));
    double_quote=boolean(cx,at(3)); quoting=boolean(cx,at(4)); initial_space=boolean(cx,at(5)); strict=boolean(cx,at(6));
    newline=str(cx,at(7)); normalize=boolean(cx,at(8)); encoding=str(cx,at(9)); errors=str(cx,at(10)); bom=str(cx,at(11));
    comment=str(cx,at(12)); strip=boolean(cx,at(13));
    auto limit=[&](size_t i){auto n=integer(cx,at(i)); check(n>=0,"ArgumentError","CSV limits must be nonnegative");return n ? size_t(n) : std::numeric_limits<size_t>::max();};
    field_limit=limit(14);record_limit=limit(15);column_limit=limit(16);
    structural="\r\n"; structural+=delimiter[0];
    if(quoting&&!quote.empty())structural+=quote[0];
    if(!escape.empty())structural+=escape[0];
    for(unsigned char c:structural)structural_bytes[c]=1;
    ascii_tokens=delimiter.size()==1&&quote.size()<=1&&escape.size()<=1&&comment.size()<=1;
    delim_byte=delimiter[0];quote_byte=quote.empty()?0:quote[0];escape_byte=escape.empty()?0:escape[0];comment_byte=comment.empty()?0:comment[0];
    check(errors=="strict"||errors=="replace"||errors=="ignore","ArgumentError","encoding_errors must be strict, replace or ignore");
  }
  ~Parser() {
    if (codec!=(iconv_t)-1) iconv_close(codec);
    if(profile)std::fprintf(stderr,"CSV_PROFILE bytes=%zu rows=%zu fields=%zu parse_ms=%.3f marshal_ms=%.3f decode_ms=%.3f row_grows=%zu\n",profile_bytes,profile_rows,profile_fields,parse_ns/1e6,marshal_ns/1e6,decode_ns/1e6,profile_row_grows);
  }
  [[noreturn]] void fail(const std::string &message) { throw Error("ValueError","CSV record "+std::to_string(record)+", line "+std::to_string(line)+": "+message); }
  size_t ready_count() const { return ready_ends.empty() ? 0 : ready_ends.back(); }
  size_t field_start() const { return field_ends.empty() ? 0 : field_ends.back(); }
  size_t field_size() const { return text.size() - field_start(); }
  size_t columns() const { return field_ends.size() - ready_count(); }

  void append(std::string_view bytes) {
    if (bytes.size() > field_limit - field_size()) fail("field byte limit exceeded");
    text.append(bytes);
  }
  void column() {
    if (columns() >= column_limit) fail("column limit exceeded");
    if (strip) {
      const auto start = field_start();
      const auto field = std::string_view(text).substr(start);
      const char *spaces = " \t\r\n\v\f";
      const auto first = field.find_first_not_of(spaces);
      if (first == std::string_view::npos) text.resize(start);
      else {
        text.resize(start + field.find_last_not_of(spaces) + 1);
        text.erase(start, first);
      }
    }
    if (profile && field_ends.size() == field_ends.capacity()) ++profile_row_grows;
    field_ends.push_back(text.size());
    state = Start;
  }
  void end_record() {
    if (!commented) {
      if (touched || columns() || field_size()) column();
      ready_ends.push_back(field_ends.size());
    }
    state=Start;escaped=false;commented=false;touched=false;record_bytes=0;++record;
  }

  void release_records() {
    const auto count = ready_count();
    if (count) {
      const auto bytes = field_ends[count-1];
      text.erase(0, bytes);
      field_ends.erase(field_ends.begin(), field_ends.begin()+count);
      for (auto &end : field_ends) end -= bytes;
    }
    ready_ends.clear();
  }
  void newline_event(std::string_view e) {
    const bool terminator = newline=="auto" || newline==e;
    if(!terminator) {
      bool counted=false;
      for(char c:e) {
        auto part=std::string_view(&c,1);
        if(newline==part){newline_event(part);counted=true;}else token(part);
      }
      if(!counted)++line;
      return;
    }
    if(commented) end_record();
    else if(escaped) { append(normalize ? std::string_view("\n") : e);escaped=false;touched=true; }
    else if(state==Quoted) append(normalize ? std::string_view("\n") : e);
    else end_record();
    ++line;
  }
  void token(std::string_view c) {
    if(ascii_tokens&&c.size()==1){token_byte(c[0]);return;}
    if(commented) return;
    if(escaped) { append(c);escaped=false;state=state==Quoted?Quoted:Bare;touched=true;return; }
    if(state!=Closed&&!escape.empty()&&c==escape) { escaped=true;touched=true;return; }
    if(state==Quoted) {
      if(quoting&&c==quote)state=double_quote?Closed:Bare;else append(c);
      return;
    }
    if(state==Closed) {
      if(quoting&&double_quote&&c==quote){append(c);state=Quoted;return;}
      if(c==delimiter){column();touched=true;return;}
      if(strict)fail("expected delimiter after closing quote");
      append(c);state=Bare;return;
    }
    if(state==Start&&initial_space&&c==" ")return;
    if(state==Start&&columns()==0&&!touched&&!comment.empty()&&c==comment){commented=true;return;}
    if(c==delimiter){column();touched=true;return;}
    if(state==Start&&quoting&&c==quote){state=Quoted;touched=true;return;}
    append(c);state=Bare;touched=true;
  }
  void append_byte(char c) {
    if(field_size()==field_limit)fail("field byte limit exceeded");
    text.push_back(c);
  }
  void token_byte(char c) {
    if(commented)return;
    if(escaped){append_byte(c);escaped=false;state=state==Quoted?Quoted:Bare;touched=true;return;}
    if(state!=Closed&&escape_byte&&c==escape_byte){escaped=true;touched=true;return;}
    if(state==Quoted){if(quoting&&c==quote_byte)state=double_quote?Closed:Bare;else append_byte(c);return;}
    if(state==Closed){
      if(quoting&&double_quote&&c==quote_byte){append_byte(c);state=Quoted;return;}
      if(c==delim_byte){column();touched=true;return;}
      if(strict)fail("expected delimiter after closing quote");
      append_byte(c);state=Bare;return;
    }
    if(state==Start&&initial_space&&c==' ')return;
    if(state==Start&&columns()==0&&!touched&&comment_byte&&c==comment_byte){commented=true;return;}
    if(c==delim_byte){column();touched=true;return;}
    if(state==Start&&quoting&&c==quote_byte){state=Quoted;touched=true;return;}
    append_byte(c);state=Bare;touched=true;
  }
  void decoded_ascii(SputnikCtx *cx, std::string_view data) {
    // When the entire chunk fits the remaining limits, an unquoted
    // delimiter-terminated span needs neither token processing nor another
    // round of per-column checks. Partial, escaped and stripped fields
    // continue through the same state machine as before.
    const bool simple = !strip && !initial_space && !comment_byte && !escape_byte &&
        data.size() < field_limit && data.size() < record_limit - record_bytes &&
        data.size() < column_limit - columns();
    size_t i=0;
    while(i<data.size()) {
      if((i&65535)==0)check(!sputnik_task_cancelled(cx),"IOError","CSV reading cancelled");
      char c=data[i];
      if(pending_cr) {
        pending_cr=false;
        if(c=='\n'){++i;newline_event("\r\n");continue;}
        newline_event("\r");
      }
      if (simple && state == Start && !escaped && !commented) {
        auto end = i;
        while (end < data.size() && !structural_bytes[static_cast<unsigned char>(data[end])])
          ++end;
        if (end < data.size() && data[end] == delim_byte) {
          text.append(data.data() + i, end - i);
          record_bytes += end - i + 1;
          field_ends.push_back(text.size());
          touched = true;
          i = end + 1;
          continue;
        }
        if (end > i) {
          text.append(data.data() + i, end - i);
          record_bytes += end - i;
          touched = true;
          state = Bare;
          i = end;
          if (i == data.size()) break;
          c = data[i];
        }
      }
      if(!escaped&&!commented) {
        if(state==Start&&!structural_bytes[static_cast<unsigned char>(c)]&&
           !(initial_space&&c==' ')&&!(comment_byte&&columns()==0&&!touched&&c==comment_byte))state=Bare;
        if(state==Bare||state==Quoted) {
          auto stop=i;
          while(stop<data.size()&&!structural_bytes[static_cast<unsigned char>(data[stop])])++stop;
          if(stop>i) {
            auto span=data.substr(i,stop-i);
            if(span.size()>record_limit-record_bytes)fail("record byte limit exceeded");
            record_bytes+=span.size();append(span);touched=true;i=stop;
            if(i==data.size())break;
            c=data[i];
          }
        }
      }
      if(record_bytes==record_limit)fail("record byte limit exceeded");
      ++record_bytes;++i;
      if(c=='\r')pending_cr=true;
      else if(c=='\n')newline_event("\n");
      else token_byte(c);
    }
  }
  void decoded(SputnikCtx *cx, std::string_view data) {
    // UTF-8 is validated before this scan. With ASCII controls every byte
    // within a non-structural span belongs to field data, including Unicode.
    if(ascii_tokens){decoded_ascii(cx,data);return;}
    size_t i=0;
    while(i<data.size()) {
      if((i&65535)==0)check(!sputnik_task_cancelled(cx),"IOError","CSV reading cancelled");
      // Copy ordinary UTF-8 spans once; dispatch only CSV control characters.
      // structural bytes are ASCII or leading UTF-8 bytes, never continuations.
      if(!pending_cr&&!escaped&&!commented&&(state==Bare||state==Quoted)) {
        auto stop=i;
        while(stop<data.size()&&!structural_bytes[static_cast<unsigned char>(data[stop])])++stop;
        if(stop>i) {
          auto span=data.substr(i,stop-i);
          if(span.size()>record_limit-record_bytes)fail("record byte limit exceeded");
          record_bytes+=span.size();append(span);touched=true;i=stop;
          if(i==data.size())break;
        }
      }
      unsigned char first=data[i]; size_t width=first<128?1:first<224?2:first<240?3:4;
      check(i+width<=data.size(),"ValueError","incomplete UTF-8 output from codec");
      auto c=data.substr(i,width);i+=width;
      if(pending_cr) { pending_cr=false;if(c=="\n"){newline_event("\r\n");continue;}newline_event("\r"); }
      if(width>record_limit || record_bytes>record_limit-width)fail("record byte limit exceeded");record_bytes+=width;
      if(c=="\r")pending_cr=true;
      else if(c=="\n")newline_event("\n");
      else token(c);
    }
  }
  bool initialize(bool final) {
    if(initialized)return true;
    if(undecoded.size()<4&&!final)return false;
    const auto starts=[&](const std::string &p){return undecoded.compare(0,p.size(),p)==0;};
    std::string detected;size_t bytes=0;
    if(starts(std::string("\0\0\xfe\xff",4))){detected="UTF-32BE";bytes=4;}
    else if(starts(std::string("\xff\xfe\0\0",4))){detected="UTF-32LE";bytes=4;}
    else if(starts(std::string("\xef\xbb\xbf",3))){detected="UTF-8";bytes=3;}
    else if(starts(std::string("\xff\xfe",2))){detected="UTF-16LE";bytes=2;}
    else if(starts(std::string("\xfe\xff",2))){detected="UTF-16BE";bytes=2;}
    auto name=key(encoding);
    if(name=="utf8sig"){encoding="UTF-8";name="utf8";}
    if(bom=="require"&&!bytes)throw Error("ValueError","CSV byte order mark required");
    if(name=="auto")encoding=bytes?detected:"UTF-8";
    else if(name=="utf16"||name=="utf32") {
      check(bytes && key(detected).find(name)==0,"ValueError","UTF-16/32 requires a matching BOM or explicit LE/BE encoding");encoding=detected;
    } else if(bytes && bom!="keep") {
      check(key(encoding)==key(detected),"ValueError","CSV BOM conflicts with explicit encoding");
    }
    if(bytes&&bom!="keep")undecoded.erase(0,bytes);
    utf8=key(encoding)=="utf8";
    if(!utf8) {
      codec=iconv_open("UTF-8",encoding.c_str());
      check(codec!=(iconv_t)-1,"ArgumentError","unsupported text encoding: "+encoding);
    }
    initialized=true;return true;
  }
  // Strict UTF-8 validation without transcoding/copying already-UTF-8 data.
  // Return the valid prefix and distinguish a split code point from malformed
  // input; recovery keeps the existing iconv byte/sequence error policy.
  static size_t utf8_prefix(const char *data,size_t size,bool &incomplete) {
    size_t i=0;incomplete=false;
    while(i<size) {
      while(i+8<=size) {
        uint64_t word;std::memcpy(&word,data+i,8);
        if(word&UINT64_C(0x8080808080808080))break;
        i+=8;
      }
      if(i==size)break;
      auto lead=static_cast<unsigned char>(data[i]);
      if(lead<128){++i;continue;}
      const size_t width=lead>=0xc2&&lead<=0xdf?2:lead>=0xe0&&lead<=0xef?3:lead>=0xf0&&lead<=0xf4?4:0;
      if(!width)return i;
      for(size_t j=1;j<width;++j) {
        if(i+j==size){incomplete=true;return i;}
        const auto c=static_cast<unsigned char>(data[i+j]);
        if(c<0x80||c>0xbf||(j==1&&((lead==0xe0&&c<0xa0)||(lead==0xed&&c>0x9f)||(lead==0xf0&&c<0x90)||(lead==0xf4&&c>0x8f))))return i;
      }
      i+=width;
    }
    return i;
  }
  void utf8_feed(SputnikCtx *cx,bool final) {
    size_t offset=0;
    while(offset<undecoded.size()) {
      bool incomplete=false;
      auto start=profile?Clock::now():Clock::time_point{};
      auto count=utf8_prefix(undecoded.data()+offset,undecoded.size()-offset,incomplete);
      if(profile)decode_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
      decoded(cx,std::string_view(undecoded).substr(offset,count));offset+=count;
      if(offset==undecoded.size()||(incomplete&&!final))break;
      if(errors=="strict")fail("invalid or incomplete "+encoding+" byte sequence");
      if(errors=="replace")decoded(cx,"\xef\xbf\xbd");
      offset+=incomplete?undecoded.size()-offset:1;
    }
    undecoded.erase(0,offset);
  }
  void feed(SputnikCtx *cx, std::string_view bytes, bool final) {
    check(!finished,"IOError","CSV parser is already finished");
    undecoded.append(bytes);
    if(!initialize(final))return;
    if(utf8)utf8_feed(cx,final);
    else {
    char *input=undecoded.data();size_t left=undecoded.size();
    char output[32768];
    while(left) {
      char *to=output;size_t room=sizeof(output);errno=0;
      auto decode_start=profile?Clock::now():Clock::time_point{};
      const auto status=iconv(codec,&input,&left,&to,&room);
      if(profile)decode_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-decode_start).count();
      decoded(cx,std::string_view(output,sizeof(output)-room));
      if(status!=(size_t)-1)continue;
      if(errno==E2BIG)continue;
      if(errno==EINVAL&&!final)break;
      if(errno!=EILSEQ&&errno!=EINVAL)throw Error("ValueError","CSV encoding conversion failed");
      if(errors=="strict")fail("invalid or incomplete "+encoding+" byte sequence");
      if(errors=="replace")decoded(cx,"\xef\xbf\xbd");
      const auto enc=key(encoding);
      const size_t unit=enc.find("utf32")==0?4:enc.find("utf16")==0?2:1;
      const auto skip=errno==EINVAL ? left : std::min(unit,left);input+=skip;left-=skip;
      iconv(codec,nullptr,nullptr,nullptr,nullptr);
    }
    undecoded.erase(0,undecoded.size()-left);
    }
    if(final) {
      if(!utf8) {
      char output[32768];
      char *to=output;size_t room=sizeof(output);
      const auto flushed=iconv(codec,nullptr,nullptr,&to,&room);
      check(flushed!=(size_t)-1,"ValueError","CSV decoder flush failed");decoded(cx,{output,sizeof(output)-room});
      }
      if(pending_cr){pending_cr=false;newline_event("\r");}
      if(escaped){if(strict)fail("escape at end of input");append(escape);escaped=false;}
      if(state==Quoted&&strict)fail("unterminated quoted field");
      if(touched||columns()||field_size()||commented)end_record();
      finished=true;
    }
  }
};
Parser &parser(SputnikCtx *cx, SputnikValue value) {void *p=nullptr;if(!sputnik_handle_ptr(cx,value,"csv.ParserCore",&p))throw Error("IOError","CSV parser is closed");return *static_cast<Parser*>(p);}
template<class F> SputnikStatus boundary(SputnikCtx *cx,F f){try{f();return SPUTNIK_OK;}catch(const Error &e){return sputnik_fault(cx,e.kind,e.what());}catch(const std::exception&e){return sputnik_fault(cx,"IOError",e.what());}}
}
extern "C" {
SputnikStatus csv_create(SputnikCtx*cx,const SputnikValue*a,size_t n,SputnikValue*out){return boundary(cx,[&]{check(n==1,"ArgumentError","wrong native argument count");auto p=std::make_unique<Parser>(cx,a[0]);*out=sputnik_make_handle(cx,"csv.ParserCore",p.get());if(*out)p.release();});}
void csv_free(void *p){delete static_cast<Parser*>(p);}
SputnikStatus csv_count(SputnikCtx*cx,SputnikValue self,const SputnikValue*,size_t n,SputnikValue*out){return boundary(cx,[&]{check(n==0,"ArgumentError","wrong argument count");*out=sputnik_make_int(cx,parser(cx,self).cursor.rows_read);});}
SputnikStatus csv_stop(SputnikCtx*cx,SputnikValue self,const SputnikValue*,size_t n,SputnikValue*out){return boundary(cx,[&]{check(n==0,"ArgumentError","wrong argument count");parser(cx,self).cursor.stopped=1;*out=sputnik_make_null(cx);});}
SputnikStatus csv_set_count(SputnikCtx*cx,SputnikValue self,const SputnikValue*a,size_t n,SputnikValue*out){return boundary(cx,[&]{check(n==1,"ArgumentError","wrong argument count");auto &value=parser(cx,self);value.cursor.rows_read=integer(cx,a[0]);value.cursor.stopped=0;*out=sputnik_make_null(cx);});}
SputnikStatus csv_visit(SputnikCtx*cx,SputnikValue self,const SputnikValue*a,size_t n,SputnikValue*out){
  try {
    check(n==5,"ArgumentError","wrong argument count");auto &value=parser(cx,self);
    auto index=integer(cx,a[4]);check(index>=0,"ArgumentError","invalid row index");size_t next=size_t(index);
#ifdef SPUTNIK_ROW_VISIT_ABI_VERSION
    if(sputnik_visit_rows&&!value.scalar_abi&&sputnik_block_required_args(cx,a[3])>=0) {
      auto status=sputnik_visit_rows(cx,a[0],a[1],a[2],a[3],&value.cursor,&next);
      if(status!=SPUTNIK_OK)return status;
    }
#endif
    *out=sputnik_make_int(cx,next);return SPUTNIK_OK;
  }catch(const Error &e){return sputnik_fault(cx,e.kind,e.what());}catch(const std::exception&e){return sputnik_fault(cx,"IOError",e.what());}
}
SputnikStatus csv_lines(SputnikCtx*cx,SputnikValue self,const SputnikValue*,size_t n,SputnikValue*out){return boundary(cx,[&]{check(n==0,"ArgumentError","wrong native argument count");*out=sputnik_make_int(cx,parser(cx,self).line);});}
SputnikStatus csv_feed(SputnikCtx*cx,SputnikValue self,const SputnikValue*a,size_t n,SputnikValue*out){return boundary(cx,[&]{
  check(n==2,"ArgumentError","wrong native argument count");const uint8_t*p;size_t size;
  check(sputnik_bytes_view(cx,a[0],&p,&size),"TypeError","CSV feed expects Bytes");auto &value=parser(cx,self);
  auto start=value.profile?Parser::Clock::now():Parser::Clock::time_point{};
  value.feed(cx,{reinterpret_cast<const char*>(p),size},boolean(cx,a[1]));
  if(value.profile){value.parse_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(Parser::Clock::now()-start).count();value.profile_bytes+=size;start=Parser::Clock::now();}
  const auto row_count=value.ready_ends.size(),field_count=value.ready_count();
  bool bulk=false;
#ifdef SPUTNIK_STR_TABLE_ABI_VERSION
  if(sputnik_make_str_table&&!value.scalar_abi) {
    value.views.clear();
    value.views.reserve(field_count);
    size_t previous = 0;
    for (size_t i = 0; i < field_count; ++i) {
      const auto end = value.field_ends[i];
      value.views.push_back({value.text.data()+previous, end-previous});
      previous = end;
    }
    *out=sputnik_make_str_table(cx,value.views.data(),field_count,value.ready_ends.data(),row_count);
    value.views.clear();
    bulk=true;
  }
#endif
  if(!bulk) {
  std::vector<SputnikValue> rows;rows.reserve(value.ready_ends.size());std::vector<SputnikValue> fields;
  size_t first=0;
  for(auto end:value.ready_ends){
    fields.clear();fields.reserve(end-first);
    for (size_t i=first;i<end;++i) {
      const auto begin = i ? value.field_ends[i-1] : 0;
      fields.push_back(sputnik_make_str(cx, value.text.data()+begin, value.field_ends[i]-begin));
    }
    rows.push_back(sputnik_make_list(cx,fields.data(),fields.size()));first=end;
  }
  *out=sputnik_make_list(cx,rows.data(),rows.size());
  }
  if(value.profile){value.profile_rows+=row_count;value.profile_fields+=field_count;}
  value.release_records();
  if(value.profile)value.marshal_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(Parser::Clock::now()-start).count();
});}
const char *csv_sputnik_language_version(void){return SPUTNIK_VERSION;}
#ifdef SPUTNIK_CSV_PREBUILT
const char *sputnik_language_version(void) { return SPUTNIK_VERSION; }
#endif
}
