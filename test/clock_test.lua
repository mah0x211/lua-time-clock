local testcase = require('testcase')
local assert = require('assert')
local errno = require('errno')
local sleep = require('testcase.timer').sleep
local clock = require('time.clock')
local new_deadline = require('time.clock.deadline').new

local AVAILABLE_CLOCK_IDS = {}
for _, cid in ipairs({
    'CLOCK_REALTIME',
    'CLOCK_REALTIME_COARSE',
    'CLOCK_REALTIME_FAST',
    'CLOCK_REALTIME_PRECISE',
    'CLOCK_MONOTONIC',
    'CLOCK_MONOTONIC_RAW',
    'CLOCK_MONOTONIC_RAW_APPROX',
    'CLOCK_MONOTONIC_COARSE',
    'CLOCK_MONOTONIC_FAST',
    'CLOCK_MONOTONIC_PRECISE',
    'CLOCK_UPTIME_RAW',
    'CLOCK_UPTIME_RAW_APPROX',
    'CLOCK_UPTIME_FAST',
    'CLOCK_UPTIME_PRECISE',
    'CLOCK_PROCESS_CPUTIME_ID',
    'CLOCK_THREAD_CPUTIME_ID',
    'CLOCK_BOOTTIME',
    'CLOCK_VIRTUAL',
    'CLOCK_PROF',
    'CLOCK_SECOND',
}) do
    AVAILABLE_CLOCK_IDS[cid] = clock[cid]
end

function testcase.test_getres()
    for _, id in pairs(AVAILABLE_CLOCK_IDS) do
        -- test that get resolution of clock
        local res, err = assert(clock.getres(id))
        assert.is_finite(res)
        assert.is_nil(err)
        local iv, fv = math.modf(res)
        assert.greater(fv, 0)
        assert.equal(res, iv + fv)

        -- test test that get resolution of clock as integer
        res, err = assert(clock.getres(id, true))
        assert.is_uint(res)
        assert.is_nil(err)
    end

    -- test that get resolution of clock with default clock_id=MONOTONIC
    local res, err = assert(clock.getres())
    assert.is_finite(res)
    assert.is_nil(err)

    -- test that EINVAL error
    res, err = clock.getres(-123456789)
    assert.is_nil(res)
    assert.equal(err.type, errno.EINVAL)
end

function testcase.test_gettime()
    for _, id in pairs(AVAILABLE_CLOCK_IDS) do
        -- test that get time as number
        local res, err = assert(clock.gettime(id))
        assert.is_finite(res)
        assert.is_nil(err)
        local iv, fv = math.modf(res)
        assert.greater(fv, 0)
        assert.equal(res, iv + fv)
    end

    -- test that get resolution of clock with default clock_id=MONOTONIC
    local res, err = clock.gettime()
    assert.is_finite(res)
    assert.is_nil(err)

    -- test that EINVAL error
    res, err = clock.gettime(-123456789)
    assert.is_nil(res)
    assert.equal(err.type, errno.EINVAL)
end

function testcase.test_getmsec()
    for _, id in pairs(AVAILABLE_CLOCK_IDS) do
        -- test that get time as msec
        local res, err = assert(clock.getmsec(id))
        assert.is_uint(res)
        assert.is_nil(err)
    end
end

function testcase.test_getusec()
    for _, id in pairs(AVAILABLE_CLOCK_IDS) do
        -- test that get time as usec
        local res, err = assert(clock.getusec(id))
        assert.is_uint(res)
        assert.is_nil(err)
    end
end

function testcase.test_getnsec()
    for _, id in pairs(AVAILABLE_CLOCK_IDS) do
        -- test that get time as nsec
        local res, err = assert(clock.getnsec(id))
        assert.is_uint(res)
        assert.is_nil(err)
    end
end

function testcase.test_deadline()
    -- test that create time.clock.deadline instance
    local deadl, t = assert(new_deadline(1.9))
    assert.match(deadl, '^time.clock.deadline: 0x%x+$', false)
    assert.is_finite(t)

    -- test that returns a deadline time as number
    assert.equal(deadl:time(), t)

    -- test that return false for is_done() before remaining time is elapsed
    local done, remain = deadl:is_done()
    assert.is_false(done)
    assert.greater(remain, 0)

    -- test that deadline:remain() returns a remain duration of deadline
    remain = assert(deadl:remain())
    assert.greater(remain, 1.8)

    -- test that deadline:remain() is greater than 0.1 after sleep 1.3 sec
    sleep(1.7)
    remain = assert(deadl:remain())
    assert.greater(remain, 0.1)

    -- test that deadline:remain() returns 0 after sleep 0.2 sec
    sleep(0.2)
    remain = assert(deadl:remain())
    assert.equal(remain, 0)

    -- test that return true for is_done() after remaining time is elapsed
    done, remain = deadl:is_done()
    assert.is_true(done)
    assert.equal(remain, 0)
end

function testcase.test_deadline_saturates_out_of_range_seconds()
    -- seconds that time_t cannot add to the current time give the furthest
    -- representable deadline instead of wrapping it into the past. That
    -- bound depends on sizeof(time_t), so the checks only require a pending
    -- deadline far ahead, which holds for a 32-bit time_t as well.
    for _, sec in ipairs({
        math.huge,
        1e300,
        2 ^ 63,
        1e19,
    }) do
        local deadl, t = assert(new_deadline(sec))
        assert.is_finite(t)
        assert.equal(deadl:time(), t)
        local done, remain = deadl:is_done()
        assert.is_false(done)
        assert.greater(remain, 1e9)
        assert.greater(deadl:remain(), 1e9)
    end

    -- every out-of-range value gives the same furthest deadline
    local _, t1 = new_deadline(math.huge)
    local _, t2 = new_deadline(1e300)
    assert.equal(t1, t2)

    -- a large value that time_t can still add keeps its exact duration
    local deadl = assert(new_deadline(1e9))
    local remain = deadl:remain()
    assert.greater(remain, 1e9 - 1)
    assert.less_or_equal(remain, 1e9)

    -- a fraction just below one second carries the nanoseconds into the
    -- seconds unless the clock is within a nanosecond of a whole second
    deadl = assert(new_deadline(1.999999999))
    remain = deadl:remain()
    assert.greater(remain, 1.9)
    assert.less_or_equal(remain, 2)

    -- a negative infinity is an expired deadline like any value <= 0
    deadl = assert(new_deadline(-math.huge))
    local done
    done, remain = deadl:is_done()
    assert.is_true(done)
    assert.equal(remain, 0)
end

function testcase.test_deadline_treats_nan_as_expired()
    -- NaN is not a positive duration, so it is expired like any value <= 0
    -- instead of passing the expiry check and becoming an undefined deadline
    local deadl = assert(new_deadline(0 / 0))
    local done, remain = deadl:is_done()
    assert.is_true(done)
    assert.equal(remain, 0)
    assert.equal(deadl:remain(), 0)
end

function testcase.test_deadline_restart()
    -- test that restart re-arms a deadline that has already expired, from the
    -- current time, and returns the time of the new deadline
    local deadl = assert(new_deadline(0.05))
    sleep(0.1)
    assert.is_true(deadl:is_done())
    local t = deadl:restart(1.5)
    assert.is_finite(t)
    assert.equal(deadl:time(), t)
    local done, remain = deadl:is_done()
    assert.is_false(done)
    assert.greater(remain, 1.4)
    assert.less_or_equal(remain, 1.5)

    -- test that restart shortens a pending deadline
    deadl = assert(new_deadline(100))
    deadl:restart(0.5)
    remain = deadl:remain()
    assert.greater(remain, 0.4)
    assert.less_or_equal(remain, 0.5)

    -- test that restart takes seconds as new does: a value <= 0 or NaN
    -- expires the deadline at once
    for _, sec in ipairs({
        0,
        -1,
        -math.huge,
        0 / 0,
    }) do
        deadl = assert(new_deadline(100))
        deadl:restart(sec)
        done, remain = deadl:is_done()
        assert.is_true(done)
        assert.equal(remain, 0)
    end

    -- test that an out-of-range value gives the same furthest deadline as new
    local _, tmax = new_deadline(math.huge)
    deadl = assert(new_deadline(0))
    assert.equal(deadl:restart(1e300), tmax)
    assert.is_false(deadl:is_done())

    -- test that restart throws an error if sec is not a number
    local err = assert.throws(deadl.restart, deadl, 'foo')
    assert.match(err, 'number expected')
    err = assert.throws(deadl.restart, deadl)
    assert.match(err, 'number expected')
end
