list(APPEND PATCH_FILES fix_visibility_check.patch)

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # Project options.
    -DZLIB_BUILD_TESTING=FALSE
)
if(MONOLIBTIC)
    list(APPEND CMAKE_ARGS -DBUILD_SHARED_LIBS=FALSE)
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    append_shared_lib_install_commands(INSTALL_CMD z VERSION 1)
endif()
if(WIN32)
    # zlib 1.4 installs its static archive as libzs.a (the `s` distinguishes it
    # from the shared `z`). Static consumers such as unpack.exe link via
    # declare_dependency, which expects the canonical libz.a. Provide it.
    list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} -E copy_if_different ${STAGING_DIR}/lib/libzs.a ${STAGING_DIR}/lib/libz.a)
endif()

external_project(
    DOWNLOAD URL ae8baba210d81247293bca36babcb429
    https://github.com/madler/zlib/releases/download/v1.4/zlib-1.4.tar.xz
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
