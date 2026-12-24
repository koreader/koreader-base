#include <zlib.h>

cdecl_type(Byte)
cdecl_type(Bytef)
cdecl_type(uLong)
cdecl_type(uLongf)
cdecl_type(uInt)

cdecl_struct(z_stream_s)

cdecl_func(compressBound)
cdecl_func(compress2)
cdecl_func(crc32)
cdecl_func(uncompress)
cdecl_func(zlibVersion)
cdecl_func(inflateInit2_)
cdecl_func(inflate)
cdecl_func(inflateEnd)
cdecl_func(inflateReset)
