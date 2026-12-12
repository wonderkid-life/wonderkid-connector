-- One-use native MENU/PROCESS discriminator for request-owned replacements.
-- The shared stock creator reloads the original factory registry's menu flag
-- after CALL [factory]. A constructed process must follow its process branch.
-- Registry entries and parsed/cached flow assets are never changed.
local wonderkid_direct_dispatch = (function()
    local api, installed = {}, nil
    local site, original_hex = 0xa95522, "@WK_LOCAL_cd2af0c73ce3cd74a7e8d7e8aa9824191ad3c630d6292307890783466aa8f112_HEX@"
    local data_offset, cancel_offset, reservation = 3072, 2816, 3168
    local routes = {
        { name = "side", entry = 0x34a6968, factory = 0xabf570, vtable = 0x28c48c8,
            target = "Exhibition/ExhibiUgcCheck", witness = 32, start = 16, deadline = 24,
            pending = 116, thread = 84, ack = 124, cancel = 92,
            checks = { { 4, 1 }, { 8, 1 }, { 12, 0 }, { 88, 1 }, { 112, 1 }, { 120, 1 } } },
        { name = "teams", entry = 0x34a6788, factory = 0xaeb3f0, vtable = 0x28c62a8,
            target = "Exhibition/ExhibiChangeCompeDesignKind", witness = 80, start = 32, deadline = 40,
            pending = 100, thread = 68, ack = 108, cancel = 104,
            checks = { { 4, 1 }, { 8, 1 }, { 12, 1 }, { 64, 0 }, { 88, 1 }, { 96, 1 } } },
    }
    local function bytes(hex)
        return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(value, low, high)
        return type(value) == "number" and value >= low and value <= high and value == math.floor(value)
    end
    local function pointer(value)
        local address = tonumber(ffi.cast("uintptr_t", value))
        return integer(address, 0x10000, 0x7fffffffffff) and address or nil
    end
    local function valid(request, prefix, stage)
        return type(request) == "table" and request.native_build == "fl27-27.0.0.0"
            and type(request.id) == "string" and #request.id == 32 and request.id:match("^[0-9a-f]+$") ~= nil
            and integer(request.home_id, 1, 0x3ffff) and integer(request.away_id, 1, 0x3ffff)
            and request.home_id ~= request.away_id and (request.player_side == "home" or request.player_side == "away")
            and type(prefix) == "string" and prefix:match("^Z[A-Z][A-Z][A-Z]$") ~= nil
            and (stage == "top-side" or stage == "all")
    end
    local function jump(at) return bytes("ff2500000000") .. memory.pack("u64", at) end

    local function make_stub(base, cave, side_data, teams_data, started)
        local data, code, labels, fixups = cave + data_offset, "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function q(value) code = code .. memory.pack("u64", value) end
        local function label(name) labels[name] = #code end
        local function branch(op, target)
            emit(op); fixups[#fixups + 1] = { at = #code, target = target }
            code = code .. memory.pack("u32", 0)
        end
        -- Leaf shim: no new stack frame or CALL. Both stock continuations
        -- overwrite these volatile scratch registers before using them.
        -- Preserve returned RAX, original R15 and all other nonvolatiles.
        emit("488bf8450fb67718")
        emit("49bb"); q(data)
        for index, route in ipairs(routes) do
            emit("48b9"); q(base + route.entry)
            emit("493bcf"); branch("0f84", route.name)
        end
        branch("e9", "stock")
        for index, route in ipairs(routes) do
            label(route.name)
            emit("4d8b53"); code = code .. string.char(40 + index * 8)
            emit("4d85d2"); branch("0f84", "stock")
            -- The in-flight marker precedes every reentrant native call. It
            -- remains owned through late, canceled and allocation-null returns.
            emit("41837a"); code = code .. string.char(route.pending, 1); branch("0f85", route.name .. "_published")
            emit("658b0c2548000000413b4a"); code = code .. string.char(route.thread)
            branch("0f85", route.name .. "_published")
            emit("41c742"); code = code .. string.char(route.pending); emit("00000000")
            emit("41c70200000000f041ff42"); code = code .. string.char(route.ack)
            if index == 2 then emit("41c7424800000000") end
            emit("4885c0"); branch("0f84", "rejected")
            branch("e9", route.name .. "_classify")
            label(route.name .. "_published")
            emit("4885c0"); branch("0f84", "stock")
            emit("493b4238"); branch("0f85", "stock")
            label(route.name .. "_classify")
            -- ABI safety is independent of acceptance. A known request-owned
            -- process never enters BaseMenu configuration, even if its proof
            -- is late/missing/canceled. Such returns are rejected, not passed.
            emit("48b9"); q(base + route.vtable)
            emit("483908"); branch("0f85", "rejected")
            emit("4531f6")
            emit("658b0c2548000000413b4a"); code = code .. string.char(route.thread)
            branch("0f85", "rejected")
            emit("410fba23"); code = code .. string.char(index - 1); branch("0f83", "rejected")
            emit("493b4238"); branch("0f85", "rejected")
            emit("41837a"); code = code .. string.char(route.cancel, 0); branch("0f85", "rejected")
            for _, check in ipairs(route.checks) do
                emit("41837a"); code = code .. string.char(check[1], check[2]); branch("0f85", "rejected")
            end
            if index == 2 then emit("41837b0401"); branch("0f85", "rejected") end
            emit("48837818"); code = code .. string.char(#route.target); branch("0f85", "rejected")
            emit("48837820"); code = code .. string.char(#route.target); branch("0f82", "rejected")
            emit("4c8b40084d85c0"); branch("0f84", "rejected")
            for char = 1, #route.target do
                emit("418078"); code = code .. string.char(char - 1, route.target:byte(char)); branch("0f85", "rejected")
            end
            emit("418078"); code = code .. string.char(#route.target, 0); branch("0f85", "rejected")
            emit("498b52"); code = code .. string.char(route.witness)
            emit("493b5310"); branch("0f82", "rejected")
            emit("493b5318"); branch("0f87", "rejected")
            emit("493b52"); code = code .. string.char(route.start); branch("0f82", "rejected")
            emit("493b52"); code = code .. string.char(route.deadline); branch("0f87", "rejected")
            emit("f0410fba33"); code = code .. string.char(index - 1); branch("0f83", "rejected")
            emit("f041ff43"); code = code .. string.char(index * 4)
            emit("498953"); code = code .. string.char(24 + index * 8)
            branch("e9", "stock")
        end
        label("rejected"); emit("f041ff430c")
        label("stock"); emit("4885c0"); branch("0f84", "null_return")
        labels.success_jump = #code; code = code .. jump(base + 0xa95626)
        label("null_return"); labels.null_jump = #code; code = code .. jump(base + 0xa95533)
        for _, fixup in ipairs(fixups) do
            code = code:sub(1, fixup.at) .. memory.pack("u32", (labels[fixup.target] - fixup.at - 4) % 0x100000000)
                .. code:sub(fixup.at + 5)
        end
        labels.code_end = #code
        assert(#code <= cancel_offset, "Direct dispatch exceeds its reservation")
        local record = string.rep("\0", 16) .. memory.pack("u64", started) .. memory.pack("u64", started + 90000)
            .. string.rep("\0", 16) .. memory.pack("u64", side_data) .. memory.pack("u64", teams_data or 0)
            .. string.rep("\0", 32)
        local cancel = bytes("b80100000031d2f00fb111c3")
        return code .. string.rep("\x90", cancel_offset - #code) .. cancel
            .. string.rep("\x90", data_offset - cancel_offset - #cancel) .. record, labels
    end
    local function read(state, address, size)
        if not integer(address, 0x10000, 0x7fffffffffff - size) or not integer(size, 1, 128) then return nil end
        state.count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address), state.buffer, size, state.count) == 0
            or tonumber(state.count[0]) ~= size then return nil end
        return ffi.string(state.buffer, size)
    end
    local function matches(state, address, expected)
        for offset = 0, #expected - 1, 128 do
            local part = expected:sub(offset + 1, offset + 128)
            if read(state, address + offset, #part) ~= part then return false end
        end
        return true
    end
    local function flush(state, address, size)
        return state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", address), size) ~= 0
    end
    local function restore(state)
        state.restore_requested = true
        memory.write(state.data, memory.pack("u32", 0))
        local pending = false
        for index, binding in ipairs(state.bindings) do
            local route = routes[index]
            memory.write(binding + route.cancel, memory.pack("u32", 1))
            local previous = tonumber(state.cancel(ffi.cast("void *", binding)))
            local raw = read(state, binding + route.pending, 4)
            if previous == 2 or not raw or raw == memory.pack("u32", 1) then pending = true end
        end
        if pending then state.deferred = true; state.restored = false; return false end
        state.deferred = false
        local current = read(state, state.address, #state.patch)
        if current == state.patch then
            memory.write(state.address, state.original)
            state.restored = matches(state, state.address, state.original) and flush(state, state.address, #state.original)
        else state.restored = current == state.original end
        return state.restored and read(state, state.data, 4) == memory.pack("u32", 0)
    end
    function api.arm(request, prefix, stage)
        if installed or not valid(request, prefix, stage) then return false, "Direct dispatch needs one claimed FL27 launch." end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit") or not wonderkid_game_profile
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Direct dispatch requires Sider native extensions."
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
        local state = { kernel = kernel, base = pointer(module), process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[128]"), count = ffi.new("size_t[1]"), requestId = request.id }
        if not state.base then return false, "Direct dispatch executable unavailable." end
        local profile = wonderkid_game_profile.identify(filename, function(rva, size) return read(state, state.base + rva, size) end)
        if not profile or profile.id ~= "fl27" or profile.checksum ~= 0x1b5af980 then return false, "Direct dispatch executable mismatch." end
        state.address, state.original = state.base + site, bytes(original_hex)
        if read(state, state.address, #state.original) ~= state.original then return false, "Direct dispatch caller signature mismatch." end
        local bindings = {}
        for index, helper in ipairs({ wonderkid_direct_side, stage == "all" and wonderkid_direct_teams or false }) do
            if helper ~= false then
                local binding = type(helper) == "table" and type(helper.dispatch_binding) == "function" and helper.dispatch_binding(request.id)
                if type(binding) ~= "table" or binding.requestId ~= request.id or binding.nativeBuild ~= request.native_build
                    or binding.base ~= state.base or not integer(binding.data, 0x10000, 0x7fffffffff00) then
                    return false, "Direct dispatch constructor binding unavailable."
                end
                local route = routes[index]
                local entry = read(state, state.base + route.entry, 25)
                if not entry or tonumber(memory.unpack("u64", entry:sub(1, 8))) ~= state.base + route.factory
                    or entry:byte(25) ~= 1 then return false, "Direct dispatch source registry mismatch." end
                bindings[index] = binding.data
            end
        end
        if not bindings[1] or stage == "all" and not bindings[2] then return false, "Direct dispatch required binding missing." end
        local allocation = memory.allocate_codecave(reservation)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Direct dispatch allocation unavailable." end
        local stub = make_stub(state.base, cave, bindings[1], bindings[2], tonumber(kernel.GetTickCount64()))
        memory.write(cave, stub)
        if not matches(state, cave, stub) or not flush(state, cave, #stub) then return false, "Direct dispatch verification failed." end
        state.data, state.patch = cave + data_offset, jump(cave) .. string.rep("\x90", #state.original - 14)
        state.bindings, state.cancel = bindings, ffi.cast("unsigned long (*)(void *)", cave + cancel_offset)
        if read(state, state.address, #state.original) ~= state.original then return false, "Direct dispatch caller changed." end
        installed = state
        memory.write(state.address, state.patch)
        if not matches(state, state.address, state.patch) or not flush(state, state.address, #state.patch) then
            restore(state); return false, "Direct dispatch installation failed."
        end
        local active = memory.pack("u32", stage == "all" and 3 or 1)
        memory.write(state.data, active)
        if read(state, state.data, 4) ~= active then restore(state); return false, "Direct dispatch lease failed." end
        return true
    end
    function api.status()
        if not installed then return { armed = false, sideDispatches = 0, teamDispatches = 0, rejected = 0 } end
        if installed.restore_requested and not installed.restored then restore(installed) end
        local raw = read(installed, installed.data, 64)
        if not raw then return { armed = false, unavailable = true, requestId = installed.requestId } end
        local function n(at, kind, size) return tonumber(memory.unpack(kind or "u32", raw:sub(at + 1, at + (size or 4)))) end
        if n(0) ~= 0 and tonumber(installed.kernel.GetTickCount64()) > n(24, "u64", 8) then restore(installed) end
        return { requestId = installed.requestId, armed = n(0) ~= 0 and not installed.restored,
            sideDispatches = n(4), teamDispatches = n(8), rejected = n(12), startTickMs = n(16, "u64", 8),
            deadlineTickMs = n(24, "u64", 8), sideDispatchTickMs = n(32, "u64", 8), teamDispatchTickMs = n(40, "u64", 8),
            restored = installed.restored == true, restorationDeferred = installed.deferred == true }
    end
    function api.disarm() return not installed or restore(installed) end
    return api
end)()
