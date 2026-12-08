project(proxy-libintl LANGUAGES)

if(WIN32)
    # We always link the static libintl.a, but upstream's libintl.h defaults
    # to __declspec(dllimport) on _WIN32 unless G_INTL_STATIC_COMPILATION is
    # defined, which turns every call into an __imp_* reference the static
    # archive cannot satisfy (breaks glib's meson link probes). Force the
    # plain-extern branch.
    list(APPEND PATCH_CMD COMMAND ${ISED}
        "s|#if defined(_WIN32) && !defined(G_INTL_STATIC_COMPILATION)|#if 0|"
        libintl.h)
endif()

list(APPEND CFG_CMD COMMAND
    ${MESON_SETUP} --default-library=static
    "${SOURCE_DIR}"
)

list(APPEND BUILD_CMD COMMAND ninja)

list(APPEND BUILD_CMD COMMAND ${MESON_INSTALL})

external_project(
    DOWNLOAD URL 7cc93d2fec98a5b9820888135d2e8844
    https://github.com/frida/proxy-libintl/archive/refs/tags/0.4.tar.gz
    PATCH_COMMAND ${PATCH_CMD}
    CONFIGURE_COMMAND ${CFG_CMD}
    BUILD_COMMAND ${BUILD_CMD}
)
