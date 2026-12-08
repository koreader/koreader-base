cmake_minimum_required(VERSION 3.17.5)
project(koreader-base LANGUAGES C CXX)

include(CheckFunctionExists)
include(CheckSymbolExists)

include(${CMAKE_KOVARS})
include(koreader_external_project)
include(koreader_thirdparty_common)
include(koreader_targets)

add_custom_target(download-all)
add_custom_target(download)
add_custom_target(prepare-all)
add_custom_target(prepare)

# HELPERS. {{{

set(PROJECTS)

function(declare_project DIR)
    cmake_parse_arguments("" "EXCLUDE_FROM_ALL" "SOURCE_DIR" "DEPENDS" ${ARGN})
    get_filename_component(NAME ${DIR} NAME)
    if(DIR MATCHES "^thirdparty/")
        set(BASE_DIR ${OUTPUT_DIR}/thirdparty/${NAME})
    else()
        set(BASE_DIR ${CMAKE_CURRENT_BINARY_DIR}/${NAME})
    endif()
    get_filename_component(DIR ${DIR} ABSOLUTE BASE_DIR ${CMAKE_SOURCE_DIR}/..)
    if(NOT _SOURCE_DIR)
        set(_SOURCE_DIR ${BASE_DIR}/source)
    endif()
    get_filename_component(_SOURCE_DIR ${_SOURCE_DIR} ABSOLUTE BASE_DIR ${CMAKE_SOURCE_DIR}/..)
    set(${NAME}_CMAKE_SOURCE_DIR ${DIR} PARENT_SCOPE)
    set(${NAME}_CMAKE_BINARY_DIR ${BASE_DIR} PARENT_SCOPE)
    set(${NAME}_DOWNLOAD_DIR ${DIR}/build/downloads PARENT_SCOPE)
    set(${NAME}_SOURCE_DIR ${_SOURCE_DIR} PARENT_SCOPE)
    set(${NAME}_BINARY_DIR ${BASE_DIR}/build PARENT_SCOPE)
    set(${NAME}_DEPENDS ${_DEPENDS} PARENT_SCOPE)
    if(_EXCLUDE_FROM_ALL)
        set(${NAME}_EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL PARENT_SCOPE)
    else()
        set(${NAME}_EXCLUDE_FROM_ALL PARENT_SCOPE)
    endif()
    # message(WARNING "
    # ${NAME}:
    # cmake source dir: ${DIR}
    # cmake binary dir: ${BASE_DIR}
    # base dir: ${BASE_DIR}
    # source dir: ${_SOURCE_DIR}
    # dependencies: ${_DEPENDS}
    # exclude from all? ${_EXCLUDE_FROM_ALL}
    # ")
    set(PROJECTS ${PROJECTS} ${NAME} PARENT_SCOPE)
endfunction()

function(setup_project NAME)
    if(NOT ${NAME} IN_LIST PROJECTS)
        message(FATAL_ERROR "trying to setup undeclared project: ${NAME}")
    endif()
    # Is project already setup?
    if(NOT TARGET ${NAME})
        # Dependencies must be setup first.
        set(BUILD_DEPENDS)
        set(CONFIGURE_TRIGGERS)
        foreach(PRJ IN LISTS ${NAME}_DEPENDS)
            setup_project(${PRJ})
            get_property(BYPRODUCTS TARGET ${PRJ} PROPERTY BYPRODUCTS)
            list(APPEND BUILD_DEPENDS ${BYPRODUCTS})
            get_property(HASH TARGET ${PRJ} PROPERTY HASH)
            if(NOT HASH STREQUAL "")
                string(PREPEND HASH ":")
            endif()
            list(APPEND CONFIGURE_TRIGGERS "${PRJ}${HASH}")
        endforeach()
        # Setup project variables.
        set(PROJECT_NAME ${NAME})
        set(DOWNLOAD_DIR ${${NAME}_DOWNLOAD_DIR})
        set(SOURCE_DIR ${${NAME}_SOURCE_DIR})
        set(BINARY_DIR ${${NAME}_BINARY_DIR})
        # Add project directory.
        add_subdirectory(${${NAME}_CMAKE_SOURCE_DIR} ${${NAME}_CMAKE_BINARY_DIR} ${${NAME}_EXCLUDE_FROM_ALL})
        # Update dependencies.
        set_property(TARGET ${NAME}-build APPEND PROPERTY DEPENDS "${BUILD_DEPENDS}")
        if(${NAME}_DEPENDS)
            add_dependencies(${NAME}-deps ${${NAME}_DEPENDS})
        endif()
        # Update triggers.
        set_property(TARGET ${NAME}-configure APPEND PROPERTY TRIGGERS "${CONFIGURE_TRIGGERS}")
    endif()
endfunction()

# }}}.

# Ensure `MACOSX_DEPLOYMENT_TARGET` is set, and `CMAKE_OSX_DEPLOYMENT_TARGET` matches.
if(APPLE)
    if(NOT DEFINED ENV{MACOSX_DEPLOYMENT_TARGET} OR "$ENV{MACOSX_DEPLOYMENT_TARGET}" STREQUAL "")
        message(FATAL_ERROR "$MACOSX_DEPLOYMENT_TARGET is not set")
    endif()
    if(NOT "$ENV{MACOSX_DEPLOYMENT_TARGET}" STREQUAL CMAKE_OSX_DEPLOYMENT_TARGET)
        message(FATAL_ERROR "$MACOSX_DEPLOYMENT_TARGET / CMAKE_OSX_DEPLOYMENT_TARGET discrepancy: \"$ENV{MACOSX_DEPLOYMENT_TARGET}\" != \"${CMAKE_OSX_DEPLOYMENT_TARGET}\"")
    endif()
    message(STATUS "OSX deployment target: ${CMAKE_OSX_DEPLOYMENT_TARGET}")
endif()

set(COMPILER_LIB_EXTRA_SEARCH_PATHS)
if(${CMAKE_SYSTEM_NAME} STREQUAL Darwin AND DEFINED BREW_PREFIX)
    set(COMPILER_LIB_EXTRA_SEARCH_PATHS ${BREW_PREFIX}/lib)
elseif(NOT ${CMAKE_SYSTEM_NAME} STREQUAL Darwin AND DEFINED ENV{LD_LIBRARY_PATH})
    string(REPLACE ":" ";" COMPILER_LIB_EXTRA_SEARCH_PATHS $ENV{LD_LIBRARY_PATH})
endif()

# ffi-cdecl. {{{

set(FFI_CDECL_DEPS)
if(NOT FFI_CDECL)
    find_executable(FFI_CDECL_CMD ffi-cdecl ffi-cdecl -v)
endif()
if(NOT FFI_CDECL_CMD)
    if(EMULATE_READER)
        set(LUAJIT ${OUTPUT_DIR}/luajit)
        list(APPEND FFI_CDECL_DEPS luajit)
        if(NOT FFI_CDECL)
            foreach(VERSION 0.27 0.26)
                set_libname(TREE_SITTER_SONAME tree-sitter VERSION ${VERSION})
                find_compiler_lib_path(TREE_SITTER_LIB_${VERSION} ${TREE_SITTER_SONAME} ${COMPILER_LIB_EXTRA_SEARCH_PATHS})
                if(TREE_SITTER_LIB_${VERSION})
                    set(TREE_SITTER_LIB ${TREE_SITTER_LIB_${VERSION}})
                    break()
                endif()
            endforeach()
        endif()
        if(NOT TREE_SITTER_LIB)
            list(APPEND FFI_CDECL_DEPS tree-sitter)
        endif()
        if(NOT FFI_CDECL)
            set_libname(TREE_SITTER_C_SONAME tree-sitter-c VERSION 15.0)
            find_compiler_lib_path(TREE_SITTER_C_LIB ${TREE_SITTER_C_SONAME} ${COMPILER_LIB_EXTRA_SEARCH_PATHS})
        endif()
        if(NOT TREE_SITTER_C_LIB)
            list(APPEND FFI_CDECL_DEPS tree-sitter-c)
        endif()
    else()
        find_executable(LUAJIT LuaJIT luajit -v)
    endif()
    if(LUAJIT)
        set(FFI_CDECL_CMD env LUA_PATH=${OUTPUT_DIR}/?.lua$<SEMICOLON>${OUTPUT_DIR}/?/init.lua LUA_CPATH=${OUTPUT_DIR}/?.so ${LUAJIT} ./ffi-cdecl/ffi-cdecl.lua)
    endif()
endif()

# }}}

# Git. {{{

find_executable(GIT Git git --version REQUIRED)

# }}}

# Meson. {{{

find_executable(MESON Meson meson --version REQUIRED)

set(MESON_SETUP
    ${MESON} setup ${MESON_TOOLCHAINS}
    --auto-features=disabled
    --bindir=bin
    --libdir=lib
    --prefix=${STAGING_DIR}
    --wrap-mode=nodownload
)

set(MESON_INSTALL ${MESON} install --no-rebuild)

# }}}

# Detect if libc provides iconv support.
check_libc_fn_exists(iconv iconv.h HAS_ICONV)

# Detect if libc provides gettext support.
check_libc_fn_exists(ngettext libintl.h HAS_GETTEXT)

# Determine C library type
if(NOT DEFINED CACHE{LIBC_TYPE})
    if(ANDROID)
        set(LIBC_TYPE Bionic CACHE INTERNAL "libc type")
    elseif(APPLE)
        set(LIBC_TYPE macOS CACHE INTERNAL "libc type")
    elseif(WIN32)
        # mingw-w64 targets the UCRT; its headers have no glibc-style `features.h`,
        # so the detection below cannot run for Windows targets.
        set(LIBC_TYPE UCRT CACHE INTERNAL "libc type")
    else()
        execute_process(COMMAND ${CMAKE_C_COMPILER} -E -P ${CMAKE_CURRENT_SOURCE_DIR}/libc_type_check.c RESULT_VARIABLE RET OUTPUT_VARIABLE OUT OUTPUT_STRIP_TRAILING_WHITESPACE)
        if(NOT RET EQUAL 0 OR NOT OUT MATCHES "(^|\n)libc_type=([A-Za-z]+)$")
            message(FATAL_ERROR "could not determine libc type")
        endif()
        set(LIBC_TYPE ${CMAKE_MATCH_2} CACHE INTERNAL "libc type")
        if(NOT LIBC_TYPE STREQUAL "GNU" AND NOT LIBC_TYPE STREQUAL "musl")
            message(FATAL_ERROR "unsupported libc type: ${LIBC_TYPE}")
        endif()
    endif()
    message(STATUS "Found libc type: ${LIBC_TYPE}")
endif()

# We'll want to ship the shared STL library on some platforms.
#
# We don't want to rely on `-static-libstdc++`, as it risks breaking the ODR. (Also, it was a pain to deal with because
# of libtool, c.f., https://www.gnu.org/software/libtool/manual/html_node/Stripped-link-flags.html#Stripped-link-flags).
#
if(NOT ((ANDROID AND MONOLIBTIC) OR APPLE OR EMULATE_READER OR USE_SDL))
    set(STL_INSTALL_CMD)
    if(ANDROID)
        set(STL_NAME libc++_shared.so)
    else()
        set(STL_NAME libstdc++.so.6)
    endif()
    find_compiler_lib_path(STL_PATH ${STL_NAME} REQUIRED)
    append_binary_install_command(STL_INSTALL_CMD ${STL_PATH} DESTINATION ${OUTPUT_DIR}/libs)
    add_custom_command(
        OUTPUT ${OUTPUT_DIR}/libs/${STL_NAME}
        COMMAND ${STL_INSTALL_CMD}
        COMMENT "Installing '${STL_NAME}'"
        DEPENDS ${STL_PATH}
        VERBATIM
    )
    add_custom_target(stl-install ALL DEPENDS ${OUTPUT_DIR}/libs/${STL_NAME})
endif()

# THIRDPARTY. {{{

# android-luajit-launcher
if(IS_DIRECTORY "${ANDROID_LAUNCHER_DIR}")
    if(ANDROID)
        set(EXCLUDE_FROM_ALL)
    else()
        set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
    endif()
    declare_project(
        thirdparty/android-luajit-launcher
        DEPENDS libarchive luajit ${EXCLUDE_FROM_ALL}
        SOURCE_DIR ${ANDROID_LAUNCHER_DIR}
    )
endif()

# brotli
declare_project(thirdparty/brotli EXCLUDE_FROM_ALL)

# certifi
declare_project(thirdparty/certifi)

# crengine
declare_project(
    cmake/crengine
    DEPENDS
    freetype2
    fribidi
    harfbuzz
    libjpeg-turbo
    libpng
    libunibreak
    libwebp
    lunasvg
    md4c
    nanosvg
    srell
    utf8proc
    xxhash
    zlib
    zstd
    SOURCE_DIR thirdparty/kpvcrlib/crengine
)
set(crengine_CMAKE_BINARY_DIR ${OUTPUT_DIR}/thirdparty/crengine)
set(crengine_BINARY_DIR ${crengine_CMAKE_BINARY_DIR}/build)

# cpu_features
declare_project(thirdparty/cpu_features EXCLUDE_FROM_ALL)

# czmq
if(NOT WIN32)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/czmq DEPENDS libzmq ${EXCLUDE_FROM_ALL})

# djvulibre
declare_project(thirdparty/djvulibre DEPENDS libjpeg-turbo EXCLUDE_FROM_ALL)

# dkjson
declare_project(thirdparty/dkjson)

# dropbear
if(CERVANTES OR KINDLE OR KOBO OR POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/dropbear DEPENDS zlib ${EXCLUDE_FROM_ALL})

# fbdepth / fbink / libfbink_input
if(KOBO OR POCKETBOOK OR REMARKABLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/fbdepth ${EXCLUDE_FROM_ALL})
if(CERVANTES OR KINDLE OR KOBO OR POCKETBOOK OR REMARKABLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/fbink ${EXCLUDE_FROM_ALL})
set(fbdepth_DOWNLOAD_DIR ${fbink_DOWNLOAD_DIR})
set(fbdepth_CMAKE_SOURCE_DIR ${fbink_CMAKE_SOURCE_DIR})
declare_project(thirdparty/libfbink_input ${EXCLUDE_FROM_ALL})
set(libfbink_input_DOWNLOAD_DIR ${fbink_DOWNLOAD_DIR})
set(libfbink_input_CMAKE_SOURCE_DIR ${fbink_CMAKE_SOURCE_DIR})

# freetype
declare_project(thirdparty/freetype2 DEPENDS brotli zlib)

# fribidi
declare_project(thirdparty/fribidi EXCLUDE_FROM_ALL)

# giflib
declare_project(thirdparty/giflib)

# glib
set(DEPENDS)
if(NOT HAS_GETTEXT)
    list(APPEND DEPENDS proxy-libintl)
endif()
if(NOT HAS_ICONV)
    list(APPEND DEPENDS miniconv)
endif()
declare_project(thirdparty/glib DEPENDS ${DEPENDS} EXCLUDE_FROM_ALL)

# harfbuzz
declare_project(thirdparty/harfbuzz DEPENDS freetype2)

# inkview
if(POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/inkview ${EXCLUDE_FROM_ALL})
set(INKVIEW_DIR ${inkview_SOURCE_DIR})

# kobo-usbms
if(KOBO)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/kobo-usbms ${EXCLUDE_FROM_ALL})

# koreader-lfs
declare_project(thirdparty/koreader-lfs DEPENDS luajit)

# leptonica
declare_project(thirdparty/leptonica DEPENDS libpng zlib)

# libarchive
set(DEPENDS zlib zstd)
if(NOT (APPLE OR EMULATE_READER))
    list(APPEND DEPENDS xz)
endif()
declare_project(thirdparty/libarchive DEPENDS ${DEPENDS})

# libjpeg-turbo
declare_project(thirdparty/libjpeg-turbo)

# libk2pdfopt
declare_project(thirdparty/libk2pdfopt DEPENDS leptonica tesseract)

# libpng
declare_project(thirdparty/libpng DEPENDS zlib EXCLUDE_FROM_ALL)

# libressl
# NOTE: `EXCLUDE_FROM_ALL` is not used because `ffi/crypto` needs `libcrypto`.
declare_project(thirdparty/libressl)

# libunibreak
declare_project(thirdparty/libunibreak EXCLUDE_FROM_ALL)

# libwebp
declare_project(thirdparty/libwebp)

# libzmq
if(NOT WIN32)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/libzmq ${EXCLUDE_FROM_ALL})

# lj-wpaclient
if(USE_LJ_WPACLIENT)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/lj-wpaclient ${EXCLUDE_FROM_ALL})

# lodepng
declare_project(thirdparty/lodepng)

# lpeg
declare_project(thirdparty/lpeg DEPENDS luajit)

# lua-htmlparser
declare_project(thirdparty/lua-htmlparser)

# lua-ljsqlite3
add_subdirectory(${THIRDPARTY_DIR}/lua-ljsqlite3 ${OUTPUT_DIR}/thirdparty/lua-ljsqlite3)

# lua-rapidjson
declare_project(thirdparty/lua-rapidjson DEPENDS luajit)

# lua-Spore
declare_project(thirdparty/lua-Spore)

# luajit
declare_project(thirdparty/luajit)

# luajson
declare_project(thirdparty/luajson)

# luarocks
declare_project(thirdparty/luarocks DEPENDS luajit EXCLUDE_FROM_ALL)

# luasec
declare_project(thirdparty/luasec DEPENDS luajit luasocket libressl)

# luasocket
declare_project(thirdparty/luasocket DEPENDS luajit)

# lunasvg
declare_project(thirdparty/lunasvg EXCLUDE_FROM_ALL)

# md4c
declare_project(thirdparty/md4c EXCLUDE_FROM_ALL)

# miniconv
declare_project(thirdparty/miniconv EXCLUDE_FROM_ALL)

# minizip
declare_project(thirdparty/minizip EXCLUDE_FROM_ALL)

# mupdf
declare_project(thirdparty/mupdf DEPENDS freetype2 harfbuzz libarchive libjpeg-turbo libwebp minizip zlib)

# nanosvg
declare_project(thirdparty/nanosvg)

# openlipclua
if(KINDLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/openlipclua ${EXCLUDE_FROM_ALL} DEPENDS luajit)

# openssh
if(CERVANTES OR KINDLE OR KOBO OR POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/openssh ${EXCLUDE_FROM_ALL})

# popen-noshell
declare_project(thirdparty/popen-noshell EXCLUDE_FROM_ALL)

# proxy-libintl
declare_project(thirdparty/proxy-libintl EXCLUDE_FROM_ALL)

# rsync
declare_project(thirdparty/rsync EXCLUDE_FROM_ALL DEPENDS libressl xxhash zlib zstd)

# sdcv
declare_project(thirdparty/sdcv DEPENDS glib zlib)

# sdl3
if(USE_SDL STREQUAL "builtin")
    set(EXCLUDE_FROM_ALL)
elseif(EMULATE_READER)
    # We need a recent enough version for accumulated whole scroll "ticks" in mouse wheel events.
    set(SDL3_MIN_VER 3.2.12)
    set_libname(SDL3_SONAME SDL3 VERSION 0)
    find_compiler_lib_path(SDL3_LIB ${SDL3_SONAME} ${COMPILER_LIB_EXTRA_SEARCH_PATHS})
    if(SDL3_LIB AND NOT DEFINED CACHE{SDL3_VER})
        string(REGEX MATCH [[([^.]+)\.([^.]+)\.([^.]+)]] _ ${SDL3_MIN_VER})
        math(EXPR SDL3_MIN_INT_VER "${CMAKE_MATCH_1} * 1000000 + ${CMAKE_MATCH_2} * 1000 + ${CMAKE_MATCH_3}")
        try_run(RUN_RET COMP_RET
            ${CMAKE_CURRENT_BINARY_DIR}
            ${CMAKE_CURRENT_SOURCE_DIR}/sdl_get_version.c
            ARGS ${SDL3_LIB}
            LINK_LIBRARIES dl
            RUN_OUTPUT_VARIABLE RUN_OUT
            COMPILE_OUTPUT_VARIABLE COMP_OUT
        )
        if(NOT COMP_RET OR NOT RUN_RET EQUAL 0)
            message(FATAL_ERROR "failed to determine ${SDL3_SONAME} version:\nCOMPILATION [${COMP_RET}]:\n${COMP_OUT}\nEXECUTION [${RUN_RET}]:\n${RUN_OUT}")
        endif()
        message(STATUS "Found ${SDL3_SONAME} version: ${RUN_OUT} (>= ${SDL3_MIN_VER} needed)")
        set(SDL3_VER ${RUN_OUT} CACHE INTERNAL "${SDL3_SONAME} version")
    endif()
    if(SDL3_LIB AND SDL3_VER VERSION_GREATER_EQUAL SDL3_MIN_VER)
        set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
    else()
        set(EXCLUDE_FROM_ALL)
    endif()
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
declare_project(thirdparty/sdl3 ${EXCLUDE_FROM_ALL})

# sqlite
declare_project(thirdparty/sqlite)

# srell
declare_project(
    thirdparty/srell
    SOURCE_DIR thirdparty/srell
)

# tesseract
set(DEPENDS leptonica)
if(ANDROID)
    list(APPEND DEPENDS cpu_features)
endif()
declare_project(thirdparty/tesseract DEPENDS ${DEPENDS})

# tree-sitter
declare_project(thirdparty/tree-sitter EXCLUDE_FROM_ALL)

# tree-sitter-c
declare_project(thirdparty/tree-sitter-c EXCLUDE_FROM_ALL)

# turbo
declare_project(thirdparty/turbo DEPENDS libressl)

# utf8proc
declare_project(thirdparty/utf8proc)

# xxhash
declare_project(thirdparty/xxhash)

# xz
declare_project(thirdparty/xz EXCLUDE_FROM_ALL)

# zlib
declare_project(thirdparty/zlib)

# zstd
declare_project(thirdparty/zstd)

# }}}

# TESTSUITE DEPENDENCIES. {{{

if(EMULATE_READER)
    add_custom_target(spec-rocks)
    foreach(PRJ
            busted
            cluacov
            lua-term
            lua_cliargs
            luacov
            luafilesystem
            luassert
            luasystem
            mediator_lua
            penlight
            say
        )
        declare_project(thirdparty/spec/${PRJ} DEPENDS luarocks)
        add_dependencies(spec-rocks ${PRJ})
    endforeach()
endif()

# }}}

# Koreader executables and libs (except koreader-lfs, see above).
# NOTE: thirdparty dependencies are manually handled later
# for finer control (see `cmake/koreader/CMakeLists.txt`
# and `thirdparty/cmake_modules/koreader_targets.cmake`).
declare_project(cmake/koreader SOURCE_DIR .)

# And now for the real setup.
set(BUILD_PROJECTS)
foreach(PRJ IN LISTS PROJECTS)
    setup_project(${PRJ} FALSE)
    if(NOT ${PRJ}_EXCLUDE_FROM_ALL)
        list(APPEND BUILD_PROJECTS ${PRJ})
    endif()
    add_dependencies(download-all ${PRJ}-download)
    add_dependencies(prepare-all ${PRJ}-prepare)
endforeach()
# We want `download` & `prepare` to download / prepare all projects built
# by default, **including** their dependencies and transitive dependencies.
while(BUILD_PROJECTS)
    list(POP_FRONT BUILD_PROJECTS PRJ)
    list(APPEND BUILD_PROJECTS ${${PRJ}_DEPENDS})
    add_dependencies(download ${PRJ}-download)
    add_dependencies(prepare ${PRJ}-prepare)
    set(${PRJ}_BUILT_BY_DEFAULT TRUE)
endwhile()

# Add `rm-install-stamps` target.
set(INSTALL_STAMPS)
foreach(PRJ IN LISTS PROJECTS)
    get_property(STAMP TARGET ${PRJ}-install PROPERTY STAMP)
    list(APPEND INSTALL_STAMPS ${STAMP})
endforeach()
add_custom_target(rm-install-stamps COMMAND rm -f ${INSTALL_STAMPS})

# FFI cdecls generation. {{{

if(FFI_CDECL_CMD)

add_custom_target(ffi-deps)
add_custom_target(ffi DEPENDS ffi-deps)

function(ffi_target NAME OUTPUT INPUT)
    cmake_parse_arguments("" "EXCLUDE_FROM_ALL" "" "DEPENDS;ARGS" ${ARGN})
    if(NOT OUTPUT MATCHES [[/]])
        set(OUTPUT ffi/${OUTPUT})
    endif()
    list(PREPEND _DEPENDS ${FFI_CDECL_DEPS})
    if(TARGET ${NAME})
        list(PREPEND _DEPENDS ${NAME})
    endif()
    if(NOT INPUT MATCHES ".*/.*")
        set(INPUT ffi-cdecl/${INPUT})
    endif()
    get_filename_component(INPUT_PATH ${INPUT} ABSOLUTE BASE_DIR ${BASE_DIR})
    get_filename_component(TGT ${OUTPUT} NAME)
    set(FFI_CDECL_FLAGS
        -c ${CMAKE_C_COMPILER}
        -f -std=gnu11
        -p --env-only
        -I ${STAGING_DIR}/include
    )
    if(USE_M32)
        list(APPEND FFI_CDECL_FLAGS -f -m32)
    endif()
    if(APPLE)
        # See note in Makefile.defs.
        list(APPEND FFI_CDECL_FLAGS -f -idirafter,/usr/local/include)
    endif()
    add_custom_target(
        ${TGT}
        DEPENDS ${_DEPENDS}
        # NOTE: old versions of pkgconf (like the one provided by Ubuntu Jammy)
        # don't correctly handle `--env-only --with-path=…` (ignoring that last
        # option).
        COMMAND env PKG_CONFIG_PATH=${STAGING_DIR}/lib/pkgconfig
                ${FFI_CDECL_CMD} ${FFI_CDECL_FLAGS}
                ${_ARGS} ${INPUT} -o ${OUTPUT}
        COMMENT "Generating 'ffi/${TGT}'"
        VERBATIM
        WORKING_DIRECTORY ${BASE_DIR}
    )
    if(NOT TARGET ${NAME}-ffi)
        add_custom_target(${NAME}-ffi)
        if(NOT ${_EXCLUDE_FROM_ALL} AND (NOT NAME IN_LIST PROJECTS OR ${NAME}_BUILT_BY_DEFAULT))
            if(_DEPENDS)
                add_dependencies(ffi-deps ${_DEPENDS})
            endif()
            add_dependencies(ffi ${NAME}-ffi)
        endif()
    endif()
    add_dependencies(${NAME}-ffi ${TGT})
endfunction()

# bookeen
if(BOOKEEN)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(bookeen mxcfb_bookeen_h.lua mxcfb_bookeen_decl.c ${EXCLUDE_FROM_ALL})

# cervantes
if(CERVANTES)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(cervantes mxcfb_cervantes_h.lua mxcfb_cervantes_decl.c ${EXCLUDE_FROM_ALL})

# czmq
if(APPLE)
    # Generating FFI cdecls for czmq currently fails on macOS…
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL)
endif()
ffi_target(czmq zeromq_h.lua zeromq_cdecl.c ARGS -d libczmq ${EXCLUDE_FROM_ALL})

# fbdepth / fbink / libfbink_input
get_relative_path(${libfbink_input_SOURCE_DIR} ${BASE_DIR} FBINK_INPUT_SRC)
ffi_target(libfbink_input fbink_input_h.lua ${FBINK_INPUT_SRC}/ffi/fbink_input_decl.c ARGS -I ${FBINK_INPUT_SRC})

# freetype
ffi_target(freetype2 freetype_h.lua freetype2_decl.c ARGS -d freetype2)

# giflib
ffi_target(giflib giflib_h.lua giflib_decl.c)

# harfbuzz
ffi_target(harfbuzz harfbuzz_h.lua harfbuzz_cdecl.c ARGS -d harfbuzz)

# inkview
if(POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
set(VERSIONS 505 507 508 509 511 512 514 515 517 519 605 607 608 610 611 612)
add_custom_target(
    inkview-ffi
    COMMAND ./utils/gen_merged_cdecl_h.py ffi/inkview_h.lua ffi-cdecl/inkview_h_.lua target_version ${CMAKE_CURRENT_BINARY_DIR} ${VERSIONS}
    COMMENT "Generating 'ffi/inkview_h.lua'"
    VERBATIM
    WORKING_DIRECTORY ${BASE_DIR}
)
if(NOT EXCLUDE_FROM_ALL)
    add_dependencies(ffi inkview-ffi)
endif()
foreach(V IN LISTS VERSIONS)
    ffi_target(inkview ${CMAKE_CURRENT_BINARY_DIR}/inkview_h_${V}.lua inkview_decl.c ${EXCLUDE_FROM_ALL}
        DEPENDS freetype2 zlib
        ARGS -D POCKETBOOK_VERSION=${V} -I ${INKVIEW_DIR}/${V} -d freetype2 -d zlib -f -Wno-deprecated-declarations -M
    )
endforeach()

# kindle
if(KINDLE AND NOT LEGACY)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(kindle mxcfb_kindle_h.lua mxcfb_kindle_decl.c ${EXCLUDE_FROM_ALL})

# kobo
if(KOBO)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
foreach(TGT ion mxcfb sunxi)
    ffi_target(kobo ${TGT}_kobo_h.lua ${TGT}_kobo_decl.c ${EXCLUDE_FROM_ALL})
endforeach()

# leptonica
ffi_target(leptonica leptonica_h.lua leptonica_cdecl.c ARGS -d lept)

# libarchive
ffi_target(libarchive libarchive_h.lua libarchive_cdecl.c ARGS -d libarchive -r ffi/posix_h)

# libjpeg-turbo
ffi_target(libjpeg-turbo turbojpeg_h.lua turbojpeg_decl.c ARGS -d libturbojpeg)

# libk2pdfopt
get_relative_path(${STAGING_DIR}/include/k2pdfopt ${BASE_DIR} K2PDFOPT_INC)
ffi_target(libk2pdfopt koptcontext_h.lua koptcontext_cdecl.c ARGS -d lept -I ${K2PDFOPT_INC})

# libressl
ffi_target(libressl crypto_h.lua crypto_decl.c ARGS -d libcrypto)

# libwebp
ffi_target(libwebp libwebp_h.lua libwebp_decl.c ARGS -d libwebp)

# linux
if(LINUX AND EMULATE_READER)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(linux einkfb_h.lua einkfb_decl.c ${EXCLUDE_FROM_ALL})
ffi_target(linux linux_fb_h.lua linux_fb_decl.c ${EXCLUDE_FROM_ALL})
ffi_target(linux linux_input_h.lua linux_input_decl.c ${EXCLUDE_FROM_ALL} ARGS -r ffi/posix_h)
ffi_target(linux rtc_h.lua rtc_cdecl.c ${EXCLUDE_FROM_ALL} ARGS -r ffi/posix_h)

# lodepng
ffi_target(lodepng lodepng_h.lua lodepng_decl.c)

# mupdf
ffi_target(mupdf mupdf_h.lua wrap-mupdf_cdecl.c ARGS -I .)

# pocketbook
if(POCKETBOOK)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(pocketbook mxcfb_pocketbook_h.lua mxcfb_pb_decl.c ${EXCLUDE_FROM_ALL})

# posix
set(VERSIONS
    android_arm android_arm64 android_x86 android_x64
    linux_gnu_arm linux_gnu_arm64 linux_gnu_x86 linux_gnu_x64
    linux_musl_arm linux_musl_arm64 linux_musl_x86 linux_musl_x64
    macos
    windows_x64
)
add_custom_target(
    posix-ffi
    COMMAND ./utils/gen_merged_cdecl_h.py ffi/posix_h.lua ffi-cdecl/posix_h_.lua platform ffi-cdecl ${VERSIONS}
    COMMENT "Generating 'ffi/posix_h.lua'"
    VERBATIM
    WORKING_DIRECTORY ${BASE_DIR}
)
if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|aarch64)")
    set(LUAJIT_ARCH "arm64")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^arm")
    set(LUAJIT_ARCH "arm")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64)")
    set(LUAJIT_ARCH "x64")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(i[3-6]86|x86)")
    set(LUAJIT_ARCH "x86")
else()
    message(FATAL_ERROR "unsupported CMAKE_SYSTEM_PROCESSOR value: ${CMAKE_SYSTEM_PROCESSOR}")
endif()
if(ANDROID)
    set(POSIX_PLATFORM android_${LUAJIT_ARCH})
elseif(APPLE)
    set(POSIX_PLATFORM macos)
elseif(WIN32)
    set(POSIX_PLATFORM windows_${LUAJIT_ARCH})
else()
    string(TOLOWER linux_${LIBC_TYPE}_${LUAJIT_ARCH} POSIX_PLATFORM)
endif()
set(POSIX_PLATFORM ffi-cdecl/posix_h_${POSIX_PLATFORM}.lua)
string(TOUPPER LIBC_${LIBC_TYPE} POSIX_LIBC_FLAG)
if(WIN32)
    # No pre-generated ffi-cdecl output exists for the UCRT target yet, so only
    # regenerate a variant we already ship. Still declared as a target so that
    # `posix-ffi` resolves and the merged header can be rebuilt on demand.
    if(EXISTS ${BASE_DIR}/${POSIX_PLATFORM})
        ffi_target(posix ${POSIX_PLATFORM} posix_cdecl.c ARGS -M -W -D ${POSIX_LIBC_FLAG} EXCLUDE_FROM_ALL)
    endif()
else()
    ffi_target(posix ${POSIX_PLATFORM} posix_cdecl.c ARGS -M -W -D ${POSIX_LIBC_FLAG} EXCLUDE_FROM_ALL)
endif()

# remarkable
if(REMARKABLE)
    set(EXCLUDE_FROM_ALL)
else()
    set(EXCLUDE_FROM_ALL EXCLUDE_FROM_ALL)
endif()
ffi_target(remarkable mxcfb_remarkable_h.lua mxcfb_remarkable_decl.c ${EXCLUDE_FROM_ALL})
ffi_target(remarkable qtfb_h.lua qtfb_cdecl.c ${EXCLUDE_FROM_ALL})
ffi_target(remarkable blight_h.lua blight_cdecl.c ${EXCLUDE_FROM_ALL})

# sdl3
ffi_target(sdl3 SDL3_h.lua SDL3_decl.c ARGS -d sdl3)

# sqlite
ffi_target(sqlite sqlite3_h.lua sqlite3_cdecl.c)

# tree-sitter
ffi_target(tree-sitter tree_sitter_h.lua tree_sitter_cdecl.c DEPENDS tree-sitter-c EXCLUDE_FROM_ALL)

# utf8proc
ffi_target(utf8proc utf8proc_h.lua utf8proc_decl.c ARGS -d libutf8proc)

# xxhash
ffi_target(xxhash xxhash_h.lua xxhash_cdecl.c)

# xz
ffi_target(xz xz_h.lua xz_cdecl.c)

# zlib
ffi_target(zlib zlib_h.lua zlib_decl.c ARGS -d zlib)

# zstd
ffi_target(zstd zstd_h.lua zstd_decl.c ARGS -d libzstd)

endif()

# }}}

# Summary {{{

set(SUMMARY "\n")

function(summary_section NAME ENV_VARS)
    string(APPEND SUMMARY "\n${NAME}:\n\n")
    foreach(VAR IN LISTS ARGN)
        set(HEADER "${VAR}                    ")
        string(SUBSTRING "${HEADER}" 0 20 HEADER)
        set(VAL "")
        if(ENV_VARS)
            if(DEFINED ENV{${VAR}})
                set(VAL "$ENV{${VAR}}")
            endif()
        elseif(DEFINED ${VAR})
            set(VAL "${${VAR}}")
        endif()
        string(APPEND SUMMARY "    ${HEADER}: ${VAL}\n")
    endforeach()
    set(SUMMARY ${SUMMARY} PARENT_SCOPE)
endfunction()

summary_section("Target machine" FALSE CHOST CC CFLAGS CXX CXXFLAGS LD LDFLAGS DYNLIB_LDFLAGS AR NM OBJCOPY RANLIB RC STRIP LIB_EXT VECTO_CFLAGS)
summary_section("Build machine"  FALSE HOSTCFLAGS HOSTCXX)
summary_section("Miscellaneous"  FALSE FFI_CDECL KOTASYNC MONOLIBTIC USE_LJ_WPACLIENT USE_SDL WANT_SIMD GLIBC_VERSION_MAX KEEP_DEBUG)
summary_section("CI"             TRUE  CI GITHUB_ACTIONS)
summary_section("OS"             FALSE ANDROID APPLE LINUX)
summary_section("Platform"       FALSE EMULATE_READER CERVANTES KINDLE KOBO LEGACY POCKETBOOK REMARKABLE)
summary_section("Luajit"         FALSE SKIP_LUAJIT_BIN USE_LUAJIT_LIB)
if(ANDROID)
    summary_section("Android"    TRUE ANDROID_ARCH NDKABI ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK_HOME ANDROID_NDK_ROOT)
elseif(APPLE)
    summary_section("macOS"      TRUE MACOSX_DEPLOYMENT_TARGET)
endif()

if(NOT DEFINED CACHE{SUMMARY_SHOWN})
    message(STATUS "${SUMMARY}")
    set(SUMMARY_SHOWN TRUE CACHE INTERNAL "summary shown")
endif()

# }}

# vim: foldmethod=marker foldlevel=0
