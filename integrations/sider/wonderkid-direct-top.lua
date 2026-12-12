-- FL27 cold-launch TopMenuNew replacement. The coordinator claims its launch
-- marker before arm(). TopMenu's process, ModeInit and Exhibition init remain
-- stock. No JSON, task-manager routing table or input state is changed.
local wonderkid_direct_top = (function()
    local api, installed = {}, nil
    local factory_site, factory_hex = 0xaaf4a0, "40574883ec3048c7442420feffffff"
    local complete_site, complete_hex = 0xaeffa4, "e8c7a49a0066c780250100000000"
    local construct_site, construct_hex = 0xaee9d3, "90488bc3488b5c2458488b742460"
    local data_offset, name_offset, text_offset, reservation = 2560, 2688, 2720, 2752
    local source_name, target_name = "TopMenu/TopMenuNew", "TopMenu/TopMenuModeInit"
    local signatures = {
        { 0xaaf4a0, "40574883ec3048c7442420feffffff" },
        { 0xaaf4e8, "440fb6c7488bd3488bc8e819ebffff" },
        { 0xaefaa0, "@WK_LOCAL_e16656e82bdd307f986228d84328b39b4b93206785d6e8addfc61e7f15ceb642_HEX@" },
        { 0xaefade, "@WK_LOCAL_1863084efbdd0abeafdb5bea8779fb19d0c375f586815cb0873095661cce5c27_HEX@" },
        { 0xaee964, "@WK_LOCAL_2bd5f8c726d2ba220df4e22caa79a5269ad6d80ebb4430468b5bfe7ab0d8ce38_HEX@" },
        { 0xaee9d3, "90488bc3488b5c2458488b742460" },
        { 0xaee9e1, "4883c4405fc3" },
        { 0xaefaf7, "@WK_LOCAL_dcf5c889c27f66cf74fff965deef42aba99bbb13680336d22738df7d70dff683_HEX@" },
        { 0xaeffa4, "e8c7a49a0066c780250100000000" },
        { 0xaeffb2, "@WK_LOCAL_d6268f294a103e2caa7d453a91c56e1a884e3da6dae63bf6f9e6bf9ab19d4839_HEX@" },
        { 0x149a470, "488b05c1a92602c3" },
        { 0x149a570, "33c083fa3d0f42c28981f0000000c3" },
        { 0x14b6a60, "488b05a9f32402c3" },
        { 0x14c5950, "83fa0773068991c8fc0300c3" },
        { 0x13126fa, "@WK_LOCAL_51addf5818abff9b356455c638709e378572415075ac3259bfedbfee70c7b882_HEX@" },
        { 0xab0610, "@WK_LOCAL_a83810db5c9f4ef39f0c0c8b84482754ffc3cc826998571511d8b89ddcebdd61_HEX@" },
        { 0x49e0c60, "83b9f0000000080f94d0c3" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(value, low, high)
        return type(value) == "number" and value >= low and value <= high and value == math.floor(value)
    end
    local function pointer(value)
        local at = tonumber(ffi.cast("uintptr_t", value))
        return integer(at, 0x10000, 0x7fffffffffff) and at or nil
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
    local function jump(to) return bytes("ff2500000000") .. memory.pack("u64", to) end
    local function builder()
        local code, labels, fixups = "", {}, {}
        local function emit(value) code = code .. value end
        local function mark(name) labels[name] = #code end
        local function branch(hex, target)
            emit(bytes(hex)); fixups[#fixups + 1] = { offset = #code, target = target }
            emit(memory.pack("u32", 0))
        end
        local function address(hex, value, name)
            emit(bytes(hex)); if name then mark(name) end; emit(memory.pack("u64", value))
        end
        local function finish(size)
            for _, fix in ipairs(fixups) do
                local delta = (labels[fix.target] - fix.offset - 4) % 0x100000000
                code = code:sub(1, fix.offset) .. memory.pack("u32", delta) .. code:sub(fix.offset + 5)
            end
            labels.code_end = #code
            assert(#code <= size, "Direct top hook exceeds its reserved area")
            return code .. string.rep("\x90", size - #code), labels
        end
        return emit, mark, branch, address, finish
    end
    local save, restore = bytes("9c5051524150415141524153"), bytes("415b415a415941585a59589d")
    -- RCX is an existing native MSVC string. The stock factory would dereference
    -- the same object. Accept only the full bounded expected name, including NUL.
    local function name_check(emit, branch, address, name, fallback)
        emit(bytes("48837910") .. string.char(#name)); branch("0f85", fallback)
        emit(bytes("4883791810")); branch("0f82", fallback)
        emit(bytes("48817918ff000000")); branch("0f87", fallback)
        emit(bytes("4c8b114d85d2")); branch("0f84", fallback)
        local text = name .. "\0"
        local offset = 0
        while #text - offset >= 8 do
            emit(bytes("48b8") .. text:sub(offset + 1, offset + 8))
            emit(offset == 0 and bytes("493902") or bytes("493942") .. string.char(offset))
            branch("0f85", fallback); offset = offset + 8
        end
        for index = offset, #text - 1 do
            emit(bytes("41807a") .. string.char(index) .. text:sub(index + 1, index + 1))
            branch("0f85", fallback)
        end
    end
    local function make_factory(base, cave, tick)
        local emit, mark, branch, address, finish = builder()
        local data = cave + data_offset
        local function data_pointer() address("49bb", data) end
        local function call(at, label)
            -- Entry RSP is 8 mod16; eight pushes retain that alignment.
            emit(bytes("4883ec28")); address("48b8", at, label); emit(bytes("ffd04883c428"))
        end
        emit(save); data_pointer()
        emit(bytes("41f70301000000")); branch("0f84", "stock")
        name_check(emit, branch, address, source_name, "stock")
        call(tick, "tick_address"); data_pointer()
        emit(bytes("493b4318")); branch("0f87", "expired")
        emit(bytes("4989c1")) -- R9 holds the clock across exact leaf getters/setters.
        call(base + 0x149a470, "manager_getter")
        emit(bytes("4885c0")); branch("0f84", "stock")
        emit(bytes("83b8f000000007")); branch("0f85", "stock")
        emit(bytes("80b83901000000")); branch("0f85", "stock")
        emit(bytes("4989c2")) -- manager -> R10
        call(base + 0x14b6a60, "database_getter")
        emit(bytes("4885c0")); branch("0f84", "stock")
        emit(bytes("488b40504885c0")); branch("0f84", "stock")
        emit(bytes("4989c0")) -- match database -> R8
        data_pointer(); emit(bytes("f0410fba3300")); branch("0f83", "stock")
        emit(bytes("f041ff43044d8953404d894b284d89436041c7434807000000"))
        emit(restore)
        address("48b9", cave + name_offset, "target_name")
        -- Tail-call the stock factory so allocation failures and C++ exception
        -- unwinding retain their original stack. No cave frame remains active.
        mark("mode_factory_jump"); emit(jump(base + 0xaefaa0))
        mark("expired"); emit(bytes("41c70300000000"))
        mark("stock"); emit(restore); emit(bytes(factory_hex))
        mark("stock_jump"); emit(jump(base + factory_site + #bytes(factory_hex)))
        return finish(1024)
    end
    local function make_construct(base, cave, tick)
        local emit, mark, branch, address, finish = builder()
        local data = cave + data_offset
        local function data_pointer() address("49bb", data) end
        local function call(at, label)
            emit(bytes("4883ec20")); address("48b8", at, label); emit(bytes("ffd04883c420"))
        end
        emit(save); data_pointer()
        emit(bytes("41f70302000000")); branch("0f84", "stock")
        emit(bytes("41837b0401")); branch("0f85", "stock")
        emit(bytes("41837b0800")); branch("0f85", "stock")
        -- RSI still holds the constructor's original char* name. Only our
        -- request-owned replacement string can claim this exact return.
        address("48b8", cave + text_offset, "source_token"); emit(bytes("483bf0")); branch("0f85", "stock")
        address("48b8", base + 0x2684bc8); emit(bytes("483903")); branch("0f85", "bad_return")
        emit(bytes("488d4b08"))
        name_check(emit, branch, address, target_name, "bad_return")
        call(tick, "tick_address")
        data_pointer(); emit(bytes("493b4318")); branch("0f87", "expired")
        emit(bytes("4989c1")); call(base + 0x149a470, "manager_getter")
        data_pointer(); emit(bytes("493b4340")); branch("0f85", "bad_return")
        emit(bytes("83b8f000000007")); branch("0f85", "bad_return")
        emit(bytes("80b83901000000")); branch("0f85", "bad_return")
        emit(bytes("4989c2")); call(base + 0x14b6a60, "database_getter")
        emit(bytes("4885c0")); branch("0f84", "bad_return")
        emit(bytes("488b4050")); data_pointer(); emit(bytes("493b4360")); branch("0f85", "bad_return")
        -- Apply the stock selection effects only after successful construction.
        -- Allocation failure/exception therefore leaves native mode and match
        -- context unchanged, as it did at the original factory boundary.
        emit(bytes("488bc833d2")); call(base + 0x14c5950, "database_reset")
        address("48b8", base + 0x36fb9c4, "selection_flag"); emit(bytes("c70001000000"))
        emit(bytes("4c89d1ba08000000")); call(base + 0x149a570, "mode_setter")
        data_pointer(); emit(bytes("49895b504d894b30f041ff4308")); branch("e9", "stock")
        mark("bad_return"); data_pointer(); emit(bytes("f041ff4370")); branch("e9", "stock")
        mark("expired"); emit(bytes("41c70300000000"))
        mark("stock"); emit(restore)
        emit(bytes(construct_hex))
        mark("resume_jump"); emit(jump(base + 0xaee9e1))
        return finish(1024)
    end
    local function make_complete(base, cave, tick)
        local emit, mark, branch, address, finish = builder()
        local data = cave + data_offset
        local function data_pointer() address("49bb", data) end
        local function call(at, label)
            -- This hook is inside the native function's aligned stack frame.
            emit(bytes("4883ec20")); address("48b8", at, label); emit(bytes("ffd04883c420"))
        end
        emit(save); data_pointer()
        emit(bytes("41f70302000000")); branch("0f84", "stock")
        emit(bytes("41837b0801")); branch("0f85", "stock")
        emit(bytes("49397b50")); branch("0f85", "stock")
        address("48b8", base + 0x2684bc8); emit(bytes("483907")); branch("0f85", "stock")
        -- Native event storage is inline here: exactly "exhibition", not the
        -- offline/online/random-selection modes sharing this task class.
        emit(bytes("4883bfa00000000a")); branch("0f85", "stock")
        emit(bytes("4883bfa80000000f")); branch("0f85", "stock")
        emit(bytes("48b8") .. "exhibiti" .. bytes("48398790000000")); branch("0f85", "stock")
        emit(bytes("6681bf980000006f6e")); branch("0f85", "stock")
        emit(bytes("80bf9a00000000")); branch("0f85", "stock")
        call(tick, "tick_address"); data_pointer()
        emit(bytes("493b4318")); branch("0f87", "expired")
        emit(bytes("4989c1")); call(base + 0x149a470, "manager_getter")
        data_pointer(); emit(bytes("493b4340")); branch("0f85", "stock")
        emit(bytes("4885c0")); branch("0f84", "stock")
        emit(bytes("83b8f000000008")); branch("0f85", "stock")
        emit(bytes("f0410fba3301")); branch("0f83", "stock")
        emit(bytes("f041ff430c4d894b3841c7434c08000000")); branch("e9", "stock")
        mark("expired"); emit(bytes("41c70300000000"))
        mark("stock"); emit(restore)
        call(base + 0x149a470, "stock_manager_getter")
        emit(bytes("66c780250100000000"))
        mark("resume_jump"); emit(jump(base + 0xaeffb2))
        return finish(512)
    end
    local function make_stub(base, cave, tick, started)
        local first, factory = make_factory(base, cave, tick)
        local second, complete = make_complete(base, cave, tick)
        local third, construct = make_construct(base, cave, tick)
        local data = string.rep("\0", 16) .. memory.pack("u64", started)
            .. memory.pack("u64", started + 90000) .. string.rep("\0", 96)
        local name = memory.pack("u64", cave + text_offset) .. string.rep("\0", 8)
            .. memory.pack("u64", #target_name) .. memory.pack("u64", 31)
        local result = first .. second .. third .. data .. name .. target_name .. "\0"
        return result .. string.rep("\0", reservation - #result), { factory = factory, complete = complete, construct = construct }
    end
    local function exact_executable(state, filename)
        if not wonderkid_game_profile then return false end
        local profile = wonderkid_game_profile.identify(filename, function(rva, size) return read(state, state.base + rva, size) end)
        if not profile or profile.id ~= "fl27" or profile.native_build ~= "fl27-27.0.0.0"
            or profile.checksum ~= 0x1b5af980 then return false end
        for _, item in ipairs(signatures) do
            if read(state, state.base + item[1], #bytes(item[2])) ~= bytes(item[2]) then return false end
        end
        return read(state, state.base + 0x34a6670, 8) == memory.pack("u64", state.base + 0xaaf4a0)
            and read(state, state.base + 0x34a6738, 8) == memory.pack("u64", state.base + 0xaefaa0)
            and read(state, state.base + 0x2656960, #source_name + 1) == source_name .. "\0"
            and read(state, state.base + 0x2656af0, #target_name + 1) == target_name .. "\0"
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
            elseif present ~= item.original then clean = false end
        end
        state.restored = clean
        return clean
    end
    function api.arm(request, prefix)
        if installed then return false, "Direct top already had its one session lease." end
        if not valid_request(request, prefix) then return false, "Direct top requires a claimed FL27 launch." end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit") or not memory
            or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Direct top requires Windows Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *name, unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long long GetTickCount64(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
        ]]
        local kernel, path = ffi.load("kernel32"), ffi.new("char[1024]")
        local module = kernel.GetModuleHandleW(nil)
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[128]"), count = ffi.new("size_t[1]"), request_id = request.id, sites = {} }
        if not state.base or not exact_executable(state, filename) then return false, "Direct top signatures do not match FL27." end
        local allocation = memory.allocate_codecave(reservation)
        local cave, tick = allocation and pointer(allocation), pointer(kernel.GetTickCount64)
        if not cave or not tick then return false, "Could not allocate direct top hooks." end
        local stub = make_stub(state.base, cave, tick, tonumber(kernel.GetTickCount64()))
        state.data = cave + data_offset
        memory.write(cave, stub)
        if not matches(state, cave, stub) or not flush(state, cave, #stub) then return false, "Could not verify direct top hooks." end
        for _, item in ipairs({ {factory_site, factory_hex, cave}, {complete_site, complete_hex, cave + 1024},
            {construct_site, construct_hex, cave + 1536} }) do
            local original = bytes(item[2])
            state.sites[#state.sites + 1] = { address = state.base + item[1], original = original,
                patch = jump(item[3]) .. string.rep("\x90", #original - 14) }
        end
        installed = state
        for _, item in ipairs(state.sites) do
            if read(state, item.address, #item.original) ~= item.original then
                restore_owned(state); return false, "Direct top code changed before installation."
            end
            memory.write(item.address, item.patch)
            if not matches(state, item.address, item.patch) or not flush(state, item.address, #item.patch) then
                restore_owned(state); return false, "Could not install direct top hooks."
            end
        end
        memory.write(state.data, memory.pack("u32", 3))
        if read(state, state.data, 4) ~= memory.pack("u32", 3) then
            restore_owned(state); return false, "Could not activate direct top hooks."
        end
        return true
    end
    function api.status()
        if not installed then return { armed = false, factoryReplacements = 0, modeInitConstructed = 0, modeInitCompleted = 0 } end
        local raw = read(installed, installed.data, 128)
        if not raw then return { armed = false, unavailable = true, requestId = installed.request_id } end
        if number(raw, "u32", 0, 4) ~= 0 and tonumber(installed.kernel.GetTickCount64()) > number(raw, "u64", 24, 8) then
            restore_owned(installed); raw = read(installed, installed.data, 128) or raw
        end
        local manager = number(raw, "u64", 64, 8)
        local mode = manager > 0 and read(installed, manager + 0xf0, 4) or nil
        return { armed = number(raw, "u32", 0, 4) ~= 0, requestId = installed.request_id,
            restored = installed.restored == true, factoryReplacements = number(raw, "u32", 4, 4),
            modeInitConstructed = number(raw, "u32", 8, 4), modeInitCompleted = number(raw, "u32", 12, 4),
            startTickMs = number(raw, "u64", 16, 8), deadlineTickMs = number(raw, "u64", 24, 8),
            factoryTickMs = number(raw, "u64", 40, 8), constructedTickMs = number(raw, "u64", 48, 8),
            completionTickMs = number(raw, "u64", 56, 8), currentMode = mode and number(mode, "u32", 0, 4) or nil,
            modeInitObject = number(raw, "u64", 80, 8), rejectedReturns = number(raw, "u32", 112, 4) }
    end
    function api.disarm() return not installed or restore_owned(installed) end
    return api
end)()
