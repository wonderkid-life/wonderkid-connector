-- Read-only, frame-gated position collection. Prepended to the career bridge.
-- Field provenance is the native statistics producer at a23c10: the exact
-- formation/roster lookup, active-player masks, play phases, X/Z and team sign.
-- Positions are observed, never interpolated or inferred from event counters.
local wonderkid_position_tracking = (function()
    local tracker = {}
    local base, unsupported, process, buffer, bytes_read
    local request, expected, maps, frames, last_bucket, last_phase, last_frame, frozen
    local sampled_frames, rejected_frames, inactive_frames, last_error = 0, 0, 0, nil
    local width, height, sampling_hz = 64, 40, 10
    local max_read, max_address = 0x8000, 0x800000000000
    local signatures = {
        { 0xa48a10, 23, "a40f5d6eecea8a45082d7c3a0c251a77a1ae1164298d454bef352f0a4a0d4e53" },
        { 0xa489d0, 23, "d2b3f51edece1c49f3692bd238a17c7442ae5067aeb89022ca48b7e79aaf5e24" },
        { 0xa48a30, 23, "6a717689f73622ad7a70e9d3dddcaaeef4ad7b8d829806bebecf7e9b0c9cae63" },
        { 0xa3ae30, 19, "4f35cd69a8b1089010e0d07318db3d29c1e947d8399ab01a141e0aed44389b55" },
        { 0xa3af40, 21, "df81ea9992aa68d8642df14ed96a0528efb935161ee6e71846de2c322be787da" },
        { 0xa24088, 49, "3bf92e73f1adaed1eab0f2c68da9eda03cf903f5bff7a7e8970057b164ff78f5" },
        { 0xa24369, 30, "f283935d3f00b578639bc9f086876d749091e3bbfa3d99c7b92428bc1997f3ea" },
        { 0xa2443d, 159, "ed9ffd9313aad4cee5220571cd2e70069bf57023a1185f49fc1fce5d04c05f0a" },
        { 0xa24654, 94, "63c5ed445b8af27b7ae9d9c7dcd177d995ddc7c6dd0915c7fc4f9d9e40261768" },
        { 0xa23ca9, 50, "31350da1d60c92cccdb6fab8f6f6d25c87133700b183f2a45796183e25c9ffb0" },
        { 0x1e532e0, 7, "55436f58cb55e56f41a8d848a622a51968f4738a9496abd7bd3701a8a1fb3e52" },
        { 0x14b6a60, 8, "4c0b7b8a77fb0ca7bc413180484f4ea39f9b3c169372e2f666f1eab3bfd33fd1" },
        { 0x14c2183, 33, "a299634ab6b36249cd56d516139261480db401845a7bfb2c03661bf945837d7b" },
    }
    local function integer(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= maximum and value == math.floor(value)
    end
    local function address(value)
        return integer(value, 0x10000, max_address - 1) and value or nil
    end
    local function read(at, length)
        if not address(at) or not integer(length, 1, max_read) or at + length > max_address then return nil end
        bytes_read[0] = 0
        if ffi.C.ReadProcessMemory(process, ffi.cast("const void *", at), buffer, length, bytes_read) == 0
            or tonumber(bytes_read[0]) ~= length then return nil end
        return ffi.string(buffer, length)
    end
    local function field(raw, format, offset, length)
        return tonumber(memory.unpack(format, raw:sub(offset + 1, offset + length)))
    end
    local function u32(raw, offset) return field(raw, "u32", offset, 4) end
    local function ptr(at)
        local raw = read(at, 8)
        return raw and address(field(raw, "u64", 0, 8)) or nil
    end
    local function dword(at)
        local raw = read(at, 4)
        return raw and u32(raw, 0) or nil
    end
    local function matches_signatures(module)
        for _, signature in ipairs(signatures) do
            local length, digest = signature[2], signature[3]
            if not wonderkid_native_stats.matches_sha256(read(module + signature[1], length), length, digest) then return false end
        end
        return true
    end
    function tracker.supported()
        if base then return true end
        if unsupported then return false, unsupported end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or type(memory) ~= "table" or type(memory.unpack) ~= "function" then
            unsupported = "Position tracking requires the 64-bit Windows bridge."
            return false, unsupported
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *path, unsigned long capacity);
            void *GetCurrentProcess(void);
            int ReadProcessMemory(void *process, const void *address, void *buffer, size_t size, size_t *read);
        ]]
        local module = ffi.C.GetModuleHandleW(nil)
        local module_base = address(tonumber(ffi.cast("uintptr_t", module)))
        local path = ffi.new("char[1024]")
        local length = tonumber(ffi.C.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length)
        process, buffer, bytes_read = ffi.C.GetCurrentProcess(), ffi.new("uint8_t[?]", max_read), ffi.new("size_t[1]")
        if not module_base or not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(module_base + rva, size)
        end) or not matches_signatures(module_base) then
            unsupported = "Position tracking is unavailable for this executable."
            return false, unsupported
        end
        base = module_base
        return true
    end
    function tracker.arm(next_request)
        if type(next_request) ~= "table" or not integer(next_request.home_id, 1, 0x1fffe)
            or not integer(next_request.away_id, 1, 0x1fffe) or next_request.home_id == next_request.away_id then
            return false, "Invalid tracking teams."
        end
        if request and request.id == next_request.id and request.home_id == next_request.home_id
            and request.away_id == next_request.away_id then return true end
        local identities, empty = {}, {}
        for side, ids in ipairs({ next_request.home_player_ids, next_request.away_player_ids }) do
            if type(ids) ~= "table" or #ids ~= 23 then return false, "Both tracking squads are required." end
            for _, id in ipairs(ids) do
                if not integer(id, 1, 0x7fffffff) or identities[id] ~= nil then return false, "Invalid tracking identity." end
                identities[id] = side - 1
                empty[id] = { cells = {}, sampleCount = 0 }
            end
        end
        local count = 0
        for _ in pairs(identities) do count = count + 1 end
        if count ~= 46 then return false, "Both tracking squads are required." end
        local ok, reason = tracker.supported()
        if not ok then return false, reason end
        request = { id = next_request.id, home_id = next_request.home_id, away_id = next_request.away_id }
        expected, maps, frames = identities, empty, {}
        sampled_frames, rejected_frames, inactive_frames, last_error = 0, 0, 0, nil
        last_bucket, last_phase, last_frame, frozen = nil, nil, nil, false
        return true
    end
    function tracker.disarm()
        request, expected, maps, frames = nil, nil, nil, nil
        last_bucket, last_phase, last_frame, frozen = nil, nil, nil, false
    end
    function tracker.freeze() frozen = true end
    local function database()
        local singleton = ptr(base + 0x3705e10)
        local data = singleton and ptr(singleton + 0x50)
        return data and data + 0x35960 or nil
    end
    local function team_id(db, side)
        local encoded = dword(db + 0x138 + side * 0x690)
        return encoded and math.floor(encoded / 0x4000) % 0x20000 or nil
    end
    local function reject(reason)
        rejected_frames, last_error = rejected_frames + 1, reason
        return false, reason
    end
    local function coordinate(raw, offset, half, direction, bins)
        local value = field(raw, "f", offset, 4)
        -- Out-of-pitch observations (throw-in takers, exits) have no field bin.
        -- Reject rather than turning them into invented boundary coordinates.
        if type(value) ~= "number" or value ~= value or math.abs(value) > half then return nil end
        return math.min(bins - 1, math.floor((value * direction + half) / (half * 2) * bins))
    end
    function tracker.sample()
        if not request or not base then return false, "Position tracking is not armed." end
        if frozen then return false, "frozen" end
        local runtime = ptr(base + 0x36f3dc8)
        local state = runtime and ptr(runtime + 0x270)
        local game = state and read(state + 0x1168, 0x38)
        if not game then return reject("Match state is unreadable.") end
        local phase, playing, frame = u32(game, 0), u32(game, 4), u32(game, 0x30)
        if playing ~= 1 or (phase ~= 1 and phase ~= 3 and phase ~= 5 and phase ~= 7) then
            inactive_frames = inactive_frames + 1
            return false, "inactive"
        end
        local fps = dword(base + 0x351ae50)
        if not integer(fps, sampling_hz, 240) then return reject("Invalid native frame rate.") end
        local bucket = math.floor(frame * sampling_hz / fps)
        if phase == last_phase and (frame == last_frame or bucket == last_bucket) then return false, "unchanged" end
        local db = database()
        if not db or team_id(db, 0) ~= request.home_id or team_id(db, 1) ~= request.away_id then
            return reject("The active teams do not match the tracking request.")
        end
        local dimensions = ptr(runtime + 0x2aa8)
        local pitch = dimensions and read(dimensions, 8)
        if not pitch then return reject("Pitch dimensions are unreadable.") end
        local half_x, half_z = field(pitch, "f", 0, 4), field(pitch, "f", 4, 4)
        if not half_x or not half_z or half_x ~= half_x or half_z ~= half_z
            or half_x <= 0 or half_z <= 0 or half_x > 100000 or half_z > 100000 then
            return reject("Invalid native pitch dimensions.")
        end
        local active = read(state + 0x1748, 44)
        if not active then return reject("Active-player masks are unreadable.") end
        local pending, seen, team_snapshots, physical = {}, {}, {}, {}
        for side = 0, 1 do
            local team = ptr(runtime + (0xa3 + side) * 40)
            local tactics = ptr(runtime + (0xa1 + side) * 40)
            local raw = team and read(team, 0x2ee8)
            local sign = tactics and read(tactics + 0x254, 1)
            local direction = sign and sign:byte(1)
            if direction == 255 then direction = -1 end
            if not raw or u32(raw, 0) ~= side or (direction ~= -1 and direction ~= 1) then
                return reject("Unverified native team or direction.")
            end
            team_snapshots[side] = { team = team, tactics = tactics, raw = raw, sign = sign }
            for slot = 0, 10 do
                local index = side * 11 + slot
                if active:byte(index + 1) ~= 0 or active:byte(index + 23) ~= 0 then
                    local roster = u32(raw, 4 + slot * 4)
                    if not integer(roster, 0, 39) then return reject("Invalid active roster slot.") end
                    local id = u32(raw, 0xdc + roster * 0x128)
                    if expected[id] ~= side or seen[id]
                        or dword(db + 0x1308 + side * 40 * 0x188 + roster * 0x188 + 0x30) ~= id then
                        return reject("The active player identity is inconsistent.")
                    end
                    seen[id] = true
                    local player = ptr(runtime + (0xbf + index) * 40)
                    local position = player and read(player + 0x55c, 12)
                    if not position then return reject("An active position is unreadable.") end
                    physical[index] = player
                    local x, z = coordinate(position, 0, half_x, direction, width), coordinate(position, 8, half_z, direction, height)
                    if x and z then pending[#pending + 1] = { id = id, index = z * width + x } end
                end
            end
        end
        -- The read must remain in one engine frame and preserve both roster and
        -- physical-player pointers. A substitution or half boundary retries.
        if ptr(base + 0x36f3dc8) ~= runtime or ptr(runtime + 0x270) ~= state
            or read(state + 0x1168, 0x38) ~= game or read(state + 0x1748, 44) ~= active
            or database() ~= db or team_id(db, 0) ~= request.home_id or team_id(db, 1) ~= request.away_id
            or ptr(runtime + 0x2aa8) ~= dimensions or read(dimensions, 8) ~= pitch then
            return reject("The native frame changed during the position read.")
        end
        for side = 0, 1 do
            local snapshot = team_snapshots[side]
            if ptr(runtime + (0xa3 + side) * 40) ~= snapshot.team
                or ptr(runtime + (0xa1 + side) * 40) ~= snapshot.tactics
                or read(snapshot.team, 0x2ee8) ~= snapshot.raw or read(snapshot.tactics + 0x254, 1) ~= snapshot.sign then
                return reject("The native roster changed during the position read.")
            end
        end
        for index, player in pairs(physical) do
            if ptr(runtime + (0xbf + index) * 40) ~= player then return reject("A native player changed during the position read.") end
        end
        for _, observation in ipairs(pending) do
            local map = maps[observation.id]
            map.cells[observation.index] = (map.cells[observation.index] or 0) + 1
            map.sampleCount = map.sampleCount + 1
        end
        last_bucket, last_phase, last_frame = bucket, phase, frame
        sampled_frames = sampled_frames + 1
        frames[phase] = (frames[phase] or 0) + 1
        last_error = nil
        return true, #pending
    end
    function tracker.heatmap(player_id, side, played)
        local side_index = side == "home" and 0 or side == "away" and 1 or nil
        if not expected or expected[player_id] ~= side_index or sampled_frames == 0 then return nil end
        local map = maps[player_id]
        if not map or (played ~= false and map.sampleCount == 0) or (played == false and map.sampleCount ~= 0) then return nil end
        local bins = {}
        for index = 0, width * height - 1 do
            local count = map.cells[index]
            if count then bins[#bins + 1], bins[#bins + 2] = index, count end
        end
        return { schemaVersion = 2, width = width, height = height, bins = bins,
            sampleCount = map.sampleCount, orientation = "team-normalized", source = "live-position", unit = "samples", samplingHz = sampling_hz }
    end
    function tracker.status()
        local total, players, player_samples = 0, 0, {}
        for id, map in pairs(maps or {}) do
            total = total + map.sampleCount
            if map.sampleCount > 0 then players = players + 1 end
            local occupied = 0
            for _ in pairs(map.cells) do occupied = occupied + 1 end
            player_samples[#player_samples + 1] = { playerId = id, side = expected[id] == 0 and "home" or "away",
                sampleCount = map.sampleCount, occupiedCells = occupied }
        end
        table.sort(player_samples, function(a, b) return a.playerId < b.playerId end)
        return { state = request and (frozen and "frozen" or "armed") or "idle", sampledFrames = sampled_frames, rejectedFrames = rejected_frames,
            inactiveFrames = inactive_frames, samples = total, players = players, lastFrame = last_frame,
            lastPhase = last_phase, reason = last_error, firstHalfFrames = frames and frames[1] or 0,
            secondHalfFrames = frames and frames[3] or 0, playerSamples = player_samples }
    end
    return tracker
end)()
