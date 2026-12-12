-- Embeddable XInput and DirectInput actuators for FL26 26.2.0.3 / Sider 7.3.3.
-- The caller owns menu validation. This module provides one bounded button pulse.
local wonderkid_menu_input = (function()
    local api = {}
    local installed
    local background_gate
    local kernel
    local user
    local ffi_ready = false
    local pulse_ms, neutral_ms, session_ms = 80, 120, 90000
    local masks = { a = 0x1000, enter = 0x1000, confirm = 0x1000, up = 0x0001, down = 0x0002, left = 0x0004, right = 0x0008 }
    local keyboard_codes = { a = 0x1c, enter = 0x1c, confirm = 0x2d, up = 0xc8, down = 0xd0, left = 0xcb, right = 0xcd }

    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end

    local function protected(operation, ...)
        -- Stock Sider's module sandbox does not expose pcall.
        if type(pcall) == "function" then return pcall(operation, ...) end
        return true, operation(...)
    end

    -- RVA checks use the loaded images. No address from a request is dereferenced.
    local function read_uint(address, width)
        return tonumber(memory.unpack("u" .. tostring(width * 8), memory.read(address, width)))
    end

    local function same_image(base, timestamp, image_size)
        if not base or base == 0 or memory.read(base, 2) ~= "MZ" then return false end
        local pe_offset = read_uint(base + 0x3c, 4)
        if not pe_offset or pe_offset < 0x40 or pe_offset > 0xf00 then return false end
        local pe = base + pe_offset
        return memory.read(pe, 4) == "PE\0\0" and read_uint(pe + 4, 2) == 0x8664
            and read_uint(pe + 8, 4) == timestamp and read_uint(pe + 24, 2) == 0x20b
            and read_uint(pe + 24 + 56, 4) == image_size
    end

    local function get_kernel()
        if not ffi_ready then
            if not ffi or not ffi.cdef then return nil end
            ffi.cdef[[
                void *GetModuleHandleA(const char *moduleName);
                int GetModuleHandleExA(unsigned long flags, const char *moduleName, void **module);
                unsigned long GetModuleFileNameA(void *module, char *filename, unsigned long size);
                void *GetCurrentProcess(void);
                unsigned long GetCurrentProcessId(void);
                unsigned long long GetTickCount64(void);
                int FlushInstructionCache(void *process, const void *address, size_t size);
                int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
                void *GetForegroundWindow(void);
                void *GetAncestor(void *window, unsigned int flags);
                unsigned long GetWindowThreadProcessId(void *window, unsigned long *processId);
                int IsWindowVisible(void *window);
                unsigned long GetCurrentThreadId(void);
                void *GetThreadDesktop(unsigned long threadId);
                void *OpenInputDesktop(unsigned long flags, int inherit, unsigned long access);
                int CloseDesktop(void *desktop);
                int GetUserObjectInformationW(void *object, int index, void *output, unsigned long bytes, unsigned long *needed);
            ]]
            kernel = ffi.load("kernel32")
            ffi_ready = true
        end
        return kernel
    end

    local function pointer(value)
        return tonumber(ffi.cast("uintptr_t", value))
    end

    local function valid_pointer(value)
        return type(value) == "number" and value >= 0x10000 and value <= 0x7fffffffffff and value % 8 == 0
    end

    local function read_pointer(address)
        local output = ffi.new("uintptr_t[1]")
        if kernel.ReadProcessMemory(kernel.GetCurrentProcess(), ffi.cast("const void *", address), output, 8, nil) == 0 then
            return nil
        end
        local result = tonumber(output[0])
        if valid_pointer(result) then return result end
    end

    local function foreground_window()
        local window = user.GetForegroundWindow()
        if pointer(window) == 0 then return nil end
        local process = ffi.new("unsigned long[1]")
        if user.GetWindowThreadProcessId(window, process) == 0 or process[0] ~= kernel.GetCurrentProcessId()
            or pointer(user.GetAncestor(window, 2)) ~= pointer(window) or user.IsWindowVisible(window) == 0 then
            return nil
        end
        return pointer(window)
    end

    local function desktop_name(handle)
        if pointer(handle) == 0 then return nil end
        local output, needed = ffi.new("wchar_t[128]"), ffi.new("unsigned long[1]")
        if user.GetUserObjectInformationW(handle, 2, output, ffi.sizeof(output), needed) == 0 then return nil end
        local result = ""
        for index = 0, 127 do
            local value = tonumber(output[index])
            if value == 0 then return result end
            if value > 127 then return nil end
            result = result .. string.char(value)
        end
    end

    local function isolated_desktop(expected)
        local profile = wonderkid_game_profile and wonderkid_game_profile.current()
        if not profile or not wonderkid_game_profile.desktop_matches(expected, profile.native_build) then
            return nil, "Invalid isolated test desktop"
        end
        user = user or ffi.load("user32")
        local current = user.GetThreadDesktop(kernel.GetCurrentThreadId())
        if desktop_name(current) ~= expected then return nil, "The game is not on its isolated test desktop" end
        local input = user.OpenInputDesktop(0, 0, 1)
        if pointer(input) == 0 then return nil, "The input desktop cannot be verified" end
        local active = desktop_name(input)
        user.CloseDesktop(input)
        if not active or active == expected then return nil, "The test desktop must not receive physical input" end
        return pointer(current)
    end

    local function owned_by(address, module_name)
        local module = kernel.GetModuleHandleA(module_name)
        if pointer(module) == 0 then return false end
        local owner = ffi.new("void *[1]")
        return kernel.GetModuleHandleExA(6, ffi.cast("const char *", address), owner) ~= 0
            and pointer(owner[0]) == pointer(module)
    end

    local function keyboard_target(sider)
        if not same_image(sider, 1737357398, 0x1c3000)
            or memory.read(sider + 0x157c0, 18) ~= bytes("@WK_LOCAL_0e2f1e9be62f74a988ce135aa54a64522166b39492ae3a1ad51ffc2315155c8f_SPACE@")
            or memory.read(sider + 0x15803, 6) ~= bytes("ff 15 7f 25 19 00") then
            return nil, "The stock Sider keyboard hook was not verified"
        end
        local holder = sider + 0x1a7d88
        local chain = read_uint(holder, 8)
        if not valid_pointer(chain) then return nil, "keyboard-not-ready" end
        if not owned_by(chain, "dinput8.dll") then return nil, "The stock keyboard target is not in DirectInput8" end
        return holder, chain
    end

    local function cached_keyboard_target(game)
        local holder, chain = game + 0x2ac7be8 + 0x28, game + 0x1b5d670
        if read_uint(holder, 8) ~= chain
            or memory.read(chain, 16) ~= bytes("@WK_LOCAL_0a9ab33ad78345c0462f622b92db94e673750879ae78622b0b59b93c4f421fd8_SPACE@")
            or memory.read(game + 0x1b6217b, 23) ~= bytes("@WK_LOCAL_c32d9a71171c5c90a05936b58ee9c547a2b980bedb524d4919bcafad59702ba0_SPACE@") then
            return nil, "The native cached keyboard state interface was not verified"
        end
        return holder, chain
    end

    -- Original Win64 machine stub. RIP-relative references are resolved against the
    -- single allocation. Calls have 32 bytes of shadow space and a 16-byte aligned stack.
    -- Normal inputs pass through the existing implementation.
    local function make_stub(chain, ticks, overlay, manager_global, safe_read, foreground, background)
        local keyboard = foreground ~= nil or background ~= nil
        local code, offsets, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) offsets[label] = #code end
        local function reference(prefix, label, suffix)
            emit(prefix)
            local at = #code
            code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = { at = at, next_ip = #code, label = label }
        end

        if keyboard then
            emit("81 fa 00 01 00 00")                      -- cmp edx, 256 (DI keyboard byte array)
            reference("0f 85", "forward")
            emit("4d 85 c0")                              -- test r8, r8 (DirectInput state pointer)
        else
            emit("85 c9")                                 -- test ecx, ecx (only User 1)
            reference("0f 85", "forward")
            emit("48 85 d2")                              -- test rdx, rdx (XInput state pointer)
        end
        reference("0f 84", "forward")                      -- je forward
        reference("48 8b 05", "overlay")                   -- mov rax, [overlay]
        emit("80 38 00")                                   -- cmp byte ptr [rax], 0
        reference("0f 85", "forward")                      -- jne forward (overlay open)
        reference("48 83 3d", "lease", "00")                -- cmp qword ptr [lease], 0
        reference("0f 84", "forward")                      -- je forward
        emit("48 83 ec 58")                                -- reserve aligned stack
        emit(keyboard and "4c 89 44 24 30" or "48 89 54 24 30") -- save state pointer
        if background then
            -- Do not read the real keyboard, including when DirectInput is
            -- unacquired on the inactive desktop. This lease supplies only a
            -- neutral 256-byte array plus our bounded verified-menu pulse.
            emit("4d 89 c2 b9 20 00 00 00 31 c0 49 89 02 49 83 c2 08 ff c9 75 f5")
        else
            reference("ff 15", "chain")                    -- call [chain](index, state)
        end
        emit("89 44 24 38")                                -- save original status
        reference("ff 15", "ticks")                        -- call GetTickCount64
        reference("48 3b 05", "lease")                     -- cmp rax, [lease]
        reference("0f 83", "original_status")              -- jae original_status
        reference("f0 ff 05", "polls")                     -- lock inc dword ptr [polls]
        emit("48 8b 54 24 30 8b 4c 24 38 85 c9")           -- recover state pointer and status
        if keyboard then
            reference("0f 85", "original_status")         -- only DI_OK states are modified
        else
            reference("0f 84", "connected")                -- je connected
            emit("81 f9 8f 04 00 00")                      -- cmp ecx, ERROR_DEVICE_NOT_CONNECTED
            reference("0f 85", "original_status")          -- unexpected errors pass through
            emit("31 c9 48 89 0a 48 89 4a 08")             -- zero the 16-byte synthetic state
            mark("connected")
        end
        reference("48 3b 05", "pulse")                     -- cmp rax, [pulse]
        reference("0f 83", "neutral")                      -- jae neutral
        reference("4c 8b 15", "manager_global")            -- mov r10, [manager_global]
        emit("4d 8b 12")                                   -- mov r10, [r10] (stable image address)
        reference("4c 3b 15", "manager")                   -- cmp r10, [manager]
        reference("0f 85", "cancel_pulse")                 -- jne cancel_pulse
        emit("48 c7 c1 ff ff ff ff")                       -- RCX = current-process pseudo-handle
        reference("48 8b 15", "guard_slot")                -- RDX = current menu input pointer slot
        emit("4c 8d 44 24 40 41 b9 08 00 00 00")           -- R8 = local output buffer, R9 = 8 bytes
        emit("48 c7 44 24 20 00 00 00 00")                 -- fifth argument = NULL
        reference("ff 15", "safe_read")                    -- ReadProcessMemory; stale heap slots cannot fault here
        emit("85 c0")                                      -- test eax, eax
        reference("0f 84", "cancel_pulse")                 -- jz cancel_pulse
        emit("4c 8b 54 24 40")                             -- mov r10, [rsp+40h]
        reference("4c 3b 15", "guard_value")               -- cmp r10, [guard_value]
        reference("0f 85", "cancel_pulse")                 -- jne cancel_pulse
        if background then
            reference("ff 15", "thread_id")
            emit("89 c1")
            reference("ff 15", "thread_desktop")
            reference("48 3b 05", "expected_desktop")
            reference("0f 85", "cancel_pulse")
        elseif keyboard then
            reference("ff 15", "foreground")              -- exact window validated in Lua when pressing
            reference("48 3b 05", "expected_window")       -- cmp rax, [expected_window]
            reference("0f 85", "cancel_pulse")
        end
        reference("ff 15", "ticks")                        -- a blocked read cannot extend a pulse
        reference("48 3b 05", "lease")
        reference("0f 83", "original_status")
        reference("48 3b 05", "pulse")
        reference("0f 83", "neutral")
        reference("4c 8b 15", "manager_global")
        emit("4d 8b 12")
        reference("4c 3b 15", "manager")
        reference("0f 85", "cancel_pulse")
        emit("48 8b 54 24 30")                             -- recover state pointer after WinAPI calls
        if keyboard then
            reference("8b 0d", "buttons")                  -- mov ecx, [scan code]
            emit("81 f9 ff 00 00 00")                      -- refuse a write past the keyboard array
            reference("0f 87", "cancel_pulse")
            emit("80 0c 0a 80")                            -- or byte ptr [rdx + rcx], 0x80
            reference("e9", "original_status")
        else
            reference("44 8b 05", "generation")            -- mov r8d, [generation]
            reference("66 8b 0d", "buttons")               -- mov cx, [buttons]
            emit("66 09 4a 04")                            -- OR physical buttons with the pulse
            reference("e9", "packet")                      -- jmp packet
        end
        mark("cancel_pulse")
        reference("48 c7 05", "pulse", "00 00 00 00")     -- never resume this pulse after a menu change
        mark("neutral")
        if not keyboard then
            emit("48 8b 54 24 30")
            reference("44 8b 05", "generation")
            emit("41 ff c0")                               -- inc r8d (publish release)
            mark("packet")
            emit("44 01 02 31 c0")                         -- add [rdx], r8d; return success
            reference("e9", "done")
        end
        mark("original_status")
        emit("8b 44 24 38")                                -- return original status
        mark("done")
        emit("48 83 c4 58 c3")                             -- restore stack and return
        mark("forward")
        if background then
            -- Incorrect buffer types still follow the stock chain; keyboard
            -- reads outside the test lease remain neutral until unhooked.
            emit("81 fa 00 01 00 00")
            reference("0f 85", "stock_forward")
            emit("4d 85 c0")
            reference("0f 84", "stock_forward")
            emit("4d 89 c2 b9 20 00 00 00 31 c0 49 89 02 49 83 c2 08 ff c9 75 f5 c3")
            mark("stock_forward")
        end
        reference("ff 25", "chain")                        -- jmp [chain]

        code = code .. string.rep("\0", (8 - #code % 8) % 8)
        local function field(name, format, value)
            mark(name)
            code = code .. memory.pack(format, value)
        end
        field("chain", "u64", chain)
        field("ticks", "u64", ticks)
        field("overlay", "u64", overlay)
        field("manager_global", "u64", manager_global)
        field("safe_read", "u64", safe_read)
        if background then
            field("thread_id", "u64", background.threadId)
            field("thread_desktop", "u64", background.threadDesktop)
            field("expected_desktop", "u64", background.desktop)
        elseif keyboard then
            field("foreground", "u64", foreground)
            field("expected_window", "u64", 0)
        end
        field("manager", "u64", 0)
        field("guard_slot", "u64", 0)
        field("guard_value", "u64", 0)
        field("lease", "u64", 0)
        field("pulse", "u64", 0)
        field("generation", "u32", 0xffffffff)
        field("polls", "u32", 0)
        field("buttons", "u32", 0)

        for _, fix in ipairs(fixups) do
            local delta = offsets[fix.label] - fix.next_ip
            code = code:sub(1, fix.at) .. memory.pack("i32", delta) .. code:sub(fix.at + 5)
        end
        return code, offsets
    end

    local function write_field(state, field, format, value)
        memory.write(state.cave + state.offsets[field], memory.pack(format, value))
    end

    -- FL26's keyboard update returns before GetDeviceState when its own focus
    -- byte is false. Bypass only that keyboard branch during a verified
    -- synthetic-input lease; the preceding device-validity check stays stock.
    local function make_background_gate(base, state, background)
        local code, offsets, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) offsets[label] = #code end
        local function reference(prefix, label)
            emit(prefix)
            local at = #code
            code = code .. string.rep("\0", 4)
            fixups[#fixups + 1] = { at = at, next_ip = #code, label = label }
        end
        reference("f0 ff 05", "gate_calls")
        emit("80 79 2b 00") -- original focus test
        reference("0f 85", "original_true")
        emit("50 51 52 41 50 41 51 41 52 41 53 48 81 ec 88 00 00 00")
        emit("0f 11 44 24 20 0f 11 4c 24 30 0f 11 54 24 40 0f 11 5c 24 50 0f 11 64 24 60 0f 11 6c 24 70")
        reference("ff 15", "ticks")
        reference("4c 8b 15", "lease_pointer")
        emit("49 3b 02") -- current tick < input lease
        reference("0f 83", "restore_false")
        reference("4c 8b 15", "input_holder")
        emit("4d 8b 12")
        reference("4c 3b 15", "input_cave")
        reference("0f 85", "restore_false")
        reference("ff 15", "thread_id")
        emit("89 c1")
        reference("ff 15", "thread_desktop")
        reference("48 3b 05", "expected_desktop")
        reference("0f 85", "restore_false")
        reference("f0 ff 05", "gate_forced")
        reference("e9", "restore_true")
        local function restore()
            emit("0f 10 44 24 20 0f 10 4c 24 30 0f 10 54 24 40 0f 10 5c 24 50 0f 10 64 24 60 0f 10 6c 24 70")
            emit("48 81 c4 88 00 00 00 41 5b 41 5a 41 59 41 58 5a 59 58")
        end
        mark("restore_false"); reference("f0 ff 05", "gate_rejected"); restore()
        reference("ff 25", "false_target")
        mark("restore_true"); restore()
        mark("original_true")
        emit("48 8b cb 48 83 c4 20 5b") -- displaced stock epilogue
        reference("ff 25", "true_target")
        code = code .. string.rep("\0", (8 - #code % 8) % 8)
        local function field(name, value) mark(name); code = code .. memory.pack("u64", value) end
        field("ticks", background.ticks)
        field("lease_pointer", state.cave + state.offsets.lease)
        field("input_holder", state.holder)
        field("input_cave", state.cave)
        field("thread_id", background.threadId)
        field("thread_desktop", background.threadDesktop)
        field("expected_desktop", background.desktop)
        field("false_target", base + 0x1b62121)
        field("true_target", base + 0x1b62160)
        mark("gate_calls"); code = code .. memory.pack("u32", 0)
        mark("gate_forced"); code = code .. memory.pack("u32", 0)
        mark("gate_rejected"); code = code .. memory.pack("u32", 0)
        for _, fix in ipairs(fixups) do
            code = code:sub(1, fix.at) .. memory.pack("i32", offsets[fix.label] - fix.next_ip) .. code:sub(fix.at + 5)
        end
        return code, offsets
    end

    local function install_background_gate(base, state, background)
        if background_gate then return false, "The isolated keyboard gate cannot be rearmed after stop" end
        local site = base + 0x1b62139
        local original = bytes("@WK_LOCAL_2944b48add653127be26aff6c4aa4a424c98dcc665f67c0aef947a022d98e1a5_SPACE@")
        if memory.read(site, #original) ~= original
            or memory.read(base + 0x1b62102, 6) ~= bytes("80 79 2c 00 75 31")
            or memory.read(base + 0x1b62160, 16) ~= bytes("@WK_LOCAL_7b7402e927329a91f64e0f2028bc17957078afb9d8faa42846faf1e45bd01160_SPACE@") then
            return false, "The native keyboard focus gate was not verified"
        end
        local code, labels = make_background_gate(base, state, background)
        local allocation = memory.allocate_codecave(#code)
        local cave = allocation and pointer(allocation)
        if not cave or cave == 0 then return false, "Could not allocate isolated keyboard gate" end
        memory.write(cave, code)
        if memory.read(cave, #code) ~= code or kernel.FlushInstructionCache(kernel.GetCurrentProcess(), ffi.cast("void *", cave), #code) == 0 then
            return false, "Could not verify isolated keyboard gate"
        end
        local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", cave) .. string.rep("\x90", #original - 14)
        memory.write(site, patch)
        if memory.read(site, #patch) ~= patch or kernel.FlushInstructionCache(kernel.GetCurrentProcess(), ffi.cast("void *", site), #patch) == 0 then
            memory.write(site, original)
            kernel.FlushInstructionCache(kernel.GetCurrentProcess(), ffi.cast("void *", site), #original)
            return false, "Could not activate isolated keyboard gate"
        end
        background_gate = { cave = cave, labels = labels }
        return true
    end

    local function run_start(mode, desktop)
        mode = mode or "xinput"
        if mode ~= "keyboard" and mode ~= "xinput" and mode ~= "background-keyboard" then return false, "Unsupported menu input mode" end
        if installed then
            if installed.mode ~= mode or installed.desktop ~= desktop then return false, "Stop the current menu input mode first" end
            if read_uint(installed.holder, 8) ~= installed.cave then return false, "The input hook changed" end
            if tonumber(kernel.GetTickCount64()) >= installed.deadline then return false, "The menu input session expired" end
            return true
        end
        if not memory or not memory.allocate_codecave or not memory.pack or not memory.write then
            return false, "This Sider build does not provide the required memory functions"
        end
        local win = get_kernel()
        if not win then return false, "LuaJIT FFI is unavailable" end
        local game = pointer(win.GetModuleHandleA(nil))
        local sider = pointer(win.GetModuleHandleA("sider.dll"))
        local filename = ffi.new("char[1024]")
        local length = tonumber(win.GetModuleFileNameA(nil, filename, 1024))
        if length == 0 or length >= 1024 or not wonderkid_game_profile
            or not wonderkid_game_profile.identify(ffi.string(filename, length), function(rva, size)
                return memory.read(game + rva, size)
            end) or memory.read(game + 0x15a1606, 6) ~= bytes("ff 25 1c ea f8 00") then
            return false, "The Football Life input build does not match a supported native profile"
        end
        if not same_image(sider, 1737357398, 0x1c3000)
            or memory.read(sider + 0x15320, 13) ~= bytes("48 89 54 24 10 89 4c 24 08 48 83 ec 38")
            or memory.read(sider + 0x15354, 7) ~= bytes("0f b6 05 1e 2b 19 00") then
            return false, "The stock Sider 7.3.3 input hook was not verified"
        end
        local holder, chain, foreground, background
        if mode == "keyboard" or mode == "background-keyboard" then
            if mode == "background-keyboard" then holder, chain = cached_keyboard_target(game)
            else holder, chain = keyboard_target(sider) end
            if not holder then return false, chain end
            user = user or ffi.load("user32")
            if mode == "background-keyboard" then
                local handle, failure = isolated_desktop(desktop)
                if not handle then return false, failure end
                background = { desktop = handle, threadId = pointer(win.GetCurrentThreadId),
                    threadDesktop = pointer(user.GetThreadDesktop), ticks = pointer(win.GetTickCount64) }
            else
                foreground = pointer(user.GetForegroundWindow)
            end
        else
            holder, chain = game + 0x2530028, sider + 0x15320
            if read_uint(holder, 8) ~= chain then return false, "The FL26 input slot is not owned by stock Sider" end
        end

        local manager_global = game + 0x36f9c10
        local stub, offsets = make_stub(chain, pointer(win.GetTickCount64), sider + 0x1a7e79,
            manager_global, pointer(win.ReadProcessMemory), foreground, background)
        local cave = memory.allocate_codecave(#stub)
        if cave then cave = pointer(cave) end
        if not cave or cave == 0 then return false, "Could not reserve the menu input stub" end
        memory.write(cave, stub)
        if memory.read(cave, #stub) ~= stub or win.FlushInstructionCache(win.GetCurrentProcess(), ffi.cast("void *", cave), #stub) == 0 then
            return false, "Could not verify the menu input stub"
        end
        if read_uint(holder, 8) ~= chain then return false, "The FL26 input slot changed during setup" end
        local state = { holder = holder, chain = chain, cave = cave, offsets = offsets, manager_global = manager_global,
            deadline = tonumber(win.GetTickCount64()) + (background and 900000 or session_ms),
            next_press = 0, generation = 0, presses = 0, mode = mode, desktop = desktop }
        memory.write(holder, memory.pack("u64", cave))
        if read_uint(holder, 8) ~= cave then return false, "Could not activate the menu input stub" end
        installed = state
        if background then
            local gate, failure = install_background_gate(game, state, background)
            if not gate then api.stop(); return false, failure end
        end
        write_field(state, "lease", "u64", state.deadline)
        return true
    end

    function api.start(mode, desktop)
        local ok, value, reason = protected(run_start, mode, desktop)
        if not ok then api.stop(); return false, tostring(value) end
        return value, reason
    end

    function api.keyboardAvailable(mode)
        local ok, result, reason = protected(function()
            if installed and (installed.mode == "keyboard" or installed.mode == "background-keyboard") then return read_uint(installed.holder, 8) == installed.cave end
            local win = get_kernel()
            if not win or not memory or not memory.read or not memory.unpack then return false, "keyboard-not-ready" end
            if mode == "background-keyboard" then
                local holder, failure = cached_keyboard_target(pointer(win.GetModuleHandleA(nil)))
                return holder ~= nil, failure
            end
            local holder, chain = keyboard_target(pointer(win.GetModuleHandleA("sider.dll")))
            if not holder then return false, chain end
            return true
        end)
        if not ok then return false, tostring(result) end
        return result, reason
    end

    function api.press(button, guard_slot, guard_value)
        local state = installed
        if not state then return false, "The menu input session is inactive" end
        local mask = (state.mode ~= "xinput" and keyboard_codes or masks)[button]
        if not mask then return false, "Unsupported menu button" end
        local ok, value, reason = protected(function()
            if read_uint(state.holder, 8) ~= state.cave then return false, "The input hook changed" end
            local now = tonumber(kernel.GetTickCount64())
            if now + pulse_ms >= state.deadline then return false, "The menu input session expired" end
            if now < state.next_press then return false, "busy" end
            if not valid_pointer(guard_slot) or not valid_pointer(guard_value) then return false, "The menu guard is invalid" end
            local manager = read_pointer(state.manager_global)
            if not manager then return false, "The FL26 menu manager is unavailable" end
            local delta = guard_slot - manager - 0xc8
            if delta < 0 or delta > 0x70 or delta % 0x10 ~= 0 or read_pointer(guard_slot) ~= guard_value
                or read_pointer(state.manager_global) ~= manager then return false, "The active FL26 menu changed" end
            if state.mode == "background-keyboard" then
                local handle, failure = isolated_desktop(state.desktop)
                if not handle then api.stop(); return false, failure end
                if read_uint(state.cave + state.offsets.expected_desktop, 8) ~= handle then
                    api.stop(); return false, "The isolated game thread changed desktops"
                end
            elseif state.mode == "keyboard" then
                local window = foreground_window()
                if not window then return false, "focus" end
                write_field(state, "expected_window", "u64", window)
            end
            state.generation = state.generation + 2
            write_field(state, "manager", "u64", manager)
            write_field(state, "guard_slot", "u64", guard_slot)
            write_field(state, "guard_value", "u64", guard_value)
            write_field(state, "buttons", "u32", mask)
            write_field(state, "generation", "u32", state.generation)
            write_field(state, "pulse", "u64", now + pulse_ms)
            state.next_press = now + pulse_ms + neutral_ms
            state.presses = state.presses + 1
            return true
        end)
        if not ok then api.stop(); return false, tostring(value) end
        return value, reason
    end

    function api.pollCount()
        local state = installed
        if not state then return 0 end
        local ok, value = protected(read_uint, state.cave + state.offsets.polls, 4)
        return ok and value or 0
    end

    function api.stats()
        local result = { mode = installed and installed.mode or nil, polls = api.pollCount(), presses = installed and installed.presses or 0 }
        if background_gate then
            for _, key in ipairs({ "gate_calls", "gate_forced", "gate_rejected" }) do
                result[key] = read_uint(background_gate.cave + background_gate.labels[key], 4)
            end
        end
        return result
    end

    function api.finishMenu()
        if not installed or installed.mode ~= "background-keyboard" then return false end
        write_field(installed, "pulse", "u64", 0)
        write_field(installed, "buttons", "u32", 0)
        -- Keep the leased neutral keyboard available for match simulation.
        -- The helper's Job timeout ends this process; no physical input is read.
        return true
    end

    function api.stop()
        local state = installed
        if not state then return true end
        local ok, value, reason = protected(function()
            write_field(state, "lease", "u64", 0)
            write_field(state, "pulse", "u64", 0)
            local previous = read_uint(state.holder, 8)
            if previous == state.cave then
                memory.write(state.holder, memory.pack("u64", state.chain))
                if read_uint(state.holder, 8) ~= state.chain then return false, "Could not restore the input hook" end
            elseif previous ~= state.chain then
                installed = nil
                return false, "The input hook changed and was left in place"
            end
            installed = nil
            return true
        end)
        -- The allocation may still be in use by an in-flight input poll. It is
        -- intentionally kept until the process exits, even after the slot is restored.
        if not ok then return false, tostring(value) end
        return value, reason
    end

    return api
end)()
