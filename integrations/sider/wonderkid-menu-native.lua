-- Appended to the installed bridge before its coordinator. FL26 26.2.0.3
-- layout and executable hash are recorded in docs/football-life.md.
local wonderkid_menu_native = (function()
    local menu = {}
    local base, process, buffer, bytes_read, unsupported
    local armed_home, armed_away, selection_slots
    local player_records_verified
    local address_limit = 0x800000000000
    local callsite = 0xc9fb80
    local team_panel_vtable = 0x271c8c8
    local side_panel_vtable = 0x2715608
    local vtables = {
        [0x2676de8] = "pre-title",
        [0x2668880] = "title",
        [0x266ddd8] = "top-menu",
        [0x2673558] = "side-selection",
        [0x26833e8] = "team-selection",
        [0x266b9f0] = "pre-match",
        [0x26797d0] = "game-plan", -- menu::MatchPlanManager (verified native RTTI)
        [0x26182f8] = "game-plan", -- MatchPlan manager used during the match
        [0x267a060] = "controller-settings", -- menu::PDSetting
        [0x25b0fe0] = "half-time", -- menu::MatchResultMainMenuHalfTime
        [0x25b84a8] = "match-team-stats", -- menu::MatchResultTeamStats, also used after full time
        [0x25aef78] = "operation-guide", -- menu::MatchPauseNewOperationGuide
    }
    local controller_sides = { [0] = "home", "neutral", "away" }

    local function bytes(hex)
        return (hex:gsub("..", function(pair)
            return string.char(tonumber(pair, 16))
        end))
    end

    local function address(value)
        return type(value) == "number" and value >= 0x10000 and value < address_limit
            and value == math.floor(value) and value or nil
    end

    local function read(at, length)
        if not process or not address(at) or length < 1 or length > 256
            or at + length > address_limit then return nil end
        bytes_read[0] = 0
        local ok = ffi.C.ReadProcessMemory(process, ffi.cast("const void *", at), buffer, length, bytes_read)
        if ok == 0 or tonumber(bytes_read[0]) ~= length then return nil end
        return ffi.string(buffer, length)
    end

    local function number(raw, format, offset, length)
        return tonumber(memory.unpack(format, raw:sub(offset + 1, offset + length)))
    end

    function menu.read_u8(at)
        local raw = read(at, 1)
        return raw and raw:byte()
    end

    function menu.read_u32(at)
        local raw = read(at, 4)
        return raw and number(raw, "u32", 0, 4)
    end

    function menu.read_ptr(at)
        local raw = read(at, 8)
        return raw and address(number(raw, "u64", 0, 8))
    end

    local signatures = {
        { 0x36c6cd8, "@WK_LOCAL_6a6ab594d770782e0090a19b86ec08b7f72966e7066c54519a2ef9f5e97d6f0b_HEX@" }, -- exact match2D::Screen::Footer RTTI
        { 0x4cedd0, "@WK_LOCAL_d0f6a0eb13d1d1c6dd58e51f627b06e0cf2b5126b67a32d31d1c90312fc5c00b_HEX@" }, -- guide confirm latches then advances
        { 0x4cee17, "@WK_LOCAL_bbef85a5d8b4ee67e6e28312a58a080e22a430f1bad26ef8ce3a0c1b31d35bb6_HEX@" }, -- no next guide -> match_start
        { 0x4cee51, "@WK_LOCAL_1702afdb8676686fd66da3a80dc695438a54f787bea34d819117bc2e0a4eeaef_HEX@" }, -- next_guide flow
        { 0xe3fe80, "488b8188000000885026c3" }, -- guide input latch
        { 0xe3d470, "8b05eac58b02c3" }, -- current guide sequence
        { 0x4ce739, "83f80473054084ed75028bdf" }, -- native four-entry guide sequence
        { 0xe71810, "488b05f9838802c3" }, -- active menu task manager
        { 0xe719b0, "@WK_LOCAL_363ca9bab7fa45b6886d23f938dea9130a670936ea1ec4e933511487bc36cfcc_HEX@" },
        { 0xe3bb9a, "@WK_LOCAL_6e432fb4c4306b349397eb62c50e835e8de08a9a6cbc7c38fe42cbb29daafbb9_HEX@" }, -- task closing phase
        { 0x1fa1640, "488b41788378540a0f94c0c3" }, -- live task state
        { 0xe41612, "488b838800000080480901" }, -- active input focus bit
        { 0xc95300, "@WK_LOCAL_2ab627f985db57023a64960e9174f23c8b113c714f1990c9c801657c7f177c35_HEX@" }, -- team cursor
        { 0xc95d0e, "80bb9b000000007513" }, -- group or team list mode
        { 0xea5940, "@WK_LOCAL_92bf5d7eccd1ffdadab44469b978a88afa253cc9207e2f9e952ca717031f903a_HEX@" },
        { 0xaa7a60, "@WK_LOCAL_86f2be2cf6143bb47965ed7a7b80429b39f9be4016cb4282b63d4ffbbbb37055_HEX@" },
        { 0xe3d144, "@WK_LOCAL_cab1f18414394489fc1cec1d5560fe641078eaa65c8e47d646a94316c66daff2_HEX@" },
        { 0xe4d1c0, "@WK_LOCAL_d624a92e87efda4f75fbca8744dff6482359f1889c289ef53daf814357956998_HEX@" },
        { 0xe8dc40, "@WK_LOCAL_9fdc4e3343db12f07e775788d8d54066a049d1e55e7f3144c8966379bb9311f8_HEX@" },
        { 0x4e7286, "@WK_LOCAL_f0ed7dcec6b0b7bdd0d58e05fd86c229fa1048637873e656003cef25e8a8c2ea_HEX@" }, -- halftime confirm/disabled row
        { 0x4e6d4c, "488b91f0000000482b91e8000000" }, -- native action row vector
        { 0x4e6dca, "4b8d044048c1e0044903c1" }, -- action row stride 0x30
        { 0x4d3209, "@WK_LOCAL_c02087272c4f883faa41117fa08b91b236d9f35b0774752b36ac9259622be3ee_HEX@" }, -- halftime action dispatch
        { 0x4d1f6e, "@WK_LOCAL_a7b7b7a9070b328b25c8a82e03e6ed235e93b4f64d29a8ab0affe94b15c7f13e_HEX@" }, -- match_next action branch
        { 0x25b05e8, "6d617463685f6e65787400" }, -- match_next
        { 0x4e1110, "e9ebfaffff" }, -- TeamStats confirm -> 4e0c00
        { 0x4e0d20, "@WK_LOCAL_81c9d4903bc5dfd6f9918be715b430508559fbceef02cf3e560afb42a7621c7f_HEX@" }, -- coop_stats/proceed then input latch
        { 0x41b6ed, "@WK_LOCAL_00e92ed7840306634a0a880c7cbaeef3b0f0dfbdf11913d25f4acd1eacde2ef9_HEX@" }, -- cached match-info wrapper
        { 0x14b6a60, "488b05a9f32402c3" }, -- match database
    }

    local function executable_supported(candidate, filename)
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(candidate + rva, size)
        end) then return false end
        for _, signature in ipairs(signatures) do
            local expected = bytes(signature[2])
            if read(candidate + signature[1], #expected) ~= expected then return false end
        end
        return true
    end

    function menu.supported()
        if base then return true end
        if unsupported then return false, unsupported end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or type(memory) ~= "table" or type(memory.unpack) ~= "function" then
            unsupported = "Native menus require 64-bit Windows and Sider LuaJIT extensions."
            return false, unsupported
        end
        ffi.cdef[[
            void * __stdcall GetModuleHandleW(const wchar_t *name);
            unsigned long __stdcall GetModuleFileNameA(void *module, char *path, unsigned long capacity);
            void * __stdcall GetCurrentProcess(void);
            int __stdcall ReadProcessMemory(void *process, const void *address, void *buffer,
                size_t length, size_t *read);
            int __stdcall FlushInstructionCache(void *process, const void *address, size_t length);
        ]]
        local module = ffi.C.GetModuleHandleW(nil)
        local candidate = address(tonumber(ffi.cast("uintptr_t", module)))
        local path = ffi.new("char[1024]")
        local length = tonumber(ffi.C.GetModuleFileNameA(module, path, 1024))
        local name = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        process = ffi.C.GetCurrentProcess()
        buffer = ffi.new("uint8_t[256]")
        bytes_read = ffi.new("size_t[1]")
        if not candidate or not executable_supported(candidate, name) then
            unsupported = "Native menus are unavailable for this Football Life executable."
            return false, unsupported
        end
        base = candidate
        return true
    end

    local function team_id(key)
        local id = key and math.floor(key / 0x4000) % 0x20000
        return id and id > 0 and id < 0x1ffff and id or nil
    end

    -- c95300 resolves the current row within two bounded cursor vectors.
    local function cursor_team(panel)
        if not panel or menu.read_ptr(panel) ~= base + team_panel_vtable then return nil end
        local groups = menu.read_ptr(panel + 0x100)
        local groups_end = menu.read_ptr(panel + 0x108)
        local group_top = menu.read_u32(panel + 0x118)
        local group_cursor = menu.read_u32(panel + 0x11c)
        if not groups or not groups_end or not group_top or not group_cursor then return nil end
        local group = groups + (group_top + group_cursor) * 0x70
        if group + 0x70 > groups_end or groups_end - groups > 128 * 0x70 then return nil end
        local teams = menu.read_ptr(group + 8)
        local teams_end = menu.read_ptr(group + 0x10)
        local row_top = menu.read_u32(group + 0x64)
        local row_cursor = menu.read_u32(group + 0x68)
        if not teams or not teams_end or not row_top or not row_cursor then return nil end
        local row = teams + (row_top + row_cursor) * 0x50
        if row + 0x50 > teams_end or teams_end - teams > 4096 * 0x50 then return nil end
        local mode = menu.read_u8(panel + 0x9b)
        local confirmed = menu.read_u8(panel + 0xdb)
        if (mode ~= 0 and mode ~= 1) or (confirmed ~= 0 and confirmed ~= 1) then return nil end
        return team_id(menu.read_u32(row)), mode == 0 and "group" or "team", confirmed == 1,
            group_top + group_cursor, row_top + row_cursor
    end

    local function task_name(task)
        -- The MenuTaskUnit string is copied by 1fa15a0 from task+8.
        local object = read(task + 8, 32)
        if not object then return nil end
        local length = number(object, "u64", 0x10, 8)
        local capacity = number(object, "u64", 0x18, 8)
        if length < 1 or length > 128 or capacity < length then return nil end
        if capacity < 16 then return object:sub(1, length) end
        return read(number(object, "u64", 0, 8), length)
    end

    -- Read the stock selection path e3d140 -> e8dc40 -> e4d1c0.
    -- Bounded traversal fails closed on stale/malformed UI graphs.
    local function selected_child(task, state)
        local group = menu.read_u32(state + 0xa0)
        local first, finish = menu.read_ptr(state + 0xa8), menu.read_ptr(state + 0xb0)
        if first == nil and finish == nil then return menu.read_u32(state + 0xd8), state + 0xd8 end
        if not first or not finish or finish < first or finish - first > 128 * 0x18
            or (finish - first) % 0x18 ~= 0 or not group then return nil end
        local nested = false
        for at = first, finish - 1, 0x18 do
            if menu.read_u32(at) == group then nested = true; break end
        end
        if not nested then return menu.read_u32(state + 0xd8), state + 0xd8 end
        local parent = menu.read_ptr(state + 0x98)
        first, finish = parent and menu.read_ptr(parent + 0x170), parent and menu.read_ptr(parent + 0x178)
        if not first or not finish or finish < first or finish - first > 512 * 8
            or (finish - first) % 8 ~= 0 or group >= (finish - first) / 8 then return nil end
        local child = menu.read_ptr(first + group * 8)
        local sentinel = child and menu.read_ptr(child + 0x110)
        local root = sentinel and menu.read_ptr(sentinel + 8)
        if not root then return nil end
        local pending, seen, property = { root }, {}, nil
        while #pending > 0 do
            local node = table.remove(pending)
            if node ~= sentinel then
                if seen[node] or #pending > 128 then return nil end
                seen[node] = true
                local count = 0; for _ in pairs(seen) do count = count + 1 end
                if count > 128 or menu.read_u8(node + 0x19) ~= 0 then return nil end
                local item = menu.read_ptr(node + 0x40)
                if not item then return nil end
                if menu.read_u32(item + 0x88) == 0x10 then
                    if property then return nil end -- cannot prove the same first property
                    property = item
                end
                local left, right = menu.read_ptr(node), menu.read_ptr(node + 0x10)
                if not left or not right then return nil end
                pending[#pending + 1], pending[#pending + 2] = left, right
            end
        end
        return property and menu.read_u32(property + 0xbc), property and property + 0xbc
    end

    local function enabled_row(task, index)
        local first, finish = menu.read_ptr(task + 0xa8), menu.read_ptr(task + 0xb0)
        if first ~= finish then
            if not first or not finish or finish < first or finish - first > 32 * 4
                or (finish - first) % 4 ~= 0 then return nil end
            for at = first, finish - 1, 4 do
                local disabled = menu.read_u32(at)
                if disabled == nil or disabled == index then return nil end
            end
        end
        return true
    end

    local function kickoff_selection(task, state)
        local child, field = selected_child(task, state)
        local top = menu.read_u32(task + 0xc8)
        if not child or child > 16 or not top or top > 6 then return nil end
        local index = child < 2 and 0 or top + child - 2
        if index ~= 2 or not enabled_row(task, index) then return nil end
        -- aa7940 dispatches logical row 2 to aa77c0 after native close state
        -- 0x14. Other rows open settings submenus and are never auto-confirmed.
        return "a", table.concat({ task, state, field, child, top, index }, ":")
    end

    local function halftime_selection(task, state)
        -- 4e7280 forwards input to a dialog while +148 is set. +149 marks
        -- another blocked result-menu state. Only the unobstructed menu acts.
        if menu.read_u8(task + 0x148) ~= 0 or menu.read_u8(task + 0x149) ~= 0
            or menu.read_u32(task + 0x128) ~= 0 then return nil end
        local child, field = selected_child(task, state)
        local top = menu.read_u32(task + 0xc8)
        if not child or child > 32 or not top or top > 32 then return nil end
        local index = child < 2 and 0 or top + child - 2
        local first, finish = menu.read_ptr(task + 0xe8), menu.read_ptr(task + 0xf0)
        if not first or not finish or finish <= first or finish - first > 32 * 0x30
            or (finish - first) % 0x30 ~= 0 or index >= (finish - first) / 0x30
            or not enabled_row(task, index) then return nil end
        local row = first + index * 0x30
        -- 4e6d30 returns the selected row's MSVC string to 4d3200/4d1d00.
        -- Compare its actual action key, never a guessed visible row number.
        if menu.read_u32(row + 0x10) ~= 10 or menu.read_u32(row + 0x14) ~= 0
            or menu.read_u32(row + 0x1c) ~= 0 then return nil end
        local capacity = menu.read_u32(row + 0x18)
        if not capacity or capacity < 10 or capacity > 255 then return nil end
        local text_at = capacity < 16 and row or menu.read_ptr(row)
        if not text_at then return nil end
        local action = "match_next"
        for i = 1, #action do
            if menu.read_u8(text_at + i - 1) ~= action:byte(i) then return nil end
        end
        if menu.read_u8(text_at + #action) ~= 0 then return nil end
        return "a", table.concat({ task, state, field, child, top, index, row, text_at }, ":")
    end

    local function team_stats_selection(task, state)
        -- 4e1110 -> 4e0c00 is the stock confirm handler, never its Back path.
        -- Require the initialized 41b6b0 match-info wrapper and its cached
        -- object identity. Only non-coop mode emits the known proceed event.
        if menu.read_u8(state + 0x26) ~= 0 or menu.read_u32(state + 0x120) ~= 2
            or menu.read_ptr(task + 0xa0) ~= base + 0x25969b8 or menu.read_u8(task + 0xa8) ~= 1 then return end
        local handle, cached = menu.read_ptr(task + 0xb0), menu.read_ptr(task + 0xb8)
        if not handle or menu.read_ptr(handle) ~= base + 0x2596918 then return end
        local storage = menu.read_ptr(handle + 0x10)
        if not storage then return end
        local info = storage + 8
        -- 41b6ed lazily derives this address when +18 is zero. The live stats
        -- task legitimately clears its cache between uses; do not require the
        -- native getter to have populated it before the confirm that calls it.
        local function same_cache()
            if cached then return cached == info and menu.read_ptr(task + 0xb8) == cached end
            return menu.read_u32(task + 0xb8) == 0 and menu.read_u32(task + 0xbc) == 0
        end
        if not same_cache() or menu.read_u8(info + 0x1777) ~= 0
            or menu.read_ptr(task + 0xb0) ~= handle or menu.read_ptr(handle + 0x10) ~= storage
            or not same_cache() then return end
        return "a", table.concat({ task, state, handle, info }, ":")
    end

    local function snapshot(task, screen, manager, channel, input_task)
        local state = menu.read_ptr(task + 0x88)
        local phase = state and menu.read_u8(state + 0x4e2)
        local input_state = menu.read_ptr(input_task + 0x88)
        local life = menu.read_ptr(input_task + 0x78)
        local focused = input_state and menu.read_u8(input_state + 9)
        local running = life and menu.read_u32(life + 0x54)
        local result = {
            screen = screen,
            address = task,
            inputAddress = input_task,
            guardSlot = manager + 0xc8 + channel * 0x10,
            guardValue = input_task,
            stateAddress = state,
            channel = channel,
            phase = phase,
            -- e3bb90: zero before task closing. The task manager assigns
            -- input focus (e41600) only to an active, running task.
            ready = phase == 0 and running == 10 and focused ~= nil and focused % 2 == 1,
            taskName = task_name(task),
        }
        if screen == "title" then
            -- a9a9d0 shows the button prompt; a98d51 marks its accepted input.
            result.ready = result.ready and menu.read_u32(task + 0x9c) == 0
                and menu.read_u8(task + 0xd8) == 1
        elseif screen == "team-selection" then
            result.phase = menu.read_u8(task + 0x90)
            result.ready = result.ready and result.phase == 3
            local home_panel, away_panel = menu.read_ptr(task + 0xa0), menu.read_ptr(task + 0xa8)
            result.homeTeamId, result.homeMode, result.homeConfirmed, result.homeGroupIndex, result.homeRowIndex =
                cursor_team(home_panel)
            result.awayTeamId, result.awayMode, result.awayConfirmed, result.awayGroupIndex, result.awayRowIndex =
                cursor_team(away_panel)
            if input_task == home_panel then result.activeSide = "home" end
            if input_task == away_panel then result.activeSide = "away" end
            result.homeFocused = armed_home ~= nil and result.homeTeamId == armed_home
                and (result.homeMode == "team" or result.homeConfirmed)
            result.awayFocused = armed_away ~= nil and result.awayTeamId == armed_away
                and (result.awayMode == "team" or result.awayConfirmed)
            if result.ready and result.homeMode and result.awayMode then
                result.teamToken = table.concat({
                    task, result.phase, result.activeSide or "-", result.homeMode, result.awayMode,
                    result.homeConfirmed and 1 or 0, result.awayConfirmed and 1 or 0,
                    result.homeGroupIndex, result.awayGroupIndex, result.homeRowIndex, result.awayRowIndex,
                }, ":")
            end
        elseif screen == "side-selection" then
            local panel = menu.read_ptr(task + 0x90)
            if panel then
                result.controllerSide = controller_sides[menu.read_u32(panel + 0xa4)]
                result.controllerActive = menu.read_u8(panel + 0x90) == 1
            end
            result.ready = result.ready and result.controllerActive == true and result.controllerSide ~= nil
        elseif screen == "pre-match" or screen == "game-plan" or screen == "controller-settings"
            or screen == "half-time" or screen == "operation-guide"
            or screen == "match-footer" or screen == "match-team-stats" then
            local db = menu.read_ptr(base + 0x3705e10)
            local match = db and menu.read_ptr(db + 0x50)
            if match then
                result.homeTeamId = team_id(menu.read_u32(match + 0x35960 + 0x138))
                result.awayTeamId = team_id(menu.read_u32(match + 0x35960 + 0x138 + 0x690))
                -- Read the final logical assignments independently of the
                -- bypass factory's counters. Controller/profile setters use
                -- these same fields; no UI panel is needed to verify them.
                local controllers = match + 0x3f308
                result.controllerCount = menu.read_u8(controllers + 0x2c)
                result.controllerSide = ({ [1] = "home", [2] = "away" })[menu.read_u8(controllers + 0x2d)]
                result.controllerProfileId = menu.read_u8(controllers + 0x45)
                result.controllerIndex = menu.read_u8(controllers + 0x180)
                result.controllerAssignmentsValid = result.controllerCount == 1
                    and result.controllerSide ~= nil and result.controllerProfileId ~= nil
                    and result.controllerProfileId < 32 and result.controllerIndex == 0
                for index = 1, 23 do
                    if menu.read_u8(controllers + 0x2d + index) ~= 0 then
                        result.controllerAssignmentsValid = false
                    end
                end
            end
        end
        if result.homeTeamId and result.awayTeamId then
            result.teamsMatch = result.homeTeamId == armed_home and result.awayTeamId == armed_away
        end
        if screen == "pre-match" and result.ready and result.teamsMatch and input_task == task then
            result.kickoffAction, result.kickoffToken = kickoff_selection(task, state)
        elseif screen == "half-time" and result.ready and result.teamsMatch and input_task == task then
            result.continueAction, result.continueToken = halftime_selection(task, state)
        elseif screen == "match-team-stats" and result.ready and result.teamsMatch and input_task == task then
            result.statsAction, result.statsToken = team_stats_selection(task, state)
        elseif screen == "operation-guide" and result.ready and result.teamsMatch and input_task == task then
            local kind, sequence = menu.read_u32(task + 0x90), menu.read_u32(base + 0x36f9a60)
            -- Only the exact operation guide class owns this confirm path.
            -- The native handler latches +0x26 before advancing to next_guide
            -- or match_start, so never confirm a guide already transitioning.
            if kind and kind >= 1 and kind < 19 and sequence and sequence < 4
                and menu.read_u8(state + 0x26) == 0 then
                result.guideAction = "a"
                result.guideType, result.guideIndex = kind, sequence
                result.guideToken = table.concat({ task, state, kind, sequence }, ":")
            end
        end
        if menu.read_ptr(result.guardSlot) == result.guardValue then return result end
    end

    function menu.observe()
        local supported, reason = menu.supported()
        if not supported then return nil, reason end
        local manager = menu.read_ptr(base + 0x36f9c10)
        if not manager then return nil, "Football Life menu manager is not ready." end
        local current
        for channel = 0, 7 do
            local input_task = menu.read_ptr(manager + 0xc8 + channel * 0x10)
            local task = input_task
            local vtable = task and menu.read_ptr(task)
            local screen = vtable and vtables[vtable - base]
            -- Team selection delegates input to one of two child panels.
            -- The stock task manager walks parents at +0x38 (e71866).
            if vtable == base + team_panel_vtable then
                local parent = menu.read_ptr(task + 0x38)
                if parent and menu.read_ptr(parent) == base + 0x26833e8
                    and (menu.read_ptr(parent + 0xa0) == task or menu.read_ptr(parent + 0xa8) == task) then
                    task, screen = parent, "team-selection"
                end
            elseif vtable == base + side_panel_vtable then
                local parent = menu.read_ptr(task + 0x38)
                if parent and menu.read_ptr(parent) == base + 0x2673558
                    and menu.read_ptr(parent + 0x90) == task then
                    task, screen = parent, "side-selection"
                end
            end
            if not screen then
                -- Game Plan delegates input to nested inspection panels.
                -- Walk the stock parent chain, bounded and cycle checked,
                -- then prove the side panel belongs to the exact manager.
                local child, seen = input_task, {}
                for depth = 1, 6 do
                    if not child or seen[child] then break end
                    seen[child] = true
                    local parent = menu.read_ptr(child + 0x38)
                    if menu.read_ptr(child) == base + 0x2619348 and parent
                        and (menu.read_ptr(parent) == base + 0x26797d0
                            or menu.read_ptr(parent) == base + 0x26182f8)
                        and (menu.read_ptr(parent + 0x90) == child or menu.read_ptr(parent + 0x98) == child) then
                        task, screen = parent, "game-plan"
                        break
                    end
                    child = parent
                end
            end
            if screen then
                local observed = snapshot(task, screen, manager, channel, input_task)
                if observed then
                    if current and current.address ~= observed.address then
                        return nil, "More than one Football Life menu is active."
                    end
                    current = current or observed
                end
            end
        end
        return current
    end

    -- Optional read-only witness for the in-menu heatmap renderer. Do not add
    -- this class to observe(): automatic menu navigation keeps its old scope.
    -- Provenance: 4dcee0 -> 4ead10 resolves the rating-sorted UI row to a native
    -- roster slot; 4dc600 reads that slot's measured heatmap. A visible row is
    -- never itself a roster slot or player ID.
    local player_records_signatures = {
        { 0x3618510, 34, "f2f583e1f9d5e7d56220152e3b716cdfcea6e623d104168eac5d32d6e226ec64" },
        { 0x4dcf12, 35, "20d13a86068fe1f1fde97ff064da629e075f3f942e02236b77e2b694d2342745" },
        { 0x4ead10, 21, "3a7afd2fcd63679a612e52ca864b746697011de27ab9b92008ca59db5c23fa0d" },
        { 0x4dcf4f, "448b038b9620090000e8b3a23e00" },
        { 0x4dc530, 46, "af377b5eeee9e2b98abb7f4cb5467ef9f471f180e53cd41276071582e8dd80ab" },
        { 0x4eb0ab, "8bd848c1e306894c3b080fb645d4" },
        { 0x4dc64b, 19, "7e1a04b3ca3f9e6c4455a9db1b8bc98183476a7cc702a948c704fb28a488b287" },
        { 0x14c2183, 33, "a299634ab6b36249cd56d516139261480db401845a7bfb2c03661bf945837d7b" },
        -- Complete native channel dispatcher, split below the 256-byte reader
        -- limit. It chooses the largest signed priority, not sole focus.
        { 0xe718a0, 128, "2c6e102cf3104a2c3810b44660d3a2d14516d1468be4cf500985e074669eef94" },
        { 0xe71920, 134, "06600bc9375c7d9285f01d666368c1bf32652fde3748b4840c5f5df171ca05c1" },
        { 0x1b52380, "@WK_LOCAL_a8002f286d4aae0798ba53543b05cfbd7f4db6dfdd35e45f25ca9901895bf24b_HEX@" },
        { 0x1b52340, 63, "cdf06e3fa07bd1e769f696bc142bfbcc86703ac483e1ef758dec7a06db29476a" },
    }

    local function records_integer(value, low, high)
        return type(value) == "number" and value >= low and value <= high and value == math.floor(value)
    end

    local function records_profile_supported()
        local supported = menu.supported()
        local profile = supported and wonderkid_game_profile and wonderkid_game_profile.current()
        if not profile or profile.native_build ~= "fl27-27.0.0.0" then return false end
        if player_records_verified ~= nil then return player_records_verified end
        player_records_verified = false
        for _, signature in ipairs(player_records_signatures) do
            local length, expected, matches = wonderkid_game_profile.comparison_for(signature, bytes)
            if not matches(read(base + signature[1], length), length, expected) then return false end
        end
        player_records_verified = true
        return true
    end

    -- Diagnostic only: this never broadens the witness or follows more than
    -- four existing parent pointers. Unknown classes remain rejected. Capture
    -- the exact blocker so a future companion exception requires native proof.
    local function records_task_detail(channel, task, manager)
        local chain, seen, current = {}, {}, task
        for depth = 1, 4 do
            if not current or seen[current] then break end
            seen[current] = true
            local class = menu.read_ptr(current)
            local state, life = menu.read_ptr(current + 0x88), menu.read_ptr(current + 0x78)
            local rva = class and class - base
            local class_name = records_integer(rva, 0, 0xffffffff) and string.format("0x%x", rva) or "unknown"
            chain[#chain + 1] = table.concat({
                "task=" .. tostring(current), "classRva=" .. class_name,
                "state=" .. tostring(state), "phase=" .. tostring(state and menu.read_u8(state + 0x4e2)),
                "life=" .. tostring(life and menu.read_u32(life + 0x54)),
                "focus=" .. tostring(state and menu.read_u8(state + 9)) }, ",")
            current = menu.read_ptr(current + 0x38)
        end
        local priority = manager and menu.read_u32(manager + 0xd0 + channel * 0x10)
        return " [channel=" .. tostring(channel) .. ",priority=" .. tostring(priority)
            .. "; " .. table.concat(chain, " <- ") .. "]"
    end

    function menu.observe_player_records(request)
        if type(request) ~= "table" or request.native_build ~= "fl27-27.0.0.0"
            or type(request.id) ~= "string" or #request.id ~= 32 or not request.id:match("^[a-f0-9]+$")
            or not records_integer(request.home_id, 1, 0x1fffe)
            or not records_integer(request.away_id, 1, 0x1fffe) or request.home_id == request.away_id then
            return nil, "Player records request unavailable"
        end
        if type(request.home_player_ids) ~= "table" or type(request.away_player_ids) ~= "table" then
            return nil, "Player records squads unavailable"
        end
        local identities = {}
        for side, roster in ipairs({ request.home_player_ids, request.away_player_ids }) do
            if type(roster) ~= "table" or #roster ~= 23 then return nil, "Player records squads unavailable" end
            for index = 1, 23 do
                local id = roster[index]
                if not records_integer(id, 1, 0x7fffffff) or identities[id] ~= nil then
                    return nil, "Player records squad identity ambiguous"
                end
                identities[id] = side - 1
            end
        end
        if not records_profile_supported() then return nil, "Player records native profile unavailable" end
        local manager = menu.read_ptr(base + 0x36f9c10)
        if not manager then return nil, "Player records manager unavailable" end
        -- The native dispatcher's tie seed is the lowest active controller
        -- channel, not necessarily channel zero. Read its verified accessor's
        -- data rather than invoking the game or guessing a Footer exception.
        local hid = menu.read_ptr(base + 0x37f0a58)
        local controller_mask = hid and menu.read_u32(hid + 0xc8)
        if not hid or menu.read_ptr(hid) ~= base + 0x2ac5b68
            or menu.read_ptr(base + 0x2ac5b68 + 0x68) ~= base + 0x1b52340
            or not records_integer(controller_mask, 0, 0xffffffff) then
            return nil, "Player records controller priority unavailable"
        end
        local preferred = 0
        if controller_mask ~= 0 then
            for bit = 0, 31 do
                if math.floor(controller_mask / (2 ^ bit)) % 2 == 1 then preferred = bit; break end
            end
        end
        if preferred >= 8 then return nil, "Player records controller channel outside native range" end
        local selected, channels, priorities = nil, {}, {}
        for channel = 0, 7 do
            local slot = manager + 0xc8 + channel * 0x10
            local task = menu.read_ptr(slot)
            channels[channel] = task or false
            local priority = menu.read_u32(slot + 8)
            if not records_integer(priority, 0, 0xffffffff) then
                return nil, "Player records input priority unavailable" .. records_task_detail(channel, task, manager)
            end
            priorities[channel] = priority >= 0x80000000 and priority - 0x100000000 or priority
            if task then
                local class = menu.read_ptr(task)
                if not class then return nil, "Player records input class unavailable" .. records_task_detail(channel, task, manager) end
                if class == base + 0x25b6780 then
                    if selected then return nil, "Player records task ambiguous" end
                    local state, life = menu.read_ptr(task + 0x88), menu.read_ptr(task + 0x78)
                    local focus = state and menu.read_u8(state + 9)
                    if not state or not life or not records_integer(focus, 0, 255) then
                        return nil, "Player records task state unavailable" .. records_task_detail(channel, task, manager)
                    end
                    if menu.read_u8(state + 0x4e2) ~= 0 or menu.read_u8(state + 0x26) ~= 0
                        or menu.read_u32(life + 0x54) ~= 10 or focus % 2 ~= 1 then
                        return nil, "Player records task not ready"
                    end
                    selected = { address = task, stateAddress = state, lifeAddress = life,
                        guardSlot = slot, guardValue = task, channel = channel }
                end
            end
        end
        if not selected then return nil, "Player records screen inactive" end
        -- Reproduce e718a0 exactly: seed from the preferred controller, choose
        -- channel zero only if strictly larger, then replace only on a signed
        -- increase. A later tied Footer retains focus without owning input.
        local winner = priorities[0] > priorities[preferred] and 0 or preferred
        for channel = 1, 7 do
            if priorities[channel] > priorities[winner] then winner = channel end
        end
        if winner ~= selected.channel then
            return nil, "Player records native input winner differs [selected=" .. tostring(selected.channel)
                .. ",preferred=" .. tostring(preferred) .. ",mask=" .. tostring(controller_mask) .. "]"
                .. records_task_detail(winner, channels[winner] or nil, manager)
        end
        local task, state, life = selected.address, selected.stateAddress, selected.lifeAddress
        local side, row = menu.read_u32(task + 0x920), menu.read_u32(task + 0x924)
        if not records_integer(side, 0, 1) or not records_integer(row, 0, 16) then
            return nil, "Player records cursor unavailable"
        end
        local list = task + 0x90 + side * 0x448
        local count = menu.read_u32(list)
        if not records_integer(count, 1, 17) or row >= count then return nil, "Player records row unavailable" end
        local record = list + 8 + row * 0x40
        local roster_slot = menu.read_u32(record)
        if not records_integer(roster_slot, 0, 39) then return nil, "Player records roster slot unavailable" end
        local singleton = menu.read_ptr(base + 0x3705e10)
        local storage = singleton and menu.read_ptr(singleton + 0x50)
        if not storage then return nil, "Player records database unavailable" end
        local database = storage + 0x35960
        local home, away = menu.read_u32(database + 0x138), menu.read_u32(database + 0x138 + 0x690)
        if team_id(home) ~= request.home_id or team_id(away) ~= request.away_id then
            return nil, "Player records teams changed"
        end
        local identity_at = database + 0x1308 + (side * 40 + roster_slot) * 0x188 + 0x30
        local player_id = menu.read_u32(identity_at)
        if not records_integer(player_id, 1, 0x7fffffff) or identities[player_id] ~= side then
            return nil, "Player records selected identity outside squad"
        end
        -- Recheck every ownership/selection dependency. A transition suppresses
        -- drawing rather than showing the previous player's map for a frame.
        for channel = 0, 7 do
            local current = menu.read_ptr(manager + 0xc8 + channel * 0x10)
            if (current or false) ~= channels[channel] then return nil, "Player records input channel changed" end
            local priority = menu.read_u32(manager + 0xd0 + channel * 0x10)
            if not records_integer(priority, 0, 0xffffffff) then return nil, "Player records input priority changed" end
            priority = priority >= 0x80000000 and priority - 0x100000000 or priority
            if priority ~= priorities[channel] then return nil, "Player records input priority changed" end
        end
        if menu.read_ptr(base + 0x37f0a58) ~= hid or menu.read_ptr(hid) ~= base + 0x2ac5b68
            or menu.read_ptr(base + 0x2ac5b68 + 0x68) ~= base + 0x1b52340
            or menu.read_u32(hid + 0xc8) ~= controller_mask then return nil, "Player records controller priority changed" end
        if menu.read_ptr(base + 0x36f9c10) ~= manager or menu.read_ptr(task) ~= base + 0x25b6780
            or menu.read_ptr(task + 0x88) ~= state or menu.read_ptr(task + 0x78) ~= life
            or menu.read_u8(state + 0x4e2) ~= 0 or menu.read_u8(state + 0x26) ~= 0
            or menu.read_u32(life + 0x54) ~= 10 or (menu.read_u8(state + 9) or 0) % 2 ~= 1
            or menu.read_u32(task + 0x920) ~= side or menu.read_u32(task + 0x924) ~= row
            or menu.read_u32(list) ~= count or menu.read_u32(record) ~= roster_slot
            or menu.read_ptr(base + 0x3705e10) ~= singleton or menu.read_ptr(singleton + 0x50) ~= storage
            or menu.read_u32(database + 0x138) ~= home or menu.read_u32(database + 0x138 + 0x690) ~= away
            or menu.read_u32(identity_at) ~= player_id then return nil, "Player records identity changed during read" end
        selected.ready, selected.screen, selected.requestId = true, "player-records", request.id
        selected.playerId, selected.side, selected.sideIndex = player_id, side == 0 and "home" or "away", side
        selected.row, selected.recordSlot, selected.count = row, roster_slot, count
        selected.inputPriority = priorities[selected.channel]
        selected.controllerMask, selected.preferredInputChannel = controller_mask, preferred
        selected.token = table.concat({ request.id, manager, task, state, life, selected.guardSlot,
            selected.inputPriority, controller_mask, database, home, away, side, row, count, roster_slot, player_id }, ":")
        -- These are native AFP canvas coordinates, not backbuffer pixels.
        -- The caller must independently verify the active 16:9 UI viewport.
        selected.canvas = { width = 1920, height = 1080 }
        selected.pitch = { x = 1368, y = 386.1, width = 330, height = 504 }
        -- Native component bounds from the same AFP, including the slightly
        -- wider headline and nine-slice body surfaces. Roster height follows
        -- the native count; unused authoring rows are hidden by the engine.
        -- A post-render background may fill their complement only after the
        -- matching native plate assets are opaque. Round protection outward.
        selected.protectedPanels = {
            { name = "roster", x = 105, y = 47, width = 558.2353591918945, height = 129 + 42 * count },
            { name = "headline", x = 681, y = 47.1, width = 1134.523105621338, height = 87 },
            { name = "outfield", x = 681, y = 134.1, width = 564.0625, height = 798.046875 },
            { name = "detail", x = 1251, y = 134.1, width = 564.0625, height = 798.046875 },
        }
        -- Conservatively preserve the full native footer, including Return's
        -- controller glyph/localized label. This is a protected envelope,
        -- not a claim that the glyph itself occupies the whole strip.
        selected.protectedFooter = { x = 0, y = 972, width = 1920, height = 108 }
        return selected
    end

    -- A separate read-only observation for the isolated acceptance driver's
    -- single opening pass. It is never treated as an ordinary menu action.
    -- Unknown/nonzero channels block it just as recognized menus do.
    function menu.observe_match_footer()
        local supported, reason = menu.supported()
        if not supported then return nil, reason end
        local manager = menu.read_ptr(base + 0x36f9c10)
        if not manager then return nil end
        local function clear_channels()
            for channel = 0, 6 do
                local slot = manager + 0xc8 + channel * 0x10
                if menu.read_u32(slot) ~= 0 or menu.read_u32(slot + 4) ~= 0 then return false end
            end
            return true
        end
        if not clear_channels() then return nil end
        local task = menu.read_ptr(manager + 0xc8 + 7 * 0x10)
        -- The exact vtable is established through the Footer RTTI locator;
        -- it derives the same running/closing/focus task accessors as menus.
        if not task or menu.read_ptr(task) ~= base + 0x2bd8a08 then return nil end
        local result = snapshot(task, "match-footer", manager, 7, task)
        if not result or not result.ready or not result.teamsMatch or not clear_channels()
            or menu.read_ptr(base + 0x36f9c10) ~= manager then return nil end
        return result
    end

    local function little_endian(value, width)
        local output = {}
        for i = 1, width do
            output[i] = string.char(value % 256)
            value = math.floor(value / 256)
        end
        return table.concat(output)
    end

    local function absolute_jump(destination)
        return bytes("ff2500000000") .. little_endian(destination, 8)
    end

    -- The trampoline runs on the normal menu thread in the game's own
    -- initializer. It replays the stock recent-team getter, checks exact menu
    -- type and phase, then replaces only that call's 4-byte stack result.
    -- The stock availability check at c9fbd6 and cursor update at c9fd34
    -- still run. Each side is consumed once and no input is emitted here.
    function menu.arm_team_selection(home_id, away_id)
        local supported, reason = menu.supported()
        if not supported then return false, reason end
        if type(home_id) ~= "number" or type(away_id) ~= "number" or home_id == away_id
            or team_id(home_id * 0x4000) ~= home_id or team_id(away_id * 0x4000) ~= away_id then
            return false, "Invalid Football Life team IDs."
        end
        if selection_slots then
            return false, "Team selection must be armed during a cold game start."
        end
        -- Call only from Sider init with the cold launch request. The task
        -- manager may already exist, so reject an initialized selector rather
        -- than using allocation of the manager as a startup boundary.
        local current = menu.observe()
        if current and (current.screen == "team-selection" or current.screen == "pre-match"
            or current.screen == "game-plan") then
            return false, "Team selection has already initialized."
        end
        local original = bytes("@WK_LOCAL_f0b3fe5793f63be017cc73273e05331b31cb72ab3ed7e9ef1f313aada8dc6841_HEX@")
        local getter = bytes("@WK_LOCAL_ba4303aa90fa9e190367339ec8f888be2ef0fae78f0bb4315512ca402b2bac6e_HEX@")
        if type(memory.allocate_codecave) ~= "function" or type(memory.write) ~= "function"
            or read(base + callsite, #original) ~= original
            or read(base + 0xc9f480, #getter) ~= getter then
            return false, "The native team seed call could not be verified."
        end
        local allocation = memory.allocate_codecave(128)
        local cave = allocation and address(tonumber(ffi.cast("uintptr_t", allocation)))
        if not cave then return false, "Could not allocate the Football Life team seed trampoline." end
        local slots = cave + 112
        local write_candidate = bytes("48b9") .. little_endian(slots, 8) -- mov rcx, slots
            .. bytes("8bd68b149185d274098910c704b100000000") -- use/clear one encoded ID
        local check_side = bytes("83fe0177") .. string.char(#write_candidate) -- esi in [0, 1]
        local check_phase = bytes("4180be900000000175") .. string.char(#check_side + #write_candidate)
        local check_vtable = bytes("48b9") .. little_endian(base + 0x26833e8, 8)
            .. bytes("49390e75") .. string.char(#check_phase + #check_side + #write_candidate)
        local code = original:sub(1, #original - 5)
            .. bytes("48b8") .. little_endian(base + 0xc9f480, 8) .. bytes("ffd0")
            .. check_vtable .. check_phase .. check_side .. write_candidate
            .. absolute_jump(base + callsite + #original)
        local payload = code .. string.rep("\x90", slots - cave - #code)
            .. little_endian(home_id * 0x4000, 4) .. little_endian(away_id * 0x4000, 4)
        memory.write(cave, payload)
        if read(cave, #payload) ~= payload
            or ffi.C.FlushInstructionCache(process, ffi.cast("const void *", cave), #payload) == 0 then
            return false, "Could not verify the Football Life team seed trampoline."
        end
        local target = base + callsite
        local patch = absolute_jump(cave) .. string.rep("\x90", #original - 14)
        if read(target, #original) ~= original then
            return false, "The native team seed call changed before installation."
        end
        memory.write(target, patch)
        if read(target, #patch) ~= patch
            or ffi.C.FlushInstructionCache(process, ffi.cast("const void *", target), #patch) == 0 then
            memory.write(target, original)
            ffi.C.FlushInstructionCache(process, ffi.cast("const void *", target), #original)
            return false, "Could not install the Football Life team seed trampoline."
        end
        selection_slots, armed_home, armed_away = slots, home_id, away_id
        return true
    end

    function menu.disarm_team_selection()
        if selection_slots then memory.write(selection_slots, string.rep("\0", 8)) end
    end

    return menu
end)()
