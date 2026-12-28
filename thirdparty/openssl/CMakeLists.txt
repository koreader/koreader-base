list(APPEND PATCH_FILES macos_rpath.patch)

# NOTE: Disable https://github.com/openssl/openssl/pull/9595: on kernels
# without getrandom() (most devices), it can stall on /dev/random for long.
set(CPPFLAGS -DOPENSSL_RAND_SEED_DEVRANDOM_SHM_ID=-1)
if(LEGACY)
    # ARMv6 has no 64-bit atomics: use locks instead of needing libatomic.
    string(APPEND CPPFLAGS " -DBROKEN_CLANG_ATOMICS")
endif()

list(APPEND CFG_ENV_VAR
    CC=${HOSTCC}
    CXX=${HOSTCXX}
    CPPFLAGS=${CPPFLAGS}
    CFLAGS=${CFLAGS}
    CXXFLAGS=${CXXFLAGS}
    LDFLAGS=${LDFLAGS}
)
# If we have a CHOST set, use it.
if(CHOST)
    list(APPEND CFG_ENV_VAR CROSS_COMPILE=${CHOST}-)
endif()

if(MONOLIBTIC)
    set(CFG_OPTS no-shared)
else()
    set(CFG_OPTS shared)
endif()

if(ANDROID)
    assert_var_defined(ENV{NDKABI})
    set(CFG_OPTS -D__ANDROID_API__=$ENV{NDKABI} ${CFG_OPTS})
    # If we're on ARM, make it so
    if(CHOST MATCHES "^armv7a-.*")
        set(CFG_OPTS android-arm ${CFG_OPTS})
    elseif(CHOST MATCHES "^aarch64-.*")
        set(CFG_OPTS android-arm64 ${CFG_OPTS})
    elseif(CHOST MATCHES "^x86_64-.*")
        set(CFG_OPTS android-x86_64 ${CFG_OPTS})
    else()
        set(CFG_OPTS android-x86 ${CFG_OPTS})
    endif()
else()
    # If we're on ARM, make it so
    if(CHOST MATCHES "^arm-.*")
        # Yes, OpenSSL's preset names make no sense.
        set(CFG_OPTS linux-armv4 -DL_ENDIAN ${CFG_OPTS})
    elseif(CHOST MATCHES "^aarch64-.*")
        set(CFG_OPTS linux-aarch64 -DL_ENDIAN ${CFG_OPTS})
    endif()
endif()

# Do we support SIMD?
if(WANT_SIMD)
    set(ASM_OPT enable-asm)
else()
    set(ASM_OPT no-asm)
endif()

if(APPLE)
    list(APPEND CONFIGURE_CMD ${SOURCE_DIR}/Configure darwin64-${CMAKE_SYSTEM_PROCESSOR}-cc)
elseif(WIN32)
    list(APPEND CONFIGURE_CMD ${SOURCE_DIR}/Configure mingw)
elseif(EMULATE_READER)
    list(APPEND CONFIGURE_CMD ${SOURCE_DIR}/config)
else()
    list(APPEND CONFIGURE_CMD ${SOURCE_DIR}/Configure)
endif()

set(CFG_OPTS ${CFG_OPTS} ${ASM_OPT} no-apps no-async no-tests)
list(APPEND CFG_CMD COMMAND
    env ${CFG_ENV_VAR}
    ${CONFIGURE_CMD}
    --prefix=${STAGING_DIR}
    --libdir=lib
    ${CFG_OPTS}
)

set(MAKE_CMD
    make
    AR=${AR}
    CC=${CC}
    CXX=${CXX}
    LD=${LD}
    MAKEDEPEND=${CC}
    RANLIB=${RANLIB}
    # Reproducible builds.
    SOURCE_DATE_EPOCH=1694383200
)

list(APPEND BUILD_CMD COMMAND ${MAKE_CMD} build_libs)

list(APPEND INSTALL_CMD COMMAND ${MAKE_CMD} install_dev)

if(NOT MONOLIBTIC)
    append_shared_lib_install_commands(INSTALL_CMD crypto VERSION 3)
    append_shared_lib_install_commands(INSTALL_CMD ssl VERSION 3)
endif()

external_project(
    DOWNLOAD URL ebbfe2ff0ac92e8e87f6f493009c1e95
    https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz
    PATCH_FILES ${PATCH_FILES}
    CONFIGURE_COMMAND ${CFG_CMD}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
