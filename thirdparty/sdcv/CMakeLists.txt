list(APPEND PATCH_FILES
    # Revert 6e36e7730caf07b6cd0bfa265cdf9b5e31e7acad, because it's
    # not helpful in our workflow, and just causes logging noise.
    sdcv-no-unknown-dict-warning.patch
    # Force UTF-8 command line parsing.
    sdcv-locale-hack.patch
    # Ignore hidden filesystem entries.
    ignore_hidden.patch
    # Don't stat every entry nor scan dictionaries' res/ folders:
    # https://github.com/Dushistov/sdcv/pull/135
    skip_res_dirs.patch
    # g_stat() takes a GStatBuf, which is struct _stat64 on mingw-w64 (not
    # struct stat / _stat32); the OffsetTable::load site declared the wrong type.
    sdcv-gstat-gstatbuf.patch
)

string(APPEND GLIB2_INCLUDE_DIRS
    ${STAGING_DIR}/include/glib-2.0
    $<SEMICOLON>
    ${STAGING_DIR}/lib/glib-2.0/include
)
string(APPEND GLIB2_LIBRARIES ${STAGING_DIR}/lib/libglib-2.0.a)
if(NOT HAS_GETTEXT)
    string(APPEND GLIB2_LIBRARIES $<SEMICOLON> ${STAGING_DIR}/lib/libintl.a)
endif()
if(NOT HAS_ICONV)
    string(APPEND GLIB2_LIBRARIES $<SEMICOLON> ${STAGING_DIR}/lib/libiconv.a)
endif()
if(APPLE)
    string(APPEND GLIB2_LIBRARIES
        $<SEMICOLON> "-framework Foundation"
        $<SEMICOLON> "-framework AppKit"
    )
else()
    # Need pthread library and rt library on old glibc (for `clock_gettime`).
    string(APPEND GLIB2_LIBRARIES $<SEMICOLON> -pthread)
    if(NOT ANDROID AND NOT WIN32)
        # mingw-w64 has no librt; clock_gettime lives in UCRT/libstdc++ already.
        string(APPEND GLIB2_LIBRARIES $<SEMICOLON> -lrt)
    endif()
    if(WIN32)
        # We link the *static* libglib-2.0.a, whose gwin32.c/giowin32.c objects
        # call Winsock2 (WSA*, socket, getsockopt, ioctlsocket, send, recv,
        # closesocket). A .a carries no dependency info, so the consumer must
        # add ws2_32 itself — glib's own build does this via `winsock2` in
        # platform_deps.
        string(APPEND GLIB2_LIBRARIES $<SEMICOLON> -lws2_32)
    endif()
endif()

if(ANDROID OR MONOLIBTIC)
    set(ZLIB ${STAGING_DIR}/lib/libz.a)
elseif(WIN32)
    # MinGW links against the import lib, not the bare DLL (which lives in bin/).
    set(ZLIB ${STAGING_DIR}/lib/libz.dll.a)
else()
    set(ZLIB ${STAGING_DIR}/lib/libz${LIB_EXT})
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # Project options.
    -DENABLE_NLS=False
    -DWITH_READLINE=False
    # GLib.
    -DGLIB2_INCLUDE_DIRS=${GLIB2_INCLUDE_DIRS}
    -DGLIB2_LIBRARIES=${GLIB2_LIBRARIES}
    # Zlib.
    -DZLIB_LIBRARY_RELEASE=${ZLIB}
)

list(APPEND BUILD_CMD COMMAND ninja)

# On mingw-w64 the console executable is `sdcv.exe`; the install/strip step
# references the file literally, so the suffix must match the built artifact.
if(WIN32)
  set(SDCV_BIN sdcv.exe)
else()
  set(SDCV_BIN sdcv)
endif()
append_binary_install_command(INSTALL_CMD ${SDCV_BIN})

external_project(
    DOWNLOAD URL 25c6a5918f5714df7bbcc705f0e4c23f
    https://github.com/Dushistov/sdcv/archive/v0.5.5-24-ga4ab0d4.tar.gz
    CMAKE_ARGS ${CMAKE_ARGS}
    PATCH_FILES ${PATCH_FILES}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
