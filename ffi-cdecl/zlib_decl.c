#include <zlib.h>

cdecl_type(Byte)
cdecl_type(Bytef)
cdecl_type(uLong)
cdecl_type(uLongf)
cdecl_type(uInt)
cdecl_type(voidpf)
cdecl_type(alloc_func)
cdecl_type(free_func)

cdecl_struct(z_stream_s)
cdecl_type(z_stream)
cdecl_type(z_streamp)

cdecl_func(compressBound)
cdecl_func(compress2)
cdecl_func(crc32)
cdecl_func(uncompress)
cdecl_func(zlibVersion)
cdecl_func(inflateInit2_)
cdecl_func(inflate)
cdecl_func(inflateEnd)
cdecl_func(inflateReset)
