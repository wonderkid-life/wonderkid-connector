-- FL26 26.2.0.3 initializes native Team + 0x4e to 0xffff (Default).
-- Its raw Team.bin loader leaves this EDIT-only field at that default. At the
-- end of each native row load, apply a spoken name to just the two career teams.
-- Native Edit UI: 0xffff = Default, 0xfffe = Off; runtime rows are 0x690 bytes.
local wonderkid_team_commentary = (function()
    local commentary = {}
    local installed
    local site = 0x14f692b
    local original_hex = "8b 4d e0 ff c1 89 4d e0 49 81 c7 90 06 00 00"
    local signatures = {
        { site, original_hex },
        { 0x14f5a61, 40, "e64617b8d0e32ddafbc31f55db08594ec3a9f9b5a464e987b2c542c2b9c062e0" },
        { 0x14f5ab6, 26, "74f068d908b4edd45f93506cbb573ab6a5deb8aa63f0a71bb3397e224740b7c6" },
        { 0x14c5a7b, "bd ff ff 00 00" }, -- native default callname
        { 0x14c5d47, "66 89 6b 4e" }, -- native team commentary field
        { 0xc3e2bb, "ba fe ff 00 00 41 b8 29 00 00 00" }, -- Edit UI's Off choice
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
            local length, expected, matches = wonderkid_game_profile.comparison_for(signature, bytes)
            if not matches(read(state, state.base + signature[1], length), length, expected) then return false end
        end
        return true
    end

    local function valid_request(request)
        return type(request) == "table"
            and integer(request.home_id, 1, 0x3ffff)
            and integer(request.away_id, 1, 0x3ffff)
            and request.home_id ~= request.away_id
            and integer(request.home_callname, 0, 0xfffe)
            and integer(request.away_callname, 0, 0xfffe)
    end

    local function make_stub(base, cave, request)
        -- Save every register/flag used here before replaying the original
        -- instructions. [RBP] owns the current native team row; its first dword
        -- contains the physical team ID in bits 14..31.
        local code = bytes("9c 50 51 41 53 49 bb") .. memory.pack("u64", cave + 256)
        local labels, fixups = {}, {}
        local function emit(value) code = code .. value end
        local function label(name) labels[name] = #code end
        local function branch(hex, target)
            emit(bytes(hex))
            fixups[#fixups + 1] = { offset = #code, target = target }
            emit(memory.pack("u32", 0))
        end
        emit(bytes("41 83 3b 01"))
        branch("0f 85", "iteration")
        emit(bytes("48 8b 45 00 8b 08 83 f9 ff"))
        branch("0f 84", "iteration")
        emit(bytes("c1 e9 0e 81 f9") .. memory.pack("u32", request.home_id))
        branch("0f 85", "away")
        emit(bytes("66 c7 40 4e") .. memory.pack("u16", request.home_callname)
            .. bytes("f0 41 ff 43 04 f0 41 83 4b 08 01"))
        branch("e9", "iteration")
        label("away")
        emit(bytes("81 f9") .. memory.pack("u32", request.away_id))
        branch("0f 85", "iteration")
        emit(bytes("66 c7 40 4e") .. memory.pack("u16", request.away_callname)
            .. bytes("f0 41 ff 43 04 f0 41 83 4b 08 02"))
        label("iteration")
        emit(bytes("41 5b 59 58 9d") .. bytes(original_hex)
            .. bytes("ff 25 00 00 00 00") .. memory.pack("u64", base + site + #bytes(original_hex)))
        labels.code_end, labels.data = #code, 256
        for _, fixup in ipairs(fixups) do
            local distance = labels[fixup.target] - fixup.offset - 4
            code = code:sub(1, fixup.offset) .. memory.pack("u32", distance % 0x100000000)
                .. code:sub(fixup.offset + 5)
        end
        assert(#code <= 256, "Native team commentary trampoline exceeds its code area.")
        return code .. string.rep("\x90", 256 - #code) .. string.rep("\0", 16), labels
    end

    local function matches(state, address, expected)
        for offset = 0, #expected - 1, 128 do
            local chunk = expected:sub(offset + 1, offset + 128)
            if read(state, address + offset, #chunk) ~= chunk then return false end
        end
        return true
    end

    function commentary.arm(request)
        if installed then return false, "Native team commentary was already installed this session." end
        if not valid_request(request) then
            return false, "The native team commentary request is invalid."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Native team commentary needs the Windows Sider LuaJIT extensions."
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
            return false, "Native team commentary is unavailable for this Football Life executable."
        end
        local allocation = memory.allocate_codecave(272)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Could not allocate the native team-commentary trampoline." end
        local stub = make_stub(state.base, cave, request)
        memory.write(cave, stub)
        if not matches(state, cave, stub)
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the native team-commentary trampoline."
        end
        local target = state.base + site
        local original = bytes(original_hex)
        local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", cave) .. string.rep("\x90", #original - 14)
        if read(state, target, #original) ~= original then
            return false, "The native team loader changed before team commentary could be installed."
        end
        local address = ffi.cast("const void *", target)
        memory.write(target, patch)
        if read(state, target, #patch) ~= patch or kernel.FlushInstructionCache(state.process, address, #patch) == 0 then
            memory.write(target, original)
            kernel.FlushInstructionCache(state.process, address, #original)
            return false, "Could not install the native team-commentary trampoline."
        end
        state.data = cave + 256
        installed = state
        memory.write(state.data, memory.pack("u32", 1))
        if read(state, state.data, 4) ~= memory.pack("u32", 1) then
            memory.write(state.data, memory.pack("u32", 0))
            return false, "Could not enable native team commentary."
        end
        return true
    end

    function commentary.status()
        if not installed then return "inactive", 0 end
        local data = read(installed, installed.data, 12)
        if not data then return "unavailable", 0 end
        local count = value(data, "u32", 4, 4)
        if value(data, "u32", 0, 4) == 0 then return "inactive", count end
        -- Both teams must have passed through the loader before claiming success.
        return value(data, "u32", 8, 4) == 3 and "applied" or "armed", count
    end

    function commentary.disarm()
        -- Keep the installed branch stock-preserving until process exit. Its
        -- trampoline may already be on another game's thread stack.
        if installed then memory.write(installed.data, memory.pack("u32", 0)) end
    end

    return commentary
end)()
