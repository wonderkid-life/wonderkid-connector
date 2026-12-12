-- Shared executable identity; each native module still verifies its own code.
-- FL27's supported hooks were compared at the same RVAs with FL26, including
-- their enclosing native functions. A matching header alone never arms a hook.
local wonderkid_game_profile = (function()
    local api = {}
    -- SHA-256 (FIPS 180-4) for the small buffers checked when an observation starts.
    local sha256 = (function()
        local floor, modulus = math.floor, 2^32
        local nibbles = {}
        for left = 0, 15 do
            for right = 0, 15 do
                local value = 0
                for shift = 0, 3 do
                    local power = 2^shift
                    local different = (floor(left / power) + floor(right / power)) % 2
                    value = value + different * power
                end
                nibbles[16 * left + right] = value
            end
        end

        local function xor(left, right)
            local value, place = 0, 1
            for _ = 1, 8 do
                value = value + place * nibbles[(left % 16) * 16 + right % 16]
                left, right, place = floor(left / 16), floor(right / 16), place * 16
            end
            return value
        end
        local function band(left, right) return (left + right - xor(left, right)) / 2 end
        local function rotate(value, bits)
            local scale = 2^bits
            return floor(value / scale) + (value % scale) * (modulus / scale)
        end
        local function word(value)
            return string.char(floor(value / 2^24) % 256, floor(value / 2^16) % 256,
                floor(value / 256) % 256, value % 256)
        end

        local rounds = {
            0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
            0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
            0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
            0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
            0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
            0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
            0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
            0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
        }
        return function(input)
            local length = #input * 8
            local padded = input .. string.char(128) .. string.rep(string.char(0), (55 - #input) % 64)
                .. word(floor(length / modulus)) .. word(length % modulus)
            local state = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}
            local words = {}
            for block = 1, #padded, 64 do
                for i = 1, 16 do
                    local start = block + (i - 1) * 4
                    local a,b,c,d = padded:byte(start, start + 3)
                    words[i] = ((a * 256 + b) * 256 + c) * 256 + d
                end
                for i = 17, 64 do
                    local x, y = words[i - 15], words[i - 2]
                    local s0 = xor(xor(rotate(x, 7), rotate(x, 18)), floor(x / 2^3))
                    local s1 = xor(xor(rotate(y, 17), rotate(y, 19)), floor(y / 2^10))
                    words[i] = (words[i - 16] + s0 + words[i - 7] + s1) % modulus
                end
                local a,b,c,d,e,f,g,h = unpack(state)
                for i = 1, 64 do
                    local upper = xor(xor(rotate(e, 6), rotate(e, 11)), rotate(e, 25))
                    local choose = xor(g, band(e, xor(f, g)))
                    local temp1 = (h + upper + choose + rounds[i] + words[i]) % modulus
                    local lower = xor(xor(rotate(a, 2), rotate(a, 13)), rotate(a, 22))
                    local majority = xor(band(a, b), band(c, xor(a, b)))
                    local temp2 = (lower + majority) % modulus
                    h,g,f,e,d,c,b,a = g,f,e,(d + temp1) % modulus,c,b,a,(temp1 + temp2) % modulus
                end
                local result = {a,b,c,d,e,f,g,h}
                for i = 1, 8 do state[i] = (state[i] + result[i]) % modulus end
            end
            local parts = {}
            for i = 1, 8 do parts[i] = string.format('%08x', state[i]) end
            return table.concat(parts)
        end
    end)()
    api.sha256 = sha256

    function api.matches_sha256(bytes, length, digest)
        return type(bytes) == "string" and #bytes == length and sha256(bytes) == digest
    end

    local function same_bytes(value, _, expected)
        return value == expected
    end

    -- Each caller still performs one bounded read before checking its result.
    function api.comparison_for(row, decode)
        if row[3] ~= nil then return row[2], row[3], api.matches_sha256 end
        local expected = decode(row[2])
        return #expected, expected, same_bytes
    end

    local profiles = {
        ["fl_2026.exe"] = { id = "fl26", native_build = "fl26-26.2.0.3", checksum = 0x1b5a9dae,
            images = {{ sections = 19, size = 0x1b9a6000, checksum = 0x1b5a9dae }} },
        ["fl_2027.exe"] = { id = "fl27", native_build = "fl27-27.0.0.0", checksum = 0x1b5af980,
            images = {{ sections = 19, size = 0x1b9a6000, checksum = 0x1b5af980 },
                { sections = 20, size = 0x1bba6000, checksum = 0x1b7aea9c }} },
    }
    local active, declarations
    local function copy(profile)
        -- checksum is the existing native hook-layout identity, like native_build.
        -- The exact observed PE tuple is checked below and exposed separately;
        -- 27.1.2 adds a section without moving the reviewed hook layout.
        return profile and { id = profile.id, native_build = profile.native_build, checksum = profile.checksum,
            image_checksum = profile.image_checksum, image_size = profile.image_size, image_sections = profile.image_sections }
    end
    function api.known_build(build)
        for _, profile in pairs(profiles) do
            if profile.native_build == build then return true end
        end
        return false
    end
    function api.desktop_matches(name, build)
        if type(name) ~= "string" then return false end
        for _, profile in pairs(profiles) do
            if profile.native_build == build then
                local prefix = "WONDERKID_" .. profile.id:upper() .. "_TEST_"
                return #name == #prefix + 16 and name:match("^" .. prefix .. "[0-9a-f]+$") ~= nil
            end
        end
        return false
    end
    function api.identify(filename, read)
        if type(filename) ~= "string" or type(read) ~= "function"
            or type(memory) ~= "table" or type(memory.unpack) ~= "function" then return nil end
        local name = filename:match("[^\\/]+$")
        local profile = name and profiles[name:lower()]
        if not profile then return nil end
        local function value(raw, format, offset, length)
            return tonumber(memory.unpack(format, raw:sub(offset + 1, offset + length)))
        end
        local dos = read(0, 64)
        if type(dos) ~= "string" or #dos ~= 64 or dos:sub(1, 2) ~= "MZ" then return nil end
        local offset = value(dos, "u32", 0x3c, 4)
        if not offset or offset < 64 or offset > 4096 then return nil end
        local pe = read(offset, 92)
        if type(pe) ~= "string" or #pe ~= 92 or pe:sub(1, 4) ~= "PE\0\0"
            or value(pe, "u16", 4, 2) ~= 0x8664
            or value(pe, "u32", 8, 4) ~= 0x5f5ed4bf
            or value(pe, "u16", 24, 2) ~= 0x20b then return nil end
        local sections, size, checksum = value(pe, "u16", 6, 2), value(pe, "u32", 80, 4), value(pe, "u32", 88, 4)
        for _, image in ipairs(profile.images) do
            if sections == image.sections and size == image.size and checksum == image.checksum then
                local identified = copy(profile)
                identified.image_sections, identified.image_size, identified.image_checksum = sections, size, checksum
                return identified
            end
        end
        return nil
    end
    function api.current()
        if active then return copy(active) end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit") then return nil end
        if not declarations then
            ffi.cdef[[
                void *GetModuleHandleW(const wchar_t *name);
                unsigned long GetModuleFileNameA(void *module, char *path, unsigned long capacity);
                void *GetCurrentProcess(void);
                int ReadProcessMemory(void *process, const void *address, void *buffer, size_t size, size_t *read);
            ]]
            declarations = true
        end
        local kernel = ffi.load("kernel32")
        local module = kernel.GetModuleHandleW(nil)
        local base = tonumber(ffi.cast("uintptr_t", module))
        if not base or base < 0x10000 or base > 0x7fffffffffff - 8192 then return nil end
        local path = ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        if not length or length == 0 or length >= 1024 then return nil end
        local process, buffer, count = kernel.GetCurrentProcess(), ffi.new("uint8_t[92]"), ffi.new("size_t[1]")
        active = api.identify(ffi.string(path, length), function(rva, size)
            if rva < 0 or rva > 4096 or size < 1 or size > 92 then return nil end
            count[0] = 0
            if kernel.ReadProcessMemory(process, ffi.cast("const void *", base + rva), buffer, size, count) == 0
                or tonumber(count[0]) ~= size then return nil end
            return ffi.string(buffer, size)
        end)
        return copy(active)
    end
    return api
end)()
