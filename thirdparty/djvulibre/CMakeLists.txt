# Never *ever* call setlocale, for any reason.
# Most of our target platforms have custom/broken/incomplete locales, don't screw with it.
# And this runs in our main thread, so this is Very Bad(TM).
list(APPEND PATCH_FILES no-locale-mangling.patch)
# Remove references to (build specific) install directory in binary.
list(APPEND PATCH_FILES no_references_to_install_dir.patch)
# We only ever build libdjvu statically, but the headers unconditionally
# dllimport their classes on _WIN32: neuter DJVUAPI (win32 port).
list(APPEND PATCH_FILES static-dllapi.patch)

if(ANDROID)
    list(APPEND PATCH_FILES android.patch)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=FALSE
)

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

external_project(
    DOWNLOAD GIT 4f2359aa9533f6f125102cec874aaf6e718585f0 # release.3.5.30.1-10-g4f2359a
    https://gitlab.com/koreader/djvulibre.git
    PATCH_OVERLAY overlay
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
