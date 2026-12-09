list(APPEND PATCH_FILES cmake_tweaks.patch)
if(LEGACY OR POCKETBOOK)
    list(APPEND PATCH_FILES disable_eventfd.patch)
endif()

list(APPEND CMAKE_ARGS
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
    # Project options.
    -DBUILD_SHARED=$<NOT:$<BOOL:${MONOLIBTIC}>>
    -DBUILD_STATIC=$<BOOL:${MONOLIBTIC}>
    -DENABLE_DRAFTS=FALSE
    -DWITH_DOC=FALSE
    -DWITH_LIBBSD=FALSE
    -DZMQ_BUILD_FRAMEWORK=FALSE
    -DZMQ_BUILD_TESTS=FALSE
    # Disable some dependencies (which will automatically
    # disable the corresponding project optional features).
    -DCMAKE_DISABLE_FIND_PACKAGE_AsciiDoc=TRUE
)
if(CMAKE_SYSTEM_NAME STREQUAL "Windows")
    # libzmq derives _WIN32_WINNT from CMAKE_SYSTEM_VERSION, which our toolchain
    # file leaves at the bogus uname-derived default; the resulting empty
    # `-D_WIN32_WINNT=` then breaks its windows.hpp version checks. Pin it
    # (Windows 7, i.e. the oldest OS the win32 port targets).
    # ZMQ_HAVE_IPC: the configure-time check only looks for afunix.h (present in
    # the UCRT SDK), but the actual ipc_transport code path then includes
    # <sys/socket.h>, which mingw-w64 does not ship. The calibre stream MQ only
    # ever speaks TCP, so force Unix-domain IPC off (upstream mingw-w64 gap).
    list(APPEND CMAKE_ARGS -DZMQ_WIN32_WINNT=0x0601 -DZMQ_HAVE_IPC=OFF)
    # windres popens its preprocessor, which can fail with EBADF under some
    # spawn environments (e.g. restricted shells); read preprocessor output
    # via a temp file instead. Harmless otherwise.
    list(APPEND CMAKE_ARGS -DCMAKE_RC_FLAGS=--use-temp-file)
endif()
if(LEGACY OR POCKETBOOK)
    list(APPEND CMAKE_ARGS -DPOLLER=epoll)
endif()
if(LEGACY)
    # The legacy Kindle kernels (2.6.26) predate "Clear the exclusive monitor when
    # returning from an exception" (200b812d00), so the inline LDREX/STREX
    # atomics std::atomic compiles to on ARMv6 are unreliable across threads.
    # Use mutexes instead: glibc's go through the kernel's cmpxchg helper.
    list(APPEND CMAKE_ARGS -DZMQ_FORCE_MUTEXES=ON)
endif()

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND INSTALL_CMD COMMAND ${CMAKE_COMMAND} --install .)

if(NOT MONOLIBTIC)
    append_shared_lib_install_commands(INSTALL_CMD zmq VERSION 5)
endif()

external_project(
    DOWNLOAD URL ae933b1e98411fd7cb8309f9502d2737
    https://github.com/zeromq/libzmq/releases/download/v4.3.5/zeromq-4.3.5.tar.gz
    PATCH_FILES ${PATCH_FILES}
    CMAKE_ARGS ${CMAKE_ARGS}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
