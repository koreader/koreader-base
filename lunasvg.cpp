// lunasvg.cpp
// Lua interface to wrap LunaSVG.

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
}

#include <lunasvg.h>

#include "blitbuffer.h"

#define DLL_PUBLIC __attribute__((visibility("default")))

#define LUNASVG_LIBNAME "lunasvg"
#define LUNASVG_METATABLE_NAME "luaL_LunaSVGDocument"

// ==============================================
// Lua wrapping functions

// Create a new lunasvg::Document from a file path or SVG data,
// and wrap it into a Lua userdata.
static int lunasvg_new(lua_State *L) {
    // First arg must be a string: a filepath, or some SVG markup
    size_t len = 0;
    const char * input = luaL_checklstring(L, 1, &len);

    // Second arg specifies what the string is: by default, a filepath
    const bool is_svg_data = lua_toboolean(L, 2);

    // Create the userdata first, so a Lua error can't leak the document.
    lunasvg::Document ** udata = (lunasvg::Document **)lua_newuserdata(L, sizeof(lunasvg::Document *));
    *udata = NULL;
    luaL_getmetatable(L, LUNASVG_METATABLE_NAME);
    lua_setmetatable(L, -2);

    if ( is_svg_data )
        *udata = lunasvg::Document::loadFromData(input, len).release();
    else
        *udata = lunasvg::Document::loadFromFile(input).release();
    if ( !*udata ) {
        lua_pushstring(L, "Failed parsing SVG.");
        lua_error(L);
    }
    return 1; // Return this new userdata
}

static lunasvg::Document * check_document(lua_State * L, int n) {
    lunasvg::Document * document = *(lunasvg::Document **)luaL_checkudata(L, n, LUNASVG_METATABLE_NAME);
    if ( !document ) {
        luaL_error(L, "attempt to use a freed SVG document");
    }
    return document;
}

// ==============================================
// Lua wrapping methods

// Exported as :free() (to be called explicitely if we want to free
// the document early) and as :__gc() (called by the async Lua GC).
static int document_free(lua_State *L) {
    lunasvg::Document ** udata = (lunasvg::Document **)luaL_checkudata(L, 1, LUNASVG_METATABLE_NAME);
    delete *udata;
    *udata = NULL;
    return 0;
}

// Get native width and height of SVG image
static int document_getSize(lua_State *L) {
    lunasvg::Document * document = check_document(L, 1);
    lua_pushinteger(L, document->width());
    lua_pushinteger(L, document->height());
    return 2;
}

// Render SVG image on the provided BlitBuffer (which should
// be already sized and allocated)
static int document_drawTo(lua_State *L) {
    lunasvg::Document * document = check_document(L, 1);

    // 2nd argument should be a BlitBuffer instance
    // We expect it to be a luajit ffi cdata, but the C API does not have a #define for
    // that type. But it looks like its value is higher than the greatest LUA_T* type.
    if ( lua_type(L, 2) <= LUA_TTHREAD ) {// Higher plain Lua datatype (lua.h)
        luaL_typerror(L, -1, "BlitBuffer");
    }
    BlitBuffer * bb = (BlitBuffer*) lua_topointer(L, 2);
    if ( GET_BB_TYPE(bb) != TYPE_BBRGB32 ) {
        lua_pushstring(L, "BlitBuffer BBRGB32 expected.");
        lua_error(L);
    }

    // The positionning of the (possibly scaled) SVG image inside
    // the already sized and allocated BlitBuffer has to be done
    // by caller, which may provide these optional arguments:
    const double scale_factor = luaL_optnumber(L, 3, 1.0);
    const int offset_x = luaL_optint(L, 4, 0);
    const int offset_y = luaL_optint(L, 5, 0);

    lunasvg::Bitmap bitmap(bb->data, bb->w, bb->h, bb->stride);
    document->render(bitmap, lunasvg::Matrix(scale_factor, 0, 0, scale_factor, offset_x, offset_y));
    // LunaSVG renders premultiplied BGRA, reorder it as our premultiplied RGBA.
    bitmap.convert(0, 1, 2, 3, false);
    return 0;
}

// ==============================================
// Lua registration
static const struct luaL_Reg lunasvg_func[] = {
    {"new", lunasvg_new},
    {NULL, NULL}
};

static const struct luaL_Reg document_meth[] = {
    {"getSize", document_getSize},
    {"drawTo", document_drawTo},
    {"free", document_free},
    {"__gc", document_free},
    {NULL, NULL}
};

// Register this library as a Lua module.
// Called once, on the first 'require("libs/libkoreader-lunasvg")'
extern "C" DLL_PUBLIC int luaopen_lunasvg(lua_State *L) {
    luaL_newmetatable(L, LUNASVG_METATABLE_NAME);
    // meta.__index = meta itself
    lua_pushvalue(L, -1);
    lua_setfield(L, -2, "__index");
    luaL_register(L, NULL, document_meth);
    lua_pop(L, 1);

    luaL_register(L, LUNASVG_LIBNAME, lunasvg_func);
    return 1;
}
