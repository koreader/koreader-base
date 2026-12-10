list(APPEND PATCH_FILES
    cmake_tweaks.patch
    no_messing_with_debug_flags.patch
)
# Make sure we use the old fmemopen symbol on ARM Linux when building against
# glibc >= 2.22 (c.f. base#421 & #2188).
#
# NOTE: Technically, provided we're targeting ARM, we could probably apply the patch unilaterally,
# and not only when glibc >= 2.22, but since we now have the code to make the check, keep it,
# that ensures a vanilla build with sane TCs ;).
if(NOT ANDROID AND NOT APPLE AND NOT WIN32 AND NOT EMULATE_READER)
    enable_language(C)
    include(CheckCSourceCompiles)
    check_c_source_compiles([==[
        #include <limits.h>
        #if __GNUC_PREREQ (2, 22)
            __asm__(".symver fmemopen,fmemopen@GLIBC_2.4");
        #else
            #error glibc < 2.22
        #endif
        char fmemopen(void);
        int main(void) {
            return fmemopen();
        }
        ]==] HAS_FMEMOPEN_2_4)
    if(HAS_FMEMOPEN_2_4)
        list(APPEND PATCH_FILES fmemopen-arm-compat-symbol.patch)
    endif()
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=$<NOT:$<BOOL:${MONOLIBTIC}>>
    # Project options.
    -DBUILD_PROG=FALSE
    # win32 cross: upstream defaults SW_BUILD=ON under WIN32, which demands
    # stumblerroot's `sw` package manager. Force the pkg-config/find_path
    # detection branch used on every other platform.
    -DSW_BUILD=FALSE
    -DSTRICT_CONF=TRUE
    # Yes please.
    -DENABLE_PNG=TRUE
    -DENABLE_ZLIB=TRUE
    # No thank you.
    -DENABLE_GIF=FALSE
    -DENABLE_JPEG=FALSE
    -DENABLE_OPENJPEG=FALSE
    -DENABLE_TIFF=FALSE
    -DENABLE_WEBP=FALSE
)

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    if(WIN32)
        # Upstream forces SUFFIX "-${PROJECT_VERSION}${CMAKE_SHARED_LIBRARY_SUFFIX}"
        # under MINGW (src/CMakeLists.txt), so the DLL is libleptonica-1.87.0.dll
        # and the import library records that exact name; it must be kept verbatim.
        set(LIB_SPEC leptonica-1.87.0)
    else()
        set(LIB_SPEC leptonica VERSION 6)
    endif()
    append_shared_lib_install_commands(INSTALL_CMD ${LIB_SPEC})
endif()

if(WIN32)
    # Upstream renames the pkg-config file to a config-suffixed name under WIN32
    # (CMakeLists.txt l.328-330), which breaks pkg_check_modules(Leptonica lept)
    # in libk2pdfopt. Keep the portable name.
    #
    # Match on the assignment, not on the literal `lept_$<CONFIG>.pc`: CMake
    # evaluates that generator expression while generating the build system, so
    # an unescaped `$<CONFIG>` in the sed script arrives here as `Release` and
    # never matches the source text. Anchoring on `pkg_conf_name lept_` sidesteps
    # the escaping problem entirely and still leaves l.328's `lept.pc` alone
    # (it has no underscore after `lept`).
    list(APPEND PATCH_CMD COMMAND sed -i [[s|pkg_conf_name lept_.*\.pc|pkg_conf_name lept.pc|]] CMakeLists.txt)
endif()

external_project(
    # NOTE: Needs to match the version used by whatever version of libk2pdfopt we're currently using...
    #       Probably applies to mupdf & tesseract, too...
    DOWNLOAD URL 1f66c425c270e9793982289e1ff9634a
    https://github.com/DanBloomberg/leptonica/archive/refs/tags/1.87.0.tar.gz
    PATCH_FILES ${PATCH_FILES}
    PATCH_COMMAND ${PATCH_CMD}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
