-- FL27 request-bound cold-start TeamSelectExhibition factory replacement.
-- The stock team/club lookup and complete team/roster setter run on the game's
-- factory thread. The next stock competition-design process is constructed
-- instead of the team-selection task. There is no input or UI suppression.
local wonderkid_direct_teams = (function()
    local api, installed = {}, nil
    local site, original_hex = 0xaeb3f0, "40574883ec3048c7442420feffffff"
    local witness_site, witness_hex = 0x12ec09d, "488bc34883c4305bc3cccccccccc"
    local source_name, target_name = "Exhibition/ExhibiTeamSel", "Exhibition/ExhibiChangeCompeDesignKind"
    local witness_offset, cancel_offset, stock_offset = 2048, 2992, 3008
    local data_offset, name_offset, text_offset, table_offset, reservation = 3072, 3200, 3232, 3328, 3392
    local signatures = {
        { 0xaeb3f0, "40574883ec3048c7442420feffffff" },
        { 0xaeb438, "440fb607488bd3488bc8e899f9ffff" },
        { 0x12ec270, 23, "1b8a53a94995046a66b7f75946e62362697f252ff53d5becb35a4cd6baaabcfb" },
        { 0x12ec04c, 21, "52b6c1b5691008944a38d6303e25a1f0cc26c78ef96299a18096699c5626117c" },
        { 0x12ec09d, "488bc34883c4305bc3cccccccccc" },
        { 0x14b6a60, "488b05a9f32402c3" },
        { 0x149a470, "488b05c1a92602c3" },
        { 0x14bca80, 21, "d917b6cb8e1bf07a5c8806fa66e304015b9bdc80a0f8337a5eb4b2dd5b737a2f" },
        { 0x14bc780, 23, "1b6fd16e45b564a1e05cfcc7490e765ef1578aec686bad0f700400521ecb981b" },
        { 0x8e1460, "488b818c020000488902488bc2c3" },
        { 0x1522c30, 28, "21b67e6d39272a2c5fef4453d10cdbb71a3a87d29aba83a139f9f24bc4aa9e28" },
        { 0x152313d, 17, "4b2352de4e3cab496a4df1321d3c96bec07e01902bf43266994466a07586ca9d" },
        -- Sider owns 14c09d0 (its set_teams hook). Verify the stock caller,
        -- then reach that hook naturally through the complete roster setter.
        { 0x1522ceb, 19, "da6a2546767fb90d37212f437b101ca7e4dc2b864e8f4ba6f2ec13190b0e48bd" },
        { 0x150e890, 20, "0952cc08961c6ac96495c077c73d67cd34692ba4d785556b81502f7b57a09d39" },
        { 0xe98c40, "488b0579118602c3" },
        { 0xaebeb4, 31, "ca4b0f566f0b013ccf67bbfb3a86c5fd18645c24bd5336b233079b8e683d97e0" },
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
    local function valid_request(request, prefix)
        return type(request) == "table" and request.native_build == "fl27-27.0.0.0"
            and type(request.id) == "string" and #request.id == 32 and request.id:match("^[0-9a-f]+$") ~= nil
            and integer(request.home_id, 1, 0x3ffff) and integer(request.away_id, 1, 0x3ffff)
            and request.home_id ~= request.away_id and (request.player_side == "home" or request.player_side == "away")
            and type(prefix) == "string" and prefix:match("^Z[A-Z][A-Z][A-Z]$") ~= nil
    end
    local function jump(destination) return bytes("ff2500000000") .. memory.pack("u64", destination) end
    local function make_stub(base, cave, tick, thread_id, home, away, side, started)
        local code, labels, fixups = "", {}, {}
        local data = cave + data_offset
        local function emit(hex) code = code .. bytes(hex) end
        local function q(value) code = code .. memory.pack("u64", value) end
        local function d(value) code = code .. memory.pack("u32", value) end
        local function label(name) labels[name] = #code end
        local function branch(op, name)
            emit(op); fixups[#fixups + 1] = { at = #code, name = name }; d(0)
        end
        local function call(rva) emit("48b8"); q(base + rva); emit("ffd0") end
        local function state() emit("49bb"); q(data) end
        local arguments = "488b4c2448488b5424504c8b4424584c8b4c2460"
        -- Only volatile registers are used. This 104-byte aligned Win64 frame
        -- has registered unwind metadata; native setters may allocate/throw.
        emit("4883ec6848894c244848895424504c894424584c894c2460")
        state(); emit("41833b01"); branch("0f85", "stock")
        emit("488b4c244848837910"); code = code .. string.char(#source_name)
        branch("0f85", "stock")
        emit("48837918"); code = code .. string.char(#source_name); branch("0f82", "stock")
        emit("4881791800100000"); branch("0f87", "stock")
        emit("4c8b114d85d2"); branch("0f84", "stock")
        for index = 1, #source_name do
            emit("41807a"); code = code .. string.char(index - 1, source_name:byte(index)); branch("0f85", "stock")
        end
        emit("41807a"); code = code .. string.char(#source_name, 0); branch("0f85", "stock")
        emit("48b8"); q(tick); emit("ffd0"); state()
        emit("493b4328"); branch("0f87", "expired")
        call(0x149a470); emit("4885c0"); branch("0f84", "stock")
        emit("83b8f000000008"); branch("0f85", "stock")
        call(0x14b6a60); emit("4885c0"); branch("0f84", "stock")
        emit("4889442438488b48484885c9"); branch("0f84", "stock")
        emit("48894c2428488b48504885c9"); branch("0f84", "stock")
        emit("48894c24304c8d9108f3030041807a2c01"); branch("0f85", "stock")
        emit("41807a2d"); code = code .. string.char(side); branch("0f85", "stock")
        emit("41807a4520"); branch("0f83", "stock")
        emit("4180ba8001000000"); branch("0f85", "stock")
        for index = 1, 23 do
            emit("41807a"); code = code .. string.char(0x2d + index, 0); branch("0f85", "stock")
            -- Stock SideSelect configures eight physical devices. Extended
            -- logical slots must be neutral, but their dormant mapping bytes
            -- are not rewritten by its ordinary single-controller commit.
            if index < 8 then
                emit("4180ba"); d(0x180 + index); emit("ff"); branch("0f85", "stock")
            end
        end
        state(); emit("410fb6422d41894318410fb642454189431c")
        call(0xe98c40); emit("4885c0"); branch("0f84", "stock")
        emit("4889442440")
        -- Both club references are proven before mutating either team. The
        -- full stock setter repeats these lookups and builds all roster slots.
        for _, id in ipairs({ home, away }) do
            emit("488b4c2428ba"); d(id * 0x4000); call(0x14bca80)
            emit("4885c0"); branch("0f84", "stock")
            emit("488b908c020000488b4c2428"); call(0x14bc780)
            emit("4885c0"); branch("0f84", "stock")
        end
        -- Claim atomically before any setter can reenter Sider/Lua. Cleanup
        -- atomically cancels state 1; state 2 bridges the durable in-flight
        -- publication so it cannot remove the observer during this window.
        emit("48b8"); q(thread_id); emit("ffd04189c2"); state()
        emit("b801000000ba02000000f0410fb113"); branch("0f85", "stock")
        emit("41c743640100000045895344f041ff430441c70300000000")
        for index, id in ipairs({ home, away }) do
            emit("b9"); d(id * 0x4000); emit("ba"); d(index - 1); emit("4533c0"); call(0x1522c30)
        end
        call(0x14b6a60); emit("483b442438"); branch("0f85", "failed")
        emit("488b4850483b4c2430"); branch("0f85", "failed")
        for index, id in ipairs({ home, away }) do
            emit("8b81"); d(0x35960 + 0x138 + (index - 1) * 0x690)
            emit("25"); d(0xffffc000); emit("3d"); d(id * 0x4000); branch("0f85", "failed")
            emit("c1e80e"); state(); emit("418943"); code = code .. string.char(12 + index * 4)
        end
        -- These are the remaining non-UI writes in TeamSel's stock phase 6.
        emit("488b44244066c780d0d501000000")
        call(0x150e890); emit("83f80a"); branch("0f83", "no_recent")
        emit("488b4c24304863c0c784c1b0300100"); d(home * 0x4000)
        emit("c784c1b4300100"); d(away * 0x4000)
        label("no_recent")
        state(); emit("f041ff4308")
        emit("48b8"); q(tick); emit("ffd0"); state(); emit("49894330")
        emit("41c7434801000000f041ff4358")
        emit(arguments); emit("48b9"); q(cave + name_offset)
        emit("4883c468"); code = code .. jump(base + 0x12ec270)
        label("failed"); state(); emit("41c743400100000041c7436400000000f041ff436c"); branch("e9", "stock")
        label("expired"); emit("b80100000031d2f0410fb113")
        label("stock"); emit(arguments); emit("4883c468"); code = code .. jump(cave + stock_offset)
        for _, fixup in ipairs(fixups) do
            local distance = labels[fixup.name] - fixup.at - 4
            code = code:sub(1, fixup.at) .. memory.pack("u32", distance % 0x100000000) .. code:sub(fixup.at + 5)
        end
        labels.code_end = #code
        assert(#code <= witness_offset, "Direct teams stub exceeds its reservation")
        local factory_code = code
        code, fixups = "", {}
        -- Jumped to from the stock constructor's epilogue. RBX is its object;
        -- its original 48-byte frame and saved RBX are still on the stack.
        -- The observer has registered metadata for both that inherited frame
        -- and its own 32-byte shadow space, including partial prologue unwind.
        emit("4883ec20"); state()
        emit("41837b4801"); branch("0f85", "witness_return")
        emit("41837b0801"); branch("0f85", "witness_return")
        emit("41837b0c00"); branch("0f85", "witness_return")
        emit("49ba"); q(base + 0x28c62a8); emit("4c3913"); branch("0f85", "witness_return")
        emit("48837b18"); code = code .. string.char(#target_name); branch("0f85", "witness_return")
        emit("48837b20"); code = code .. string.char(#target_name); branch("0f82", "witness_return")
        emit("4c8b53084d85d2"); branch("0f84", "witness_return")
        for index = 1, #target_name do
            emit("41807a"); code = code .. string.char(index - 1, target_name:byte(index)); branch("0f85", "witness_return")
        end
        emit("48b8"); q(thread_id); emit("ffd0"); state()
        emit("413b4344"); branch("0f85", "witness_return")
        -- Object identity belongs to this invocation even when construction
        -- outlives the deadline or cancellation. Publish it for class-safe
        -- dispatch, while keeping success proof separate from this return.
        emit("49895b38f041ff436041c7434800000000")
        emit("48b8"); q(tick); emit("ffd0"); state()
        emit("493b4328"); branch("0f87", "witness_failed")
        emit("41837b6800"); branch("0f85", "witness_failed")
        emit("49894350f041ff430c"); branch("e9", "witness_return")
        label("witness_failed"); emit("41c7434001000000")
        label("witness_return"); emit("488bc34883c4505bc3")
        for _, fixup in ipairs(fixups) do
            local distance = labels[fixup.name] - fixup.at - 4
            code = code:sub(1, fixup.at) .. memory.pack("u32", distance % 0x100000000) .. code:sub(fixup.at + 5)
        end
        labels.witness_end = witness_offset + #code
        assert(#code <= cancel_offset - witness_offset, "Direct teams observer exceeds its reservation")
        local witness = code
        -- active, attempts, commits, redirects, home/away readback, side/profile;
        -- start/deadline/commit ticks, next task pointer, failed flag.
        local data_bytes = string.rep("\0", 32) .. memory.pack("u64", started)
            .. memory.pack("u64", started + 90000) .. string.rep("\0", 80)
        local name = memory.pack("u64", cave + text_offset) .. string.rep("\0", 8)
            .. memory.pack("u64", #target_name) .. memory.pack("u64", #target_name)
        local thunk = bytes(original_hex) .. jump(base + site + #bytes(original_hex))
        -- Leaf CAS(active, 1, 0): it changes no stack/nonvolatile register and
        -- needs no unwind entry. State 2 is preserved for deferred cleanup.
        local cancel = bytes("b80100000031d2f00fb111c3")
        local payload = factory_code .. string.rep("\x90", witness_offset - #factory_code)
            .. witness .. string.rep("\x90", cancel_offset - witness_offset - #witness)
            .. cancel .. string.rep("\x90", stock_offset - cancel_offset - #cancel)
            .. thunk .. string.rep("\x90", data_offset - stock_offset - #thunk)
            .. data_bytes .. name .. target_name .. string.rep("\0", table_offset - text_offset - #target_name)
        -- RUNTIME_FUNCTION[2], then aligned UNWIND_INFO. The wrapper has one
        -- ALLOC_SMALL104 operation. The observer has ALLOC_SMALL32 plus the
        -- inherited ALLOC_SMALL48 and PUSH_NONVOL(RBX), at prologue offset 0.
        local unwind = memory.pack("u32", 0) .. memory.pack("u32", labels.code_end) .. memory.pack("u32", table_offset + 24)
            .. memory.pack("u32", witness_offset) .. memory.pack("u32", labels.witness_end) .. memory.pack("u32", table_offset + 32)
            .. bytes("0104010004c20000") .. bytes("010403000432005200300000")
        return payload .. unwind .. string.rep("\0", reservation - #payload - #unwind), labels
    end
    local function read(state, at, size)
        if not integer(at, 0x10000, 0x7fffffffffff - size) or not integer(size, 1, 4096) then return nil end
        state.count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", at), state.buffer, size, state.count) == 0
            or tonumber(state.count[0]) ~= size then return nil end
        return ffi.string(state.buffer, size)
    end
    local function flush(state, at, size)
        return state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", at), size) ~= 0
    end
    local function restore(state)
        state.stopRequested = true
        memory.write(state.data + 104, memory.pack("u32", 1))
        if read(state, state.data + 104, 4) ~= memory.pack("u32", 1) then return false end
        state.cancel(ffi.cast("void *", state.data))
        local raw = read(state, state.data, 112)
        if not raw then return false end
        local active = tonumber(memory.unpack("u32", raw:sub(1, 4)))
        local in_flight = tonumber(memory.unpack("u32", raw:sub(101, 104)))
        if active ~= 0 or in_flight ~= 0 then return false end
        local restored = true
        for _, item in ipairs(state.sites) do
            local current = read(state, item.target, #item.patch)
            if current == item.patch then
                memory.write(item.target, item.original)
                current = read(state, item.target, #item.original)
            end
            restored = current == item.original and flush(state, item.target, #item.original) and restored
        end
        state.restored = restored
        return state.restored
    end
    function api.arm(request, prefix)
        if installed or not valid_request(request, prefix) then return false, "Direct teams needs one claimed FL27 launch." end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit") or not wonderkid_game_profile
            or not memory or not memory.allocate_codecave or not memory.write or not memory.pack or not memory.unpack then
            return false, "Direct teams requires the Sider native extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *name, unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long long GetTickCount64(void);
            unsigned long GetCurrentThreadId(void);
            unsigned char RtlAddFunctionTable(void *table, unsigned long count, unsigned long long base);
            int ReadProcessMemory(void *process, const void *at, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *at, size_t size);
        ]]
        local kernel = ffi.load("kernel32")
        local module, name = kernel.GetModuleHandleW(nil), ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, name, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(name, length):match("[^\\/]+$")
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[4096]"), count = ffi.new("size_t[1]"), requestId = request.id }
        if not state.base then return false, "Direct teams executable unavailable." end
        local profile = wonderkid_game_profile.identify(filename, function(rva, size) return read(state, state.base + rva, size) end)
        if not profile or profile.id ~= "fl27" or profile.native_build ~= request.native_build
            or profile.checksum ~= 0x1b5af980 then return false, "Direct teams executable mismatch." end
        for _, item in ipairs(signatures) do
            local length, expected, matches = wonderkid_game_profile.comparison_for(item, bytes)
            if not matches(read(state, state.base + item[1], length), length, expected) then return false, "Direct teams native signature mismatch." end
        end
        local allocation = memory.allocate_codecave(reservation)
        local cave, tick, thread_id = allocation and pointer(allocation), pointer(kernel.GetTickCount64), pointer(kernel.GetCurrentThreadId)
        if not cave or not tick or not thread_id then return false, "Direct teams allocation unavailable." end
        local payload = make_stub(state.base, cave, tick, thread_id, request.home_id, request.away_id,
            request.player_side == "home" and 1 or 2, tonumber(kernel.GetTickCount64()))
        state.data = cave + data_offset
        state.cancel = ffi.cast("uint32_t (*)(void *)", cave + cancel_offset)
        state.sites = {
            { target = state.base + witness_site, original = bytes(witness_hex), patch = jump(cave + witness_offset) },
            { target = state.base + site, original = bytes(original_hex), patch = jump(cave) .. "\x90" },
        }
        memory.write(cave, payload)
        if read(state, cave, #payload) ~= payload or not flush(state, cave, #payload) then return false, "Direct teams code verification failed." end
        -- Both cave memory and its dynamic function table stay allocated for
        -- process lifetime: another thread may already be inside the cave.
        if kernel.RtlAddFunctionTable(ffi.cast("void *", cave + table_offset), 2, cave) == 0 then
            return false, "Direct teams unwind registration failed."
        end
        state.unwindRegistered = true
        installed = state
        for _, item in ipairs(state.sites) do
            if read(state, item.target, #item.original) ~= item.original then
                restore(state); return false, "Direct teams native site changed."
            end
            memory.write(item.target, item.patch)
            if read(state, item.target, #item.patch) ~= item.patch or not flush(state, item.target, #item.patch) then
                restore(state); return false, "Direct teams native installation failed."
            end
        end
        memory.write(state.data, memory.pack("u32", 1))
        if read(state, state.data, 4) ~= memory.pack("u32", 1) then restore(state); return false, "Direct teams lease failed." end
        return true
    end
    function api.status()
        if not installed then return { armed = false, commits = 0, redirects = 0 } end
        local raw = read(installed, installed.data, 112)
        if not raw then return { armed = false, unavailable = true } end
        local function n(kind, at, size) return tonumber(memory.unpack(kind, raw:sub(at + 1, at + size))) end
        if installed.stopRequested or n("u32", 0, 4) == 1 and tonumber(installed.kernel.GetTickCount64()) > n("u64", 40, 8) then
            restore(installed); raw = read(installed, installed.data, 112) or raw
        end
        return { requestId = installed.requestId, armed = n("u32", 0, 4) == 1, attempts = n("u32", 4, 4),
            commits = n("u32", 8, 4), redirects = n("u32", 12, 4), homeTeamId = n("u32", 16, 4), awayTeamId = n("u32", 20, 4),
            controllerSide = n("u32", 24, 4), profileId = n("u32", 28, 4), startTickMs = n("u64", 32, 8),
            commitTickMs = n("u64", 48, 8), nextTask = n("u64", 56, 8), failed = n("u32", 64, 4) ~= 0,
            createdTickMs = n("u64", 80, 8), factoryRequests = n("u32", 88, 4),
            constructorReturns = n("u32", 96, 4), inFlight = n("u32", 100, 4) ~= 0,
            cancelRequested = n("u32", 104, 4) ~= 0, returnAcknowledgments = n("u32", 108, 4),
            unwindRegistered = installed.unwindRegistered == true, restored = installed.restored == true }
    end
    -- The shared post-factory adapter reads this same owned witness record;
    -- it never infers a process task from its vtable or name alone.
    function api.dispatch_binding(request_id)
        if not installed or installed.requestId ~= request_id or installed.restored then return nil end
        return { requestId = installed.requestId, nativeBuild = "fl27-27.0.0.0",
            base = installed.base, data = installed.data }
    end
    function api.disarm() return not installed or restore(installed) end
    return api
end)()
