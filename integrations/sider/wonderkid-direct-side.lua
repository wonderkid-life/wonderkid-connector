-- Request-bound FL27 Exhibition side selection without creating SideSelect or
-- its eight UI panels. The replacement factory returns the stock UgcCheck
-- process. Logical controller/profile initialization comes from the native
-- SideSelect commit and native profile-mapping helpers, not simulated input.
local wonderkid_direct_side = (function()
    local api, installed = {}, nil
    local site, original_hex = 0xabf570, "40574883ec3048c7442420feffffff"
    local observer_site, observer_hex = 0x12e961c, "@WK_LOCAL_cd3cd6ab5f31592107b545f29e942ae9b82f66926822cfbe0e7d1394e580c1e9_HEX@"
    local observer_offset, replay_offset, data_offset, reserved = 2048, 3072, 4096, 6144
    local source_name, next_name = "Exhibition/ExhibiSideSetting", "Exhibition/ExhibiUgcCheck"
    local signatures = {
        { 0xabf570, "40574883ec3048c7442420feffffff" },
        { 0xabf5b8, 18, "f5798736e0c22cd5bdfc7fd6bcd1563ebaef33b555fc10e943db2c38324fdef1" },
        { 0x149a470, "488b05c1a92602c3" },
        { 0x14b6a60, "488b05a9f32402c3" },
        { 0x1b52380, "488b0dd1e6c9014885c9750333c0c3" },
        { 0x1b524c0, 18, "1cd93b83efae025d016574ad813e688023cd32120b54bec274c34fceb5b84244" },
        { 0xc66fd0, 17, "ac4be3b327645cee8bf159a4c67ed338b3c66bf31b25e4716599a1ffff181d83" },
        { 0xc67270, 20, "2cd6669ff666b73cdc60c0170f9fb97c6e4b874b6c0b40cc24dcfaf40725e5a1" },
        { 0xc670c0, 27, "5382d18714fa515556e350147ea5bfe950d6a87daa4e38656edc47e955d9b2c5" },
        { 0xc67040, 20, "a395cae06e6678c32a86345bc23f89b92afdcaf3736fde21db6095d4ffa45d83" },
        { 0x14bdf90, "80fa1873080fb6c24488440845c3" },
        { 0x14bdfa0, 25, "8f25d424e2c514b860e3590700355fd2bf7036c4486fc4d30dfcdb82cee3e418" },
        { 0x14bca80, 21, "d917b6cb8e1bf07a5c8806fa66e304015b9bdc80a0f8337a5eb4b2dd5b737a2f" },
        { 0xfc7ed0, "8b018902488bc2c3" },
        { 0x351ae44, "ffffffff" },
        { 0x12e96e0, "48837918107203488b09e9b1feffff" },
        { 0x12e9607, 21, "9b71ecbaa5dcb5d399410d702607088aec142ee6658bd9d0a16004f998e94974" },
        { 0x12e961c, "@WK_LOCAL_cd3cd6ab5f31592107b545f29e942ae9b82f66926822cfbe0e7d1394e580c1e9_HEX@" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
    end
    local function integer(n, low, high)
        return type(n) == "number" and n >= low and n <= high and n == math.floor(n)
    end
    local function pointer(p)
        local n = tonumber(ffi.cast("uintptr_t", p))
        return integer(n, 0x10000, 0x7fffffffffff) and n or nil
    end
    local function valid(request, prefix)
        return type(request) == "table" and request.native_build == "fl27-27.0.0.0"
            and type(request.id) == "string" and #request.id == 32 and request.id:match("^[0-9a-f]+$") ~= nil
            and integer(request.home_id, 1, 0x3ffff) and integer(request.away_id, 1, 0x3ffff)
            and request.home_id ~= request.away_id and (request.player_side == "home" or request.player_side == "away")
            and type(prefix) == "string" and prefix:match("^Z[A-Z][A-Z][A-Z]$") ~= nil
    end
    local function jump(at) return bytes("ff2500000000") .. memory.pack("u64", at) end

    local function make_stub(base, cave, tick, side, started, thread_id)
        local data = cave + data_offset
        local code, labels, fixups, calls = "", {}, {}, {}
        local observer_ranges = {}
        local function emit(v) code = code .. v end
        local function label(n) labels[n] = #code end
        local function branch(hex, target)
            emit(bytes(hex)); fixups[#fixups + 1] = { offset = #code, target = target }; emit(memory.pack("u32", 0))
        end
        local function call(rva, name, absolute)
            emit(bytes("48b8")); calls[name] = calls[name] or {}; calls[name][#calls[name] + 1] = #code
            emit(memory.pack("u64", absolute or base + rva) .. bytes("ffd0"))
        end
        local function guard_stage(value)
            emit(bytes("c783c4000000") .. memory.pack("u32", value))
        end
        -- Win64 frame: 8 saved nonvolatiles and 0x88 bytes leave RSP aligned.
        -- 0x20=index, 0x28=cache handle, 0x30=8 profile ids, 0x58/60=team rows,
        -- 0x70/78=original factory args. The first 0x20 bytes are shadow space.
        emit(bytes("5355565741544155415641574881ec8800000048894c2470488954247848bb") .. memory.pack("u64", data))
        emit(bytes("833b01")); branch("0f85", "fallback")
        emit(bytes("f0ff83c0000000")); guard_stage(1)
        emit(bytes("4885c9")); branch("0f84", "fallback")
        emit(bytes("488b41108983cc000000488b41188983d0000000")); guard_stage(2)
        emit(bytes("488379101c")); branch("0f85", "fallback")
        emit(bytes("488379181c")); branch("0f82", "fallback")
        emit(bytes("488b01"))
        -- Copy only the already bounded 28-byte name for diagnostics. These
        -- fields never authorize a bypass or replace any existing guard.
        for offset = 0, 16, 8 do
            emit(bytes("488b50") .. string.char(offset) .. bytes("488993") .. memory.pack("u32", 224 + offset))
        end
        emit(bytes("8b50188993f8000000")); guard_stage(3)
        for offset = 0, 16, 8 do
            emit(bytes("48ba") .. source_name:sub(offset + 1, offset + 8))
            emit(bytes("483950") .. string.char(offset)); branch("0f85", "fallback")
        end
        emit(bytes("817818") .. source_name:sub(25, 28)); branch("0f85", "fallback")
        emit(bytes("80781c00")); branch("0f85", "fallback")
        guard_stage(4)
        call(0, "clock", tick)
        emit(bytes("483b4318")); branch("0f87", "expired")
        emit(bytes("48894360"))
        guard_stage(5)
        call(0x149a470, "manager")
        emit(bytes("4885c0")); branch("0f84", "fallback")
        emit(bytes("8b88f0000000898bc8000000")); guard_stage(6)
        emit(bytes("83b8f000000008")); branch("0f85", "fallback")
        guard_stage(7)
        call(0x14b6a60, "database")
        emit(bytes("4885c0")); branch("0f84", "fallback")
        emit(bytes("4c8b60504c8b6848"))
        -- R12=match, R13=database rows. Guard both before any logical writes.
        emit(bytes("4d85e4")); branch("0f84", "fallback")
        emit(bytes("4d85ed")); branch("0f84", "fallback")
        emit(bytes("4c8963284d8db42408f30300"))
        -- The stock single-player setup uses only eight physical controllers.
        -- Reject non-neutral extended slots instead of erasing another context.
        guard_stage(8)
        emit(bytes("49837e3500")); branch("0f85", "fallback")
        emit(bytes("49837e3d00")); branch("0f85", "fallback")
        guard_stage(9)
        call(0x1b52380, "active_mask")
        -- This is the stock main-controller selection mask, not a count of
        -- connected devices. SideSelect defaults to controller0 for mask0.
        emit(bytes("89434c83f801")); branch("0f87", "fallback")
        guard_stage(10)
        emit(bytes("c744242000000000488d4c2420"))
        call(0x1b524c0, "device")
        emit(bytes("4885c0")); branch("0f84", "fallback")
        emit(bytes("48894330488bc8488b00ff5018")) -- device's native connected predicate
        emit(bytes("0fb6c08983d4000000")); guard_stage(11)
        emit(bytes("84c0")); branch("0f84", "fallback")
        guard_stage(12)
        call(0, "thread_id", thread_id)
        emit(bytes("4189c0")) -- keep the thread id private until this caller wins
        emit(bytes("b801000000ba02000000f00fb113")); branch("0f85", "fallback")
        emit(bytes("44894354c7437401000000f0ff4308"))
        emit(bytes("488d4c2428")); call(0xc66fd0, "cache_create")
        emit(bytes("488d4c242831d2")); call(0xc67270, "cache_initialize")
        emit(bytes("31f6")); label("profiles")
        emit(bytes("488d4c24288bd6")); call(0xc670c0, "cache_profile")
        emit(bytes("8944b43083f820")); branch("0f87", "cache_fail")
        emit(bytes("ffc683fe08")); branch("0f82", "profiles")
        emit(bytes("488d4c2428")); call(0xc67040, "cache_release")
        emit(bytes("837c243020")); branch("0f83", "failed")
        -- A cold Exhibition still has the native FFFFFFFF team sentinel.
        -- Stock commit skips both lookup and row writes for each sentinel.
        -- A non-sentinel key must resolve before any logical mutation.
        emit(bytes("48c74424580000000048c744246000000000418b9424985a030083faff"))
        branch("0f84", "home_resolved")
        emit(bytes("4c89e9")); call(0x14bca80, "home_team")
        emit(bytes("4885c0")); branch("0f84", "failed")
        emit(bytes("4889442458")); label("home_resolved")
        emit(bytes("418b94242861030083faff")); branch("0f84", "away_resolved")
        emit(bytes("4c89e9")); call(0x14bca80, "away_team")
        emit(bytes("4885c0")); branch("0f84", "failed")
        emit(bytes("4889442460")); label("away_resolved")
        -- A cancellation during a native cache call must not start a commit.
        emit(bytes("837b5c00")); branch("0f85", "failed")
        emit(bytes("833b02")); branch("0f85", "failed")
        -- The remaining code has no failure-prone allocation or UI access.
        emit(bytes("6641c786b4010000ffff"))
        -- Team pointers live in this frame, not inside match; use ordinary RSP.
        emit(bytes("488b4424584885c0")); branch("0f84", "home_row_done")
        emit(bytes("83a024040000efc6801d040000") .. string.char(side == 1 and 0 or 255))
        label("home_row_done")
        emit(bytes("488b4424604885c0")); branch("0f84", "away_row_done")
        emit(bytes("83a024040000efc6801d040000") .. string.char(side == 2 and 0 or 255))
        label("away_row_done")
        emit(bytes("49c7462d0000000041c6462d") .. string.char(side) .. bytes("41c6462c0131f6"))
        label("commit_profiles")
        emit(bytes("4c89f18bd6448b44b430")); call(0x14bdf90, "set_profile")
        emit(bytes("41b8ff00000085f6")); branch("0f85", "physical_ready")
        emit(bytes("4531c0")); label("physical_ready")
        emit(bytes("4c89f18bd6")); call(0x14bdfa0, "set_physical")
        emit(bytes("ffc683fe08")); branch("0f82", "commit_profiles")
        emit(bytes("41c6842463f0030001410fb6462d894340410fb64645894344410fb68680010000894348"))
        emit(bytes("41807e2c01")); branch("0f85", "bad_readback")
        emit(bytes("837b40") .. string.char(side)); branch("0f85", "bad_readback")
        emit(bytes("8b4424303b4344")); branch("0f85", "bad_readback")
        emit(bytes("837b4800")); branch("0f85", "bad_readback")
        call(0, "clock", tick)
        emit(bytes("48894368c7437001000000837b5c00")); branch("0f85", "tail_ready")
        emit(bytes("b802000000b903000000f00fb10b")); label("tail_ready")
        -- Restore the original factory entry frame and tail-dispatch. Any
        -- allocation/exception in UgcCheck now has only its stock C++ frames.
        emit(bytes("488b54247848b9") .. memory.pack("u64", data + 128))
        emit(bytes("@WK_LOCAL_ac7ce7a511bad8394bf551e45b779df1d4a56612626fb2055f17fb78fed16313_HEX@"))
        labels.ugc_jump = #code
        emit(jump(base + 0x12e96e0))
        label("bad_readback")
        emit(bytes("c7430c06000000c70300000000")); branch("e9", "fallback")
        label("cache_fail")
        emit(bytes("488d4c2428")); call(0xc67040, "cache_release")
        label("failed")
        emit(bytes("c7430c05000000c7437400000000f0ff437cc70300000000")); branch("e9", "fallback")
        label("expired")
        emit(bytes("b80100000031d2f00fb113")); branch("0f85", "fallback")
        emit(bytes("c7430c01000000"))
        label("fallback")
        emit(bytes("833b01")); branch("0f85", "fallback_return")
        emit(bytes("8b83c40000008983d8000000"))
        label("fallback_return")
        emit(bytes("488b4c2470488b542478@WK_LOCAL_ac7ce7a511bad8394bf551e45b779df1d4a56612626fb2055f17fb78fed16313_HEX@"))
        labels.replay_jump = #code
        emit(jump(cave + replay_offset))
        labels.factory_end = #code
        assert(#code < observer_offset, "The side factory overlaps its observer.")
        emit(string.rep("\x90", observer_offset - #code))
        label("observe")
        -- Stock factory leaves its unique source char* in RDI and the newly
        -- constructed task in RBX. Save volatile registers/flags around the
        -- bounded observation; this code calls only the nonthrowing OS clock.
        local observer_depth = 0
        local function observe_frame(hex, change)
            observer_ranges[#observer_ranges + 1] = { start = #code, depth = observer_depth }
            emit(bytes(hex)); observer_depth = observer_depth + change
        end
        for _, hex in ipairs({ "9c", "50", "51", "52", "4150", "4151", "4152", "4153" }) do observe_frame(hex, 8) end
        observe_frame("4883ec20", 32)
        observer_ranges[#observer_ranges + 1] = { start = #code, depth = observer_depth }
        emit(bytes("48ba") .. memory.pack("u64", data))
        emit(bytes("837a7401")); branch("0f85", "observe_return")
        emit(bytes("48b8") .. memory.pack("u64", data + 160) .. bytes("483bf8")); branch("0f85", "observe_return")
        emit(bytes("48b8") .. memory.pack("u64", base + 0x28c48c8) .. bytes("483903")); branch("0f85", "wrong_task")
        -- A return remains owned after cancellation/TTL. Publish its identity
        -- before acceptance checks so the dispatcher can safely drain it.
        emit(bytes("48895a38f0ff4278837a5c00")); branch("0f85", "observe_return")
        emit(bytes("833a03")); branch("0f85", "observe_return")
        -- Re-read the committed controller fields after task construction.
        emit(bytes("488b42280fb68835f303003b4a40")); branch("0f85", "observe_bad_readback")
        emit(bytes("0fb6884df303003b4a44")); branch("0f85", "observe_bad_readback")
        emit(bytes("0fb68888f403003b4a48")); branch("0f85", "observe_bad_readback")
        emit(bytes("80b834f3030001")); branch("0f85", "observe_bad_readback")
        emit(bytes("48895a38"))
        call(0, "clock", tick)
        emit(bytes("48ba") .. memory.pack("u64", data) .. bytes("483b4218")); branch("0f87", "observe_late")
        emit(bytes("837a5c00")); branch("0f85", "observe_return")
        emit(bytes("48894220f0ff4204c7425801000000c70200000000"))
        branch("e9", "observe_return")
        label("observe_late")
        emit(bytes("c7420c08000000c70200000000")); branch("e9", "observe_return")
        label("wrong_task")
        emit(bytes("c7420c07000000c70200000000")); branch("e9", "observe_return")
        label("observe_bad_readback")
        emit(bytes("c7420c06000000c70200000000"))
        label("observe_return")
        -- Separate unwind ranges record the inherited stock frame at every
        -- stack transition, including volatile/flags pushes and epilogue.
        -- Stock RBX is at native RSP+0x40, RDI at +0x30, return at +0x38.
        observe_frame("4883c420", -32)
        for _, hex in ipairs({ "415b", "415a", "4159", "4158", "5a", "59", "58", "9d" }) do observe_frame(hex, -8) end
        observer_ranges[#observer_ranges + 1] = { start = #code, depth = observer_depth }
        emit(bytes(observer_hex))
        labels.observer_jump = #code
        emit(jump(base + observer_site + #bytes(observer_hex)))
        labels.observer_end = #code
        emit(string.rep("\x90", replay_offset - #code) .. bytes(original_hex))
        labels.stock_jump = #code
        emit(jump(base + site + #bytes(original_hex)))
        for _, fixup in ipairs(fixups) do
            code = code:sub(1, fixup.offset) .. memory.pack("u32", (labels[fixup.target] - fixup.offset - 4) % 0x100000000)
                .. code:sub(fixup.offset + 5)
        end
        labels.code_end, labels.calls, labels.data = #code, calls, data_offset
        assert(#code <= data_offset, "The direct-side trampoline exceeds its reservation.")
        local record = string.rep("\0", 16) .. memory.pack("u64", started) .. memory.pack("u64", started + 90000)
            .. string.rep("\0", 48) .. memory.pack("u32", side) .. string.rep("\0", 44)
        local name_object = memory.pack("u64", data + 160) .. string.rep("\0", 8)
            .. memory.pack("u64", #next_name) .. memory.pack("u64", #next_name)
        -- RUNTIME_FUNCTION and UNWIND_INFO are retained with the cave for the
        -- process lifetime. They cover every allocating profile-helper call.
        -- 19-byte prologue: eight PUSH_NONVOL, then ALLOC_LARGE(0x88).
        local unwind = bytes("01130a00130111000cf00ae008d006c00470036002500130")
        local entries = { { start = 0, finish = labels.factory_end, info = unwind } }
        for index, range in ipairs(observer_ranges) do
            local size = range.depth + 0x38
            local codes = bytes("0034") .. string.char((range.depth + 0x40) / 8, 0)
                .. bytes("0074") .. string.char((range.depth + 0x30) / 8, 0)
            if size <= 128 then codes = codes .. string.char(0, ((size - 8) / 8) * 16 + 2)
            else codes = codes .. bytes("0001") .. string.char(size / 8, 0) end
            local count = #codes / 2
            local info = string.char(1, 0, count, 0) .. codes .. string.rep("\0", (4 - #codes % 4) % 4)
            entries[#entries + 1] = { start = range.start,
                finish = observer_ranges[index + 1] and observer_ranges[index + 1].start or labels.observer_end,
                info = info, depth = range.depth }
        end
        labels.runtime_table = data_offset + 256
        labels.runtime_count, labels.unwind_ranges = #entries, entries
        local info_start = labels.runtime_table + #entries * 12
        local table_bytes, info_bytes = "", ""
        for _, entry in ipairs(entries) do
            table_bytes = table_bytes .. memory.pack("u32", entry.start) .. memory.pack("u32", entry.finish)
                .. memory.pack("u32", info_start + #info_bytes)
            info_bytes = info_bytes .. entry.info
        end
        local metadata = table_bytes .. info_bytes
        local payload = record .. name_object .. next_name .. "\0"
        payload = payload .. string.rep("\0", 256 - #payload) .. metadata
        labels.cancel = 3840
        local cancel = bytes("b80100000031d2f00fb111c3")
        return code .. string.rep("\x90", labels.cancel - #code) .. cancel
            .. string.rep("\x90", data_offset - labels.cancel - #cancel) .. payload, labels
    end

    local function read(state, address, size)
        if not integer(address, 0x10000, 0x7fffffffffff - size) or size < 1 or size > 128 then return nil end
        state.read_count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address), state.buffer, size, state.read_count) == 0
            or tonumber(state.read_count[0]) ~= size then return nil end
        return ffi.string(state.buffer, size)
    end
    local function matches(state, at, expected)
        for offset = 0, #expected - 1, 128 do
            local part = expected:sub(offset + 1, offset + 128)
            if read(state, at + offset, #part) ~= part then return false end
        end
        return true
    end
    local function flush(state, address, size)
        return state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", address), size) ~= 0
    end
    local function restore(state)
        state.restore_requested = true
        memory.write(state.data + 92, memory.pack("u32", 1))
        local previous = tonumber(state.cancel(ffi.cast("void *", state.data)))
        local pending = read(state, state.data + 116, 4) == memory.pack("u32", 1)
            or previous == 2
        local restored = true
        for _, hook in ipairs(state.hooks) do
            if pending and hook.address == state.base + observer_site then
                restored = false
            else
            local current = read(state, hook.address, #hook.patch)
            if current == hook.patch then
                memory.write(hook.address, hook.original)
                restored = matches(state, hook.address, hook.original) and flush(state, hook.address, #hook.original) and restored
            else restored = current == hook.original and restored end
            end
        end
        state.restored = restored
        return state.restored and read(state, state.data, 4) == memory.pack("u32", 0)
    end
    function api.arm(request, prefix)
        if installed then return false, "Direct side selection already had its one session lease." end
        if not valid(request, prefix) then return false, "Direct side selection needs a claimed FL27 launch." end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.pack or not memory.unpack or not memory.write or not memory.allocate_codecave then
            return false, "Direct side selection needs Windows Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *name, unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long long GetTickCount64(void);
            unsigned long GetCurrentThreadId(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
            unsigned char RtlAddFunctionTable(void *table, unsigned long entries, unsigned long long base);
        ]]
        local kernel = ffi.load("kernel32")
        local module, path = kernel.GetModuleHandleW(nil), ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = { kernel = kernel, base = pointer(module), process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[128]"), read_count = ffi.new("size_t[1]"), request_id = request.id }
        if not state.base or not wonderkid_game_profile then return false, "No supported executable profile." end
        local profile = wonderkid_game_profile.identify(filename, function(rva, size) return read(state, state.base + rva, size) end)
        if not profile or profile.id ~= "fl27" or profile.checksum ~= 0x1b5af980 then return false, "Direct side selection only supports FL27 27.0.0.0." end
        for _, item in ipairs(signatures) do
            local length, expected, matches = wonderkid_game_profile.comparison_for(item, bytes)
            if not matches(read(state, state.base + item[1], length), length, expected) then return false, "Direct-side native signature mismatch." end
        end
        local allocation = memory.allocate_codecave(reserved)
        local cave, tick = allocation and pointer(allocation), pointer(kernel.GetTickCount64)
        if not cave or not tick then return false, "Could not allocate direct side selection." end
        local stub, labels = make_stub(state.base, cave, tick, request.player_side == "home" and 1 or 2,
            tonumber(kernel.GetTickCount64()), pointer(kernel.GetCurrentThreadId))
        memory.write(cave, stub)
        if not matches(state, cave, stub) or not flush(state, cave, #stub) then return false, "Could not verify direct side selection." end
        -- Do not patch executable sites unless the allocating helper's frame
        -- can be unwound. Never delete this table while the cave can be in use.
        if kernel.RtlAddFunctionTable(ffi.cast("void *", cave + labels.runtime_table), labels.runtime_count, cave) == 0 then
            return false, "Could not register direct-side native unwind metadata."
        end
        state.data, state.unwind_registered = cave + data_offset, true
        state.cancel = ffi.cast("unsigned long (*)(void *)", cave + labels.cancel)
        state.hooks = {}
        for _, item in ipairs({ { observer_site, observer_hex, observer_offset }, { site, original_hex, 0 } }) do
            local original = bytes(item[2])
            local hook = { address = state.base + item[1], original = original,
                patch = jump(cave + item[3]) .. string.rep("\x90", #original - 14) }
            if read(state, hook.address, #original) ~= original then return false, "Side factory changed before installation." end
            state.hooks[#state.hooks + 1] = hook
        end
        installed = state
        for _, hook in ipairs(state.hooks) do
            memory.write(hook.address, hook.patch)
            if not matches(state, hook.address, hook.patch) or not flush(state, hook.address, #hook.patch) then
                restore(state); return false, "Could not install the side factory bypass."
            end
        end
        memory.write(state.data, memory.pack("u32", 1))
        if read(state, state.data, 4) ~= memory.pack("u32", 1) then restore(state); return false, "Could not arm direct side selection." end
        return true
    end
    function api.status()
        if not installed then return { armed = false, completionCount = 0 } end
        if installed.restore_requested and not installed.restored then restore(installed) end
        local raw = read(installed, installed.data, 128)
        if not raw then return { armed = false, unavailable = true } end
        local diagnostics = read(installed, installed.data + 192, 64)
        local function diagnostic(offset)
            return diagnostics and tonumber(memory.unpack("u32", diagnostics:sub(offset + 1, offset + 4))) or nil
        end
        local function get(offset, kind, size) return tonumber(memory.unpack(kind or "u32", raw:sub(offset + 1, offset + (size or 4)))) end
        if get(0) ~= 0 and tonumber(installed.kernel.GetTickCount64()) > get(24, "u64", 8) then restore(installed) end
        local side = get(64)
        return { armed = get(0) ~= 0 and not installed.restored, completionCount = get(4), factoryHits = get(8), failureCode = get(12),
            startTickMs = get(16, "u64", 8), completionTickMs = get(32, "u64", 8), sideReadback = side,
            controllerSide = side == 1 and "home" or side == 2 and "away" or nil, profileId = get(68), controllerIndex = get(72),
            activeMask = get(76), targetTaskVerified = get(88) == 1, logicalCommitCount = get(112),
            logicalCommitTickMs = get(104, "u64", 8), requestId = installed.request_id,
            entryCount = diagnostic(0), guardStage = diagnostic(4), observedMode = diagnostic(8),
            observedNameLength = diagnostic(12), observedNameCapacity = diagnostic(16),
            deviceConnected = diagnostic(20), rejectedGuard = diagnostic(24),
            factoryPending = get(116) == 1, constructorReturns = get(120), returnAcks = get(124),
            observedName = diagnostics and diagnostics:sub(33, 60):gsub("%z.*", "") or nil,
            unwindRegistered = installed.unwind_registered == true, restored = installed.restored == true }
    end
    function api.dispatch_binding(request_id)
        if not installed or installed.request_id ~= request_id or installed.restored then return nil end
        return { requestId = installed.request_id, nativeBuild = "fl27-27.0.0.0", base = installed.base, data = installed.data }
    end
    function api.disarm() return not installed or restore(installed) end
    return api
end)()
