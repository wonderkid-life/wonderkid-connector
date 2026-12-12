-- FL26 26.2.0.3, opt-in prepared-match condition and initial stamina bridge.
-- RVAs and field relationships below are verified against the installed EXE.
-- The game's own encrypted-stamina getter/setter is used; no ciphertext writes.
-- A one-shot lease prevents half-time, pause rebuilds or later matches refilling
-- energy. This path still requires a real-game acceptance test on this build.
local wonderkid_performance = (function()
    local performance = {}
    local installed
    local site = 0x92b008
    local initial_site = 0x922d03
    local initial_hex = "@WK_LOCAL_977ab3046c0fa1e51d9749867318342a15de87ac149a78d649c494b2e7c95b83_SPACE@"
    local original_hex = "@WK_LOCAL_024201eb4a3e85b7b10ced3f6d6aa21ddd6f097b144b1aa09f680ee4605322f0_SPACE@"
    local signatures = {
        { site, original_hex },
        { initial_site, initial_hex },
        { 0x922ce6, 29, "6dd0d86380f6e1c85fba32e7f6571229c6408c7286cb6b00a757a7ad11636d2b" },
        { 0xa592b0, "f3 0f 11 89 28 01 00 00 c3" }, -- final native init write before publish
        { 0x921170, "40 56 48 83 ec 20 48 83 79 20 00 48 8b f1" }, -- publishes the mutable match-data transaction
        { 0x8be752, "48 8b 02 48 89 41 1c 44 88 81 cc 07 00 00" }, -- runtime +0x20 is the copied roster player ID
        { 0x92afbe, 19, "d25bec714c13a69d3cf23e6561ac78ed69e5c789683793036e8b9286c2bbeac9" },
        { 0xa3afd3, 30, "308497b41656720fe1023eedcc0b29e8760ce091f489297c408a5d36a995edfd" },
        { 0x1b59e20, "48 8d 41 30 c3" }, -- R15 = roster row + 0xd8; player ID is R15+4.
        { 0x92b4ce, 16, "9417d33d5640445f38016d067c911d0b83cf27eb8126aee2bb7beeb62320ed16" }, -- condition enum, 0 best / 4 worst
        { 0xa580b0, "48 83 ec 38 4c 8d 99 08 01 00 00 41 8b 43 0c" }, -- short-term sprint energy, not match stamina
        { 0xa58350, "48 83 ec 38 4c 8d 99 c8 00 00 00 41 8b 43 0c" }, -- current long-term stamina
        { 0xa58450, "48 83 ec 38 4c 8d 99 e8 00 00 00 41 8b 43 0c" }, -- maximum long-term stamina
        { 0xa587ec, 18, "b1118157c0d9eac28acda80e8ceaedbae7bd05b59ce345e2317a2fd2d2dbe4a9" }, -- current * 100 / maximum
        { 0xa592c0, 22, "6f84ed412b3dafd404af4f33c59f81568e835056eccbff113c8972f19d5c2cea" }, -- long-term current setter; preserves maximum
        { 0xa581c0, 30, "8291de744e3c52bbd4f68df1dd35270724d34a50cfeecd638268d5f40302b45d" },
        { 0xa58550, 30, "cbdeb92d329cec6a1da90cc592120cf0f552d8d58cabf4151a4a84a7adc53443" },
        { 0xa58f60, 32, "9f2bffa7165c2960e735f1eac57da77eebcad29ee1898cf51a2dae5d171e56dc" },
        { 0xa59074, 35, "731552380beec544176577790e5a41b77ae29d638afd00d146dbe4332f6275e3" },
        { 0x2588210, "00 00 20 41" }, -- stock 10.0 constant replayed by trampoline
        { 0x2632d70, 20, "e7802040865361a7a40420f76978631940e60abe151ced2810beb915a7dd72bf" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(value, lo, hi)
        return type(value) == "number" and value >= lo and value <= hi and value == math.floor(value)
    end
    local function pointer(value)
        local number = tonumber(ffi.cast("uintptr_t", value))
        return integer(number, 0x10000, 0x7fffffffffff) and number or nil
    end
    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or length > 4096 then return nil end
        state.read_count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address),
            state.read_buffer, length, state.read_count) == 0 or tonumber(state.read_count[0]) ~= length then return nil end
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

    local function make_stub(base, request)
        local code, labels, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) labels[label] = #code end
        local function relative(prefix, label, suffix)
            emit(prefix)
            local at = #code
            code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = { at = at, finish = #code, label = label }
        end
        local function field(label, format, data)
            mark(label); code = code .. memory.pack(format, data)
        end
        local function match_data() emit("48 8b cf") end -- initial hook owns RDI = mutable match data
        local function save()
            emit("9c 50 51 52 41 50 41 51 41 52 41 53 48 81 ec 80 00 00 00")
            emit("0f 11 44 24 20 0f 11 4c 24 30 0f 11 54 24 40 0f 11 5c 24 50 0f 11 64 24 60 0f 11 6c 24 70")
        end
        local function restore()
            emit("0f 10 44 24 20 0f 10 4c 24 30 0f 10 54 24 40 0f 10 5c 24 50 0f 10 64 24 60 0f 10 6c 24 70")
            emit("48 81 c4 80 00 00 00 41 5b 41 5a 41 59 41 58 5a 59 58 9d")
        end
        -- The original site is immediately before a Win64 call. Preserve flags,
        -- all volatile registers and XMM0..5; reserve fresh shadow space.
        save()
        relative("83 3d", "enabled", "01"); relative("0f 85", "restore")
        emit("41 81 7f 04"); code = code .. memory.pack("u32", request.player_id)
        relative("0f 85", "restore")
        emit("41 83 fc " .. (request.player_side == "home" and "00" or "01"))
        relative("0f 85", "restore")
        emit("83 7f 18 15"); relative("0f 87", "restore")
        emit("48 8b 8c 24 e8 00 00 00")
        emit("83 79 64 04"); relative("0f 87", "restore")
        relative("f0 ff 05", "calls")
        -- The ability-update path is observation-only. It can run before the
        -- native initializer, which would overwrite an early one-shot write.
        relative("ff 15", "get_units"); relative("89 05", "current_units")
        emit("48 8b 8c 24 e8 00 00 00"); relative("ff 15", "get_percent")
        emit("0f b6 c0"); relative("89 05", "current_percent")
        emit("48 8b 8c 24 e8 00 00 00 8b 41 64"); relative("89 05", "current_arrow")
        emit("48 8b 8c 24 e8 00 00 00"); relative("ff 15", "get_burst_units")
        relative("89 05", "burst_units")
        emit("48 8b 8c 24 e8 00 00 00"); relative("ff 15", "get_burst_percent")
        relative("89 05", "burst_percent")
        relative("83 3d", "stamina_state", "02"); relative("0f 85", "sampled")
        emit("33 c0 ba 01 00 00 00"); relative("f0 0f b1 15", "first_state")
        relative("0f 85", "sampled")
        relative("8b 05", "current_units"); relative("89 05", "first_units")
        relative("8b 05", "current_percent"); relative("89 05", "first_percent")
        emit("48 8b 8c 24 e8 00 00 00"); relative("ff 15", "get_capacity")
        relative("89 05", "first_capacity")
        relative("c7 05", "first_state", "02 00 00 00")
        mark("sampled")
        relative("f0 ff 05", "sample_count")
        mark("restore"); restore()
        emit("48 8b 4c 24 28 40 32 f6"); relative("ff 15", "get_percent")
        relative("f3 44 0f 10 2d", "ten_float")
        relative("ff 25", "resume")

        mark("initial_entry")
        -- Native initialization has reset stamina and copied the Form roll.
        -- Replay its final float setter, apply once to the still-mutable data,
        -- then let the original publish operation commit the whole record.
        relative("ff 15", "initial_final_write")
        save()
        relative("83 3d", "enabled", "01"); relative("0f 85", "initial_restore")
        emit("41 81 7e 20"); code = code .. memory.pack("u32", request.player_id)
        relative("0f 85", "initial_restore")
        emit("81 bc 24 e4 00 00 00"); code = code .. memory.pack("u32", request.player_id)
        relative("0f 85", "initial_restore") -- copied roster block's physical ID
        emit("41 8b 46 18 83 f8 15"); relative("0f 87", "initial_restore")
        emit("83 f8 0b"); relative(request.player_side == "home" and "0f 83" or "0f 82", "initial_restore")
        match_data(); emit("83 79 64 04"); relative("0f 87", "initial_restore")
        relative("f0 ff 05", "init_calls")
        -- Keep the native Form-based roll, then apply a bounded career shift once.
        emit("33 c0 ba 01 00 00 00")
        relative("f0 0f b1 15", "condition_state")
        relative("0f 85", "stamina")
        emit("8b 41 64"); relative("89 05", "base_arrow")
        emit("2d"); code = code .. memory.pack("i32", request.condition_shift)
        emit("33 d2 85 c0 0f 48 c2 ba 04 00 00 00 3b c2 0f 4f c2 89 41 64")
        relative("89 05", "applied_arrow")
        relative("c7 05", "condition_state", "02 00 00 00")
        mark("stamina")
        relative("83 3d", "stamina_state", "00"); relative("0f 85", "initial_restore")
        relative("ff 15", "get_percent")
        emit("0f b6 c0"); relative("89 05", "observed_percent")
        -- Long-term C8/E8 stamina is distinct from quickly regenerating sprint
        -- energy at +108. Only the native long-term percentage is scaled.
        emit("83 f8 63"); relative("0f 82", "initial_restore")
        emit("83 f8 64"); relative("0f 87", "initial_restore")
        match_data(); relative("ff 15", "get_capacity")
        emit("85 c0"); relative("0f 8e", "initial_restore")
        -- Arithmetic/readback guard, not a claim about the game's theoretical
        -- maximum: multiplication by 100 remains well within signed int32.
        emit("3d 80 96 98 00"); relative("0f 87", "initial_restore")
        relative("89 05", "maximum_units")
        match_data(); relative("ff 15", "get_units")
        emit("85 c0"); relative("0f 88", "initial_restore")
        relative("3b 05", "maximum_units"); relative("0f 87", "initial_restore")
        relative("89 05", "original_units")
        emit("33 c0 ba 01 00 00 00")
        relative("f0 0f b1 15", "stamina_state"); relative("0f 85", "initial_restore")
        relative("8b 05", "original_units")
        emit("69 c0"); code = code .. memory.pack("u32", request.initial_stamina)
        emit("33 d2 b9 64 00 00 00 f7 f1") -- floor(current units * requested percent / 100)
        relative("89 05", "requested_units")
        emit("8b d0"); match_data(); relative("ff 15", "set_units")
        match_data(); relative("ff 15", "get_units")
        relative("89 05", "verified_units")
        relative("3b 05", "requested_units"); relative("0f 85", "verify_failed")
        -- Feed the existing short-term energy back to its own setter. Native
        -- code lowers it to the new long-term-dependent cap; no refill occurs.
        match_data(); relative("ff 15", "get_burst_units")
        emit("8b d0"); match_data(); relative("ff 15", "set_burst_units")
        relative("c7 05", "stamina_state", "02 00 00 00"); relative("e9", "initial_restore")
        mark("verify_failed"); relative("c7 05", "stamina_state", "03 00 00 00")
        mark("initial_restore"); restore()
        emit("49 8d 8e 88 a4 01 00"); relative("ff 15", "initial_publish")
        relative("ff 25", "initial_resume")
        mark("close_initial")
        emit("33 c0 ba 04 00 00 00"); relative("f0 0f b1 15", "condition_state")
        emit("33 c0"); relative("f0 0f b1 15", "stamina_state"); emit("c3")
        mark("code_end")
        while #code % 8 ~= 0 do emit("90") end
        field("resume", "u64", base + site + #bytes(original_hex))
        field("get_units", "u64", base + 0xa58350)
        field("get_percent", "u64", base + 0xa58550)
        field("get_capacity", "u64", base + 0xa58450)
        field("set_units", "u64", base + 0xa592c0)
        field("get_burst_units", "u64", base + 0xa580b0)
        field("get_burst_percent", "u64", base + 0xa581c0)
        field("set_burst_units", "u64", base + 0xa58f60)
        field("initial_final_write", "u64", base + 0xa592b0)
        field("initial_publish", "u64", base + 0x921170)
        field("initial_resume", "u64", base + initial_site + #bytes(initial_hex))
        field("ten_float", "u32", 0x41200000)
        field("enabled", "u32", 0)
        field("condition_state", "u32", 0)
        field("stamina_state", "u32", 0)
        field("calls", "u32", 0)
        field("base_arrow", "u32", 0)
        field("applied_arrow", "u32", 0)
        field("observed_percent", "u32", 0)
        field("original_units", "u32", 0)
        field("requested_units", "u32", 0)
        field("verified_units", "u32", 0)
        field("current_units", "u32", 0)
        field("current_percent", "u32", 0)
        field("current_arrow", "u32", 0)
        field("sample_count", "u32", 0)
        field("init_calls", "u32", 0)
        field("maximum_units", "u32", 0)
        field("burst_units", "u32", 0)
        field("burst_percent", "u32", 0)
        field("first_units", "u32", 0)
        field("first_percent", "u32", 0)
        field("first_state", "u32", 0)
        field("first_capacity", "u32", 0)
        for _, fixup in ipairs(fixups) do
            local offset = assert(labels[fixup.label]) - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", offset) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end

    function performance.arm(request)
        if installed then return false, "Performance was already installed this session." end
        if type(request) ~= "table" or not integer(request.player_id, 1, 0x3ffff)
            or (request.player_side ~= "home" and request.player_side ~= "away")
            or not integer(request.condition_shift, -2, 2) or not integer(request.initial_stamina, 0, 100) then
            return false, "The native performance request is invalid."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Performance needs the Windows Sider LuaJIT extensions."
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
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            read_buffer = ffi.new("uint8_t[4096]"), read_count = ffi.new("size_t[1]") }
        if not state.base or not exact_executable(state, filename) then
            return false, "Performance is unavailable for this Football Life executable."
        end
        local stub, labels = make_stub(state.base, request)
        local allocation = memory.allocate_codecave(#stub)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Could not allocate the performance trampoline." end
        memory.write(cave, stub)
        if read(state, cave, #stub) ~= stub
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the performance trampoline."
        end
        local patches = {
            { target = state.base + site, original = bytes(original_hex), entry = cave },
            { target = state.base + initial_site, original = bytes(initial_hex), entry = cave + labels.initial_entry },
        }
        for _, item in ipairs(patches) do
            if read(state, item.target, #item.original) ~= item.original then
                return false, "The native performance path changed."
            end
        end
        local applied = {}
        for _, item in ipairs(patches) do
            local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", item.entry)
                .. string.rep("\x90", #item.original - 14)
            memory.write(item.target, patch)
            applied[#applied + 1] = item
            if read(state, item.target, #patch) ~= patch
                or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", item.target), #patch) == 0 then
                for _, previous in ipairs(applied) do
                    memory.write(previous.target, previous.original)
                    kernel.FlushInstructionCache(state.process, ffi.cast("const void *", previous.target), #previous.original)
                end
                return false, "Could not install the performance trampolines."
            end
        end
        state.cave, state.labels = cave, labels
        state.close_initial = ffi.cast("int (*)(void)", cave + labels.close_initial)
        installed = state
        return true
    end

    function performance.enable()
        if not installed or installed.enabled then return false end
        installed.enabled = true
        memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 1))
        return read(installed, installed.cave + installed.labels.enabled, 4) == memory.pack("u32", 1)
    end
    function performance.status()
        if not installed then return { state = "unavailable" } end
        local data = read(installed, installed.cave + installed.labels.enabled, 88)
        if not data then return { state = "unavailable" } end
        local condition = value(data, "u32", 4, 4)
        local stamina = value(data, "u32", 8, 4)
        return { state = value(data, "u32", 0, 4) == 0 and "inactive" or "armed",
            conditionApplied = condition == 2, conditionState = condition, staminaApplied = stamina == 2,
            staminaState = stamina, calls = value(data, "u32", 12, 4),
            baseArrow = value(data, "u32", 16, 4), appliedArrow = value(data, "u32", 20, 4),
            observedPercent = value(data, "u32", 24, 4), originalUnits = value(data, "u32", 28, 4),
            requestedUnits = value(data, "u32", 32, 4), verifiedUnits = value(data, "u32", 36, 4),
            currentUnits = value(data, "u32", 40, 4), currentPercent = value(data, "u32", 44, 4),
            currentArrow = value(data, "u32", 48, 4), sampleCount = value(data, "u32", 52, 4),
            initCalls = value(data, "u32", 56, 4), maximumUnits = value(data, "u32", 60, 4),
            burstUnits = value(data, "u32", 64, 4), burstPercent = value(data, "u32", 68, 4),
            firstSampleUnits = value(data, "u32", 72, 4), firstSamplePercent = value(data, "u32", 76, 4),
            firstSampleObserved = value(data, "u32", 80, 4) == 2,
            firstSampleMaximumUnits = value(data, "u32", 84, 4),
            energyChannel = "native-long-term-stamina" }
    end
    function performance.close_initial_window()
        if not installed then return end
        -- Atomically close an unused lease without racing an in-progress setter.
        -- The setter owns state 1; only state 0 is eligible for expiry.
        installed.close_initial()
    end
    function performance.disarm()
        if installed then
            installed.enabled = true
            memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 0))
        end
    end
    return performance
end)()
