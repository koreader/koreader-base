include_guard(GLOBAL)

include(koreader_thirdparty_common)
include(koreader_thirdparty_libs)

function(declare_koreader_target NAME)
    cmake_parse_arguments("" "EXCLUDE_FROM_ALL" "SUFFIX;TYPE;VISIBILITY" "DEPENDS;SOURCES" ${ARGN})
    set(${NAME}_TYPE ${_TYPE} PARENT_SCOPE)
    set(${NAME}_DEPENDS ${_DEPENDS} PARENT_SCOPE)
    set(${NAME}_EXCLUDE_FROM_ALL ${_EXCLUDE_FROM_ALL} PARENT_SCOPE)
    set(${NAME}_SUFFIX ${_SUFFIX} PARENT_SCOPE)
    set(${NAME}_SOURCES ${_SOURCES} PARENT_SCOPE)
    set(${NAME}_VISIBILITY ${_VISIBILITY} PARENT_SCOPE)
    set(KOREADER_TARGETS ${KOREADER_TARGETS} ${NAME} PARENT_SCOPE)
endfunction()

function(setup_target NAME)
    if(${NAME}_TYPE STREQUAL "executable")
        add_executable(${NAME})
        set(_DESTINATION ${OUTPUT_DIR})
    elseif(${NAME}_TYPE STREQUAL "library")
        add_library(${NAME} SHARED)
        set(_DESTINATION ${OUTPUT_DIR}/libs)
    elseif(${NAME}_TYPE STREQUAL "monolibtic")
        if(MONOLIBTIC)
            add_library(${NAME} OBJECT)
        else()
            add_library(${NAME} SHARED)
        endif()
        set(_DESTINATION ${OUTPUT_DIR}/libs)
    else()
        message(FATAL_ERROR "unsupported target '${NAME}' type: ${${NAME}_TYPE}")
    endif()
    if(${NAME}_TYPE STREQUAL "monolibtic" AND MONOLIBTIC)
        set(OBJLIB TRUE)
    else()
        set(OBJLIB FALSE)
    endif()
    if(${NAME}_DEPENDS)
        target_link_libraries(${NAME} PRIVATE ${${NAME}_DEPENDS})
    endif()
    if(${NAME}_SUFFIX AND NOT OBJLIB)
        set_target_properties(${NAME} PROPERTIES SUFFIX ${${NAME}_SUFFIX})
    endif()
    if(${NAME}_VISIBILITY)
        if(${NAME}_VISIBILITY STREQUAL "hidden")
            set_target_properties(${NAME} PROPERTIES VISIBILITY_INLINES_HIDDEN TRUE)
        endif()
        set_target_properties(${NAME} PROPERTIES
            C_VISIBILITY_PRESET ${${NAME}_VISIBILITY}
            CXX_VISIBILITY_PRESET ${${NAME}_VISIBILITY}
        )
    endif()
    target_compile_options(${NAME} PRIVATE -Wall)
    if(CMAKE_BUILD_TYPE STREQUAL "Debug")
        target_compile_definitions(${NAME} PRIVATE DEBUG)
    endif()
    set_target_properties(${NAME} PROPERTIES EXCLUDE_FROM_ALL ${${NAME}_EXCLUDE_FROM_ALL})
    target_sources(${NAME} PRIVATE ${${NAME}_SOURCES})
    # Post-build install command.
    if(NOT OBJLIB)
        set(INSTALL_CMD)
        append_binary_install_command(INSTALL_CMD $<TARGET_FILE_NAME:${NAME}> DESTINATION ${_DESTINATION})
        add_custom_command(TARGET ${NAME} POST_BUILD VERBATIM ${INSTALL_CMD})
    endif()
    # Custom finalization.
    string(REPLACE "-" "_" SETUP setup_${NAME})
    if(COMMAND ${SETUP})
        # Work around lack of `cmake_language(CALL …)` until version 3.18.
        set(FNAME ${CMAKE_CURRENT_BINARY_DIR}/${SETUP}.cmake)
        file(WRITE ${FNAME} "${SETUP}()\n")
        include(${FNAME})
    endif()
endfunction()

# KOREADER LIBRARIES. {{{

# blitbuffer
if(ANDROID OR BOOKEEN OR CERVANTES OR KINDLE OR KOBO OR POCKETBOOK OR REMARKABLE OR USE_SDL)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_koreader_target(
    blitbuffer TYPE monolibtic
    ${EXCLUDE_FROM_ALL}
    SOURCES blitbuffer.c
    VISIBILITY hidden
)
function(setup_blitbuffer)
    target_compile_options(blitbuffer PRIVATE -Wno-maybe-uninitialized SHELL:${VECTO_CFLAGS})
endfunction()

# koreade-cre
declare_koreader_target(
    koreader-cre TYPE monolibtic
    DEPENDS crengine::crengine luajit::luajit
    SOURCES cre.cpp
    SUFFIX .so
    VISIBILITY hidden
)

# crengine's LVColorDrawBuf layout and scanline orientation change under QT_GL
# (see crengine/CMakeLists.txt), and cre.cpp instantiates it directly, so this
# target must see the same definition the static library was built with.
function(setup_koreader_cre)
    if(WIN32)
        target_compile_definitions(koreader-cre PRIVATE QT_GL)
    endif()
endfunction()
# koreader-djvu
declare_koreader_target(
    koreader-djvu TYPE monolibtic
    DEPENDS blitbuffer djvulibre::djvulibre libk2pdfopt::k2pdfopt luajit::luajit
    SOURCES djvu.c
    SUFFIX .so
    VISIBILITY hidden
)

# kodeader-input
set(DEPENDS luajit::luajit)
if(KINDLE OR REMARKABLE)
    list(APPEND DEPENDS popen-noshell::popen-noshell)
endif()
if(ANDROID OR POCKETBOOK OR USE_SDL)
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL)
endif()
declare_koreader_target(
    koreader-input TYPE monolibtic
    DEPENDS ${DEPENDS}
    ${EXCLUDE_FROM_ALL}
    SOURCES input/input.c
    VISIBILITY hidden
)
function(setup_koreader_input)
    foreach(PLATFORM BOOKEEN CERVANTES KOBO KINDLE LEGACY REMARKABLE)
        if(${PLATFORM})
            if(PLATFORM STREQUAL "LEGACY")
                set(PLATFORM KINDLE_LEGACY)
            endif()
            target_compile_definitions(koreader-input PRIVATE -D${PLATFORM})
        endif()
    endforeach()
endfunction()

# koreader-nnsvg
declare_koreader_target(
    koreader-nnsvg TYPE monolibtic
    DEPENDS luajit::luajit nanosvg::nanosvg
    SOURCES nnsvg.c
    SUFFIX .so
    VISIBILITY hidden
)

# koreader-xtext
declare_koreader_target(
    koreader-xtext TYPE monolibtic
    DEPENDS freetype2::freetype fribidi::fribidi harfbuzz::harfbuzz luajit::luajit libunibreak::unibreak
    SOURCES xtext.cpp
    SUFFIX .so
    VISIBILITY hidden
)

# wrap-mupdf
declare_koreader_target(
    wrap-mupdf TYPE monolibtic
    DEPENDS mupdf::mupdf
    SOURCES wrap-mupdf.c
    VISIBILITY hidden
)
function(setup_wrap_mupdf)
    if(NOT MONOLIBTIC)
        target_exports(wrap-mupdf CDECLS wrap-mupdf_cdecl)
    endif()
endfunction()

# }}}

# MISCELLANY. {{{

# extr
declare_koreader_target(
    extr TYPE executable
    DEPENDS mupdf::mupdf
    EXCLUDE_FROM_ALL
    SOURCES extr.c
)

# koreader
if(APPLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_koreader_target(
    osx_loader TYPE executable
    DEPENDS luajit::luajit
    ${EXCLUDE_FROM_ALL}
    SOURCES osx_loader.c
)
function(setup_osx_loader)
    set_target_properties(osx_loader PROPERTIES OUTPUT_NAME koreader)
endfunction()

# inkview-compat
if(POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_koreader_target(
    inkview-compat TYPE library
    DEPENDS inkview::inkview_517 freetype2::freetype pthread zlib::z
    ${EXCLUDE_FROM_ALL}
    SOURCES input/inkview-compat.c
)

# button-listen
if(REMARKABLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_koreader_target(
    button-listen TYPE executable
    ${EXCLUDE_FROM_ALL}
    SOURCES button-listen.c
)

# unpack
if(NOT (ANDROID OR APPLE OR EMULATE_READER))
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
# On Windows the vendored libarchive static archive is built against zlib's
# import library, so its objects reference `__imp_inflate`-style symbols that
# the plain static libz.a cannot satisfy; link zlib::z (libz.dll.a) instead.
# Its BCrypt entropy dependency is carried as an INTERFACE link dep of
# libarchive::libarchive_static (see koreader_thirdparty_libs.cmake) rather
# than here, so that it lands *after* libarchive.a on the link line.
if(WIN32)
    set(UNPACK_ZLIB_DEP zlib::z)
else()
    set(UNPACK_ZLIB_DEP zlib::z_static)
endif()
declare_koreader_target(
    unpack TYPE executable
    DEPENDS libarchive::libarchive_static xz::lzma_static ${UNPACK_ZLIB_DEP} zstd::zstd_static m
    ${EXCLUDE_FROM_ALL}
    SOURCES unpack.c
)

# }}}

# MONOLIBTIC. {{{

if(MONOLIBTIC)

    set(DEPENDS)
    foreach(NAME IN LISTS KOREADER_TARGETS)
        if(${NAME}_TYPE STREQUAL "monolibtic" AND NOT ${NAME}_EXCLUDE_FROM_ALL)
            list(APPEND DEPENDS ${NAME} ${${NAME}_DEPENDS})
        endif()
    endforeach()
    if(ANDROID AND IS_DIRECTORY "${ANDROID_LAUNCHER_DIR}")
        list(APPEND DEPENDS android-luajit-launcher::7z)
    endif()
    if(KINDLE)
        list(APPEND DEPENDS openlipclua::libopenlipclua)
    endif()
    if(NOT (APPLE OR EMULATE_READER))
        list(APPEND DEPENDS xz::lzma_static)
    endif()
    declare_koreader_target(
        koreader-monolibtic TYPE library
        DEPENDS ${DEPENDS}
        # We still need to manually add some transitive dependencies because
        # CMake is shit at handling mutiple level of static libraries.
        libarchive::libarchive
        czmq::czmq
        freetype2::freetype
        giflib::gif
        harfbuzz::harfbuzz
        koreader-lfs::koreader-lfs
        leptonica::leptonica
        libjpeg-turbo::turbojpeg
        libk2pdfopt::k2pdfopt
        libressl::crypto
        libressl::ssl
        libzmq::zmq
        lodepng::lodepng
        lpeg::lpeg
        lua-rapidjson::rapidjson
        luasec::ssl
        luasocket::luasocket
        luasocket::mcore
        luasocket::score
        pthread
        sqlite::sqlite3
        turbo::tffi_wrap
        xxhash::xxhash
        zlib::z
        zstd::zstd
        SOURCES monolibtic.cpp
    )

    function(setup_koreader_monolibtic)
        if(APPLE)
            target_link_options(koreader-monolibtic PRIVATE -Wl,-dead_strip,-dead_strip_dylibs)
        else()
            # NOTE: we can't close the group started with `-Wl,--start-group` because
            # there's no way to tell CMake to add the necessary `-Wl,--end-group` at
            # the end of the line, **after** the libraries. (Proper support is only
            # available from 3.24 onward).
            target_link_options(koreader-monolibtic PRIVATE -Wl,-Bsymbolic,--start-group)
        endif()
        set(CDECLS)
        foreach(NAME IN LISTS KOREADER_TARGETS)
            if(${NAME}_TYPE STREQUAL "monolibtic" AND NOT ${NAME}_EXCLUDE_FROM_ALL)
                list(APPEND CDECLS ${NAME}_cdecl)
            endif()
        endforeach()
        if(ANDROID AND IS_DIRECTORY "${ANDROID_LAUNCHER_DIR}")
            list(APPEND CDECLS android-luajit-launcher_cdecl)
        endif()
        if(KINDLE)
            list(APPEND CDECLS openlipclua_cdecl)
        endif()
        if(NOT (APPLE OR EMULATE_READER))
            list(APPEND CDECLS xz_cdecl)
        endif()
        target_exports(koreader-monolibtic CDECLS ${CDECLS}
            crypto_decl
            freetype2_decl
            giflib_decl
            harfbuzz_cdecl
            koptcontext_cdecl
            koreader-lfs_cdecl
            leptonica_cdecl
            libarchive_cdecl
            libwebp_decl
            lodepng_decl
            lpeg_cdecl
            lua-rapidjson_cdecl
            luasec_cdecl
            luasocket_cdecl
            sqlite3_cdecl
            tffi_wrap_cdecl
            turbojpeg_decl
            utf8proc_decl
            xxhash_cdecl
            zeromq_cdecl
            zlib_decl
            zstd_decl
        )
    endfunction()

endif()

# }}}

# vim: foldmethod=marker foldlevel=0
