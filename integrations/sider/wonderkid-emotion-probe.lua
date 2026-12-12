-- Optional private-desktop diagnostics. This observes constant-table requests;
-- it never edits the manager, tables, player state, return values or modifiers.
-- The coordinator must first consume/validate its owned launch claim, then opt
-- in explicitly. Absence of observations is not proof of global inactivity.
local wonderkid_emotion_probe = (function()
    local probe, installed, declarations = {}, nil, false
    local site = 0x1e5ca20
    local original_hex = "@WK_LOCAL_1c50fd29ad0c5838702597016301a4ba2e4307fd6869ae493ae77cf7e3408a33_SPACE@"
    local counter_limit = 1000000
    local signatures = {
        { site, original_hex },
        { 0x1e5ca30, 22, "d040d607c832a441e6e7b17a4c3fabcbc8b5c854294e93127a9f21eacb817620" },
        { 0x1e5ca46, 27, "936e936076056c4eabbcc813780352bc2ff6e5e60a74cae0d1ebef680a1e458f" },
        { 0x1e5d4c0, 20, "b2b7d31433377c05590d31f7fb8e6e73c18020baebe29d9dfe5cd7a24afd3221" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= maximum and value == math.floor(value)
    end
    local function token(value, length)
        return type(value) == "string" and #value == length and value:match("^[0-9a-f]+$") ~= nil
    end
    local function valid_request(request, options)
        return type(request) == "table" and token(request.id, 32)
            and type(options) == "table" and options.enabled == true and options.requestId == request.id
            and token(options.nonce, 32) and type(options.backgroundDesktop) == "string"
            and wonderkid_game_profile ~= nil
            and wonderkid_game_profile.desktop_matches(options.backgroundDesktop, request.native_build or "fl26-26.2.0.3")
    end
    local function pointer(value)
        local number = tonumber(ffi.cast("uintptr_t", value))
        return integer(number, 0x10000, 0x7fffffffffff) and number or nil
    end
    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or not integer(length, 1, 4096) then return nil end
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
    local function bind_apis(kernel, user)
        -- Stock Sider memory.lua has earlier, process-wide FFI declarations:
        -- VirtualQuery takes its own typed structure, and VirtualProtect is
        -- declared bool. Bind their documented Win64 ABI locally so the first
        -- declaration cannot change our argument conversion or BOOL handling.
        -- This only types function pointers; it does not patch either API.
        return {GetThreadDesktop=user.GetThreadDesktop,
            GetUserObjectInformationA=user.GetUserObjectInformationA,
            GetCurrentThreadId=kernel.GetCurrentThreadId,
            ReadProcessMemory=kernel.ReadProcessMemory,
            VirtualQuery=ffi.cast("size_t (*)(void *, void *, size_t)", kernel.VirtualQuery),
            VirtualAlloc=kernel.VirtualAlloc, VirtualFree=kernel.VirtualFree,
            VirtualProtect=ffi.cast("int (*)(void *, size_t, unsigned long, unsigned long *)", kernel.VirtualProtect),
            FlushInstructionCache=kernel.FlushInstructionCache}
    end
    local function private_desktop(state, expected)
        local desktop = state.kernel.GetThreadDesktop(state.kernel.GetCurrentThreadId())
        if desktop == nil then return false end
        local name, needed = ffi.new("char[128]"), ffi.new("unsigned long[1]")
        if state.kernel.GetUserObjectInformationA(desktop, 2, name, 128, needed) == 0 then return false end
        local length = tonumber(needed[0])
        return integer(length, 2, 128) and ffi.string(name, length - 1) == expected
    end
    local function allocate_near(state, size)
        -- The only changed native instruction must be the complete five-byte
        -- first MOV. A rel32 jump needs a cave within 2GB. Keep every subsequent
        -- prologue byte intact for threads already beyond that first MOV.
        if size > 4096 then return nil end
        local target = state.base + site
        local cursor = math.ceil((state.base + 0x1b9a6000) / 65536) * 65536
        local upper = math.min(target + 5 + 0x7fffffff, 0x7fffffffffff - 4096)
        local info = ffi.new("wonderkid_emotion_memory_info[1]")
        if ffi.sizeof(info[0]) ~= 48 then return nil end
        for _ = 1, 128 do
            if cursor > upper then return nil end
            -- Sider may predeclare this input as void*. A mutable pointer is
            -- accepted by both declarations; no memory is written by this API.
            if state.kernel.VirtualQuery(ffi.cast("void *",cursor),info,48) ~= 48 then return nil end
            local first = pointer(info[0].base)
            local length = tonumber(info[0].region_size)
            if not first or not integer(length,1,0x7fffffffffff-first) then return nil end
            local last = first + length
            local candidate = math.ceil(math.max(cursor,first)/65536)*65536
            if tonumber(info[0].state)==0x10000 and candidate <= upper and candidate+4096 <= last then
                local allocation = state.kernel.VirtualAlloc(ffi.cast("void *",candidate),4096,0x3000,0x40)
                local address = allocation and pointer(allocation)
                if address == candidate then return address end
                if address then state.kernel.VirtualFree(allocation,0,0x8000) end
            end
            if last <= cursor then return nil end
            cursor = math.ceil(last/65536)*65536
        end
        return nil
    end

    local function make_stub(base)
        local code, labels, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(name) labels[name] = #code end
        local function field(name, format, number)
            mark(name); code = code .. memory.pack(format, number)
        end
        local function relative(hex, name)
            emit(hex); local at = #code; code = code .. memory.pack("i32", 0)
            fixups[#fixups + 1] = {at=at, finish=#code, name=name}
        end
        -- No native calls, no game pointer dereferences. Preserve every touched
        -- GPR and RFLAGS, including the original caller's stack return address.
        emit("9c 50 41 52 41 53")
        relative("4c 8d 1d", "enabled")
        emit("41 83 3b 01"); relative("0f 85", "restore")
        emit("83 fa 18"); relative("0f 84", "table24")
        emit("83 fa 33"); relative("0f 85", "restore")
        relative("4c 8d 1d", "count51"); relative("e9", "record")
        mark("table24"); relative("4c 8d 1d", "count24")
        mark("record")
        -- Bounded atomic count; aligned last-caller qword is diagnostic only.
        emit("41 8b 03")
        mark("retry")
        emit("3d"); code = code .. memory.pack("u32", counter_limit)
        relative("0f 83", "restore")
        emit("44 8d 50 01 f0 45 0f b1 13")
        relative("0f 85", "retry")
        emit("4c 8b 54 24 20 4d 89 53 08")
        -- Eight caller buckets, populated with atomic pointer claims. A full
        -- histogram increments droppedCalls; it never allocates or blocks.
        for index = 0, 7 do
            local offset = 16 + index * 16
            local suffix = tostring(index)
            emit("49 8b 83"); code = code .. memory.pack("u32", offset)
            emit("4c 39 d0"); relative("0f 84", "bucket" .. suffix)
            emit("48 85 c0"); relative("0f 85", "next" .. suffix)
            emit("f0 4d 0f b1 93"); code = code .. memory.pack("u32", offset)
            relative("0f 84", "bucket" .. suffix)
            emit("4c 39 d0"); relative("0f 85", "next" .. suffix)
            mark("bucket" .. suffix)
            emit("f0 41 ff 83"); code = code .. memory.pack("u32", offset + 8)
            relative("e9", "restore")
            mark("next" .. suffix)
        end
        emit("f0 41 ff 43 04")
        mark("restore")
        emit("41 5b 41 5a 58 9d")
        emit(original_hex)
        relative("ff 25", "resume")
        -- Install an aligned 16-byte word with compare/exchange. Only its first
        -- complete five-byte instruction changes; bytes5..15 remain stock.
        -- ABI: RCX=destination, RDX=expected16, R8=desired16 -> EAX=success.
        mark("atomic_entry")
        emit("53 49 89 c9 49 89 d2 49 8b 02 49 8b 52 08 49 8b 18 49 8b 48 08 f0 49 0f c7 09 0f 94 c0 0f b6 c0 5b c3")
        mark("code_end")
        while #code % 16 ~= 0 do emit("90") end
        field("resume", "u64", base + site + 16)
        field("padding", "u64", 0)
        field("enabled", "u32", 0)
        field("closed", "u32", 0)
        field("reserved", "u64", 0)
        for _, index in ipairs({24,51}) do
            field("count" .. index, "u32", 0); field("dropped" .. index, "u32", 0); field("caller" .. index, "u64", 0)
            for bucket = 0, 7 do
                field("caller" .. index .. "_" .. bucket, "u64", 0)
                field("count" .. index .. "_" .. bucket, "u32", 0)
                field("padding" .. index .. "_" .. bucket, "u32", 0)
            end
        end
        for _, fixup in ipairs(fixups) do
            local offset = assert(labels[fixup.name]) - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", offset) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end

    local function exchange(state, expected, replacement)
        local target = state.base + site
        if target % 16 ~= 0 then return false, "The diagnostic getter is not aligned." end
        local old, discarded = ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]")
        if state.kernel.VirtualProtect(ffi.cast("void *", target), 16, 0x40, old) == 0 then
            return false, "Could not protect the diagnostic getter entry."
        end
        local before, after = ffi.new("uint8_t[16]"), ffi.new("uint8_t[16]")
        ffi.copy(before, expected, 16); ffi.copy(after, replacement, 16)
        local atomic = ffi.cast("int (*)(void *, const void *, const void *)", state.cave + state.labels.atomic_entry)
        local changed = atomic(ffi.cast("void *", target), before, after) ~= 0
        local protection_restored = state.kernel.VirtualProtect(ffi.cast("void *", target), 16, old[0], discarded) ~= 0
        local flushed = state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", target), 16) ~= 0
        return changed and protection_restored and flushed,
            not changed and "The diagnostic getter changed before installation." or "Could not finalize the diagnostic entry.", changed
    end

    function probe.arm(request, options)
        if installed then return false, "The emotion probe was already installed this session." end
        if not valid_request(request, options) then return false, "An explicit owned background-probe claim is required." end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit") or not memory
            or not memory.pack or not memory.unpack or not memory.write then
            return false, "The emotion probe requires Windows Sider LuaJIT."
        end
        if not declarations then ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *filename, unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long GetCurrentThreadId(void);
            void *GetThreadDesktop(unsigned long threadId);
            int GetUserObjectInformationA(void *object, int index, void *output, unsigned long size, unsigned long *needed);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
            int VirtualProtect(void *address, size_t size, unsigned long protect, unsigned long *previous);
            int IsProcessorFeaturePresent(unsigned long feature);
            typedef struct {
                void *base; void *allocation_base; unsigned long allocation_protect; unsigned long alignment1;
                size_t region_size; unsigned long state; unsigned long protect; unsigned long type; unsigned long alignment2;
            } wonderkid_emotion_memory_info;
            size_t VirtualQuery(void *address, void *info, size_t length);
            void *VirtualAlloc(void *address, size_t size, unsigned long allocationType, unsigned long protect);
            int VirtualFree(void *address, size_t size, unsigned long freeType);
        ]]; declarations = true end
        local kernel, user = ffi.load("kernel32"), ffi.load("user32")
        local module = kernel.GetModuleHandleW(nil)
        local path = ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        -- Sider's module sandbox omits setmetatable/pcall. Bind only the
        -- reviewed APIs explicitly; user-object functions come from user32.
        local apis = bind_apis(kernel, user)
        local state = {base=pointer(module), kernel=apis, process=kernel.GetCurrentProcess(),
            read_buffer=ffi.new("uint8_t[4096]"), read_count=ffi.new("size_t[1]")}
        if not state.base or not exact_executable(state, filename)
            or kernel.IsProcessorFeaturePresent(14) == 0 or not private_desktop(state, options.backgroundDesktop) then
            return false, "The emotion probe requires the exact build and its claimed private desktop."
        end
        local profile = wonderkid_game_profile.current()
        if not profile or profile.native_build ~= (request.native_build or "fl26-26.2.0.3") then
            return false, "The emotion probe request does not match the running Football Life build."
        end
        local stub, labels = make_stub(state.base)
        local cave = allocate_near(state,#stub)
        if not cave then return false, "Could not allocate a nearby emotion probe without changing the native prologue tail." end
        memory.write(cave, stub)
        if read(state, cave, #stub) ~= stub or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the emotion probe code."
        end
        state.cave, state.labels, state.request_id = cave, labels, request.id
        local original = bytes(original_hex)
        local distance = cave - (state.base + site + 5)
        local patch = bytes("e9") .. memory.pack("i32", distance) .. original:sub(6)
        local ok, reason, changed = exchange(state, original, patch)
        if not ok then
            -- CAS rollback affects only our own full patch. Never free the cave:
            -- another thread may already be executing its stock-preserving path.
            if changed then exchange(state, patch, original) end
            return false, reason
        end
        installed = state
        return true
    end
    function probe.enable(request_id)
        if not installed or installed.closed or request_id ~= installed.request_id then return false end
        memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 1))
        return read(installed, installed.cave + installed.labels.enabled, 4) == memory.pack("u32", 1)
    end
    function probe.mark_playing(request_id)
        if not installed or installed.closed or installed.setup or request_id ~= installed.request_id then return false end
        local snapshot = probe.status()
        if snapshot.state ~= "armed" then return false end
        installed.setup = {table24=snapshot.table24, table51=snapshot.table51}
        return true
    end
    function probe.disarm()
        if installed then
            installed.closed = true
            memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 0))
        end
    end
    function probe.status()
        if not installed then return {state="unavailable"} end
        local raw = read(installed, installed.cave + installed.labels.enabled, 304)
        if not raw then return {state="unavailable", requestId=installed.request_id} end
        local function observation(offset)
            local count, caller = value(raw, "u32", offset, 4), value(raw, "u64", offset + 8, 8)
            local callers = {}
            for bucket = 0, 7 do
                local address = value(raw,"u64",offset + 16 + bucket * 16,8)
                local calls = value(raw,"u32",offset + 24 + bucket * 16,4)
                if address ~= 0 and calls > 0 then
                    local in_game = address >= installed.base and address < installed.base + 0x1b9a6000
                    callers[#callers + 1] = {rva=integer(address,installed.base,installed.base + 0x1b9a6000 - 1)
                        and address - installed.base or nil, calls=calls,
                        inGame=in_game, address=not in_game and address or nil}
                end
            end
            return {calls=count, lastCallerRva=count > 0 and integer(caller, installed.base, installed.base + 0x1b9a6000 - 1)
                and caller - installed.base or nil, callerInGame=count > 0 and caller >= installed.base
                and caller < installed.base + 0x1b9a6000, limitReached=count >= counter_limit,
                callers=callers, droppedCalls=value(raw,"u32",offset+4,4)}
        end
        local total24, total51 = observation(16), observation(160)
        local function difference(total, previous)
            local result = {calls=math.max(0,total.calls-previous.calls), callers={},
                droppedCalls=math.max(0,total.droppedCalls-previous.droppedCalls)}
            for _, caller in ipairs(total.callers) do
                local before = 0
                for _, old in ipairs(previous.callers) do
                    if old.rva == caller.rva and old.inGame == caller.inGame and old.address == caller.address then before = old.calls; break end
                end
                if caller.calls > before then result.callers[#result.callers+1] = {
                    rva=caller.rva,inGame=caller.inGame,address=caller.address,calls=caller.calls-before} end
            end
            return result
        end
        return {state=value(raw,"u32",0,4)==1 and "armed" or "inactive", requestId=installed.request_id,
            table24=total24, table51=total51, observationOnly=true,
            phase=installed.setup and "playing" or "setup", setup=installed.setup,
            playing=installed.setup and {table24=difference(total24,installed.setup.table24),
                table51=difference(total51,installed.setup.table51)} or nil,
            phaseBoundary="coordinator-snapshot"}
    end
    return probe
end)()
