-- FL27 27.0.0.0 boot movie bypass. Included before the career coordinator.
-- The coordinator must first consume the request-bound launch marker, then pass
-- its isolated EDIT prefix to arm(). Normal launches never arm this module.
-- Movie id 0 is cpk_dat/movie/intro/FL2027.usm. Its hooks use the native
-- no-file branches. An optional PreTitle hook preserves FIRST_SETTINGS when
-- the title flow is omitted. No USM, CPK, input or executable file is changed.
local wonderkid_startup_native = (function()
    local api = {}
    local installed
    local constructor_site, update_site = 0xa9829b, 0xa9855a
    local constructor_hex = "@WK_LOCAL_f7a8b1d363b9334b9105e4c1d82210fc93e6220205b7c52f1fecc05e12c6d17e_HEX@"
    local update_hex = "@WK_LOCAL_92b1197b6b082410812255b78561236a908a779a9b9f548def2c72031c82df7c_HEX@"
    local title_site, title_hex = 0xacc93f, "@WK_LOCAL_80c0887fcadddd333cbd6475bae97c0335ff4b1bbf8ce7ffb49881f47ac16adf_HEX@"
    local data_offset, reservation, lifetime_ms = 1536, 1600, 90000
    local signatures = {
        { 0xa981a0, "@WK_LOCAL_f218384f86dc4ed31e2bf19642996987eb57ec8243105ae41b53eeb1c1464b92_HEX@" },
        { 0xa9823a, "89aba0000000c783a400000000000000" },
        { 0xa9829b, "@WK_LOCAL_f7a8b1d363b9334b9105e4c1d82210fc93e6220205b7c52f1fecc05e12c6d17e_HEX@" },
        { 0xa982ad, "@WK_LOCAL_9542419d7c6c99a340cfc0d48f2b68d34050dafd579a1f4d629662290888c124_HEX@" },
        { 0xa9855a, "@WK_LOCAL_92b1197b6b082410812255b78561236a908a779a9b9f548def2c72031c82df7c_HEX@" },
        { 0xa9856f, "@WK_LOCAL_602703284cfdfbc23c268fcdce5bfc3a148bc46ef49a34c201e5089c4776c2a9_HEX@" },
        { 0x14a8d60, "@WK_LOCAL_8ec866219b97dd0b4d0d2d88f1e9446d1b5a281b001dbbbc9e339b65ac5467cd_HEX@" },
        { 0x1c3210, "488b0599782e03488905127a2e03" },
    }
    local title_signatures = {
        { 0xacc93f, "@WK_LOCAL_80c0887fcadddd333cbd6475bae97c0335ff4b1bbf8ce7ffb49881f47ac16adf_HEX@" },
        { 0xacc950, "e90b653700" },
        { 0x149a470, "488b05c1a92602c3" },
        { 0x149a570, "33c083fa3d0f42c28981f0000000c3" },
        { 0xacc84a, 18, "cc6b740bb6185cf173a307f5f0c9390e36c5da15d1c87bd7298a5609c212b54b" },
        { 0xa9a995, 35, "2c426bc458960c07757d4d2fad87c2231becc92ac1e6a4dbf6173696d68fc51f" },
    }

    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end

    local function integer(value, low, high)
        return type(value) == "number" and value >= low and value <= high and value == math.floor(value)
    end

    local function pointer(value)
        local address = tonumber(ffi.cast("uintptr_t", value))
        return integer(address, 0x10000, 0x7fffffffffff) and address or nil
    end

    local function valid_request(request, prefix)
        return type(request) == "table" and request.native_build == "fl27-27.0.0.0"
            and type(request.id) == "string" and #request.id == 32 and request.id:match("^[0-9a-f]+$") ~= nil
            and integer(request.home_id, 1, 0x3ffff) and integer(request.away_id, 1, 0x3ffff)
            and request.home_id ~= request.away_id
            and type(prefix) == "string" and prefix:match("^Z[A-Z][A-Z][A-Z]$") ~= nil
    end

    local function read(state, at, size)
        if not integer(at, 0x10000, 0x7fffffffffff - size) or size < 1 or size > 128 then return nil end
        state.count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", at), state.buffer,
            size, state.count) == 0 or tonumber(state.count[0]) ~= size then return nil end
        return ffi.string(state.buffer, size)
    end

    local function matches(state, at, expected)
        for offset = 0, #expected - 1, 128 do
            local part = expected:sub(offset + 1, offset + 128)
            if read(state, at + offset, #part) ~= part then return false end
        end
        return true
    end

    local function number(raw, kind, offset, size)
        return tonumber(memory.unpack(kind, raw:sub(offset + 1, offset + size)))
    end

    local function jump(to)
        return bytes("ff2500000000") .. memory.pack("u64", to)
    end

    local function make_hook(base, data, tick, constructor)
        -- Replay the complete displaced instructions, relocating only the table
        -- LEA. The next stock instruction expects RAX=id, RCX=id*3 and RDI=table.
        local code = constructor and bytes("486383a0000000488d0c4048bf")
            or bytes("486381a000000048bf")
        code = code .. memory.pack("u64", base + 0x34aac30)
        if not constructor then code = code .. bytes("488bd9488d0c40") end
        local labels, fixups = {}, {}
        local function emit(value) code = code .. value end
        local function label(name) labels[name] = #code end
        local function branch(hex, target)
            emit(bytes(hex))
            fixups[#fixups + 1] = { offset = #code, target = target }
            emit(memory.pack("u32", 0))
        end
        local restore = bytes("415b415a415941585a59589d")
        -- Eight pushes preserve the call-site's 16-byte stack alignment. The
        -- clock call has its own Win64 shadow space. No Lua callback runs here.
        emit(bytes("9c505152415041514152415349bb") .. memory.pack("u64", data))
        emit(bytes("41f70301000000")); branch("0f84", "stock")
        emit(bytes("83bba000000000")); branch("0f85", "stock")
        emit(bytes("488b0348ba") .. memory.pack("u64", base + 0x2668140) .. bytes("483bc2"))
        branch("0f85", "stock")
        emit(bytes("4883ec2048b8") .. memory.pack("u64", tick) .. bytes("ffd04883c42049bb") .. memory.pack("u64", data))
        emit(bytes("493b4318")); branch("0f87", "expired")
        if constructor then
            emit(bytes("41837b0400")); branch("0f85", "stock")
            -- Claim precisely one Movie object. Repeated boot/movie creation
            -- cannot broaden the lease to an unrelated object.
            emit(bytes("4989c14989da31c0f04d0fb15320")); branch("0f85", "stock")
            emit(bytes("f041ff43044d894b28"))
        else
            emit(bytes("49395b20")); branch("0f85", "stock")
            emit(bytes("41837b0800")); branch("0f85", "stock")
            emit(bytes("f041ff430849894330f0418323fe"))
        end
        emit(restore)
        labels.skip_jump = #code
        emit(jump(base + (constructor and 0xa98331 or 0xa9857c)))
        label("expired")
        emit(bytes("41c70300000000"))
        label("stock")
        emit(restore)
        labels.stock_jump = #code
        emit(jump(base + (constructor and 0xa982ad or 0xa9856f)))
        for _, fixup in ipairs(fixups) do
            local distance = labels[fixup.target] - fixup.offset - 4
            code = code:sub(1, fixup.offset) .. memory.pack("u32", distance % 0x100000000)
                .. code:sub(fixup.offset + 5)
        end
        labels.code_end = #code
        assert(#code <= 512, "The startup trampoline exceeds its reserved area.")
        return code .. string.rep("\x90", 512 - #code), labels
    end

    local function make_title_hook(base, data, tick)
        local code, labels, fixups = "", {}, {}
        local function emit(value) code = code .. value end
        local function label(name) labels[name] = #code end
        local function branch(hex, target)
            emit(bytes(hex)); fixups[#fixups + 1] = { offset = #code, target = target }
            emit(memory.pack("u32", 0))
        end
        local function call(address, name)
            emit(bytes("4883ec2048b8")); labels[name] = #code
            emit(memory.pack("u64", address) .. bytes("ffd04883c420"))
        end
        -- PreTitle sets raw mode 5 (TITLE_DEMO_LOOP). Normal Title completion
        -- sets raw mode 6 (FIRST_SETTINGS) before proceeding to system load.
        -- Preserve exactly that state transition when the title flow is omitted.
        emit(bytes("9c505152415041514152415349bb") .. memory.pack("u64", data))
        emit(bytes("41f70302000000")); branch("0f84", "stock")
        emit(bytes("41837b0c00")); branch("0f85", "stock")
        emit(bytes("488b0348ba") .. memory.pack("u64", base + 0x2676de8) .. bytes("483bc2"))
        branch("0f85", "stock")
        call(tick, "clock_address")
        emit(bytes("49bb") .. memory.pack("u64", data) .. bytes("493b4318"))
        branch("0f87", "expired")
        -- The two exact, guarded leaf routines only use RAX/RCX/EDX; R9
        -- preserves the clock and is itself restored by this trampoline.
        emit(bytes("4989c1"))
        call(base + 0x149a470, "getter_address")
        emit(bytes("4885c0")); branch("0f84", "stock")
        emit(bytes("83b8f000000005")); branch("0f85", "stock")
        -- Atomically consume only the title lease after all eligibility checks.
        -- The getter is the guarded leaf MOV/RET and preserves R11.
        emit(bytes("f0410fba3301")); branch("0f83", "stock")
        emit(bytes("488bc8ba06000000"))
        call(base + 0x149a570, "setter_address")
        emit(bytes("49bb") .. memory.pack("u64", data) .. bytes("4d894b38f041ff430c"))
        branch("e9", "stock")
        label("expired")
        emit(bytes("41c70300000000"))
        label("stock")
        emit(bytes("415b415a415941585a59589d49b8"))
        labels.event_slot = #code
        emit(memory.pack("u64", base + 0x34c22e8))
        -- Replay the original proceed event load, args and stack epilogue.
        emit(bytes("4d8b0033d2488bcb4883c420"))
        labels.resume_jump = #code
        emit(jump(base + 0xacc94f))
        for _, fixup in ipairs(fixups) do
            code = code:sub(1, fixup.offset) .. memory.pack("u32", (labels[fixup.target] - fixup.offset - 4) % 0x100000000)
                .. code:sub(fixup.offset + 5)
        end
        labels.code_end = #code
        assert(#code <= 512, "The title-state trampoline exceeds its reserved area.")
        return code .. string.rep("\x90", 512 - #code), labels
    end

    local function make_stub(base, cave, tick, started)
        local constructor, first = make_hook(base, cave + data_offset, tick, true)
        local update, second = make_hook(base, cave + data_offset, tick, false)
        local title, third = make_title_hook(base, cave + data_offset, tick)
        -- Active bits: 1=movie, 2=title. Counts: constructor, update, title.
        -- Arm/deadline ticks; claimed movie; constructor/update/title ticks.
        local data = string.rep("\0", 16) .. memory.pack("u64", started)
            .. memory.pack("u64", started + lifetime_ms) .. string.rep("\0", 32)
        return constructor .. update .. title .. data, { constructor = first, update = second, title = third, data = data_offset }
    end

    local function exact_executable(state, filename)
        if not wonderkid_game_profile then return false end
        local profile = wonderkid_game_profile.identify(filename, function(rva, size)
            return read(state, state.base + rva, size)
        end)
        if not profile or profile.id ~= "fl27" or profile.native_build ~= "fl27-27.0.0.0"
            or profile.checksum ~= 0x1b5af980 then return false end
        for _, item in ipairs(signatures) do
            local expected = bytes(item[2])
            if read(state, state.base + item[1], #expected) ~= expected then return false end
        end
        if state.skip_title then
            for _, item in ipairs(title_signatures) do
                local length, expected, matches = wonderkid_game_profile.comparison_for(item, bytes)
                if not matches(read(state, state.base + item[1], length), length, expected) then return false end
            end
            if read(state, state.base + 0x2676de8 + 24, 8) ~= memory.pack("u64", state.base + 0xacc7b0) then return false end
        end
        local filename_bytes = "cpk_dat/movie/intro/FL2027.usm\0"
        return read(state, state.base + 0x2667958, #filename_bytes) == filename_bytes
            and read(state, state.base + 0x34aaab0, 8) == memory.pack("u64", state.base + 0x2667958)
            and read(state, state.base + 0x2668140 + 24, 8) == memory.pack("u64", state.base + 0xa98360)
    end

    local function flush(state, at, size)
        return state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", at), size) ~= 0
    end

    local function restore_owned(state)
        memory.write(state.data, memory.pack("u32", 0))
        if read(state, state.data, 4) ~= memory.pack("u32", 0) then return false end
        local clean = true
        for _, item in ipairs(state.sites) do
            local present = read(state, item.address, #item.patch)
            if present == item.patch then
                memory.write(item.address, item.original)
                if not matches(state, item.address, item.original) or not flush(state, item.address, #item.original) then clean = false end
            elseif present ~= item.original then
                -- A different patch belongs to another module. Never overwrite it.
                clean = false
            end
        end
        state.restored = clean
        return clean
    end

    function api.arm(request, prefix, options)
        if installed then return false, "Startup bypass already had its one session lease." end
        if not valid_request(request, prefix) then return false, "Startup bypass needs a claimed FL27 career launch." end
        if options ~= nil and (type(options) ~= "table" or (options.skipTitle ~= nil and type(options.skipTitle) ~= "boolean")) then
            return false, "Invalid native startup options."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Startup bypass needs 64-bit Windows Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *name, unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long long GetTickCount64(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
        ]]
        local kernel = ffi.load("kernel32")
        local module, path = kernel.GetModuleHandleW(nil), ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[128]"), count = ffi.new("size_t[1]"), request_id = request.id, sites = {},
            skip_title = options ~= nil and options.skipTitle == true }
        if not state.base or not exact_executable(state, filename) then
            return false, "Startup bypass signatures do not match the supported FL27 build."
        end
        local allocation = memory.allocate_codecave(reservation)
        local cave, tick = allocation and pointer(allocation), pointer(kernel.GetTickCount64)
        if not cave or not tick then return false, "Could not allocate the startup bypass." end
        local started = tonumber(kernel.GetTickCount64())
        local stub = make_stub(state.base, cave, tick, started)
        state.data = cave + data_offset
        memory.write(cave, stub)
        if not matches(state, cave, stub) or not flush(state, cave, #stub) then
            return false, "Could not verify the startup bypass."
        end
        local patches = { { constructor_site, constructor_hex, cave }, { update_site, update_hex, cave + 512 } }
        if state.skip_title then patches[#patches + 1] = { title_site, title_hex, cave + 1024 } end
        for _, item in ipairs(patches) do
            local original = bytes(item[2])
            state.sites[#state.sites + 1] = { address = state.base + item[1], original = original,
                patch = jump(item[3]) .. string.rep("\x90", #original - 14) }
        end
        -- Enable only after both complete patches have been read back. Keep the
        -- cave allocated until process exit even after restoring the two sites.
        installed = state
        for _, item in ipairs(state.sites) do
            if read(state, item.address, #item.original) ~= item.original then
                restore_owned(state)
                return false, "Startup code changed before both hooks could be installed."
            end
            memory.write(item.address, item.patch)
            if not matches(state, item.address, item.patch) or not flush(state, item.address, #item.patch) then
                restore_owned(state)
                return false, "Could not install both startup hooks."
            end
        end
        local enabled = state.skip_title and 3 or 1
        memory.write(state.data, memory.pack("u32", enabled))
        if read(state, state.data, 4) ~= memory.pack("u32", enabled) then
            restore_owned(state)
            return false, "Could not activate the startup bypass."
        end
        return true
    end

    function api.status()
        if not installed then return { armed = false, constructorSkips = 0, updateSkips = 0, titleModeTransitions = 0 } end
        local raw = read(installed, installed.data, 64)
        if not raw then return { armed = false, unavailable = true } end
        local deadline = number(raw, "u64", 24, 8)
        if number(raw, "u32", 0, 4) ~= 0 and tonumber(installed.kernel.GetTickCount64()) > deadline then
            restore_owned(installed)
            raw = read(installed, installed.data, 64) or raw
        end
        return { armed = number(raw, "u32", 0, 4) ~= 0, constructorSkips = number(raw, "u32", 4, 4),
            updateSkips = number(raw, "u32", 8, 4), startTickMs = number(raw, "u64", 16, 8),
            constructorTickMs = number(raw, "u64", 40, 8), updateTickMs = number(raw, "u64", 48, 8),
            titleModeTransitions = number(raw, "u32", 12, 4), titleModeTickMs = number(raw, "u64", 56, 8),
            restored = installed.restored == true, requestId = installed.request_id }
    end

    function api.disarm()
        return not installed or restore_owned(installed)
    end

    return api
end)()
