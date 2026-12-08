include_guard(GLOBAL)

function(declare_dependency NAME)
    cmake_parse_arguments("" "" "" "INCLUDES;MONOLIBTIC;SHARED;STATIC;LIBRARIES" ${ARGN})
    string(REPLACE ":" "_" TGT _${NAME})
    add_library(${TGT} INTERFACE)
    set(INCS)
    if(DEFINED _INCLUDES)
        foreach(DIR IN LISTS _INCLUDES)
            list(APPEND INCS ${STAGING_DIR}/include/${DIR})
        endforeach()
    else()
        list(APPEND INCS ${STAGING_DIR}/include)
    endif()
    set(LIBS)
    if(MONOLIBTIC)
        list(PREPEND _STATIC ${_MONOLIBTIC})
    else()
        list(PREPEND _SHARED ${_MONOLIBTIC})
    endif()
    foreach(SUBDEP IN LISTS _STATIC)
        list(APPEND LIBS ${STAGING_DIR}/lib/lib${SUBDEP}.a)
    endforeach()
    foreach(SUBDEP IN LISTS _SHARED)
        if(WIN32)
            # MinGW can't link a bare DLL, and shared libs install their DLL
            # to staging/bin with the import lib (lib<name>.dll.a) in
            # staging/lib. Link against the import lib.
            list(APPEND LIBS ${STAGING_DIR}/lib/lib${SUBDEP}.dll.a)
        else()
            list(APPEND LIBS ${STAGING_DIR}/lib/lib${SUBDEP}${LIB_EXT})
        endif()
    endforeach()
    list(APPEND LIBS ${_LIBRARIES})
    target_include_directories(${TGT} INTERFACE ${INCS})
    target_link_libraries(${TGT} INTERFACE ${LIBS})
    add_library(${NAME} ALIAS ${TGT})
endfunction()

# android-luajit-launcher
declare_dependency(android-luajit-launcher::7z MONOLIBTIC 7z LIBRARIES android log)

# crengine
declare_dependency(crengine::crengine)
target_link_libraries(
    _crengine__crengine
    INTERFACE
    ${OUTPUT_DIR}/thirdparty/crengine/build/libcrengine.a
    freetype2::freetype
    harfbuzz::harfbuzz
    libunibreak::unibreak
    fribidi::fribidi
    libjpeg-turbo::jpeg
    libpng::png16
    libwebp::webpdemux
    lunasvg::lunasvg
    md4c::html
    srell::srell
    utf8proc::utf8proc
    xxhash::xxhash
    zlib::z
    zstd::zstd
)
target_include_directories(_crengine__crengine INTERFACE ${OUTPUT_DIR}/thirdparty/crengine/build ${THIRDPARTY_DIR}/kpvcrlib/crengine/crengine/include)

# czmq
set(LIBRARIES)
if(NOT APPLE AND NOT ANDROID)
    list(APPEND LIBRARIES rt)
endif()
declare_dependency(czmq::czmq MONOLIBTIC czmq zmq LIBRARIES ${LIBRARIES})

# djvulibre
set(LIBRARIES m pthread)
if(NOT (ANDROID AND MONOLIBTIC))
    list(APPEND LIBRARIES stdc++)
endif()
if(APPLE)
    list(APPEND LIBRARIES "-framework CoreFoundation")
endif()
# On Windows there is no libc iconv; the vendored miniconv recipe installs it
# as staging/lib/libiconv.a and its iconv.h maps iconv_* to miniconv_*.
# djvulibre's GUnicode.cpp pulls those symbols in.
if(WIN32)
    list(APPEND LIBRARIES ${STAGING_DIR}/lib/libiconv.a)
endif()
declare_dependency(djvulibre::djvulibre MONOLIBTIC jpeg STATIC djvulibre LIBRARIES ${LIBRARIES})

# freetype
declare_dependency(freetype2::freetype INCLUDES freetype2 MONOLIBTIC freetype STATIC brotlicommon brotlidec)

# fribidi
declare_dependency(fribidi::fribidi INCLUDES fribidi MONOLIBTIC fribidi)

# giflib
declare_dependency(giflib::gif MONOLIBTIC gif)

# harfbuzz
declare_dependency(harfbuzz::harfbuzz INCLUDES freetype2 harfbuzz MONOLIBTIC harfbuzz)

# inkview
declare_dependency(inkview::inkview_517)
target_include_directories(_inkview__inkview_517 INTERFACE ${INKVIEW_DIR}/517)
target_link_libraries(_inkview__inkview_517 INTERFACE ${INKVIEW_DIR}/517/libinkview.so)

# koreader-lfs
declare_dependency(koreader-lfs::koreader-lfs MONOLIBTIC koreader-lfs)

# libarchive
declare_dependency(libarchive::libarchive MONOLIBTIC archive)
declare_dependency(libarchive::libarchive_static STATIC archive)
# The static archive's entropy source uses the BCrypt API. Attach it as an
# interface dependency so it lands *after* libarchive.a on the link line
# (GNU ld is single-pass; a direct plain-name dep gets hoisted ahead of the
# full-path interface libs and fails to resolve the references).
if(WIN32)
    target_link_libraries(_libarchive__libarchive_static INTERFACE bcrypt)
endif()

# leptonica
declare_dependency(leptonica::leptonica INCLUDES leptonica MONOLIBTIC leptonica)

# libjpeg-turbo
declare_dependency(libjpeg-turbo::jpeg MONOLIBTIC jpeg)
declare_dependency(libjpeg-turbo::turbojpeg MONOLIBTIC turbojpeg)

# libk2pdfopt
set(LIBRARIES k2pdfopt)
if(MONOLIBTIC)
    if(ANDROID)
        list(APPEND LIBRARIES cpu_features ndk_compat)
    endif()
    list(APPEND LIBRARIES leptonica tesseract)
endif()
declare_dependency(libk2pdfopt::k2pdfopt INCLUDES k2pdfopt leptonica MONOLIBTIC ${LIBRARIES})

# libpng
declare_dependency(libpng::png16 MONOLIBTIC png16)

# libressl
set(CRYPTO_LIBS)
set(SSL_LIBS)
if(MONOLIBTIC)
    list(APPEND CRYPTO_LIBS pthread)
    list(APPEND SSL_LIBS pthread)
    if(NOT ANDROID)
        list(APPEND CRYPTO_LIBS rt)
        list(APPEND SSL_LIBS rt)
    endif()
endif()
declare_dependency(libressl::crypto MONOLIBTIC crypto LIBRARIES ${CRYPTO_LIBS})
declare_dependency(libressl::ssl MONOLIBTIC ssl LIBRARIES ${SSL_LIBS})

# libunibreak
declare_dependency(libunibreak::unibreak MONOLIBTIC unibreak)

# libwebp
declare_dependency(libwebp::webpdemux MONOLIBTIC webp webpdemux)

# libzmq
set(LIBRARIES)
if(NOT APPLE AND NOT ANDROID)
    list(APPEND LIBRARIES rt)
endif()
if(MONOLIBTIC)
    list(APPEND LIBRARIES pthread)
endif()
declare_dependency(libzmq::zmq MONOLIBTIC zmq LIBRARIES ${LIBRARIES})

# lodepng
declare_dependency(lodepng::lodepng MONOLIBTIC lodepng)

# lpeg
if(MONOLIBTIC)
    declare_dependency(lpeg::lpeg LIBRARIES ${STAGING_DIR}/lib/lpeg.a)
endif()

# lua-rapidjson
if(MONOLIBTIC)
    declare_dependency(lua-rapidjson::rapidjson LIBRARIES ${STAGING_DIR}/lib/rapidjson.a)
endif()

# luajit
if(USE_LUAJIT_LIB)
    if(WIN32)
        # LuaJIT ships lua51.dll (staging/bin) and libluajit-5.1.dll.a
        # (staging/lib). Neither matches the generic SHARED naming
        # (lib<name>${LIB_EXT} -> libluajit.dll), and MinGW cannot link a
        # bare DLL anyway, so point the dependency at the import lib.
        declare_dependency(luajit::luajit INCLUDES luajit-2.1 LIBRARIES ${STAGING_DIR}/lib/libluajit-5.1.dll.a)
    else()
        declare_dependency(luajit::luajit INCLUDES luajit-2.1 SHARED luajit)
    endif()
    get_target_property(LUAJIT_LIB luajit::luajit INTERFACE_LINK_LIBRARIES)
else()
    declare_dependency(luajit::luajit INCLUDES luajit-2.1)
    set(LUAJIT_LIB)
endif()
get_target_property(LUAJIT_INC luajit::luajit INTERFACE_INCLUDE_DIRECTORIES)
declare_dependency(luajit::luajit_static INCLUDES luajit-2.1 STATIC luajit-5.1 LIBRARIES dl m)

# luasec
if(MONOLIBTIC)
    declare_dependency(luasec::ssl LIBRARIES ${STAGING_DIR}/lib/ssl.a)
endif()

# luasocket
if(MONOLIBTIC)
    declare_dependency(luasocket::luasocket STATIC luasocket)
    declare_dependency(luasocket::mcore LIBRARIES ${STAGING_DIR}/lib/mcore.a)
    declare_dependency(luasocket::score LIBRARIES ${STAGING_DIR}/lib/score.a)
endif()

# lunasvg
declare_dependency(lunasvg::lunasvg MONOLIBTIC lunasvg)

# md4c
declare_dependency(md4c::html STATIC md4c-html md4c)

# mupdf
set(STATIC_LIBS mupdf mupdf-third aes)
set(SYS_LIBS m)
if(ANDROID)
    list(APPEND SYS_LIBS log)
endif()
set(MONO_LIBS archive freetype harfbuzz jpeg webp webpdemux z)
if(NOT (APPLE OR EMULATE_READER))
    list(APPEND STATIC_LIBS lzma)
endif()
declare_dependency(
    mupdf::mupdf
    MONOLIBTIC ${MONO_LIBS}
    STATIC ${STATIC_LIBS}
    LIBRARIES ${SYS_LIBS}
)

# openlipclua
if(MONOLIBTIC)
    declare_dependency(openlipclua::libopenlipclua SHARED lipc STATIC openlipclua)
endif()

# nanosvg
declare_dependency(nanosvg::nanosvg LIBRARIES m)

# popen-noshell
declare_dependency(popen-noshell::popen-noshell STATIC popen_noshell)

# pthread
set(THREADS_PREFER_PTHREAD_FLAG TRUE)
find_package(Threads REQUIRED)
if(NOT Threads_FOUND OR NOT CMAKE_USE_PTHREADS_INIT)
    message(FATAL_ERROR "pthread library not found!")
endif()
add_library(pthread INTERFACE)
target_link_libraries(pthread INTERFACE Threads::Threads)

# sqlite
declare_dependency(sqlite::sqlite3 MONOLIBTIC sqlite3)

# srell
declare_dependency(srell::srell)

# turbo
if(MONOLIBTIC)
    declare_dependency(turbo::tffi_wrap STATIC tffi_wrap)
endif()

# utf8proc
declare_dependency(utf8proc::utf8proc MONOLIBTIC utf8proc)

# xxhash
declare_dependency(xxhash::xxhash MONOLIBTIC xxhash)

# xz
declare_dependency(xz::lzma_static STATIC lzma)

# zlib
declare_dependency(zlib::z MONOLIBTIC z)
declare_dependency(zlib::z_static STATIC z)

# zstd
declare_dependency(zstd::zstd MONOLIBTIC zstd)
declare_dependency(zstd::zstd_static STATIC zstd)
