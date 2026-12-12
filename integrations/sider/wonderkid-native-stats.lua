-- This fragment is prepended to wonderkid-career.lua when the bridge is installed.
-- Layout verified against FL26 26.2.0.3 (SHA-256 in docs/football-life.md).
-- ReadProcessMemory copies bounded regions into Lua-owned buffers. No game
-- function is called and no game memory is modified by this reader.
local wonderkid_native_stats = (function()
    local reader = {}
    reader.sha256 = wonderkid_game_profile.sha256
    reader.matches_sha256 = wonderkid_game_profile.matches_sha256

    local module_base, unsupported
    local process, buffer, bytes_read
    local max_read = 0x8000
    local max_address = 0x800000000000
    local post_match_mode = 0x0a
    local heatmap_verified
    local match_phase_verified

    -- MatchInfoRef names MATCH/INFO and resolves the published payload + 8.
    -- Unlike the worker's runtime + 0x270 pointer, this registry copy remains
    -- accessible from the Sider present callback. The native producer tests
    -- +0x1168 for regulation/extra-time phases 1/3/5/7 independently of
    -- Sider's derived period and its transient match_stage == 0x10 value.
    local match_phase_signatures = {
        { 0x419d40, 8, "8dde03c6db38501cc78839ae04647a8211277050a5cb1cadc7c1a44da8e1fd79" },
        { 0x44e0c0, 8, "1fcff1b826bac480fa29b223876352e2633a053c67f29c2fb04b7735ee56084c" },
        { 0x41b6ed, 32, "2029445ec2811986036e69a0b67bf3f84418a5fb668eb20b66cd53ebb2f5c211" },
        { 0xa23ca9, 19, "86baa7ca0c2f2385aab13dad82ee3eeecc6fce3c0d1d9d7926570dd7395b3a23" },
        { 0xa244b1, 43, "b2bab2e71b44643ef3993e068601786ddee86004265722a196e40883e43bdd5c" },
        { 0x2596900, 14, "4d6d6e32f1126ca07660533be1567d28586c2a91698310c1503405c6bd9fbf2c" },
    }

    -- Optional heatmap channel, independently guarded in both supported builds.
    -- Evidence: docs/native-heatmap.md. A mismatch only omits heatmaps; the
    -- existing finalized score/individual-statistics reader remains available.
    local heatmap_signatures = {
        { 0x4dc600, 114, "e6c2f99f8785ca230386fac2e9c3009fca678b73465fcf404d6e4e7aec27a58c" },
        { 0x8cb320, "@WK_LOCAL_681f4089369f01bbb9f57cecf016e0b8d2202f5885bef8e32d2278d184d91373_HEX@" },
        { 0x8cabbc, "@WK_LOCAL_f3ca9c5728ec03161575f740ce61591b3cc29b0adf9f8e509058b11266d5b735_HEX@" },
        { 0xa24671, "@WK_LOCAL_bc9cb21c274c8e1cb86a18bbff9a55e859c4518b326a4fb26eb0c8634c65d6f7_HEX@" },
        { 0xa61d40, "@WK_LOCAL_378c4286dd47cd170e7fa51068782901e909ad300429574b7aa82b1a4893bbd6_HEX@" },
        { 0xa61d90, "@WK_LOCAL_7dc6910fa2bb3d74d7edc1a102cb592d661b3caf4eadea5aa2a7f001c8bd11c5_HEX@" },
        { 0x25c48b8, "00006041" }, -- longitudinal division count: 14.0
        { 0x2588210, "00002041" }, -- lateral division count: 10.0
    }

    -- Guard the independently located registry, roster, player and rating
    -- accessors in addition to the main executable's PE header.
    local signatures = {
        { 0x8cabda, 9, "d298037710319df670c7033d884d5aef807c45df13af3214d13178993f4f705a" }, -- unused player's joined/left sentinels
        { 0x4eafd7, 7, "b63cdfa55f2cea9bebbb38554e53fe33a8230c35de2abf65696b54de4426aca9" }, -- native result UI omits never-played rows

        { 0x1b55f40, 8, "d6dfe4e891973d23d942999a23c3f1b24b83f9b5cf91eeb7efa12e2268c6d608" }, -- property manager singleton
        { 0x217d310, 5, "a8adead0a89e8bcc0f6079669194e35b31c483df478a1515e46c55a9cf74fb51" }, -- active property provider
        { 0x1b73039, 16, "bb07590feab4564636f31f1a889a18c038506248cee9f10ee4b62559e3a409fa" }, -- namespace tree
        { 0x1b72f13, 16, "5bc5bd7b025a44d498526e142a3ea953da4ab491845df30487cff3f2e60f1826" }, -- property tree
        { 0xa3e8a0, 8, "72c7249f893293ddc291dc99356ce414ec0b9baeaa6a20f492b090fe6742d8ef" }, -- RECORD match statistics
        { 0x8c722d, 35, "40f26c25ac85ba9755e70c34cce18f4012bd4a56e0158d45145eb995b5b2c57e" },
        { 0x14b6a60, 8, "4c0b7b8a77fb0ca7bc413180484f4ea39f9b3c169372e2f666f1eab3bfd33fd1" }, -- match database singleton
        { 0x14c2183, 33, "a299634ab6b36249cd56d516139261480db401845a7bfb2c03661bf945837d7b" },
        { 0x4eb019, 13, "67a5a333c180ed6e7df31a1f610ac7891567702af7e171027744305b6428b179" }, -- rating copied to the menu
        { 0xa0d2c9, 35, "d693185ef3ed799dcad8f8e43c72a7a1229018eda6c9f09e7d3316f6e49954a5" },
        { 0xa3ea86, 20, "3ffffdc4090227b103d75ac2150c5b9b188609ae0b40d14312faa6db023ef50b" },
    }

    local function integer(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= maximum
            and value == math.floor(value)
    end

    local function address(value)
        return integer(value, 0x10000, max_address - 1) and value or nil
    end

    local function read(at, length)
        if not address(at) or not integer(length, 1, max_read) or at + length > max_address then
            return nil
        end
        bytes_read[0] = 0
        local ok = ffi.C.ReadProcessMemory(process, ffi.cast("const void *", at), buffer, length, bytes_read)
        if ok == 0 or tonumber(bytes_read[0]) ~= length then return nil end
        return ffi.string(buffer, length)
    end

    local function heatmap_layout_supported()
        if heatmap_verified ~= nil then return heatmap_verified end
        if not module_base then return false end
        heatmap_verified = false
        for _, signature in ipairs(heatmap_signatures) do
            local length, expected, matches = wonderkid_game_profile.comparison_for(signature, function(value)
                return (value:gsub("..", function(hex) return string.char(tonumber(hex, 16)) end))
            end)
            if not matches(read(module_base + signature[1], length), length, expected) then return false end
        end
        heatmap_verified = true
        return true
    end

    local function unpack_field(raw, format, offset, length)
        return tonumber(memory.unpack(format, raw:sub(offset + 1, offset + length)))
    end

    local function u32(raw, offset)
        return unpack_field(raw, "u32", offset, 4)
    end

    local function u64(raw, offset)
        return unpack_field(raw, "u64", offset, 8)
    end

    local function pointer(at)
        local raw = read(at, 8)
        return raw and address(u64(raw, 0)) or nil
    end

    local function dword(at)
        local raw = read(at, 4)
        return raw and u32(raw, 0) or nil
    end

    local function executable_supported(base, filename)
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(base + rva, size)
        end) then return false end
        for _, signature in ipairs(signatures) do
            local length, digest = signature[2], signature[3]
            if not reader.matches_sha256(read(base + signature[1], length), length, digest) then return false end
        end
        return true
    end

    function reader.supported()
        if module_base then return true end
        if unsupported then return false, unsupported end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or type(memory) ~= "table" or type(memory.unpack) ~= "function" then
            unsupported = "Native FL26 statistics require 64-bit Windows and Sider LuaJIT extensions."
            return false, unsupported
        end
        ffi.cdef[[
            void * __stdcall GetModuleHandleW(const wchar_t *name);
            unsigned long __stdcall GetModuleFileNameA(void *module, char *path, unsigned long capacity);
            void * __stdcall GetCurrentProcess(void);
            int __stdcall ReadProcessMemory(void *process, const void *address, void *buffer,
                size_t length, size_t *read);
        ]]
        local module = ffi.C.GetModuleHandleW(nil)
        local base = address(tonumber(ffi.cast("uintptr_t", module)))
        local path = ffi.new("char[1024]")
        local length = tonumber(ffi.C.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        process = ffi.C.GetCurrentProcess()
        buffer = ffi.new("uint8_t[?]", max_read)
        bytes_read = ffi.new("size_t[1]")
        if not base or not executable_supported(base, filename) then
            unsupported = "Native statistics are unavailable for this Football Life executable."
            return false, unsupported
        end
        module_base = base
        return true
    end

    -- The trees are ordered by interned pointer, not by the name text. Read
    -- their existing nodes with cycle and size bounds instead of invoking the
    -- engine's lookup, which may insert an entry or change a reference count.
    local function named_value(tree, name)
        local count = dword(tree + 0x28)
        local first = pointer(tree + 0x20)
        if not integer(count, 1, 4096) or not first then return nil end
        local pending, visited, examined = { first }, {}, 0
        while #pending > 0 do
            local node = table.remove(pending)
            if node ~= tree then
                if visited[node] or examined >= count then return nil end
                local entry = read(node - 0x18, 0x30)
                if not entry then return nil end
                visited[node], examined = true, examined + 1
                local key = address(u64(entry, 0))
                local key_data = key and read(key, 0x10)
                if not key_data then return nil end
                if u64(key_data, 8) == #name and read(u64(key_data, 0), #name) == name then
                    return address(u64(entry, 0x10))
                end
                local left, right = address(u64(entry, 0x18)), address(u64(entry, 0x28))
                if left and left ~= tree then pending[#pending + 1] = left end
                if right and right ~= tree then pending[#pending + 1] = right end
            end
        end
        return nil
    end

    local function property_handle(namespace_name)
        local manager = pointer(module_base + 0x37f0ac8)
        if not manager or pointer(manager) ~= module_base + 0x2ac6670 then return nil end
        local provider = pointer(manager + 0x20)
        if not provider or pointer(provider) ~= module_base + 0x2acaa40 then return nil end
        local root = pointer(provider + 0x10)
        if not root or pointer(root) ~= module_base + 0x2acb380 then return nil end
        local namespace = named_value(root + 0x38, namespace_name)
        for _ = 1, 8 do
            if not namespace or pointer(namespace) ~= module_base + 0x2acb380 then return nil end
            local raw_next = read(namespace + 0x20, 8)
            if not raw_next then return nil end
            local next_namespace = u64(raw_next, 0)
            if next_namespace == 0 then return named_value(namespace + 0xa8, "INFO") end
            namespace = address(next_namespace)
        end
        return nil
    end

    local function record_handle()
        return property_handle("RECORD")
    end

    local function record_finished(record)
        -- FL26 RVA 0xa0d2d0 and 0xa0d2de set these two RECORD flags after
        -- writing the final ratings and summaries. The full-time subtype is
        -- selected at 0xa0d3cf. Halftime's rating update skips these writes.
        -- RECORD reset at 0xa3ea8d and 0xa3eb34 clears both flags.
        local summary = read(record + 0x181e2c, 1)
        local finalized = read(record + 0x1829c5, 1)
        if not summary or not finalized then return nil end
        return summary == "\1" and finalized == "\1"
    end

    function reader.read_mode()
        local supported, reason = reader.supported()
        if not supported then return nil, reason end
        local handle = record_handle()
        local payload = handle and pointer(handle + 0x10)
        local finished = payload and record_finished(payload + 8)
        if finished == nil then return nil, "The native FL26 match record is unavailable." end
        return finished and post_match_mode or 0, nil
    end

    local function match_database()
        local singleton = pointer(module_base + 0x3705e10)
        local data = singleton and pointer(singleton + 0x50)
        return data and data + 0x35960 or nil
    end

    local function team_id(database, side)
        local encoded = dword(database + 0x138 + side * 0x690)
        -- Sider 7.3.3 sider.cpp:4500 decodes this MATCH_INFO_STRUCT key as
        -- (encoded >> 14) & 0x1ffff. FL26 TeamSelectExhibition also preserves
        -- the high ID bits when storing the last selected team at 0xaebe74.
        return encoded and math.floor(encoded / 0x4000) % 0x20000 or nil
    end

    local function find_player_slot(database, side, player_id)
        local metadata = read(database + 0x1308 + side * 40 * 0x188, 40 * 0x188)
        if not metadata then return nil end
        local found
        for slot = 0, 39 do
            if u32(metadata, slot * 0x188 + 0x30) == player_id then
                if found then return nil end
                found = slot
            end
        end
        return found
    end

    -- Optional, read-only lifecycle witness. A caller still owns the request,
    -- scoreboard pointer and monotonic clock; this only verifies native half.
    function reader.read_match_phase(home_team_id, away_team_id, player_id, player_side)
        local side = player_side == "home" and 0 or player_side == "away" and 1 or nil
        if not integer(home_team_id, 1, 0x1fffe) or not integer(away_team_id, 1, 0x1fffe)
            or home_team_id == away_team_id or not integer(player_id, 1, 0x7fffffff) or side == nil then
            return nil, "Invalid native phase identity."
        end
        local supported, reason = reader.supported()
        if not supported then return nil, reason end
        if match_phase_verified == nil then
            match_phase_verified = true
            for _, signature in ipairs(match_phase_signatures) do
                local length, digest = signature[2], signature[3]
                if not reader.matches_sha256(read(module_base + signature[1], length), length, digest) then
                    match_phase_verified = false
                    break
                end
            end
        end
        if not match_phase_verified then return nil, "Native match phase layout is unavailable." end
        local handle = property_handle("MATCH")
        if not handle or pointer(handle) ~= module_base + 0x2596918 then return nil, "Native MATCH handle is unavailable." end
        local payload = pointer(handle + 0x10)
        local database = match_database()
        local slot = database and find_player_slot(database, side, player_id)
        if not payload or not database or slot == nil
            or team_id(database, 0) ~= home_team_id or team_id(database, 1) ~= away_team_id then
            return nil, "Native phase does not match the prepared player and teams."
        end
        local raw = read(payload + 8 + 0x1168, 0x38)
        if not raw then return nil, "Native phase payload is unreadable." end
        local phase, playing = u32(raw, 0), u32(raw, 4)
        -- +0x116c is a native substate, retained as `playing` for callers.
        -- Consumers compare it to 1, 2 and 3; it is not a boolean. Sampling
        -- actual play still requires value 1 in the position tracker.
        if not integer(phase, 0, 10) or not integer(playing, 0, 3) then
            return nil, "Native phase values unavailable: phase=" .. tostring(phase) .. " playing=" .. tostring(playing) .. "."
        end
        if property_handle("MATCH") ~= handle then return nil, "Native MATCH handle changed during phase read." end
        if pointer(handle) ~= module_base + 0x2596918 then return nil, "Native MATCH handle class changed during phase read." end
        if pointer(handle + 0x10) ~= payload then return nil, "Native MATCH payload pointer changed during phase read." end
        local again = read(payload + 8 + 0x1168, 0x38)
        if not again then return nil, "Native phase payload became unreadable." end
        if again ~= raw then
            local changed = 0
            for index = 1, #raw do if raw:byte(index) ~= again:byte(index) then changed = index - 1; break end end
            return nil, string.format("Native phase payload changed at +0x%x: phase=%s->%s playing=%s->%s frame=%s->%s.",
                changed, tostring(phase), tostring(u32(again, 0)), tostring(playing), tostring(u32(again, 4)),
                tostring(u32(raw, 0x30)), tostring(u32(again, 0x30)))
        end
        if match_database() ~= database then return nil, "Native phase database changed during read." end
        if find_player_slot(database, side, player_id) ~= slot then return nil, "Native phase player slot changed during read." end
        if team_id(database, 0) ~= home_team_id then return nil, "Native phase home team changed during read." end
        if team_id(database, 1) ~= away_team_id then return nil, "Native phase away team changed during read." end
        return { phase = phase, playing = playing, frame = u32(raw, 0x30),
            homeTeamId = home_team_id, awayTeamId = away_team_id, playerId = player_id,
            playerSide = player_side, source = "native-MATCH-INFO" }
    end

    local function stat_total(row, id)
        local total = 0
        local first = 8 + id * 0x24
        for i = 0, 7 do
            total = total + u32(row, first + i * 4)
        end
        return total
    end

    local totals = {
        goals = 0, freeKicksScored = 2, penaltiesScored = 3, assists = 4,
        shots = 6, shotsOnTarget = 17, passes = 22, successfulPasses = 23,
        crosses = 0x1e, tackles = 0x31, tacklesWon = 0x32, clearances = 0x36,
        fouls = 0x37, offsides = 0x38, freeKicks = 0x3d, cornerKicks = 0x3f,
        touches = 0x43, interceptions = 0x4e,
    }

    local function one_decimal(value)
        local text = string.format("%.1f", value):gsub(",", ".")
        return tonumber(text)
    end

    local function player_heatmap(row, played)
        if type(row) ~= "string" or #row < 0x1b6c then return nil end
        local sample_count = u32(row, 0x1b68)
        if not integer(sample_count, 0, 0xffffffff) then return nil end
        local cells, total = {}, 0
        -- The native producer stores longitudinal X first, then lateral Z:
        -- native[x * 10 + y]. Store a landscape row-major grid, keeping the
        -- game's team-sign-normalized axes instead of guessing attack labels.
        for y = 0, 9 do
            for x = 0, 13 do
                local count = u32(row, 0x1938 + (x * 10 + y) * 4)
                if not integer(count, 0, sample_count) then return nil end
                cells[#cells + 1] = count
                total = total + count
            end
        end
        if total ~= sample_count or (played == false and total ~= 0) then return nil end
        return { schemaVersion = 1, width = 14, height = 10, cells = cells,
            sampleCount = sample_count, orientation = "pes-normalized",
            unit = "samples", source = "pes-native" }
    end

    local function player_stats(row)
        local joined, left = row:byte(0x18ec + 1), row:byte(0x18ed + 1)
        local rating = unpack_field(row, "f", 0x1934, 4)
        -- A finalized roster row with both native participation sentinels and
        -- no match events is an unused substitute, not a zero-rated appearance.
        if joined == 0xff and left == 0xff and rating == 0 then
            for _, id in pairs(totals) do if stat_total(row, id) ~= 0 then return nil end end
            for id = 0x83, 0x85 do if stat_total(row, id) ~= 0 then return nil end end
            if unpack_field(row, "f", 0x1b90, 4) ~= 0 or unpack_field(row, "f", 0x1b6c, 4) ~= 0 then return nil end
            return { played = false, minutesPlayed = 0, goals = 0, assists = 0,
                heatmap = heatmap_layout_supported() and player_heatmap(row, false) or nil }
        end
        if joined == 0xff or left == 0xff or not integer(left - joined, 0, 150) then return nil end
        local distance = unpack_field(row, "f", 0x1b90, 4)
        local speed = unpack_field(row, "f", 0x1b6c, 4)
        -- A finalized short appearance may have native rating 0 even though
        -- joined/left, movement and events prove the player took part. Preserve
        -- that absence as nil; zero is not a performance grade or a DNP flag.
        if not (rating == 0 or (rating and rating >= 1 and rating <= 10))
            or not (distance and distance >= 0 and distance <= 100000)
            or not (speed and speed >= 0 and speed <= 100) then
            return nil
        end
        local stats = {
            played = true, minutesPlayed = left - joined,
            rating = rating ~= 0 and one_decimal(rating) or nil,
            distanceDribbledMeters = one_decimal(distance),
            averageSpeedKmh = one_decimal(speed),
            heatmap = heatmap_layout_supported() and player_heatmap(row, true) or nil,
        }
        for name, id in pairs(totals) do
            stats[name] = stat_total(row, id)
            if stats[name] > 100000 then return nil end
        end
        if stats.goals > 20 or stats.assists > 20 or stats.shotsOnTarget > stats.shots
            or stats.successfulPasses > stats.passes or stats.tacklesWon > stats.tackles then
            return nil
        end
        -- The result page only renders these rows when the keeper field is set.
        if u32(row, 0x18fc) > 0 then
            stats.shotsFaced = stat_total(row, 0x83)
            stats.shotsFacedOnTarget = stat_total(row, 0x84)
            stats.saves = stat_total(row, 0x85)
            if stats.shotsFaced > 100000 or stats.saves > 100000
                or stats.shotsFacedOnTarget > stats.shotsFaced then return nil end
        end
        return stats
    end

    function reader.read_player(home_team_id, away_team_id, player_id, side)
        if side == "home" then side = 0 elseif side == "away" then side = 1 end
        if not integer(home_team_id, 1, 0x1fffe) or not integer(away_team_id, 1, 0x1fffe)
            or home_team_id == away_team_id or not integer(player_id, 1, 0xffffffff)
            or not integer(side, 0, 1) then
            return nil, "The prepared teams or player identity are invalid."
        end
        local supported, reason = reader.supported()
        if not supported then return nil, reason end
        local handle = record_handle()
        local payload = handle and pointer(handle + 0x10)
        if not payload then return nil, "The native FL26 match record is unavailable." end
        local record = payload + 8
        if not record_finished(record) then return nil, "FL26 has not finalized the native match record." end
        local database = match_database()
        if not database or team_id(database, 0) ~= home_team_id or team_id(database, 1) ~= away_team_id then
            return nil, "Native team identities do not match the prepared match."
        end
        local slot = find_player_slot(database, side, player_id)
        if not slot then
            return nil, "The prepared player was not uniquely identified in the active match."
        end
        local row_address = record + 0x750d0 + 0x64d8 + side * 0x59650 + slot * 0x2134
        local row = read(row_address, 0x1b94)
        local stats = row and player_stats(row)
        if not stats then return nil, "FL26 has not supplied valid finalized player statistics." end
        if record_handle() ~= handle or pointer(handle + 0x10) ~= payload
            or not record_finished(record) or match_database() ~= database
            or team_id(database, 0) ~= home_team_id or team_id(database, 1) ~= away_team_id
            or find_player_slot(database, side, player_id) ~= slot then
            return nil, "The active match changed while its statistics were being read."
        end
        return {
            mode = post_match_mode, homeTeamId = home_team_id, awayTeamId = away_team_id,
            playerId = player_id, playerSide = side == 0 and "home" or "away", playerSlot = slot,
            played = stats.played, goals = stats.goals, assists = stats.assists, rating = stats.rating,
            recordAddress = record, playerStats = stats, heatmap = stats.heatmap,
        }
    end

    -- Read the same verified Individual Records layout for the prepared squads.
    -- The whole collection is optional: never publish a partly identified team.
    -- Heatmaps come from the same row with their own optional layout guard.
    function reader.read_players(home_team_id, away_team_id, home_ids, away_ids)
        if not integer(home_team_id, 1, 0x1fffe) or not integer(away_team_id, 1, 0x1fffe)
            or home_team_id == away_team_id then return nil, "Invalid prepared teams." end
        if type(home_ids) ~= "table" or type(away_ids) ~= "table" then return nil, "Both prepared squads are required." end
        local seen = {}
        for side, ids in ipairs({ home_ids, away_ids }) do
            if type(ids) ~= "table" or #ids ~= 23 then return nil, "Both prepared squads are required." end
            for _, id in ipairs(ids) do
                if not integer(id, 1, 0x7fffffff) or seen[id] then return nil, "Invalid prepared squad identity." end
                seen[id] = side - 1
            end
        end
        local supported, reason = reader.supported()
        if not supported then return nil, reason end
        local handle = record_handle()
        local payload = handle and pointer(handle + 0x10)
        local record = payload and payload + 8
        local database = match_database()
        if not record or not record_finished(record) or not database
            or team_id(database, 0) ~= home_team_id or team_id(database, 1) ~= away_team_id then
            return nil, "The finalized match does not match the prepared squads."
        end
        local rows, metadata = {}, {}
        for side = 0, 1 do
            local at = database + 0x1308 + side * 40 * 0x188
            metadata[side] = read(at, 40 * 0x188)
            if not metadata[side] then return nil, "The native squad is unreadable." end
            local slots = {}
            for slot = 0, 39 do
                local id = u32(metadata[side], slot * 0x188 + 0x30)
                if seen[id] then
                    if seen[id] ~= side then return nil, "A prepared player is in the wrong native squad." end
                    if slots[id] ~= nil then return nil, "A prepared player appears more than once." end
                    slots[id] = slot
                end
            end
            for _, id in ipairs(side == 0 and home_ids or away_ids) do
                local slot = slots[id]
                if slot == nil then return nil, "A prepared player is absent from the native squad." end
                local row = read(record + 0x750d0 + 0x64d8 + side * 0x59650 + slot * 0x2134, 0x1b94)
                local stats = row and player_stats(row)
                if not stats then return nil, "An Individual Records row is not finalized." end
                rows[#rows + 1] = { playerId = id, side = side == 0 and "home" or "away",
                    played = stats.played, goals = stats.goals, assists = stats.assists,
                    rating = stats.rating, details = stats, heatmap = stats.heatmap }
            end
        end
        if record_handle() ~= handle or pointer(handle + 0x10) ~= payload
            or not record_finished(record) or match_database() ~= database
            or team_id(database, 0) ~= home_team_id or team_id(database, 1) ~= away_team_id
            or read(database + 0x1308, 40 * 0x188) ~= metadata[0]
            or read(database + 0x1308 + 40 * 0x188, 40 * 0x188) ~= metadata[1] then
            return nil, "The native match changed during the squad read."
        end
        return rows
    end

    -- Internal read-only provider for independently guarded highlight readers.
    -- It exposes no game-call or write primitive and remains behind the same
    -- executable, registry, roster and finalized-record signature checks.
    function reader.highlight_access()
        local ok, reason = reader.supported()
        if not ok then return nil, reason end
        return { base = module_base, read = read, u32 = u32, u64 = u64,
            pointer = pointer, dword = dword, property_handle = property_handle,
            match_database = match_database, team_id = team_id, record_finished = record_finished }
    end

    return reader
end)()
