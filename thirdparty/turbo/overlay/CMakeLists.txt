cmake_minimum_required(VERSION 3.17.5)
project(turbo LANGUAGES C)

find_package(PkgConfig REQUIRED)
pkg_check_modules(OpenSSL openssl REQUIRED IMPORTED_TARGET)

add_library(tffi_wrap)
target_include_directories(tffi_wrap PRIVATE deps/http-parser)
target_link_libraries(tffi_wrap PRIVATE PkgConfig::OpenSSL)
target_sources(tffi_wrap PRIVATE deps/http-parser/http_parser.c deps/turbo_ffi_wrap.c)

# openssl/dtls1.h pulls in winsock2.h -> windows.h -> wincrypt.h, and that
# header has `#define X509_NAME ((LPCSTR) 7)` which clobbers OpenSSL's own
# X509_NAME typedef and breaks x509v3.h parsing. WIN32_LEAN_AND_MEAN stops
# windows.h from including wincrypt.h. Applied per-target to avoid touching
# the global CMAKE_C_FLAGS (which would override the toolchain flags).
if(WIN32)
    target_compile_definitions(tffi_wrap PRIVATE WIN32_LEAN_AND_MEAN)
endif()
