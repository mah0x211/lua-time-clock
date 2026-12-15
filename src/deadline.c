/**
 *  Copyright (C) 2021 Masatoshi Fukunaga
 *
 *  Permission is hereby granted, free of charge, to any person obtaining a copy
 *  of this software and associated documentation files (the "Software"), to
 *  deal in the Software without restriction, including without limitation the
 *  rights to use, copy, modify, merge, publish, distribute, sublicense,
 *  and/or sell copies of the Software, and to permit persons to whom the
 *  Software is furnished to do so, subject to the following conditions:
 *
 *  The above copyright notice and this permission notice shall be included in
 *  all copies or substantial portions of the Software.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 *  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 *  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
 *  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 *  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 *  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 *  DEALINGS IN THE SOFTWARE.
 */
#include "lua_clock.h"
#include <limits.h>
#include <stdint.h>
#include <time.h>
// lua
#include <lauxlib.h>
#include <lua.h>
// external libraries
#include <lauxhlib.h>

#define MODULE_MT "time.clock.deadline"

// time_t is a signed integer type on the supported platforms; derive its
// maximum from its size so that a 32-bit time_t gets the correct bound.
#define TIME_T_MAX                                                             \
    ((time_t)((((uintmax_t)1) << (sizeof(time_t) * CHAR_BIT - 1)) - 1))

typedef struct {
    int done;
    struct timespec deadline;
} clock_deadline_t;

static inline double get_delta(clock_deadline_t *d)
{
    double delta = 0;

    if (!d->done) {
        struct timespec now = {0};
        clock_gettime(CLOCK_MONOTONIC, &now);
        if (now.tv_sec > d->deadline.tv_sec ||
            (now.tv_sec == d->deadline.tv_sec &&
             now.tv_nsec >= d->deadline.tv_nsec)) {
            d->done = 1;
        } else {
            delta = (double)(d->deadline.tv_sec - now.tv_sec) +
                    (double)(d->deadline.tv_nsec - now.tv_nsec) / NSEC_F;
        }
    }

    return delta;
}

static int is_done_lua(lua_State *L)
{
    clock_deadline_t *d = luaL_checkudata(L, 1, MODULE_MT);
    double delta        = get_delta(d);
    lua_pushboolean(L, !delta);
    lua_pushnumber(L, delta);
    return 2;
}

static int remain_lua(lua_State *L)
{
    clock_deadline_t *d = luaL_checkudata(L, 1, MODULE_MT);
    lua_pushnumber(L, get_delta(d));
    return 1;
}

static int time_lua(lua_State *L)
{
    clock_deadline_t *d = luaL_checkudata(L, 1, MODULE_MT);

    lua_pushnumber(L, (double)d->deadline.tv_sec +
                          (double)d->deadline.tv_nsec / NSEC_F);
    return 1;
}

static int tostring_lua(lua_State *L)
{
    lua_pushfstring(L, "%s: %p", MODULE_MT, lua_touserdata(L, 1));
    return 1;
}

// set_deadline arms d to expire fsec seconds after the current time and
// returns the time of the deadline in seconds.
static lua_Number set_deadline(clock_deadline_t *d, lua_Number fsec)
{
    *d = (clock_deadline_t){0};
    clock_gettime(CLOCK_MONOTONIC, &d->deadline);
    // NaN is not a positive duration either, so it expires like fsec <= 0
    d->done = !(fsec > 0);

    if (!d->done) {
        // the seconds that tv_sec can still advance without overflowing
        time_t room = TIME_T_MAX - d->deadline.tv_sec;

        // Compare before converting: converting a value outside the range of
        // time_t is undefined behavior.  A value that time_t cannot add gives
        // the furthest representable deadline.  Even if (lua_Number)room
        // rounds, any fsec below it is below room, so the conversion is
        // defined and the carry below cannot overflow tv_sec.
        if (fsec >= (lua_Number)room) {
            d->deadline.tv_sec  = TIME_T_MAX;
            d->deadline.tv_nsec = (long)(NSEC - 1);
        } else {
            time_t sec = (time_t)fsec;
            long nsec  = (long)((fsec - (lua_Number)sec) * NSEC);

            d->deadline.tv_sec += sec;
            d->deadline.tv_nsec += nsec;
            // adjust deadline if nsec is overflowed to sec
            if ((uint64_t)d->deadline.tv_nsec >= NSEC) {
                d->deadline.tv_sec += 1;
                d->deadline.tv_nsec -= NSEC;
            }
        }
    }

    return (double)d->deadline.tv_sec + (double)d->deadline.tv_nsec / NSEC_F;
}

static int restart_lua(lua_State *L)
{
    clock_deadline_t *d = luaL_checkudata(L, 1, MODULE_MT);
    lua_Number fsec     = luaL_checknumber(L, 2);

    lua_pushnumber(L, set_deadline(d, fsec));
    return 1;
}

static int new_lua(lua_State *L)
{
    lua_Number fsec     = luaL_checknumber(L, 1);
    clock_deadline_t *d = lua_newuserdata(L, sizeof(clock_deadline_t));
    lua_Number t        = set_deadline(d, fsec);

    lauxh_setmetatable(L, MODULE_MT);
    lua_pushnumber(L, t);
    return 2;
}

LUALIB_API int luaopen_time_clock_deadline(lua_State *L)
{
    // create new metatable of tname already exists
    if (luaL_newmetatable(L, MODULE_MT)) {
        struct luaL_Reg mmethods[] = {
            {"__tostring", tostring_lua},
            {NULL,         NULL        }
        };
        struct luaL_Reg methods[] = {
            {"time",    time_lua   },
            {"remain",  remain_lua },
            {"is_done", is_done_lua},
            {"restart", restart_lua},
            {NULL,      NULL       }
        };

        // push metamethods
        for (struct luaL_Reg *ptr = mmethods; ptr->name; ptr++) {
            lauxh_pushfn2tbl(L, ptr->name, ptr->func);
        }
        // push methods
        lua_createtable(L, 0, 1);
        for (struct luaL_Reg *ptr = methods; ptr->name; ptr++) {
            lauxh_pushfn2tbl(L, ptr->name, ptr->func);
        }
        lua_setfield(L, -2, "__index");
        lua_pop(L, 1);
    }

    // create module table
    lua_createtable(L, 0, 1);
    lauxh_pushfn2tbl(L, "new", new_lua);
    return 1;
}
