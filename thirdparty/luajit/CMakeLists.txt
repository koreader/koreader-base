# Build in source tree.
set(BINARY_DIR ${SOURCE_DIR})

list(APPEND PATCH_FILES koreader-luajit-makefile-tweaks.patch)
# Enable table.pack & table.unpack w/o the rest of the -DLUAJIT_ENABLE_LUA52COMPAT baggage...
list(APPEND PATCH_FILES koreader-luajit-enable-table_pack.patch)
# Add libc flavor through `ffi.libc`.
list(APPEND PATCH_FILES ffi.libc.patch)

if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    # Debugging is a go!
    list(APPEND PATCH_CMD COMMAND ${ISED} "s|#CCDEBUG= -g|CCDEBUG= -g|" src/Makefile)
    # To-do: make this auto-trigger when Valgrind is installed
    #list(APPEND PATCH_CMD COMMAND ${ISED} "s|#XCFLAGS+= -DLUAJIT_USE_VALGRIND|XCFLAGS+= -DLUAJIT_USE_VALGRIND|" src/Makefile)
    if(DEFINED ENV{KODEBUG_LUAJIT_USE_SYSMALLOC})
        # Could this be helpful on Android?
        list(APPEND PATCH_CMD COMMAND ${ISED} "s|#XCFLAGS+= -DLUAJIT_USE_SYSMALLOC|XCFLAGS+= -DLUAJIT_USE_SYSMALLOC|" src/Makefile)
    endif()
    # Performance impact; not recommended unless required for something specific
    if(DEFINED ENV{KODEBUG_LUAJIT})
        list(APPEND PATCH_CMD COMMAND ${ISED} "s|#XCFLAGS+= -DLUAJIT_USE_GDBJIT|XCFLAGS+= -DLUAJIT_USE_GDBJIT|" src/Makefile)
        list(APPEND PATCH_CMD COMMAND ${ISED} "s|#XCFLAGS+= -DLUA_USE_APICHECK|XCFLAGS+= -DLUA_USE_APICHECK|" src/Makefile)
        list(APPEND PATCH_CMD COMMAND ${ISED} "s|#XCFLAGS+= -DLUA_USE_ASSERT|XCFLAGS+= -DLUA_USE_ASSERT|" src/Makefile)
    endif()
endif()

if(EMULATE_READER)
    append_autotools_vars(BUILD_ARGS)
    list(APPEND BUILD_ARGS TARGET_STRIP=true)
else()
    assert_var_defined(BASE_CFLAGS)
    assert_var_defined(HOSTCC)
    assert_var_defined(HOSTCFLAGS)

    # To recap, the LuaJIT's build system sets:
    # - various variables from CROSS+CC, so we need to override them
    #   all, or our CC with an absolute path will break the build.
    # - its HOST/TARGET_CFLAGS based on CFLAGS, so we need a neutral
    #   CFLAGS without arch.

    # Add -m32 when cross compile on 64 bit host for 32bit target,
    # (Per: http://luajit.org/install.html#cross).
    execute_process(
        COMMAND sh -c "${HOSTCC} -dumpmachine"
        OUTPUT_VARIABLE HOST_CC_MACHINE
    )
    if((HOST_CC_MACHINE MATCHES "^.+64-.+$") AND (NOT CMAKE_SYSTEM_PROCESSOR MATCHES ".+64$"))
        set(HOST_CC "${HOSTCC} -m32")
    else()
        set(HOST_CC ${HOSTCC})
    endif()

    list(APPEND BUILD_ARGS
        CC=false
        CROSS=${CHOST}-
        CFLAGS=${BASE_CFLAGS}
        DYNAMIC_CC=${CC}
        LDFLAGS=
        HOST_CC=${HOST_CC}
        HOST_CFLAGS=${HOSTCFLAGS}
        HOST_LDFLAGS=
        "TARGET_AR=${AR} rcus"
        STATIC_CC=${CC}
        "TARGET_CFLAGS=${CFLAGS} -DLUAJIT_SECURITY_STRHASH=0 -DLUAJIT_SECURITY_STRID=0"
        TARGET_LD=${CC}
        TARGET_LDFLAGS=${LDFLAGS}
        TARGET_RANLIB=${RANLIB}
        TARGET_SHLDFLAGS=${LDFLAGS}
        TARGET_STRIP=${STRIP}
    )
    if(ANDROID)
        list(APPEND BUILD_ARGS TARGET_SYS=Linux)
    elseif(WIN32)
        list(APPEND BUILD_ARGS TARGET_SYS=Windows)
    endif()
    list(APPEND BUILD_ARGS TARGET_STRIP=true)
endif()

if(APPLE)
    set(DYLIBNAME libluajit${LIB_EXT})
    list(APPEND BUILD_ARGS TARGET_DYLIBPATH=@rpath/${DYLIBNAME} INSTALL_DYLIBNAME=${DYLIBNAME})
else()
    set(SONAME libluajit${LIB_EXT})
    list(APPEND BUILD_ARGS TARGET_SONAME=${SONAME} INSTALL_SONAME=${SONAME})
endif()

list(APPEND BUILD_ARGS LJ_LIBC_NAME=${LIBC_TYPE})

list(APPEND BUILD_CMD COMMAND make ${BUILD_ARGS} amalg)

list(APPEND INSTALL_CMD COMMAND make ${BUILD_ARGS} install PREFIX=${STAGING_DIR})

if(NOT SKIP_LUAJIT_BIN)
    append_binary_install_command(INSTALL_CMD ${STAGING_DIR}/bin/luajit)
endif()

if(WIN32)
    # LuaJIT's Windows build produces lua51.dll + libluajit-5.1.dll.a, which
    # its POSIX-oriented `make install` silently skips (it only tests for
    # libluajit.a/.so). Install them by hand; the import library records the
    # exact DLL name, so it must be kept verbatim (and note: no `lib` prefix,
    # which append_shared_lib_install_commands cannot express).
    list(APPEND INSTALL_CMD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${SOURCE_DIR}/src/lua51.dll ${STAGING_DIR}/bin/lua51.dll
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${SOURCE_DIR}/src/libluajit-5.1.dll.a ${STAGING_DIR}/lib/libluajit-5.1.dll.a
    )
endif()

if(WIN32)
    append_binary_install_command(INSTALL_CMD ${STAGING_DIR}/bin/lua51.dll DESTINATION ${OUTPUT_DIR}/libs)
elseif(USE_LUAJIT_LIB)
    append_shared_lib_install_commands(INSTALL_CMD luajit)
else()
    # Prevent LUA modules from linking with the LuaJIT library.
    list(APPEND INSTALL_CMD COMMAND ${ISED} "s|-l\${libname}||" ${STAGING_DIR}/lib/pkgconfig/luajit.pc)
endif()

append_tree_install_commands(INSTALL_CMD src/jit jit)

external_project(
    DOWNLOAD GIT b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
    https://github.com/LuaJIT/LuaJIT
    PATCH_FILES ${PATCH_FILES}
    PATCH_COMMAND ${PATCH_CMD}
    BUILD_COMMAND ${BUILD_CMD}
    INSTALL_COMMAND ${INSTALL_CMD}
)
