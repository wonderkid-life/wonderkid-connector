-- FL26 26.2.0.3 save descriptors. Applied only after a cold career launch is claimed.
local wonderkid_edit_isolation = (function()
    local isolation = {}
    local active_prefix
    local address_limit = 0x800000000000
    local prefixes = {
        { slot = 0x29445d0, text = 0x2944d24, original = "EDIT" },
        { slot = 0x2944600, text = 0x2944d34, original = "BEDIT", backup = true },
        { slot = 0x2944c00, text = 0x2944fc4, original = "EDIT" },
    }
    local signatures = {
        -- Save descriptor lookup, filename builder and filename classifier.
        { 0x1413e10, "@WK_LOCAL_b8dd0c5438eb573f2a516e83cd9890f9e50cb797ebdf49834b2b67267d783af4_HEX@" },
        { 0x142fc3b, "8bcae8ce41feff488b" },
        { 0x1413d90, "@WK_LOCAL_0af6fac411244a085d71216d167831eb57905d9c8fd4705005856a7112cfd424_HEX@" },
    }

    function isolation.arm(prefix)
        -- The launcher checks for collisions before issuing this session's marker.
        if type(prefix) ~= "string" or not prefix:match("^Z[A-Z][A-Z][A-Z]$") then
            return false, "The career launch has no valid EDIT prefix."
        end
        if active_prefix then
            if active_prefix == prefix then return true end
            return false, "A different EDIT prefix is already active."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or type(memory) ~= "table" or type(memory.unpack) ~= "function" then
            return false, "EDIT isolation requires 64-bit Windows and Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void * __stdcall GetModuleHandleW(const wchar_t *name);
            unsigned long __stdcall GetModuleFileNameA(void *module, char *path, unsigned long capacity);
            void * __stdcall GetCurrentProcess(void);
            int __stdcall ReadProcessMemory(void *process, const void *address, void *buffer,
                size_t length, size_t *read);
            int __stdcall VirtualProtect(void *address, size_t size, unsigned long protect, unsigned long *previous);
        ]]
        local kernel = ffi.load("kernel32")
        local module = kernel.GetModuleHandleW(nil)
        local base = tonumber(ffi.cast("uintptr_t", module))
        local path = ffi.new("char[1024]")
        local path_size = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local name = path_size > 0 and path_size < 1024 and ffi.string(path, path_size):match("[^\\/]+$")
        if not base or base < 0x10000 or base + 0x1b9a6000 > address_limit
            or not name then
            return false, "EDIT isolation is unavailable for this executable."
        end

        local process = kernel.GetCurrentProcess()
        local buffer, count = ffi.new("uint8_t[96]"), ffi.new("size_t[1]")
        local function pointer(rva) return ffi.cast("void *", base + rva) end
        local function read(rva, size)
            count[0] = 0
            if kernel.ReadProcessMemory(process, pointer(rva), buffer, size, count) == 0
                or tonumber(count[0]) ~= size then return nil end
            return ffi.string(buffer, size)
        end
        local function number(raw, format, offset, length)
            return tonumber(memory.unpack(format, raw:sub(offset + 1, offset + length)))
        end
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(name, read) then
            return false, "EDIT isolation is unavailable for this Football Life build."
        end
        for _, signature in ipairs(signatures) do
            local expected = signature[2]:gsub("..", function(pair) return string.char(tonumber(pair, 16)) end)
            if read(signature[1], #expected) ~= expected then return false, "Save code signature mismatch." end
        end
        for _, item in ipairs(prefixes) do
            local slot = read(item.slot, 8)
            if not slot or number(slot, "u64", 0, 8) ~= base + item.text
                or read(item.text, #item.original + 1) ~= item.original .. "\0" then
                return false, "Save descriptor signature mismatch."
            end
        end

        local page, previous, ignored = pointer(0x2944000), ffi.new("unsigned long[1]"), ffi.new("unsigned long[1]")
        if kernel.VirtualProtect(page, 0x1000, 4, previous) == 0 then return false, "Save descriptor page is protected." end
        local verified = true
        for _, item in ipairs(prefixes) do
            local value = item.backup and "B" .. prefix or prefix
            ffi.copy(pointer(item.text), value, #value)
            verified = verified and read(item.text, #value + 1) == value .. "\0"
        end
        if not verified or kernel.VirtualProtect(page, 0x1000, previous[0], ignored) == 0 then
            for _, item in ipairs(prefixes) do ffi.copy(pointer(item.text), item.original, #item.original) end
            kernel.VirtualProtect(page, 0x1000, previous[0], ignored)
            return false, "Save descriptor verification failed."
        end
        active_prefix = prefix
        return true
    end

    return isolation
end)()
