-- Request-owned FL27 Kick Off exit confirmation. Reuse the native Yes/No
-- dialog (including its default No and controller input); consume its reply
-- before the skipped team-selection flow can be entered.
local wonderkid_kickoff_exit = (function()
    local api, installed, result_menu, menu_policy = {}, nil, nil, nil
    local prompt_site, prompt_hex = 0xaa78f3, "@WK_LOCAL_27aa7d0953849091b1dbd677ca39523f47cce21e1910f3d367e4be6437097495_HEX@"
    local reply_site, reply_hex = 0xaa5e58, "@WK_LOCAL_920897a957c333cf69fec7a0cf6cdca3c20b118abac14243b0f6ffc8d1d28950_HEX@"
    local data_offset, reservation = 1024, 1088
    local signatures = {
        { 0xaa7860, "@WK_LOCAL_0aa0b955d5c2e0894ae36e34ad12864217d0e68b93f8b66c9e3a2ecad3b8f52e_HEX@" },
        { 0xaa78cb, "@WK_LOCAL_d5f9ef130baaf4926e20bee6971c3a5d89a89ceed13c390244dd26dd1ea2704c_HEX@" },
        { 0xaa78f3, "@WK_LOCAL_27aa7d0953849091b1dbd677ca39523f47cce21e1910f3d367e4be6437097495_HEX@" },
        { 0xaa790c, "@WK_LOCAL_a03da6a0710231868896baded35b74b71362c7dfa4fbccef2c385b3d12a44be8_HEX@" },
        { 0xaa5e4e, "4883bb6001000000744f" },
        { 0xaa5e58, "@WK_LOCAL_920897a957c333cf69fec7a0cf6cdca3c20b118abac14243b0f6ffc8d1d28950_HEX@" },
        { 0xaa5ed5, "@WK_LOCAL_ca2b78269026b4f7e71dab727d815a522e8ad792b9f2eb8156b2b8e468f9696c_HEX@" },
        { 0x149a470, "488b05c1a92602c3" },
        { 0xaaf255, "ba59012c01488bcbe89e8a3900" }, -- stock Exit Game message ID
    }
    local function bytes(hex)
        return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function jump(at) return bytes("ff2500000000") .. memory.pack("u64", at) end
    local function builder()
        local code, labels, fixups = "", {}, {}
        local function emit(raw) code = code .. raw end
        local function mark(name) labels[name] = #code end
        local function branch(hex, name)
            emit(bytes(hex)); fixups[#fixups + 1] = { at = #code, name = name }; emit(memory.pack("u32", 0))
        end
        local function address(hex, value, name)
            emit(bytes(hex)); if name then mark(name) end; emit(memory.pack("u64", value))
        end
        local function finish()
            for _, fix in ipairs(fixups) do
                local delta = (labels[fix.name] - fix.at - 4) % 0x100000000
                code = code:sub(1, fix.at) .. memory.pack("u32", delta) .. code:sub(fix.at + 5)
            end
            assert(#code <= 512, "Kick Off exit hook exceeds reservation")
            return code .. string.rep("\x90", 512 - #code), labels
        end
        return emit, mark, branch, address, finish
    end
    local function make_stub(base, cave)
        local data = cave + data_offset
        local emit, mark, branch, address, finish = builder()
        -- The replaced stock call is inside an already aligned native frame.
        emit(bytes("4883ec20")); address("48b8", base + 0x149a470, "manager_getter")
        emit(bytes("ffd04883c420")); address("49bb", data)
        emit(bytes("41833b01")); branch("0f85", "stock")
        emit(bytes("49395b08")); branch("0f85", "stock")
        emit(bytes("4885c0")); branch("0f84", "stock")
        emit(bytes("83b8f000000008")); branch("0f85", "stock")
        address("49ba", base + 0x266b9f0); emit(bytes("4c3913")); branch("0f85", "stock")
        emit(bytes("4c8b93600100004d85d2")); branch("0f84", "stock")
        emit(bytes("49895b104d895318f041ff4320ba59012c01")); branch("e9", "resume")
        mark("stock"); emit(bytes("4885c0")); branch("0f84", "no_manager")
        emit(bytes(prompt_hex):sub(6)); branch("e9", "resume") -- stock call already executed above
        mark("no_manager"); emit(bytes("baaf00ca00"))
        mark("resume"); emit(jump(base + 0xaa790c))
        local prompt, prompt_labels = finish()
        emit, mark, branch, address, finish = builder()
        address("49bb", data)
        emit(bytes("49395b10")); branch("0f85", "stock")
        emit(bytes("4c8b93600100004d3b5318")); branch("0f85", "stock")
        -- Only this exact dialog's reply is consumed. Clear native ownership
        -- exactly as stock does; No/Back never latch a flow transition.
        emit(bytes("48c783600100000000000049c743100000000049c7431800000000"))
        emit(bytes("83fe01")); branch("0f85", "no")
        emit(bytes("f041ff432441833b01")); branch("0f85", "done")
        emit(bytes("41c7432c01000000")); branch("e9", "done")
        mark("no"); emit(bytes("f041ff4328"))
        mark("done"); emit(jump(base + 0xaa5ed5))
        mark("stock"); emit(bytes("48c783600100000000000083fe01"))
        branch("0f85", "stock_no"); emit(jump(base + 0xaa5e68))
        mark("stock_no"); emit(jump(base + 0xaa5ed5))
        local reply, reply_labels = finish()
        return prompt .. reply .. string.rep("\0", 64), { prompt = prompt_labels, reply = reply_labels }
    end
    local function pointer(value) return tonumber(ffi.cast("uintptr_t", value)) end
    local function read(state, at, size)
        if type(at) ~= "number" or at < 0x10000 or at > 0x7fffffffffff - size or size < 1 or size > 128 then return nil end
        state.count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", at), state.buffer, size, state.count) == 0
            or tonumber(state.count[0]) ~= size then return nil end
        return ffi.string(state.buffer, size)
    end
    local function field(state, offset, kind, size)
        local raw = read(state, state.data + offset, size)
        return raw and tonumber(memory.unpack(kind, raw))
    end
    local function write(state, offset, kind, value) memory.write(state.data + offset, memory.pack(kind, value)) end
    local function flush(state, at, size)
        return state.kernel.FlushInstructionCache(state.process, ffi.cast("const void *", at), size) ~= 0
    end
    local function restore_protection(state)
        local pending = state.pending_protection
        if not pending then return true end
        local ignored = ffi.new("unsigned long[1]")
        if state.protect(ffi.cast("void *", pending.at), pending.size, pending.previous, ignored) == 0 then return false end
        state.pending_protection = nil
        return true
    end
    local function write_code(state, at, value)
        -- Sider's real module sandbox does not provide pcall. Its memory.write
        -- throws on VirtualProtect failure, so transactions use Win32 status
        -- returns and owned readback instead. Always restore page protection,
        -- including a failed/partial write, before touching another site.
        if not restore_protection(state) then return false end
        local previous, written = ffi.new("unsigned long[1]"), ffi.new("size_t[1]")
        if state.protect(ffi.cast("void *", at), #value, 0x40, previous) == 0 then return false end
        state.pending_protection = {at=at,size=#value,previous=tonumber(previous[0])}
        local copied = state.kernel.WriteProcessMemory(state.process, ffi.cast("void *", at), value, #value, written) ~= 0
            and tonumber(written[0]) == #value
        local protected = restore_protection(state)
        return copied and protected and read(state, at, #value) == value and flush(state, at, #value)
    end
    local function wide(text)
        local value = ffi.new("wchar_t[?]", #text + 1)
        for index = 1, #text do value[index - 1] = text:byte(index) end
        return value
    end
    local function bind_sider(state)
        local win = state.wide_api or state.kernel
        local module = win.GetModuleHandleW(wide("sider.dll"))
        if pointer(module) == 0 then return nil end
        local expected = ffi.new("wchar_t[1024]")
        local length = tonumber(win.GetModuleFileNameW(module, expected, 1024))
        if length < 10 or length >= 1024 then return nil end
        -- Keep the Unicode directory intact; only replace the exact DLL suffix.
        for index = 1, 9 do
            local ch = tonumber(expected[length - 10 + index])
            if ch >= 65 and ch <= 90 then ch = ch + 32 end
            if ch ~= ("sider.dll"):byte(index) then return nil end
        end
        expected[length - 3], expected[length - 2], expected[length - 1] = 101, 120, 101
        local previous, owner = nil, nil
        for _ = 1, 16 do
            local window = state.user.FindWindowExW(nil, previous, wide("SDR7CL64"), nil)
            if pointer(window) == 0 then break end
            previous = window
            local pid = ffi.new("unsigned long[1]")
            if state.user.GetWindowThreadProcessId(window, pid) ~= 0 and pid[0] ~= 0
                and pid[0] ~= state.kernel.GetCurrentProcessId() then
                -- Retain an OS process handle, so PID/HWND reuse cannot redirect
                -- a later confirmation to another process. No name-wide kill.
                local process = state.kernel.OpenProcess(0x101001, 0, pid[0])
                if pointer(process) ~= 0 then
                    local actual, size = ffi.new("wchar_t[1024]"), ffi.new("unsigned long[1]", 1024)
                    local matches = win.QueryFullProcessImageNameW(process, 0, actual, size) ~= 0
                        and size[0] == length and win.CompareStringOrdinal(expected, length, actual, length, 1) == 2
                        and state.kernel.WaitForSingleObject(process, 0) == 258
                    if matches then
                        if owner then
                            state.kernel.CloseHandle(process); state.kernel.CloseHandle(owner.process); return nil
                        end
                        owner = { window = window, pid = tonumber(pid[0]), process = process }
                    else state.kernel.CloseHandle(process) end
                end
            end
        end
        return owner
    end
    local function close_sider(state)
        local owner = state.sider
        if not owner then return false end
        local win = state.wide_api or state.kernel
        if state.kernel.WaitForSingleObject(owner.process, 0) == 0 then
            owner.closed, owner.method = true, "already-exited"; return true
        end
        local pid, class = ffi.new("unsigned long[1]"), ffi.new("wchar_t[32]")
        local same_window = state.user.GetWindowThreadProcessId(owner.window, pid) ~= 0 and tonumber(pid[0]) == owner.pid
            and state.user.GetClassNameW(owner.window, class, 32) == 8
            and win.CompareStringOrdinal(class, 8, wide("SDR7CL64"), 8, 1) == 2
        -- Sider 7.3.3's own SIDER_MSG_EXIT is WM_USER + 1. Let its message
        -- handler unhook and finish before ending PES without DLL detach.
        if same_window and state.user.PostMessageW(owner.window, 0x401, 0, 0) ~= 0
            and state.kernel.WaitForSingleObject(owner.process, 1500) == 0 then
            owner.closed, owner.method = true, "sider-exit-message"; return true
        end
        -- A hung Sider must not remain behind. This handle was bound to the
        -- loaded sider.dll's sibling executable while arming this request.
        if state.kernel.WaitForSingleObject(owner.process, 0) == 0 then
            owner.closed, owner.method = true, "sider-exit-message"; return true
        end
        if state.kernel.TerminateProcess(owner.process, 0) ~= 0
            and state.kernel.WaitForSingleObject(owner.process, 1000) == 0 then
            owner.closed, owner.method = true, "owned-process-fallback"; return true
        end
        return false
    end
    local function process_state(request)
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            void *GetCurrentProcess(void);
            unsigned long GetCurrentProcessId(void);
            unsigned long GetModuleFileNameW(void *module, wchar_t *name, unsigned long size);
            void *OpenProcess(unsigned long access, int inherit, unsigned long pid);
            int QueryFullProcessImageNameW(void *process, unsigned long flags, wchar_t *name, unsigned long *size);
            int CompareStringOrdinal(const wchar_t *a, int a_size, const wchar_t *b, int b_size, int ignore_case);
            unsigned long WaitForSingleObject(void *object, unsigned long milliseconds);
            int CloseHandle(void *handle);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int WriteProcessMemory(void *process, void *address, const void *input, size_t size, size_t *written);
            int VirtualProtect(void *address, size_t size, unsigned long protect, unsigned long *previous);
            int FlushInstructionCache(void *process, const void *address, size_t size);
            int TerminateProcess(void *process, unsigned int exit_code);
            void *FindWindowExW(void *parent, void *after, const wchar_t *class_name, const wchar_t *title);
            unsigned long GetWindowThreadProcessId(void *window, unsigned long *process);
            int GetClassNameW(void *window, wchar_t *name, int size);
            int PostMessageW(void *window, unsigned int message, uintptr_t wparam, intptr_t lparam);
        ]]
        local kernel = ffi.load("kernel32")
        local profile, base = wonderkid_game_profile.current(), pointer(kernel.GetModuleHandleW(nil))
        if not profile or profile.native_build ~= request.native_build then return nil end
        local state = { kernel = kernel, user = ffi.load("user32"), base = base, process = kernel.GetCurrentProcess(),
            buffer = ffi.new("uint8_t[128]"), count = ffi.new("size_t[1]"), request = request, sites = {} }
        -- memory.lua declares VirtualProtect as bool. Cast the actual Win32
        -- BOOL ABI explicitly so false cannot compare unequal to numeric zero.
        state.protect = ffi.cast("int (*)(void *, size_t, unsigned long, unsigned long *)", kernel.VirtualProtect)
        -- Some Sider sandboxes predeclare W functions with char* parameters.
        -- Explicit function-pointer types retain the real UTF-16 Win32 ABI.
        state.wide_api = {
            GetModuleHandleW = ffi.cast("void *(*)(const wchar_t *)", kernel.GetModuleHandleW),
            GetModuleFileNameW = ffi.cast("unsigned long (*)(void *, wchar_t *, unsigned long)", kernel.GetModuleFileNameW),
            QueryFullProcessImageNameW = ffi.cast("int (*)(void *, unsigned long, wchar_t *, unsigned long *)", kernel.QueryFullProcessImageNameW),
            CompareStringOrdinal = ffi.cast("int (*)(const wchar_t *, int, const wchar_t *, int, int)", kernel.CompareStringOrdinal),
        }
        state.user = {
            FindWindowExW = ffi.cast("void *(*)(void *, void *, const wchar_t *, const wchar_t *)", state.user.FindWindowExW),
            GetWindowThreadProcessId = state.user.GetWindowThreadProcessId,
            GetClassNameW = ffi.cast("int (*)(void *, wchar_t *, int)", state.user.GetClassNameW),
            PostMessageW = state.user.PostMessageW,
        }
        return state
    end
    local function supported_request(request)
        return type(request) == "table" and request.native_build == "fl27-27.0.0.0"
            and type(request.id) == "string" and #request.id == 32 and request.id:match("^[a-f0-9]+$")
            and ffi and ffi.os == "Windows" and ffi.abi("64bit") and memory and memory.allocate_codecave
    end
    function api.arm(request)
        if installed then return false, "Kick Off exit already claimed" end
        if not supported_request(request) then return false, "Kick Off exit requires a claimed Windows FL27 request" end
        local state = process_state(request)
        if not state then return false, "Kick Off exit executable mismatch" end
        local base = state.base
        for _, item in ipairs(signatures) do
            if read(state, base + item[1], #bytes(item[2])) ~= bytes(item[2]) then
                return false, "Kick Off exit native signature mismatch"
            end
        end
        if read(state, base + 0x266bb80, 8) ~= memory.pack("u64", base + 0xaa7860) then
            return false, "Kick Off exit class mismatch"
        end
        state.sider = bind_sider(state)
        if not state.sider then return false, "Kick Off exit could not identify this session's Sider process" end
        local allocation = memory.allocate_codecave(reservation)
        local cave = allocation and pointer(allocation)
        if not cave or cave < 0x10000 then return false, "Kick Off exit allocation failed" end
        state.data = cave + data_offset
        local stub = make_stub(base, cave)
        memory.write(cave, stub)
        for offset = 0, #stub - 1, 128 do
            local part = stub:sub(offset + 1, offset + 128)
            if read(state, cave + offset, #part) ~= part then return false, "Kick Off exit stub verification failed" end
        end
        if not flush(state, cave, #stub) then return false, "Kick Off exit stub flush failed" end
        installed = state
        for _, item in ipairs({ {prompt_site, prompt_hex, cave}, {reply_site, reply_hex, cave + 512} }) do
            local original = bytes(item[2])
            local site = { at = base + item[1], original = original, patch = jump(item[3]) .. string.rep("\x90", #original - 14) }
            state.sites[#state.sites + 1] = site
            memory.write(site.at, site.patch)
            if read(state, site.at, #site.patch) ~= site.patch or not flush(state, site.at, #site.patch) then
                for _, owned in ipairs(state.sites) do
                    if read(state, owned.at, #owned.patch) == owned.patch then
                        memory.write(owned.at, owned.original); flush(state, owned.at, #owned.original)
                    end
                end
                return false, "Kick Off exit installation failed"
            end
        end
        write(state, 0, "u32", 1)
        return field(state, 0, "u32", 4) == 1
    end
    function api.update(request)
        local state = installed
        if not state or state.stopped or field(state, 0, "u32", 4) ~= 1 then return end
        if not request or request.id ~= state.request.id or request.native_build ~= state.request.native_build
            or request.home_id ~= state.request.home_id or request.away_id ~= state.request.away_id then
            api.disarm(); return
        end
        if field(state, 44, "u32", 4) == 1 then
            -- FL's Crashout-style exit deliberately avoids window teardown and
            -- DLL detach: Sider can leave a windowless process in that path.
            -- This pseudo-handle can terminate only this exact game process.
            local sider_closed = close_sider(state)
            if type(log) == "function" then
                log("Wonderkid Career Sider exit: " .. tostring(sider_closed) .. " / " .. tostring(state.sider and state.sider.method))
            end
            write(state, 44, "u32", 2)
            if type(log) == "function" then log("Wonderkid Career confirmed Kick Off exit.") end
            if state.kernel.TerminateProcess(state.process, 0) == 0 then write(state, 44, "u32", 1) end
            return
        end
        local view = wonderkid_menu_native.observe()
        local task = view and view.screen == "pre-match" and view.ready and view.teamsMatch
            and view.inputAddress == view.address and view.address or 0
        write(state, 8, "u64", task)
    end
    function api.disarm()
        if installed then
            write(installed, 0, "u32", 0); write(installed, 8, "u64", 0); installed.stopped = true
            if installed.sider and not installed.sider.released then
                installed.kernel.CloseHandle(installed.sider.process); installed.sider.released = true
            end
        end
        -- Keep stock-preserving code alive until process exit. A pending owned
        -- dialog still consumes its reply, including after request invalidation.
        return true
    end
    function api.status()
        local state = installed
        if not state then return { armed = false } end
        return { armed = field(state, 0, "u32", 4) == 1, requestId = state.request.id,
            prompts = field(state, 32, "u32", 4), yes = field(state, 36, "u32", 4), no = field(state, 40, "u32", 4),
            closeRequested = (field(state, 44, "u32", 4) or 0) ~= 0,
            siderPid = state.sider and state.sider.pid, siderClosed = state.sider and state.sider.closed == true,
            siderExitMethod = state.sider and state.sider.method }
    end

    local result_member = "common\\script\\flow\\match\\matchresult.json"
    local halftime_member = "common\\script\\flow\\match\\matchhalftime.json"
    local function read_small_file(filename, limit)
        local file = io.open(filename, "rb")
        if not file then return end
        local value = file:read(limit + 1)
        file:close()
        if value and #value <= limit then return value end
    end
    local function make_result_stub(base, latch)
        local emit, mark, branch, address, finish = builder()
        emit(bytes("483bfd")); branch("0f85", "stock")
        emit(bytes("48b8") .. "match_re" .. bytes("483901")); branch("0f85", "stock")
        emit(bytes("817908") .. "matc"); branch("0f85", "stock")
        emit(bytes("80790c68")); branch("0f85", "stock")
        address("49bb", latch)
        emit(bytes("41c70301000000") .. jump(base + 0x4d3ca8))
        mark("stock"); emit(jump(base + 0x4d3b8a))
        return finish()
    end
    local function make_result_dispatch_stub(base, latch)
        local emit, mark, branch, address, finish = builder()
        address("48ba", base + 0x25b1ae0)
        emit(bytes("488bcf"))
        address("48b8", base + 0xcf3990)
        emit(bytes("ffd085c0")); branch("0f85", "stock")
        address("49bb", latch)
        emit(bytes("41c70301000000") .. jump(base + 0x4d443b))
        mark("stock"); emit(jump(base + 0x4d43a0))
        return finish()
    end
    -- Suppress only the exact row insertions in the match menus.
    local hidden_rows = {
        { start=0x4d4a1d, call=0x4d4a4a, signature="@WK_LOCAL_0b26614228dc35f639d334868db703e6bbcced8f4e87d63a139f1bed83ac0897_HEX@" },
        { start=0x4d497f, call=0x4d49a4, signature="@WK_LOCAL_844832d67721016a27a2c362a757fb02bc931048aa8969b6bc2c314af7e45448_HEX@" },
        { start=0x4d49c8, call=0x4d49eb, signature="@WK_LOCAL_1aeb4fa1e427b168e109956f5da956faca43a0537df3320ef351c8681f471d27_HEX@" },
        -- Halftime constructs Top Menu independently of the flow JSON.
        { start=0x4d26f4, call=0x4d2741, signature="@WK_LOCAL_5e03bef4e1a16ebc2f920d9be3e77bbbd4eafe0b494915222e7e630fa8b8dc84_HEX@" },
        { start=0x4d2758, call=0x4d2786, signature="@WK_LOCAL_12b2f72a8c4d2549dba6745f3a85e9186a6b2ceb16539e3dc5d9c61f75877c0f_HEX@" },
        { start=0x4d2a33, call=0x4d2a61, signature="@WK_LOCAL_3e4790a6b442eb0b6f38e516ecfe0f8e9b48c5a432a6a87fb930ac8f2d7c801a_HEX@" },
        { start=0x4d2d06, call=0x4d2d4f, signature="@WK_LOCAL_57639106051ead90aaf15d95225db72cc71550c6ad4268884738eadf2c2239dd_HEX@" },
        -- MatchPause builds separate lists for different match modes.
        { start=0x4d8bdb, call=0x4d8c03, signature="@WK_LOCAL_d26b0ad0d3fcfd5702fe4923e8df665f85e9d615817125c0087109b2360851e4_HEX@" }, -- side_setting
        { start=0x4d8d66, call=0x4d8d8c, signature="@WK_LOCAL_d3941f8c824582a987d93b958d8d546fa1923e8776992bf8831f96d7bb1a84b6_HEX@" },
        { start=0x4d8f67, call=0x4d8f8d, signature="@WK_LOCAL_b74988a5b607203fb74c9bcedca2d2c4cb8bd77ceea3d5878bb1643ef92a54b2_HEX@" },
        { start=0x4d9555, call=0x4d956b, signature="@WK_LOCAL_3e76f18651797636b2aaa0987255271bcb39773d5bb28dc23274ef7dab3eaf68_HEX@" },
        { start=0x4d8d31, call=0x4d8d57, signature="@WK_LOCAL_ca7f95dfd258818ed0fa37208269baf4c2df5f80327347fc5ec27bd3f28a37bf_HEX@" }, -- exit
        { start=0x4d8ebe, call=0x4d8ee4, signature="@WK_LOCAL_58ef70d4cbeeadbb13968c9188ac5d0d74b4d8bb73c66b28281a975bc3cdb8f9_HEX@" },
        { start=0x4d9446, call=0x4d946e, signature="@WK_LOCAL_2fb186ef3d07e8be19599dbe997554ae050c5337f1d48069c4c57198c7c4f0a6_HEX@" },
        { start=0x4d9974, call=0x4d9989, signature="@WK_LOCAL_31aa62b487e2dce4de5254fa38adc420deee4469f76de000c07670d31cc08a00_HEX@" },
        { start=0x4d98b9, call=0x4d98d1, signature="@WK_LOCAL_bebcc1056c923a92841bab3382bb6a9ff313e2ba3545951724ab133849583a48_HEX@" }, -- team_select
        { start=0x4d9915, call=0x4d992b, signature="@WK_LOCAL_28ec0771b0fb5bd8f63df706d86bb9d83165b0aa6e247f2af3b4454898b07e3e_HEX@" },
    }

    local menu_classes = {{0x25b2338,0x4d3680},{0x25b0ff8,0x4d1440},{0x25b3d10,0x4d7540}}
    local function menu_identity(state, request)
        local owner = state.request
        return type(request) == "table" and request.id == owner.id and request.native_build == owner.native_build
            and request.home_id == owner.home_id and request.away_id == owner.away_id
    end
    local function menu_rows_verified(state)
        for _, item in ipairs(menu_classes) do
            if read(state, state.base + item[1], 8) ~= memory.pack("u64", state.base + item[2]) then return false end
        end
        for _, site in ipairs(state.sites) do
            if read(state, site.start, #site.expected) ~= site.expected then return false end
        end
        return true
    end
    local function restore_menu_rows(state)
        local restored = restore_protection(state)
        state.armed = false
        for index = #state.sites, 1, -1 do
            local site = state.sites[index]
            local current = read(state, site.at, #site.patch)
            if current == site.patch then
                if not write_code(state, site.at, site.original) then restored = false end
            elseif current ~= site.original then
                -- Never overwrite another writer's bytes, including an unknown
                -- partial write. Keep the policy blocked until owned cleanup.
                restored = false
            end
        end
        state.blocked = not restored
        if restored and menu_policy == state then menu_policy = nil end
        return restored
    end
    function api.match_menu_status()
        local state = menu_policy
        if not state then return {armed=false,rowsVerified=false,rowCount=#hidden_rows,patchedRows=0,blocked=false} end
        local patched = 0
        for _, site in ipairs(state.sites) do
            if read(state, site.at, #site.patch) == site.patch then patched = patched + 1 end
        end
        local verified = menu_rows_verified(state)
        return {armed=state.armed == true and not state.blocked and verified, rowsVerified=verified,
            requestId=state.request.id,nativeBuild=state.request.native_build,
            homeTeamId=state.request.home_id,awayTeamId=state.request.away_id,
            rowCount=#state.sites,patchedRows=patched,blocked=state.blocked == true}
    end
    function api.arm_match_menu(request)
        if not supported_request(request) or type(request.home_id) ~= "number" or type(request.away_id) ~= "number"
            or request.home_id < 1 or request.home_id > 0x1fffe or request.home_id ~= math.floor(request.home_id)
            or request.away_id < 1 or request.away_id > 0x1fffe or request.away_id ~= math.floor(request.away_id)
            or request.home_id == request.away_id then return false, "Match menu requires a claimed FL27 fixture" end
        if menu_policy then
            if menu_identity(menu_policy, request) and api.match_menu_status().armed then return true end
            return false, "Match menu policy is already claimed or changed"
        end
        local state = process_state(request)
        if not state then return false, "Match menu executable mismatch" end
        state.request = {id=request.id,native_build=request.native_build,home_id=request.home_id,away_id=request.away_id}
        state.sites = {}
        for _, item in ipairs(menu_classes) do
            if read(state, state.base + item[1], 8) ~= memory.pack("u64", state.base + item[2]) then
                return false, "Match menu class mismatch"
            end
        end
        for _, row in ipairs(hidden_rows) do
            local original, offset = bytes(row.signature), row.call - row.start
            if read(state, state.base + row.start, #original) ~= original then
                return false, "Match menu row signature mismatch"
            end
            local patch = string.rep("\x90", 5)
            state.sites[#state.sites+1] = {start=state.base+row.start,at=state.base+row.call,
                original=original:sub(offset+1,offset+5),patch=patch,
                expected=original:sub(1,offset)..patch..original:sub(offset+6)}
        end
        -- Menu availability is independent from the completed-match action.
        -- This operation owns only row insertion calls: no dialog/exit latch,
        -- no Sider handle and no process shutdown API is used here.
        menu_policy = state
        for _, site in ipairs(state.sites) do
            if not write_code(state, site.at, site.patch) then
                local clean = restore_menu_rows(state)
                return false, clean and "Match menu installation failed and was restored" or "Match menu installation failed; foreign bytes preserved"
            end
        end
        state.armed = true
        if not menu_rows_verified(state) then
            restore_menu_rows(state)
            return false, "Match menu changed during installation"
        end
        return true
    end
    function api.stop_match_menu(request)
        if not menu_policy then return true end
        if not menu_identity(menu_policy, request) then return false, "Match menu owner mismatch" end
        return restore_menu_rows(menu_policy)
    end
    local function result_labels(root)
        local folder = root .. "wonderkid-result-menu\\"
        local index = read_small_file(folder .. "labels.ini", 128)
        if not index then return end
        local eng, tur = index:match("^return%-to%-career%-v1\neng|(%d+)\ntur|(%d+)\n$")
        if not eng or not tur then return end
        local labels = {}
        for language, expected in pairs({ eng = tonumber(eng), tur = tonumber(tur) }) do
            if expected < 1 or expected > 8388608 then return end
            local member = language .. "\\string\\all.str"
            local filename = folder .. member
            local file = io.open(filename, "rb")
            if not file then return end
            local size = file:seek("end"); file:close()
            if size ~= expected then return end
            labels[member] = filename
        end
        return labels
    end
    function api.arm_match_result(request, root)
        if result_menu or not supported_request(request) then return false end
        local filename = root .. result_member
        local data = read_small_file(filename, 8192)
        if not data or not data:find('"MDSL1_W_652"', 1, true)
            or not data:find('"00_match_rematch":{"to":"Match/MatchResult"', 1, true)
            or not data:find('"02_match_teamselect":{"to":"Match/MatchResult"', 1, true)
            or not data:find('"03_match_topmenu":{"to":"Match/MatchResult"', 1, true) then return false end
        local labels = result_labels(root)
        if not labels then return false end
        local state = process_state(request)
        if not state then return false end
        local base = state.base
        local compare = bytes("@WK_LOCAL_8778ead797e4907e07c61101a9a4da330e94d1496a3708cb099c473e06dee450_HEX@")
        local dispatch = bytes("@WK_LOCAL_8bfe0ece35d5a45dd19406fab5b76bfdf972d25ddf0ae86869409bb387b46eb2_HEX@")
        local compare_at, dispatch_at = base + 0x4d3b6c, base + 0x4d4379
        if read(state, base + 0x25b2338, 8) ~= memory.pack("u64", base + 0x4d3680)
            or read(state, base + 0x25b0ff8, 8) ~= memory.pack("u64", base + 0x4d1440)
            or read(state, base + 0x25b3d10, 8) ~= memory.pack("u64", base + 0x4d7540)
            or read(state, compare_at, #compare) ~= compare
            or read(state, dispatch_at, #dispatch) ~= dispatch
            or read(state, base + 0x25b19a0, 14) ~= "match_rematch\0"
            or read(state, base + 0x25b1ae0, 14) ~= "match_rematch\0" then return false end
        local allocation = memory.allocate_codecave(1028)
        local cave = allocation and pointer(allocation)
        if not cave or cave < 0x10000 then return false end
        state.data = cave + 1024
        local first = make_result_stub(base, state.data)
        local second = make_result_dispatch_stub(base, state.data)
        local stub = first .. second
        memory.write(cave, stub .. string.rep("\0", 4))
        for offset = 0, #stub - 1, 128 do
            if read(state, cave + offset, 128) ~= stub:sub(offset + 1, offset + 128) then return false end
        end
        if field(state, 0, "u32", 4) ~= 0 or not flush(state, cave, #stub) then return false end
        state.sider = bind_sider(state)
        if not state.sider then return false end
        state.sites = {
            { at = compare_at, original = compare, patch = jump(cave) .. string.rep("\x90", #compare - 14) },
            { at = dispatch_at, original = dispatch, patch = jump(cave + 512) .. string.rep("\x90", #dispatch - 14) },
        }
        if not api.arm_match_menu(request) then
            state.kernel.CloseHandle(state.sider.process)
            return false
        end
        state.filename, state.root, state.labels = filename, root, labels
        local halftime = read_small_file(root .. halftime_member, 8192)
        if halftime and not halftime:find("match_topmenu", 1, true)
            and halftime:find('"0_match_next":{"to":"Match/MatchPostHalfTime"', 1, true) then
            state.halftime_filename = root .. halftime_member
        end
        state.key = "wonderkid-match-result:" .. request.id
        result_menu = state
        for _, site in ipairs(state.sites) do
            if not write_code(state, site.at, site.patch) then api.stop_match_result(); return false end
        end
        log("Wonderkid Career post-match exit armed.")
        return true
    end
    function api.match_result_key(filename)
        if not result_menu or type(filename) ~= "string" then return end
        local member = filename:gsub("/", "\\"):lower()
        if member == result_member then return result_menu.key end
        if member == halftime_member and result_menu.halftime_filename then return result_menu.key .. ":halftime" end
        if result_menu.labels and result_menu.labels[member] then return result_menu.key .. ":" .. member end
    end
    function api.match_result_path(filename, key)
        local expected = api.match_result_key(filename)
        if not expected or expected ~= key then return end
        if key == result_menu.key then return result_menu.filename end
        local member = filename:gsub("/", "\\"):lower()
        if result_menu.labels and result_menu.labels[member] then return result_menu.labels[member] end
        return result_menu.halftime_filename
    end
    local function publish_result_signal(path, text)
        local file = io.open(path, "wb")
        if not file then return false end
        local written = file:write(text)
        local closed = file:close()
        return written and closed
    end
    function api.update_match_result(request, exported)
        local state = result_menu
        if not state or not request or request.id ~= state.request.id or field(state, 0, "u32", 4) ~= 1 then return end
        local now = os.time()
        if state.next_check and now < state.next_check then return true end
        state.next_check = now + 1
        if not state.queued then
            log("Wonderkid Career post-match exit requested.")
            state.queued = true
        end
        if not state.exit_published then
            state.exit_published = publish_result_signal(state.root .. "wonderkid-result-exit-requested.ini",
                "request_id=" .. request.id .. "\nexit_requested=1\n")
        end
        if exported ~= request.id or read_small_file(state.root .. "wonderkid-result-exit-ready.ini", 128)
            ~= "request_id=" .. request.id .. "\nready=1\n" then return true end
        if not close_sider(state) then
            if not state.close_logged then log("Wonderkid Career post-match exit: waiting for owned Sider shutdown."); state.close_logged = true end
            return true
        end
        log("Wonderkid Career closing the completed match and owned Sider.")
        state.kernel.TerminateProcess(state.process, 0)
        return true
    end
    function api.stop_match_result()
        local state = result_menu
        if not state then return end
        local restored = restore_protection(state)
        for _, site in ipairs(state.sites) do
            local current = read(state, site.at, #site.patch)
            if current == site.patch then
                if not write_code(state, site.at, site.original) then restored = false end
            elseif current ~= site.original then restored = false end
        end
        if not api.stop_match_menu(state.request) then restored = false end
        if not restored then return false end
        state.kernel.CloseHandle(state.sider.process)
        result_menu = nil
    end
    return api
end)()
