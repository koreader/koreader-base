list(APPEND PATCH_FILES
    no_cmake_rpath_shenanigans.patch
    no_12_or_16_bits_precision.patch
    no_simdcoverage_exe.patch
    no_other_image_formats_except_bmp.patch
)

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # Project options.
    -DENABLE_SHARED=$<NOT:$<BOOL:${MONOLIBTIC}>>
    -DENABLE_STATIC=$<BOOL:${MONOLIBTIC}>
    -DWITH_JPEG8=ON
    -DWITH_TESTS=OFF
    -DWITH_TOOLS=OFF
    # Make sure we disable ASM if we don't support SIMD.
    -DREQUIRE_SIMD=$<BOOL:${WANT_SIMD}>
    -DWITH_SIMD=$<BOOL:${WANT_SIMD}>
    # Reproducible builds: use release date.
    -DBUILD=20240508
)

# The win/*.def export lists are explicit symbol lists (unlike the Unix
# version scripts, which use globs), so they must lose the j12/jpeg12/jpeg16
# entries that no_12_or_16_bits_precision.patch de-factos removes.
if(WIN32)
    list(APPEND PATCH_CMD COMMAND sed -i -E "/j12|jpeg12_|jpeg16_/d" win/jpeg62.def win/jpeg7.def win/jpeg8.def)
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    if(WIN32)
        # CMake/MinGW appends the SOVERSION major to the DLL basename when
        # the target actually sets SOVERSION: jpeg -> libjpeg-8.dll, while
        # turbojpeg's SOVERSION is 0 (falsy) -> plain libturbojpeg.dll.
        append_shared_lib_install_commands(INSTALL_CMD jpeg-8)
        append_shared_lib_install_commands(INSTALL_CMD turbojpeg)
    else()
        append_shared_lib_install_commands(INSTALL_CMD jpeg VERSION 8)
        append_shared_lib_install_commands(INSTALL_CMD turbojpeg VERSION 0.5.0)
    endif()
endif()

external_project(
    DOWNLOAD URL a80f9f1c735b57d3cdd66daed1ba6bb4
    https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.2.0/libjpeg-turbo-3.2.0.tar.gz
    PATCH_FILES ${PATCH_FILES}
    PATCH_COMMAND ${PATCH_CMD}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
