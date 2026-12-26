-- Automatically generated with ffi-cdecl.

require("ffi").cdef[[
typedef unsigned char Byte;
typedef Byte Bytef;
typedef unsigned long uLong;
typedef uLong uLongf;
typedef unsigned uInt;
typedef void *voidpf;
typedef voidpf (*alloc_func)(voidpf, uInt, uInt);
typedef void (*free_func)(voidpf, voidpf);
struct z_stream_s {
  Bytef *next_in;
  uInt avail_in;
  uLong total_in;
  Bytef *next_out;
  uInt avail_out;
  uLong total_out;
  char *msg;
  struct internal_state *state;
  alloc_func zalloc;
  free_func zfree;
  voidpf opaque;
  int data_type;
  uLong adler;
  uLong reserved;
};
typedef struct z_stream_s z_stream;
typedef z_stream *z_streamp;
uLong compressBound(uLong);
int compress2(Bytef *, uLongf *, const Bytef *, uLong, int);
uLong crc32(uLong, const Bytef *, uInt);
int uncompress(Bytef *, uLongf *, const Bytef *, uLong);
const char *zlibVersion(void);
int inflateInit2_(z_streamp, int, const char *, int);
int inflate(z_streamp, int);
int inflateEnd(z_streamp);
int inflateReset(z_streamp);
]]
