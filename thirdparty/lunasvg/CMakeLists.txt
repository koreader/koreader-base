list(APPEND PATCH_FILES
    cmake_tweaks.patch
    extended.patch
    pkgconfig.patch
)

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=$<NOT:$<BOOL:${MONOLIBTIC}>>
    # Project options.
    -DXTENDED_DIR=${CMAKE_CURRENT_SOURCE_DIR}/xtended
)

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    if(WIN32)
        # lunasvg's install(TARGETS) lacks a RUNTIME clause -> cmake --install
        # only places the import lib in lib/, never the DLL. Pre-stage it from
        # the build tree so the regular staging/bin -> libs/ step finds it.
        append_install_commands(INSTALL_CMD ${CMAKE_CURRENT_BINARY_DIR}/build/liblunasvg.dll DESTINATION ${STAGING_DIR}/bin)
    endif()
    append_shared_lib_install_commands(INSTALL_CMD lunasvg)
endif()

external_project(
    DOWNLOAD GIT v2.3.9
    https://github.com/sammycage/lunasvg.git
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/xtended/*
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
