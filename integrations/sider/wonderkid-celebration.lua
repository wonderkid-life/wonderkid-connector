-- FL26 26.2.0.3 derives commentary from Player.bin's physical player ID.
-- Commentary and Celebration 2 therefore share the final native row-load hook;
-- neither field can be safely assigned by editing an unrelated Player.bin word.
local wonderkid_celebration = (function()
    local motion = {}
    local installed
    local site = 0x14f4582
    local normalize = 0x14f79d0
    local original_hex = "@WK_LOCAL_27dea2b5f9f43bac8f2128fd92cce5cf55d01013c39433fb13105cbd17c4ce86_SPACE@"
    local signatures = {
        { site, original_hex },
        { 0x14f4554, "@WK_LOCAL_c1a91e8be339e1f29b3a30a76ed6a4a7612284ecaec4dbd11b5103afa065646f_SPACE@" },
        { 0x14f8462, "4c 89 4a 2c 8b d0 c1 ea 12" }, -- stores the loaded Player.bin ID at row + 0x30
        { 0x14f846b, "@WK_LOCAL_e7d4c3f8a986e8a7fdff1c3049081886edb69d53cd8d5346636f450cad996f3f_SPACE@" }, -- commentary at row + 0x34
        { normalize, "@WK_LOCAL_7e06598c2d182601e98f79c6415765d2b5c9b5a20fe3a77649b2444738e3ef1c_SPACE@" },
        { 0x14f7d10, "@WK_LOCAL_9ccff532a2b67d7d44a121d9d125fc278e77b6845855292acc204f2620a4d83e_SPACE@" },
        { 0x1f10bd0, "@WK_LOCAL_cd78096b46d2eac318b672da54882f768b4bcb6afb42395d58bbb9ae12766108_SPACE@" },
    }

    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end

    local function integer(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= maximum and value == math.floor(value)
    end

    local function pointer(value)
        local number = tonumber(ffi.cast("uintptr_t", value))
        return integer(number, 0x10000, 0x7fffffffffff) and number or nil
    end

    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or length > 128 then return nil end
        state.read_count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address),
            state.read_buffer, length, state.read_count) == 0 or tonumber(state.read_count[0]) ~= length then
            return nil
        end
        return ffi.string(state.read_buffer, length)
    end

    local function value(raw, format, start, length)
        return tonumber(memory.unpack(format, raw:sub(start + 1, start + length)))
    end

    local function exact_executable(state, filename)
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(state, state.base + rva, size)
        end) then return false end
        for _, signature in ipairs(signatures) do
            local expected = bytes(signature[2])
            if read(state, state.base + signature[1], #expected) ~= expected then return false end
        end
        return true
    end

    local function valid_request(request)
        if type(request) ~= "table" then return false end
        local has_motion = request.celebration_2 ~= nil
        if has_motion and (not integer(request.player_id, 1, 0x3ffff)
            or not integer(request.celebration_2, 0, 162)) then return false end
        local players = request.commentary_players
        if players ~= nil then
            if type(players) ~= "table" or #players < 46 or #players > 128
                or not integer(request.player_id, 1, 0x3ffff) then return false end
            local ids, count = {}, 0
            for index, player in pairs(players) do
                if not integer(index, 1, #players) or type(player) ~= "table"
                    or not integer(player.player_id, 1, 0x3ffff) or ids[player.player_id]
                    or not (player.callname_id == 0xffffffff or integer(player.callname_id, 1, 0x3fffffff)) then
                    return false
                end
                ids[player.player_id], count = true, count + 1
            end
            if count ~= #players or not ids[request.player_id] then return false end
        end
        return has_motion or players ~= nil
    end

    local function make_stub(base, cave, request)
        -- Replay the stock normalization call using its existing Win64 shadow
        -- space. RDI is the current 380-byte player row and remains nonvolatile.
        local code = bytes("48 8b d7 48 8b cd 48 b8") .. memory.pack("u64", base + normalize) .. bytes("ff d0")
        local data = cave + 256
        local labels, fixups = {}, {}
        local function emit(value) code = code .. value end
        local function label(name) labels[name] = #code end
        local function branch(hex, target)
            emit(bytes(hex))
            fixups[#fixups + 1] = { offset = #code, target = target }
            emit(memory.pack("u32", 0))
        end
        -- The immutable lookup table is bounded to both prepared rosters.
        -- Only volatile registers are used; the stock loop owns ESI/RDI.
        code = code .. bytes("49 bb") .. memory.pack("u64", data)
        emit(bytes("41 83 3b 01"))
        branch("0f 85", "iteration")
        if request.celebration_2 ~= nil then
            emit(bytes("81 7f 30") .. memory.pack("u32", request.player_id))
            branch("0f 85", "commentary")
            emit(bytes("8b 87 48 01 00 00 25 ff ff 0f f0 0d")
                .. memory.pack("u32", request.celebration_2 * 0x100000)
                .. bytes("89 87 48 01 00 00 f0 41 ff 43 04"))
        end
        label("commentary")
        if request.commentary_players then
            emit(bytes("8b 47 30 41 ba") .. memory.pack("u32", #request.commentary_players)
                .. bytes("4d 8d 5b 20"))
            label("lookup")
            emit(bytes("41 3b 03"))
            branch("0f 84", "found")
            emit(bytes("49 83 c3 08 41 ff ca"))
            branch("0f 85", "lookup")
            branch("e9", "iteration")
            label("found")
            emit(bytes("41 8b 43 04 89 47 34 49 bb") .. memory.pack("u64", data)
                .. bytes("f0 41 ff 43 08"))
            -- Observe the actual controlled row after writing its requested
            -- callname; total roster loads alone cannot prove this player.
            emit(bytes("81 7f 30") .. memory.pack("u32", request.player_id))
            branch("0f 85", "iteration")
            emit(bytes("39 47 34"))
            branch("0f 85", "iteration")
            emit(bytes("41 89 43 14 8b 47 30 41 89 43 18 f0 41 ff 43 10"))
        end
        label("iteration")
        -- Replay the stock iteration. The jump changes neither flags nor registers.
        code = code .. bytes("ff c6 48 81 c7 7c 01 00 00 ff 25 00 00 00 00")
            .. memory.pack("u64", base + site + #bytes(original_hex))
        labels.code_end, labels.data = #code, 256
        for _, fixup in ipairs(fixups) do
            local distance = labels[fixup.target] - fixup.offset - 4
            code = code:sub(1, fixup.offset) .. memory.pack("u32", distance % 0x100000000)
                .. code:sub(fixup.offset + 5)
        end
        assert(#code <= 256, "Native player-edit trampoline exceeds its code area.")
        code = code .. string.rep("\x90", 256 - #code) .. string.rep("\0", 32)
        for _, player in ipairs(request.commentary_players or {}) do
            code = code .. memory.pack("u32", player.player_id) .. memory.pack("u32", player.callname_id)
        end
        return code, labels
    end

    local function matches(state, address, expected)
        for offset = 0, #expected - 1, 128 do
            local chunk = expected:sub(offset + 1, offset + 128)
            if read(state, address + offset, #chunk) ~= chunk then return false end
        end
        return true
    end

    local function allocate_stub(base, request)
        -- Derive the reservation from the generated layout. Adding diagnostic
        -- fields must not leave a stale fixed-size allocation behind.
        local template = make_stub(base, 0, request)
        local reserved = #template
        local allocation = memory.allocate_codecave(reserved)
        local cave = allocation and pointer(allocation)
        if not cave then return nil, nil, "Could not allocate the native player-edit trampoline." end
        local stub = make_stub(base, cave, request)
        if #stub > reserved then return nil, nil, "The native player-edit trampoline exceeds its reservation." end
        memory.write(cave, stub)
        return cave, stub
    end

    function motion.arm(request)
        if installed then return false, "Native player edits were already installed this session." end
        if not valid_request(request) then
            return false, "The native commentary or Celebration 2 request is invalid."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Native player edits need the Windows Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *filename, unsigned long size);
            void *GetCurrentProcess(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
        ]]
        local kernel = ffi.load("kernel32")
        local module = kernel.GetModuleHandleW(nil)
        local path = ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = {
            base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            read_buffer = ffi.new("uint8_t[128]"), read_count = ffi.new("size_t[1]"),
        }
        if not state.base or not exact_executable(state, filename) then
            return false, "Native player edits are unavailable for this Football Life executable."
        end
        local cave, stub, allocation_error = allocate_stub(state.base, request)
        if not cave then return false, allocation_error end
        if not matches(state, cave, stub)
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the native player-edit trampoline."
        end
        local target = state.base + site
        local original = bytes(original_hex)
        local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", cave) .. string.rep("\x90", #original - 14)
        if read(state, target, #original) ~= original then
            return false, "The native player loader changed before player edits could be installed."
        end
        local address = ffi.cast("const void *", target)
        memory.write(target, patch)
        if read(state, target, #patch) ~= patch or kernel.FlushInstructionCache(state.process, address, #patch) == 0 then
            memory.write(target, original)
            kernel.FlushInstructionCache(state.process, address, #original)
            return false, "Could not install the native player-edit trampoline."
        end
        state.data = cave + 256
        state.has_motion = request.celebration_2 ~= nil
        state.has_commentary = request.commentary_players ~= nil
        installed = state
        memory.write(state.data, memory.pack("u32", 1))
        if read(state, state.data, 4) ~= memory.pack("u32", 1) then
            memory.write(state.data, memory.pack("u32", 0))
            return false, "Could not enable native player edits."
        end
        return true
    end

    function motion.status()
        if not installed then return "inactive", 0 end
        local data = read(installed, installed.data, 12)
        if not data then return "unavailable", 0 end
        local count = value(data, "u32", installed.has_motion and 4 or 8, 4)
        if value(data, "u32", 0, 4) == 0 then return "inactive", count end
        return count > 0 and "applied" or "armed", count
    end

    function motion.commentary_status()
        if not installed or not installed.has_commentary then return "inactive", 0 end
        local data = read(installed, installed.data, 12)
        if not data then return "unavailable", 0 end
        local count = value(data, "u32", 8, 4)
        if value(data, "u32", 0, 4) == 0 then return "inactive", count end
        return count > 0 and "applied" or "armed", count
    end

    function motion.commentary_readback()
        if not installed or not installed.has_commentary then return {} end
        local data = read(installed, installed.data, 28)
        if not data then return {} end
        local count = value(data, "u32", 16, 4)
        return { controlledAppliedLoads = count,
            controlledPlayerId = count > 0 and value(data, "u32", 24, 4) or nil,
            controlledCallnameId = count > 0 and value(data, "u32", 20, 4) or nil }
    end

    function motion.disarm()
        -- Keep the installed branch stock-preserving until process exit. Its
        -- trampoline may already be on another game's thread stack.
        if installed then memory.write(installed.data, memory.pack("u32", 0)) end
    end

    return motion
end)()
