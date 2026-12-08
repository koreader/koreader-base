list(APPEND PATCH_FILES
    cmake_tweaks.patch
    # Remove workarounds for standalone applications and add
    # a couple of actions to be used from the osx main menu.
    cocoa.patch
)
if(EMULATE_READER)
    # Allow pkg-config config access to system packages.
    list(APPEND PATCH_FILES pkg-config_jailbreak.patch)
endif()
if(USE_SDL STREQUAL "builtin")
    # Fail if required features / subsystems can't be enabled.
    list(APPEND PATCH_FILES ensure_deps.patch)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # Project options.
    -DSDL_ANDROID_JAR=OFF
    -DSDL_EXAMPLES=OFF
    -DSDL_INSTALL_CPACK=OFF
    -DSDL_INSTALL_DOCS=OFF
    -DSDL_RPATH=OFF
    -DSDL_SHARED=ON
    -DSDL_STATIC=OFF
    -DSDL_TEST_LIBRARY=OFF
    # Disable unnecessary features.
    -DSDL_AUDIO=OFF
    -DSDL_CAMERA=OFF
    -DSDL_DIALOG=OFF
    -DSDL_GPU=OFF
    -DSDL_HAPTIC=OFF
    -DSDL_LIBTHAI=OFF
    -DSDL_SENSOR=OFF
    -DSDL_TRAY=OFF
)
if(USE_SDL STREQUAL "builtin")
    list(APPEND CMAKE_ARGS
        # Miscellaneous video features/subsystems we don't care about.
        -DSDL_KMSDRM=OFF
        -DSDL_ROCKCHIP=OFF
    )
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

# On Windows SDL3 sets PREFIX "" -> the DLL is literally SDL3.dll, which
# set_libname (always prepends "lib") cannot express.
if(WIN32)
    append_binary_install_command(INSTALL_CMD ${STAGING_DIR}/bin/SDL3.dll DESTINATION ${OUTPUT_DIR}/libs)
else()
    append_shared_lib_install_commands(INSTALL_CMD SDL3 VERSION 0)
endif()

external_project(
    DOWNLOAD URL 52746752ea700bb59e4d9f94d94f651a
    https://github.com/libsdl-org/SDL/releases/download/release-3.4.20/SDL3-3.4.20.tar.gz
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
