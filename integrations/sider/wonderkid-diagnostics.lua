-- Bounded, immutable observations for explicitly claimed background test runs.
-- A JSON record is readable only after its separate ready marker is committed.
local wonderkid_diagnostics = (function()
    local api = {}
    local root, request_id, sequence, last_at = nil, nil, 0, -1
    local native_build
    local function quote(value)
        return '"' .. value:gsub('[%z\001-\031\\"]', function(c)
            if c == '\\' then return '\\\\' end
            if c == '"' then return '\\"' end
            return string.format('\\u%04x', string.byte(c))
        end) .. '"'
    end
    local function encode(value, depth, seen)
        local kind = type(value)
        if kind == 'nil' then return 'null' end
        if kind == 'boolean' then return value and 'true' or 'false' end
        if kind == 'string' then return quote(value:sub(1, 512)) end
        if kind == 'number' then
            if value ~= value or value == math.huge or value == -math.huge then return 'null' end
            return string.format('%.8f', value):gsub(',', '.'):gsub('0+$', ''):gsub('%.$', '')
        end
        if kind ~= 'table' or depth > 5 or seen[value] then return 'null' end
        seen[value] = true
        if value[1] ~= nil then
            local items = {}
            for index = 1, math.min(64, #value) do items[index] = encode(value[index], depth + 1, seen) end
            seen[value] = nil
            return '[' .. table.concat(items, ',') .. ']'
        end
        local keys, fields = {}, {}
        for key, _ in pairs(value) do
            if type(key) == 'string' and #key <= 64 then keys[#keys + 1] = key end
        end
        table.sort(keys)
        for index = 1, math.min(64, #keys) do
            local key = keys[index]
            fields[#fields + 1] = quote(key) .. ':' .. encode(value[key], depth + 1, seen)
        end
        seen[value] = nil
        return '{' .. table.concat(fields, ',') .. '}'
    end
    local function write(path, contents)
        local file = io.open(path, 'wb')
        if not file then return false end
        local written = file:write(contents)
        local closed = file:close()
        return written and closed and true or false
    end
    function api.arm(directory, id, build)
        if root or type(directory) ~= 'string' or type(id) ~= 'string'
            or #id ~= 32 or not id:match('^[0-9a-f]+$')
            or not wonderkid_game_profile or not wonderkid_game_profile.known_build(build) then return false end
        root, request_id, native_build = directory, id, build
        return true
    end
    function api.record(ctx, score, channels, stage, force)
        if not root or sequence >= 256 then return false end
        local now = os.time()
        -- 256 bounded records cover the full 900-second test lease, including
        -- cold loading and the second half, rather than expiring in the menus.
        if not force and now < last_at + 4 then return false end
        sequence = sequence + 1
        last_at = now
        score = score or {}
        -- Read once only when this bounded diagnostic record is emitted.
        local match_phase, match_phase_reason
        if type(channels.readNativeMatchPhase) == 'function' then
            match_phase, match_phase_reason = channels.readNativeMatchPhase()
        end
        local jit_active
        if type(jit) == 'table' and type(jit.status) == 'function' then jit_active = jit.status() end
        local data = { schemaVersion = 1, requestId = request_id, sequence = sequence,
            observedAtUnix = now, stage = stage or 'observing', nativeBuild = native_build,
            homeTeamId = ctx.home_team, awayTeamId = ctx.away_team, stadiumId = ctx.stadium,
            clockMinutes = score.clock_minutes, clockSeconds = score.clock_seconds,
            period = score.period, clockOwned = channels.clockOwned == true,
            scoreError = channels.scoreError,
            performance = channels.performance, control = channels.control,
            roles = channels.roles, gamePlan = channels.gamePlan, mental = channels.mental, emotionProbe = channels.emotionProbe,
            positionTracking = channels.positionTracking, heatmapMotion = channels.heatmapMotion,
            celebration = channels.celebration, commentary = channels.commentary, liveAssets = channels.liveAssets,
            wonderkidUi = channels.wonderkidUi,
            webHeatmap = channels.webHeatmap,
            nativeMatchPhase = match_phase, nativeMatchPhaseReason = match_phase_reason,
            input = channels.input, startup = channels.startup, jitEnabled = jit_active }
        local body = encode(data, 0, {}) .. '\n'
        if #body > 32768 then return false end
        local basename = 'diagnostic-' .. request_id .. '-' .. tostring(sequence)
        if not write(root .. basename .. '.json', body) then return false end
        return write(root .. basename .. '.ready', encode({ schemaVersion = 1,
            requestId = request_id, sequence = sequence }, 0, {}) .. '\n')
    end
    return api
end)()
