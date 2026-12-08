list(APPEND PATCH_FILES cmake_tweaks.patch)
if(ANDROID)
    list(APPEND PATCH_FILES android.patch)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=$<NOT:$<BOOL:${MONOLIBTIC}>>
    # Project options.
    -DLIBRESSL_APPS=OFF
    -DLIBRESSL_TESTS=OFF
    -DENABLE_ASM=${WANT_SIMD}
)
if(GLIBC_VERSION_MAX AND GLIBC_VERSION_MAX VERSION_LESS "2.8")
    # Avoid pulling-in `__asprintf_chk@GLIBC_2.8` and `__vasprintf_chk@GLIBC_2.8`.
    list(APPEND CMAKE_ARGS -DHAVE_ASPRINTF=FALSE)
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    if(WIN32)
        # libressl bakes its ABI version into the DLL basename (libcrypto-57.dll),
        # which is also the name import tables reference; set_libname cannot know that.
        append_binary_install_command(INSTALL_CMD ${STAGING_DIR}/bin/libcrypto-57.dll DESTINATION ${OUTPUT_DIR}/libs)
        append_binary_install_command(INSTALL_CMD ${STAGING_DIR}/bin/libssl-60.dll DESTINATION ${OUTPUT_DIR}/libs)
    else()
        append_shared_lib_install_commands(INSTALL_CMD crypto VERSION 57)
        append_shared_lib_install_commands(INSTALL_CMD ssl VERSION 60)
    endif()
endif()

external_project(
    DOWNLOAD URL 3629219a07c899a9bcaf49e7c4e28329
    https://github.com/libressl/portable/releases/download/v4.4.1/libressl-4.4.1.tar.gz
    https://cloudflare.cdn.openbsd.org/pub/OpenBSD/LibreSSL/libressl-4.4.1.tar.gz
    https://cdn.openbsd.org/pub/OpenBSD/LibreSSL/libressl-4.4.1.tar.gz
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
