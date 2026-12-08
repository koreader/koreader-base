list(APPEND PATCH_FILES
    # Rename modules:
    # `mime.core` → `mime.mcore`
    # `socket.core` → `socket.score`
    namespace.patch
    # Compatibility with luajit.
    luajit-compat.patch
    # To avoid duplicated code in luasec.
    export-api-for-luasec.patch
    # Add support for headers callback to HTTP requests.
    http_headers_callback.patch
    # Keep HTTPS requests origin-form and let LuaSec establish CONNECT tunnels.
    https_proxy.patch
)
if(NOT ANDROID)
    # Make sure socket fds are CLOEXEC on *nix.
    list(APPEND PATCH_FILES enforce-cloexec.patch)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    -DBUILD_SHARED_LIBS=$<NOT:$<BOOL:${MONOLIBTIC}>>
)

list(APPEND BUILD_CMD COMMAND ninja)

append_install_commands(
    INSTALL_CMD
    ${SOURCE_DIR}/src/ltn12.lua
    ${SOURCE_DIR}/src/mime.lua
    ${SOURCE_DIR}/src/socket.lua
    DESTINATION common
)
append_install_commands(
    INSTALL_CMD
    ${SOURCE_DIR}/src/ftp.lua
    ${SOURCE_DIR}/src/headers.lua
    ${SOURCE_DIR}/src/http.lua
    ${SOURCE_DIR}/src/smtp.lua
    ${SOURCE_DIR}/src/tp.lua
    ${SOURCE_DIR}/src/url.lua
    DESTINATION common/socket
)
append_install_commands(INSTALL_CMD DESTINATION ${STAGING_DIR}/include/luasocket
    ${SOURCE_DIR}/src/buffer.h
    ${SOURCE_DIR}/src/compat.h
    ${SOURCE_DIR}/src/io.h
    ${SOURCE_DIR}/src/luasocket.h
    ${SOURCE_DIR}/src/socket.h
    ${SOURCE_DIR}/src/timeout.h
    ${SOURCE_DIR}/src/usocket.h
    # socket.h pulls in wsocket.h instead of usocket.h under _WIN32.
    ${SOURCE_DIR}/src/wsocket.h
)
append_install_commands(INSTALL_CMD libluasocket.a DESTINATION ${STAGING_DIR}/lib)
if(MONOLIBTIC)
    append_install_commands(INSTALL_CMD mcore.a score.a DESTINATION ${STAGING_DIR}/lib)
else()
    # CMake MODULE targets on MinGW are <name>.dll, not <name>.so.
    if(WIN32)
        set(MOD_EXT dll)
    else()
        set(MOD_EXT so)
    endif()
    append_binary_install_command(INSTALL_CMD score.${MOD_EXT} DESTINATION common/socket)
    append_binary_install_command(INSTALL_CMD mcore.${MOD_EXT} DESTINATION common/mime)
endif()

external_project(
    DOWNLOAD GIT a3bcaed18cb6d69e6e2ae711c93dbe99c7a220bb
    https://github.com/lunarmodules/luasocket
    PATCH_OVERLAY overlay
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
