list(APPEND PATCH_FILES ignore_locale_and_use_utf8.patch)
# Patch the API to avoid using `mode_t`: its size is different
# on macOS (a typedef to `__darwin_mode_t`, which is 16bits).
list(APPEND PATCH_FILES avoid_mode_t.patch)
if(ANDROID)
    list(APPEND PATCH_FILES android.patch)
    list(APPEND PATCH_CMD COMMAND mv contrib/android/include/android_lf.h libarchive/)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=$<NOT:$<BOOL:${MONOLIBTIC}>>
    # Project options.
    -DENABLE_ACL=FALSE
    -DENABLE_BSDXML=FALSE
    -DENABLE_BZip2=FALSE
    -DENABLE_CAT=FALSE
    -DENABLE_CNG=FALSE
    -DENABLE_CPIO=FALSE
    -DENABLE_EXPAT=FALSE
    -DENABLE_ICONV=FALSE
    -DENABLE_LIBB2=FALSE
    -DENABLE_LIBXML2=FALSE
    -DENABLE_LZ4=FALSE
    -DENABLE_LZMA=$<NOT:$<OR:$<BOOL:${APPLE}>,$<BOOL:${EMULATE_READER}>>>
    -DENABLE_MD=FALSE
    -DENABLE_OPENSSL=FALSE
    -DENABLE_PCRE2POSIX=FALSE
    -DENABLE_PCREPOSIX=FALSE
    -DENABLE_TAR=FALSE
    -DENABLE_TEST=FALSE
    -DENABLE_UNZIP=FALSE
    -DENABLE_WERROR=FALSE
    -DENABLE_XATTR=FALSE
    # Prevent md library fallback because OpenSSL is not used.
    -DLIBMD_FOUND=FALSE
)
if(GLIBC_VERSION_MAX AND GLIBC_VERSION_MAX VERSION_LESS "2.6")
    # Avoid pulling-in `futimens@@GLIBC_2.6` and `utimensat@@GLIBC_2.6`.
    list(APPEND CMAKE_ARGS
        -DHAVE_FUTIMENS=FALSE
        -DHAVE_UTIMENSAT=FALSE
    )
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    append_shared_lib_install_commands(INSTALL_CMD archive VERSION 13)
endif()
if(WIN32)
    # libarchive builds both a shared `archive` and a static `archive_static`
    # target, installing the latter as libarchive_static.a. Static consumers such
    # as unpack.exe link via declare_dependency, which expects the canonical
    # libarchive.a. Provide it.
    list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} -E copy_if_different ${STAGING_DIR}/lib/libarchive_static.a ${STAGING_DIR}/lib/libarchive.a)
endif()

external_project(
    DOWNLOAD URL 06cd808c8b79ec02fa580e305eede08f
    https://github.com/libarchive/libarchive/releases/download/v3.8.11/libarchive-3.8.11.tar.xz
    CMAKE_ARGS ${CMAKE_ARGS}
    PATCH_FILES ${PATCH_FILES}
    PATCH_COMMAND ${PATCH_CMD}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
