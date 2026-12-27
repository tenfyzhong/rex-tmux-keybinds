package.path = './lua/?.lua;./lua/?/init.lua;./.test-deps/share/lua/5.1/?.lua;' .. package.path
local lu = require('luaunit')

local function capture(run)
    local result = { modes = {}, bindings = {} }
    _G.rex = {
        action = function(spec)
            result.actions = result.actions or {}
            result.actions[spec.name] = spec
        end,
        mode = function(name, options) result.modes[name] = options end,
        bind = function(key, action, args)
            result.bindings[key] = { action = action, args = args }
        end,
        bindings = function(options)
            local list = {}
            for key, binding in pairs(result.bindings) do
                local prefix = options.mode .. '/'
                if key:sub(1, #prefix) == prefix then
                    list[#list + 1] = {
                        key = key:sub(#prefix + 1), action = binding.action, args = binding.args,
                    }
                end
            end
            return list
        end,
    }
    run()
    return result
end

TestBindings = {}
function TestBindings:testRequireHasNoSideEffects()
    package.loaded['rex-tmux-keybinds'] = nil
    local actual = capture(function() require('rex-tmux-keybinds') end)
    lu.assertEquals(actual, { modes = {}, bindings = {} })
end

function TestBindings:testOriginalParity()
    local expected = capture(function() dofile('tests/fixtures/original-keybindings.lua') end)
    for _, key in ipairs({ 'ctrl+h', 'ctrl+j', 'ctrl+k', 'ctrl+l', 'ctrl+enter' }) do
        expected.bindings[key] = nil
    end
    for _, mode in ipairs({ 'prefix', 'terminal_prefix' }) do
        expected.bindings[mode .. '/['] = { action = 'pane.copy_mode.enter' }
    end
    expected.bindings['copy/space'] = { action = 'pane.copy_mode.select', args = { mode = 'char' } }
    for _, binding in pairs(expected.bindings) do
        if binding.action == 'client.tab.goto' then
            binding.action = 'tmux_goto_tab'
        end
    end
    local actual = capture(function() require('rex-tmux-keybinds').setup() end)
    lu.assertEquals(actual.modes, expected.modes)
    lu.assertEquals(actual.bindings, expected.bindings)
end

local function tabShortcuts(sessions, order)
    local actual = capture(function()
        require('rex-tmux-keybinds').setup({ tab_scope = order and 'global' or nil })
    end)
    rex.call = function(method)
        lu.assertEquals(method, 'session.list')
        local list = {}
        for _, id in ipairs(assert(order)) do list[#list + 1] = { session_id = id } end
        return { sessions = list }
    end
    local focused = {}
    rex.session = {
        view = function(target)
            return { windows = sessions[target.session_id] }
        end,
        -- Server focus can change while the client's selected tab stays put.
        focus_window = function() return {} end,
    }
    rex.client = {
        queue = function(action, target)
            lu.assertEquals(action, 'session.select')
            focused[#focused + 1] = target
        end,
    }
    local function press(key, session)
        local binding = actual.bindings[key]
        lu.assertEquals(binding.action, 'tmux_goto_tab', key)
        actual.actions[binding.action].run({ session_id = session }, binding.args)
    end
    return press, focused
end

function TestBindings:testNumberedTabsFollowCurrentSessionAndWindowOrder()
    local sessions = {
        top = { { window_id = 'a' }, { window_id = 'b' } },
        current = { { window_id = 'c' }, { window_id = 'd' } },
    }
    local press, focused = tabShortcuts(sessions)
    press('prefix/1', 'current')
    sessions.current[1], sessions.current[2] = sessions.current[2], sessions.current[1]
    press('terminal_prefix/1', 'current')
    press('prefix/0', 'top')
    lu.assertEquals(focused, {
        { session_id = 'current', window_id = 'd' },
        { session_id = 'current', window_id = 'c' },
        { session_id = 'top', window_id = 'a' },
    })
end

function TestBindings:testExtendedTabNumbersAndMissingTabs()
    local windows = {}
    for index = 1, 20 do windows[index] = { window_id = 'w' .. index } end
    local press, focused = tabShortcuts({ full = windows, short = { windows[1] } })
    press('prefix/=>0', 'full')
    press('terminal_prefix/=>9', 'full')
    press('prefix/1', 'short')
    press('terminal_prefix/=>0', 'short')
    press('prefix/0', 'empty')
    lu.assertEquals(focused, {
        { session_id = 'full', window_id = 'w11' },
        { session_id = 'full', window_id = 'w20' },
    })
end

function TestBindings:testGlobalNumbersFollowVerticalTabOrder()
    -- The native client.tab.goto skips collapsed sessions, but they still have numbers.
    local order = { 'top', 'empty', 'current' }
    local sessions = {
        top = { { window_id = 'a' }, { window_id = 'b' } },
        current = { { window_id = 'c' }, { window_id = 'd' } },
    }
    local press, focused = tabShortcuts(sessions, order)
    press('prefix/0', 'current')
    press('terminal_prefix/3', 'top')
    table.remove(sessions.top, 1)
    press('prefix/1', 'top')
    order[1], order[3] = order[3], order[1]
    press('prefix/2', 'current')
    press('prefix/3', 'current')
    lu.assertEquals(focused, {
        { session_id = 'top', window_id = 'a' },
        { session_id = 'current', window_id = 'd' },
        { session_id = 'current', window_id = 'c' },
        { session_id = 'top', window_id = 'b' },
    })
end

function TestBindings:testGlobalExtendedNumbers()
    local sessions = { a = {}, b = {} }
    for i = 1, 10 do
        sessions.a[i] = { window_id = 'a' .. i }
        sessions.b[i] = { window_id = 'b' .. i }
    end
    local press, focused = tabShortcuts(sessions, { 'a', 'b' })
    press('prefix/=>0', 'a')
    press('terminal_prefix/=>9', 'a')
    lu.assertEquals(focused, {
        { session_id = 'b', window_id = 'b1' },
        { session_id = 'b', window_id = 'b10' },
    })
end

function TestBindings:testNoGlobalPaneNavigation()
    local actual = capture(function() require('rex-tmux-keybinds').setup() end)
    for _, key in ipairs({ 'ctrl+h', 'ctrl+j', 'ctrl+k', 'ctrl+l' }) do
        lu.assertNil(actual.bindings[key], key)
    end
end

function TestBindings:testCustomPrefix()
    local actual = capture(function() require('rex-tmux-keybinds').setup({ prefix = 'ctrl+b' }) end)
    lu.assertEquals(actual.bindings['ctrl+b'], {
        action = 'client.mode.enter', args = { name = 'prefix', once = true },
    })
    lu.assertNil(actual.bindings['ctrl+s'])
    lu.assertNil(actual.bindings['prefix/ctrl+s'])
    lu.assertEquals(actual.bindings['copy/space'], { action = 'pane.copy_mode.select', args = { mode = 'char' } })
    for _, mode in ipairs({ 'prefix', 'terminal_prefix' }) do
        lu.assertEquals(actual.bindings[mode .. '/['], { action = 'pane.copy_mode.enter' })
        for _, key in ipairs({ 'ctrl+a', 'ctrl+b' }) do
            lu.assertEquals(actual.bindings[mode .. '/' .. key], {
                action = 'pane.send_key', args = { key = 'ctrl+b' },
            })
        end
    end
    lu.assertEquals(actual.bindings['terminal/ctrl+b'].args, { name = 'terminal_prefix', once = true })
    lu.assertEquals(actual.bindings['terminal_prefix/t'].action, 'client.mode.exit_all')
    lu.assertEquals(actual.bindings['terminal_prefix/c'].action, 'client.tab.new')
end

function TestBindings:testInvalidOptionsFailBeforeRegistration()
    for _, options in ipairs({ false, 'ctrl+b', { prefix = false }, { prefix = '' }, { prefix = ' ' },
        { prefix = 42 }, { tab_scope = 'unknown' } }) do
        local actual = capture(function()
            lu.assertErrorMsgContains('rex-tmux-keybinds:', function()
                require('rex-tmux-keybinds').setup(options)
            end)
        end)
        lu.assertEquals(actual, { modes = {}, bindings = {} })
    end
end

local function assertPrefixWorks(prefix)
    local actual = capture(function() require('rex-tmux-keybinds').setup({ prefix = prefix }) end)
    lu.assertEquals(actual.bindings[prefix], {
        action = 'client.mode.enter', args = { name = 'prefix', once = true },
    }, prefix)
    lu.assertEquals(actual.bindings['terminal/' .. prefix], {
        action = 'client.mode.enter', args = { name = 'terminal_prefix', once = true },
    }, prefix)
    for _, mode in ipairs({ 'prefix', 'terminal_prefix' }) do
        for _, key in ipairs({ prefix, 'ctrl+a' }) do
            lu.assertEquals(actual.bindings[mode .. '/' .. key], {
                action = 'pane.send_key', args = { key = prefix },
            }, prefix)
        end
    end
    lu.assertEquals(actual.bindings['prefix/t'].action, 'client.mode.enter')
    lu.assertEquals(actual.bindings['terminal_prefix/t'].action, 'client.mode.exit_all')
end

function TestBindings:testPrefixOverridesGlobalBindings()
    for _, prefix in ipairs({ 'ctrl+h', 'ctrl+j', 'ctrl+k', 'ctrl+l', 'ctrl+enter' }) do
        assertPrefixWorks(prefix)
    end
end

function TestBindings:testPrefixOverridesCommandBindings()
    assertPrefixWorks('[')
    local original = capture(function() dofile('tests/fixtures/original-keybindings.lua') end)
    for key in pairs(original.bindings) do
        local prefix = key:match('^prefix/(.+)$')
        -- Sequences are not single-chord prefixes; t is reserved for mode switching.
        if prefix and prefix ~= 't' and not prefix:find('=>', 1, true) then
            assertPrefixWorks(prefix)
        end
    end
end

function TestBindings:testTerminalTogglePrefixRejectedBeforeRegistration()
    for _, prefix in ipairs({ 't', 'T' }) do
        local actual = capture(function()
            lu.assertErrorMsgContains('reserved for terminal mode', function()
                require('rex-tmux-keybinds').setup({ prefix = prefix })
            end)
        end)
        lu.assertEquals(actual, { modes = {}, bindings = {} })
    end
end

os.exit(lu.LuaUnit.run())
