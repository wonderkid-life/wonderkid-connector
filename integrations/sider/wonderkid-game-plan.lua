-- Use the engine's inspection-only Game Plan policy for an owned career match.
-- This changes a UI permission predicate, not game mode, formations or coach AI.
local wonderkid_game_plan = (function()
    local api, installed = {}, nil
    local site, displaced = 0x8ea5f0, 17
    local signatures = {
        { site, 130, "0e286c9e44a0d8b8897e32d70285031513184bc085581edb20b5c42291a07dcd" },
        { 0x8df960, 16, "deef476da2c3fca73f69dc2942f4205bec89699e148d0cf16aeb7b3ad60cb4a2" },
        { 0x149a470, 8, "baa9b8c9e9cb1db35bdcec47ba6e25a52614942bf83bc5a5e01eca9b17c05de9" },
        { 0x149f650, 8, "d4eb5f49b3d0bb56f988f0958fc80bb7cc02583cb171fa12945849795331fd0e" },
        { 0x8e1af0, 8, "3ffe3aae7465d51e42ffc813f365efa643297a46b1e8297b0c194017d6c098be" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(n, lo, hi)
        return type(n) == "number" and n >= lo and n <= hi and n == math.floor(n)
    end
    local function pointer(p)
        local n = tonumber(ffi.cast("uintptr_t", p))
        return integer(n, 0x10000, 0x7fffffffffff) and n or nil
    end
    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or length < 1 or length > 4096 then return end
        state.count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address),
            state.buffer, length, state.count) == 0 or tonumber(state.count[0]) ~= length then return end
        return ffi.string(state.buffer, length)
    end
    local function make_stub(base, request)
        local code, labels, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(name) labels[name] = #code end
        local function relative(prefix, name, suffix)
            emit(prefix); local at = #code; code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = { at = at, finish = #code, name = name }
        end
        local function field(name, format, value) mark(name); code = code .. memory.pack(format, value) end
        relative("83 3d", "enabled", "01"); relative("0f 85", "stock")
        relative("4c 8b 15", "db_global"); emit("4d 8b 12 4d 85 d2"); relative("0f 84", "stock")
        emit("4d 8b 52 50 4d 85 d2"); relative("0f 84", "stock")
        for _, pair in ipairs({ { 0x35a98, request.home_id }, { 0x36128, request.away_id } }) do
            emit("41 8b 82"); code = code .. memory.pack("u32", pair[1])
            emit("c1 e8 0e 25 ff ff 01 00 3d"); code = code .. memory.pack("u32", pair[2])
            relative("0f 85", "stock")
        end
        -- The UI owns a separate prepared Plan object. Matching only the
        -- database could otherwise apply the policy to another inspected team.
        relative("4c 8b 1d", "plan_global"); emit("4d 8b 1b 4d 85 db"); relative("0f 84", "stock")
        for _, pair in ipairs({ { 0x1108, request.home_id }, { 0x110c, request.away_id } }) do
            emit("41 8b 83"); code = code .. memory.pack("u32", pair[1])
            emit("c1 e8 0e 25 ff ff 01 00 3d"); code = code .. memory.pack("u32", pair[2])
            relative("0f 85", "stock")
        end
        relative("ff 05", "calls")
        emit("b8 01 00 00 00 c3")
        mark("stock")
        -- Relocate the complete displaced instructions. The stock function
        -- resumes with its own original stack and AL, including online paths.
        emit("48 83 ec 28"); relative("ff 15", "mode_getter")
        emit("48 8b c8"); relative("ff 15", "online_predicate")
        relative("ff 25", "resume")
        mark("code_end")
        code = code .. string.rep("\0", (8 - #code % 8) % 8)
        field("db_global", "u64", base + 0x3705e10)
        field("plan_global", "u64", base + 0x36f38a0)
        field("mode_getter", "u64", base + 0x149a470)
        field("online_predicate", "u64", base + 0x149f650)
        field("resume", "u64", base + site + displaced)
        field("enabled", "u32", 0)
        field("calls", "u32", 0)
        for _, fixup in ipairs(fixups) do
            local offset = assert(labels[fixup.name]) - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", offset) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end
    function api.arm(request)
        if installed then return false, "Game Plan policy was already installed." end
        if type(request) ~= "table" or not integer(request.home_id, 1, 0x1fffe)
            or not integer(request.away_id, 1, 0x1fffe) or request.home_id == request.away_id then
            return false, "Invalid Game Plan match identity."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.write then
            return false, "Game Plan policy needs Windows Sider LuaJIT."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *filename, unsigned long size);
            void *GetCurrentProcess(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
        ]]
        local kernel = ffi.load("kernel32")
        local module, path = kernel.GetModuleHandleW(nil), ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[4096]"), count = ffi.new("size_t[1]") }
        if not state.base or not wonderkid_game_profile or not wonderkid_game_profile.identify(filename,
            function(rva, size) return read(state, state.base + rva, size) end) then
            return false, "Unsupported Game Plan executable."
        end
        for _, signature in ipairs(signatures) do
            local size, expected, matches = wonderkid_game_profile.comparison_for(signature, bytes)
            if not matches(read(state, state.base + signature[1], size), size, expected) then
                return false, "Game Plan policy signature mismatch."
            end
        end
        local target = state.base + site
        local original = read(state, target, displaced)
        if not original then return false, "Cannot read Game Plan policy entry." end
        local stub, labels = make_stub(state.base, request)
        local allocation = memory.allocate_codecave(#stub)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Cannot allocate Game Plan policy." end
        memory.write(cave, stub)
        if read(state, cave, #stub) ~= stub
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Cannot verify Game Plan policy."
        end
        local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", cave) .. string.rep("\x90", displaced - 14)
        if read(state, target, displaced) ~= original then return false, "Game Plan entry changed." end
        memory.write(target, patch)
        if read(state, target, displaced) ~= patch
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", target), displaced) == 0 then
            memory.write(target, original)
            kernel.FlushInstructionCache(state.process, ffi.cast("const void *", target), displaced)
            return false, "Cannot install Game Plan policy."
        end
        state.cave, state.labels = cave, labels
        installed = state
        -- Pre-match inspection is covered too. The native match and Plan
        -- identities must both match before the permission result can change.
        memory.write(cave + labels.enabled, memory.pack("u32", 1))
        return read(state, cave + labels.enabled, 4) == memory.pack("u32", 1)
    end
    function api.disarm()
        if installed then memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 0)) end
    end
    function api.status()
        if not installed then return { state = "unavailable" } end
        local raw = read(installed, installed.cave + installed.labels.enabled, 8)
        if not raw then return { state = "unavailable" } end
        return { state = tonumber(memory.unpack("u32", raw:sub(1, 4))) == 1 and "armed" or "inactive",
            calls = tonumber(memory.unpack("u32", raw:sub(5, 8))) }
    end
    return api
end)()
