-- Wonderkid Career score capture for Sider 7.
-- On the supported build, export the prepared player's native full-time record.
-- F9 remains an unverified score-only diagnostic for other builds.

local m = {}
local bridge_root
local launched_request
local launch_request_invalidated = false
local overlay_assets = {}
local current_request
local request_error
local status = "Waiting for the prepared match."
local capture_sequence = 0
local native_supported = false
local runtime_profile
local exported_native_request
local highlight_kickoff_clock
local observed_match
local half_time_pending
local pending_result
local next_sample = 0
local menu_session
local startup_navigation
local fixed_request
local fixed_menu_ready = false
local fixed_kickoff_seen = false
local initial_guide_window_closed = false
local fixed_reported = false
local fixed_refresh_count = 0
local fixed_refresh_stage
local fixed_camera_refresh_count = 0
local performance_reported = false
local performance_armed = false
local mental_armed = false
local emotion_probe_armed = false
local roles_armed = false
local game_plan_armed = false
local player_fields_armed = false
local team_commentary_armed = false
local roles_reported
local bench_entry_minute
local test_options
local position_tracking_request
local position_tracking_frozen = false
local database_directory = "common\\etc\\pesdb\\"
local uniform_directory = "common\\character0\\model\\character\\uniform\\team\\"
local appearance_directory = "common\\character0\\model\\character\\appearance\\"
local crest_directory = "common\\render\\symbol\\flag\\"

local function clear_position_tracking()
    if position_tracking_request and wonderkid_position_tracking then wonderkid_position_tracking.disarm() end
    position_tracking_request, position_tracking_frozen = nil, false
end

local function stop_fixed_player()
    if performance_armed then wonderkid_performance.disarm() end
    if mental_armed then wonderkid_mental.disarm() end
    if emotion_probe_armed then wonderkid_emotion_probe.disarm() end
    if roles_armed then wonderkid_match_roles.disarm() end
    if game_plan_armed then wonderkid_game_plan.disarm() end
    if fixed_menu_ready or fixed_kickoff_seen then
        wonderkid_fixed_player.disarm()
        fixed_menu_ready = false
        fixed_kickoff_seen = false
    end
end

local function integer(value, minimum, maximum)
    return type(value) == "number"
        and value >= minimum and value <= maximum
        and value == math.floor(value)
end

local function exists(filename)
    local file = io.open(filename, "rb")
    if file then
        file:close()
        return true
    end
    return false
end

local function read_request()
    if not bridge_root then
        return nil, "Sider content directory is unavailable."
    end
    local file = io.open(bridge_root .. "request.ini", "rb")
    if not file then
        return nil, "No match request. Prepare the match in Wonderkid Career first."
    end
    local contents = file:read(4097)
    local closed = file:close()
    if not contents or not closed or #contents > 4096 then
        return nil, "Match request could not be read, or is too large."
    end
    if contents:find("[^\009\010\013\032-\126]") then
        return nil, "Match request must contain plain ASCII text."
    end

    local allowed = {
        schema_version = true,
        native_build = true,
        request_id = true,
        home_team_id = true,
        away_team_id = true,
        controlled_player_id = true,
        controlled_player_side = true,
        home_player_ids_hex = true,
        away_player_ids_hex = true,
        player_appearance = true,
        selected_boot_id = true,
        player_boots = true,
        player_gk_gloves = true,
        celebration_two = true,
        commentary_players_hex = true,
        commentary_home_callname = true,
        commentary_away_callname = true,
        stadium_id = true,
        stadium_name_hex = true,
        condition_shift = true,
        initial_stamina = true,
        tactical_affinity = true,
        position_index = true,
        team_affinity = true,
        team_player_ids = true,
        player_captain = true,
        player_bench = true,
        substitute_out_player_id = true,
        substitute_after_minute = true,
    }
    local values = {}
    for raw_line in (contents .. "\n"):gmatch("(.-)\n") do
        local line = raw_line:gsub("\r$", "")
        if not line:match("^%s*$") and not line:match("^%s*[#;]") then
            local key, value = line:match("^%s*([a-z_]+)%s*=%s*([%w_%,%.%-]+)%s*$")
            if not key or not allowed[key] or values[key] ~= nil
                or (key ~= "team_player_ids" and value:find(",", 1, true)) then
                return nil, "Malformed or duplicate field in match request."
            end
            values[key] = value
        end
    end

    if values.schema_version ~= "1" then
        return nil, "Unsupported or missing match request version."
    end
    local native_build = values.native_build or "fl26-26.2.0.3"
    if not wonderkid_game_profile or not wonderkid_game_profile.known_build(native_build) then
        return nil, "Unsupported native build in match request."
    end
    if not values.request_id or #values.request_id ~= 32
        or not values.request_id:match("^%x+$") then
        return nil, "Match request ID must contain 32 hexadecimal characters."
    end
    if not values.home_team_id or not values.home_team_id:match("^%d+$")
        or not values.away_team_id or not values.away_team_id:match("^%d+$") then
        return nil, "Match request team IDs must be positive integers."
    end
    local home_id = tonumber(values.home_team_id)
    local away_id = tonumber(values.away_team_id)
    if not integer(home_id, 1, 2147483647)
        or not integer(away_id, 1, 2147483647) or home_id == away_id then
        return nil, "Match request team IDs are invalid or identical."
    end
    local player_id, player_side
    if values.controlled_player_id or values.controlled_player_side then
        player_id = values.controlled_player_id and values.controlled_player_id:match("^%d+$")
            and tonumber(values.controlled_player_id)
        player_side = values.controlled_player_side
        if not integer(player_id, 1, 2147483647) or (player_side ~= "home" and player_side ~= "away") then
            return nil, "The prepared player ID or team side is invalid."
        end
    end
    local squad_ids = {}
    if values.home_player_ids_hex or values.away_player_ids_hex then
        local seen = {}
        for _, side in ipairs({ "home", "away" }) do
            local hex = values[side .. "_player_ids_hex"]
            if not player_id or not hex or #hex ~= 23 * 8 or not hex:match("^%x+$") then
                return nil, "Individual Records requires two complete prepared squads."
            end
            squad_ids[side] = {}
            for offset = 1, #hex, 8 do
                local id = tonumber(hex:sub(offset, offset + 7), 16)
                if not integer(id, 1, 2147483647) or seen[id] then
                    return nil, "Individual Records squad IDs are invalid or duplicated."
                end
                seen[id] = side
                squad_ids[side][#squad_ids[side] + 1] = id
            end
        end
        if seen[player_id] ~= player_side then return nil, "Individual Records controlled side does not match." end
    end
    -- Retired equipment flags remain valid only for old prepared requests.
    -- They never add equipment files to the live overlay inventory.
    for _, key in ipairs({ "player_appearance", "player_boots", "player_gk_gloves" }) do
        if values[key] and (values[key] ~= "1" or not player_id) then
            return nil, "The prepared player appearance is invalid."
        end
    end
    local selected_boot_id
    if values.selected_boot_id then
        selected_boot_id = values.selected_boot_id:match("^[1-9]%d?%d?%d?$") and tonumber(values.selected_boot_id)
        if not player_id or not integer(selected_boot_id, 1, 9999) then
            return nil, "The prepared player's boot model is invalid."
        end
    end
    local celebration_2
    if values.celebration_two then
        celebration_2 = values.celebration_two:match("^%d+$") and tonumber(values.celebration_two)
        if not player_id or not integer(celebration_2, 0, 162) then
            return nil, "The prepared player's second celebration is invalid."
        end
    end
    local commentary_players
    if values.commentary_players_hex then
        local hex = values.commentary_players_hex
        if not player_id or #hex < 46 * 16 or #hex > 128 * 16 or #hex % 16 ~= 0 or not hex:match("^%x+$") then
            return nil, "The prepared commentary assignments are invalid."
        end
        commentary_players = {}
        local seen = {}
        for offset = 1, #hex, 16 do
            local id = tonumber(hex:sub(offset, offset + 7), 16)
            local callname = tonumber(hex:sub(offset + 8, offset + 15), 16)
            if not integer(id, 1, 0x3ffff) or seen[id]
                or not (callname == 0xffffffff or integer(callname, 1, 0x3fffffff)) then
                return nil, "The prepared commentary player or callname is invalid."
            end
            seen[id] = true
            commentary_players[#commentary_players + 1] = { player_id = id, callname_id = callname }
        end
        if not seen[player_id] then return nil, "Commentary does not include the controlled player." end
    end
    local home_callname, away_callname
    if commentary_players then
        home_callname = values.commentary_home_callname and values.commentary_home_callname:match("^%d+$")
            and tonumber(values.commentary_home_callname)
        away_callname = values.commentary_away_callname and values.commentary_away_callname:match("^%d+$")
            and tonumber(values.commentary_away_callname)
        if not integer(home_id, 1, 0x3ffff) or not integer(away_id, 1, 0x3ffff)
            or not integer(home_callname, 0, 0xfffe) or not integer(away_callname, 0, 0xfffe) then
            return nil, "The prepared team commentary is invalid."
        end
    elseif values.commentary_home_callname or values.commentary_away_callname then
        return nil, "Team commentary requires prepared player commentary."
    end
    local stadium_id, stadium_name
    if values.stadium_id or values.stadium_name_hex then
        stadium_id = values.stadium_id and tonumber(values.stadium_id)
        local stock = { [47]=true, [45]=true, [44]=true, [42]=true, [41]=true, [40]=true,
            [20]=true, [19]=true, [17]=true, [16]=true, [13]=true, [46]=true, [54]=true }
        local hex = values.stadium_name_hex
        if not stock[stadium_id] or not hex or #hex < 2 or #hex > 300
            or #hex % 2 ~= 0 or not hex:match("^%x+$") then
            return nil, "The prepared stadium is invalid."
        end
        stadium_name = hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end)
        if stadium_name:find("[%z\001-\031\127]") then return nil, "The prepared stadium name is invalid." end
    end
    local condition_shift, initial_stamina
    if values.condition_shift or values.initial_stamina then
        condition_shift = values.condition_shift and tonumber(values.condition_shift)
        initial_stamina = values.initial_stamina and tonumber(values.initial_stamina)
        if not player_id or not integer(condition_shift, -2, 2) or not integer(initial_stamina, 0, 100) then
            return nil, "The prepared native performance values are invalid."
        end
    end
    local tactical_affinity, position_index
    if values.tactical_affinity or values.position_index then
        tactical_affinity, position_index = tonumber(values.tactical_affinity), tonumber(values.position_index)
        if not player_id or not integer(tactical_affinity, 90, 99) or not integer(position_index, 0, 12) then
            return nil, "The prepared tactical affinity is invalid."
        end
    end
    local team_affinity, team_player_ids
    if values.team_affinity or values.team_player_ids then
        team_affinity = values.team_affinity and tonumber(values.team_affinity)
        local ids = values.team_player_ids
        if not tactical_affinity or not integer(team_affinity, 90, 99)
            or home_id > 0x1ffff or away_id > 0x1ffff or not ids
            or #ids > 252 or not ids:match("^%d[%d,]*%d$") or ids:find(",,", 1, true) then
            return nil, "The prepared team affinity is invalid."
        end
        team_player_ids = {}
        local seen = {}
        for token in ids:gmatch("[^,]+") do
            local id = token:match("^%d+$") and tonumber(token)
            if not integer(id, 1, 0x3ffff) or seen[id] then
                return nil, "The prepared team affinity player IDs are invalid."
            end
            seen[id] = true
            team_player_ids[#team_player_ids + 1] = id
        end
        if #team_player_ids ~= 23 or not seen[player_id] then
            return nil, "Team affinity requires the controlled player's complete 23-player roster."
        end
    end
    for _, key in ipairs({ "player_captain", "player_bench" }) do
        if values[key] and (not player_id or (values[key] ~= "0" and values[key] ~= "1")) then
            return nil, "The prepared player role flag is invalid."
        end
    end
    local player_captain, player_bench = values.player_captain == "1", values.player_bench == "1"
    local substitute_out_player_id, substitute_after_minute
    if player_bench then
        substitute_out_player_id = values.substitute_out_player_id and values.substitute_out_player_id:match("^%d+$")
            and tonumber(values.substitute_out_player_id)
        substitute_after_minute = values.substitute_after_minute and values.substitute_after_minute:match("^%d+$")
            and tonumber(values.substitute_after_minute)
        if player_captain or not integer(substitute_out_player_id, 1, 0x3ffff)
            or substitute_out_player_id == player_id or not integer(substitute_after_minute, 45, 85) then
            return nil, "The prepared substitute assignment is invalid."
        end
    elseif values.substitute_out_player_id or values.substitute_after_minute then
        return nil, "A substitution schedule requires a benched player."
    end
    return {
        id = values.request_id,
        native_build = native_build,
        home_id = home_id,
        away_id = away_id,
        player_id = player_id,
        player_side = player_side,
        home_player_ids = squad_ids.home,
        away_player_ids = squad_ids.away,
        home_player_ids_hex = values.home_player_ids_hex,
        away_player_ids_hex = values.away_player_ids_hex,
        player_appearance = values.player_appearance == "1",
        selected_boot_id = selected_boot_id,
        player_boots = values.player_boots == "1",
        player_gk_gloves = values.player_gk_gloves == "1",
        celebration_2 = celebration_2,
        commentary_players = commentary_players,
        commentary_players_hex = values.commentary_players_hex,
        home_callname = home_callname,
        away_callname = away_callname,
        stadium_id = stadium_id,
        stadium_name = stadium_name,
        condition_shift = condition_shift,
        initial_stamina = initial_stamina,
        tactical_affinity = tactical_affinity,
        position_index = position_index,
        team_affinity = team_affinity,
        team_player_ids = team_player_ids,
        team_player_ids_csv = values.team_player_ids,
        player_captain = player_captain,
        player_bench = player_bench,
        substitute_out_player_id = substitute_out_player_id,
        substitute_after_minute = substitute_after_minute,
    }
end

local function same_request(left, right)
    return left and right and left.id == right.id and left.player_id == right.player_id
        and left.native_build == right.native_build
        and left.home_player_ids_hex == right.home_player_ids_hex and left.away_player_ids_hex == right.away_player_ids_hex
        and left.player_side == right.player_side and left.home_id == right.home_id and left.away_id == right.away_id
        and left.player_appearance == right.player_appearance
        and left.selected_boot_id == right.selected_boot_id
        and left.player_boots == right.player_boots and left.player_gk_gloves == right.player_gk_gloves
        and left.celebration_2 == right.celebration_2
        and left.commentary_players_hex == right.commentary_players_hex
        and left.home_callname == right.home_callname and left.away_callname == right.away_callname
        and left.stadium_id == right.stadium_id and left.stadium_name == right.stadium_name
        and left.condition_shift == right.condition_shift and left.initial_stamina == right.initial_stamina
        and left.tactical_affinity == right.tactical_affinity and left.position_index == right.position_index
        and left.team_affinity == right.team_affinity and left.team_player_ids_csv == right.team_player_ids_csv
        and left.player_captain == right.player_captain and left.player_bench == right.player_bench
        and left.substitute_out_player_id == right.substitute_out_player_id
        and left.substitute_after_minute == right.substitute_after_minute
end

local function refresh_request()
    local request, err = read_request()
    if launched_request and not same_request(request, launched_request) then
        launch_request_invalidated = true
    end
    if launch_request_invalidated then
        request, err = nil, "The prepared match changed after launch. Restart from Wonderkid Career."
        if wonderkid_startup_flow then wonderkid_startup_flow.stop() end
        if wonderkid_ui then wonderkid_ui.stop() end
        if wonderkid_ui_heatmap then wonderkid_ui_heatmap.stop() end
        if wonderkid_startup_native then wonderkid_startup_native.disarm() end
        if wonderkid_startup_logo_native then wonderkid_startup_logo_native.disarm() end
        if wonderkid_direct_match then wonderkid_direct_match.disarm() end
        if wonderkid_kickoff_exit then wonderkid_kickoff_exit.disarm() end
        if wonderkid_kickoff_exit and wonderkid_kickoff_exit.stop_match_result then wonderkid_kickoff_exit.stop_match_result() end
    end
    if player_fields_armed and not same_request(request, launched_request) then
        wonderkid_celebration.disarm()
        player_fields_armed = false
    end
    if team_commentary_armed and not same_request(request, launched_request) then
        wonderkid_team_commentary.disarm()
        team_commentary_armed = false
    end
    if game_plan_armed and not same_request(request, fixed_request) then
        wonderkid_game_plan.disarm()
        game_plan_armed = false
    end
    if (fixed_menu_ready or fixed_kickoff_seen) and not same_request(request, fixed_request) then
        stop_fixed_player()
    end
    if position_tracking_request and not same_request(request, position_tracking_request) then clear_position_tracking() end
    current_request = request
    request_error = err
    return request
end

local hud_colors, hud_colors_applied
local function apply_hud_colors(ctx)
    if not hud_colors or hud_colors_applied or not launched_request or launch_request_invalidated
        or not same_request(current_request, launched_request) or ctx.is_edit_mode
        or ctx.home_team ~= launched_request.home_id or ctx.away_team ~= launched_request.away_id then return end
    local reader = wonderkid_menu_native
    local base = tonumber(ffi.cast("uintptr_t", ffi.C.GetModuleHandleW(nil)))
    if not base or base == 0 or reader.read_u32(base + 0x14b6a60) ~= 0xa9058b48 then return end
    -- FL27 MatchInfo stores a copy of each team's editable kit colors.
    local manager = reader.read_ptr(base + 0x3705e10)
    local match_data = manager and reader.read_ptr(manager + 0x50)
    if not match_data then return end
    local home = match_data + 0x35960 + 0x138
    local teams = { home, home + 0x690 }
    local expected = { launched_request.home_id, launched_request.away_id }
    for side, team in ipairs(teams) do
        local id = reader.read_u32(team)
        if not id or math.floor(id / 0x4000) ~= expected[side] then return end
        for slot = 0, 2 do
            local header = reader.read_u32(team + 0x5d8 + 8 * slot)
            local index = slot == 1 and 0x10 or 0
            local goalkeeper = slot == 2 and 1 or 0
            if not header or header % 256 ~= index
                or math.floor(header / 256) % 2 ~= goalkeeper then return end
        end
    end
    for side, team in ipairs(teams) do
        local colors = hud_colors[side]
        for slot = 0, 2 do
            local at = team + 0x5da + 8 * slot
            local rgb = colors:sub(1 + 6 * slot, 6 + 6 * slot)
            if memory.read(at, 6) ~= rgb then memory.write(at, rgb) end
            if memory.read(at, 6) ~= rgb then return end
        end
    end
    hud_colors_applied = true
    log("Wonderkid Career match HUD kit colors applied for " .. launched_request.id:sub(1, 8))
end

local function inventory_overlay(root, request)
    hud_colors, hud_colors_applied = nil, false
    if request.native_build == "fl27-27.0.0.0" then
        local file = io.open(root .. "wonderkid-kit-colors.bin", "rb")
        if file then
            local data = file:read(41)
            file:close()
            if data and #data == 40 and tonumber(memory.unpack("u16", data:sub(1, 2))) == request.home_id
                and tonumber(memory.unpack("u16", data:sub(21, 22))) == request.away_id then
                hud_colors = { data:sub(3, 20), data:sub(23, 40) }
            end
        end
    end
    local key_prefix = "wonderkid-career/" .. request.id .. "/"
    local function add(directory, name, category)
        local relative = directory .. name
        local path = root .. relative
        if exists(path) then
            overlay_assets[relative:lower()] = { path = path, key = key_prefix .. name, name = name,
                category = category, requested = false, redirected = false, dataReady = false }
        end
    end
    for _, name in ipairs({ "Team.bin", "Player.bin", "PlayerAssignment.bin" }) do
        add(database_directory, name, "database")
    end
    if request.player_appearance then add(appearance_directory, "PlayerAppearance.bin", "appearance") end
    if request.selected_boot_id then
        add("common\\character0\\model\\character\\boots\\", "BootsList.bin", "appearance")
    end
    for _, team in ipairs({ request.home_id, request.away_id }) do
        for _, suffix in ipairs({ "", "_l", "_ll" }) do
            add(crest_directory, string.format("e_%06d_f%s.png", team, suffix), "crests")
        end
        for _, slot in ipairs({ "1st", "2nd", "GK1st" }) do
            add(uniform_directory .. team .. "\\", team .. "_DEF_" .. slot .. ".bin", "kits")
        end
    end
    add(uniform_directory, "UniformParameter.bin", "kits")
end

local function overlay_asset(filename)
    if type(filename) ~= "string" then return nil end
    return overlay_assets[filename:gsub("/", "\\"):lower()]
end

function m.livecpk_make_key(_, filename)
    if wonderkid_startup_logo_native then wonderkid_startup_logo_native.observe_asset(filename, false) end
    local result_key = wonderkid_kickoff_exit and wonderkid_kickoff_exit.match_result_key
        and wonderkid_kickoff_exit.match_result_key(filename)
    if result_key then return result_key end
    local startup_key = wonderkid_startup_flow and wonderkid_startup_flow.make_key(filename)
    if startup_key then return startup_key end
    local theme_key = wonderkid_ui and wonderkid_ui.make_key(filename)
    if theme_key then return theme_key end
    local asset = overlay_asset(filename)
    if asset then asset.requested = true; return asset.key end
end

function m.livecpk_get_filepath(_, filename, key)
    local result_path = wonderkid_kickoff_exit and wonderkid_kickoff_exit.match_result_path
        and wonderkid_kickoff_exit.match_result_path(filename, key)
    if result_path then return result_path end
    local startup_path = wonderkid_startup_flow and wonderkid_startup_flow.get_filepath(filename, key)
    if startup_path then return startup_path end
    local theme_path = wonderkid_ui and wonderkid_ui.get_filepath(filename, key)
    if theme_path then return theme_path end
    local asset = overlay_asset(filename)
    if asset and key == asset.key then
        asset.redirected = true
        if not asset.logged then
            asset.logged = true
            log("Wonderkid Career supplying " .. asset.name .. " for " .. launched_request.id:sub(1, 8))
        end
        return asset.path
    end
end

local function live_asset_snapshot()
    local result = { prepared = 0, requested = 0, redirected = 0, dataReady = 0, files = {} }
    -- The inventory contains only 3 database files and at most 16 prepared
    -- visuals. Repeated engine requests never grow the observed path set.
    for _, asset in pairs(overlay_assets) do
        if result.prepared >= 19 then break end
        result.prepared = result.prepared + 1
        for _, field in ipairs({ "requested", "redirected", "dataReady" }) do
            if asset[field] then result[field] = result[field] + 1 end
        end
        result.files[#result.files + 1] = { category = asset.category, name = asset.name,
            requested = asset.requested, redirected = asset.redirected, dataReady = asset.dataReady }
    end
    table.sort(result.files, function(left, right) return left.name < right.name end)
    return result
end

local function current_score(ctx, request)
    if not request then
        return nil, request_error or "No prepared match request."
    end
    if ctx.home_team ~= request.home_id or ctx.away_team ~= request.away_id then
        return nil, "Selected home/away teams do not match the prepared match."
    end
    if type(match) ~= "table" or type(match.stats) ~= "function" then
        return nil, "Match statistics are unavailable in this Sider version."
    end
    local stats = match.stats()
    if type(stats) ~= "table" then
        return nil, "No current match stats. Check match-stats.enabled = 1."
    end
    if not integer(stats.home_score, 0, 20) or not integer(stats.away_score, 0, 20) then
        return nil, "Current score is missing or outside the supported range 0-20."
    end
    -- Never use a cached score after match.stats() becomes unavailable.
    return {
        home_score = stats.home_score,
        away_score = stats.away_score,
        period = integer(stats.period, 0, 5) and stats.period or nil,
        clock_minutes = integer(stats.clock_minutes, 0, 999) and stats.clock_minutes or nil,
        clock_seconds = integer(stats.clock_seconds, 0, 59) and stats.clock_seconds or nil,
        ptr = stats.ptr,
    }
end

local function json_integer_or_null(value)
    if value == nil then return "null" end
    return string.format("%d", value)
end

local function write_closed(filename, contents)
    local file, open_error = io.open(filename, "wb")
    if not file then
        return nil, open_error or "Could not open output file."
    end
    local written, write_error = file:write(contents)
    local closed, close_error = file:close()
    if not written or not closed then
        return nil, write_error or close_error or "Could not finish output file."
    end
    return true
end

-- Use an explicit list for the optional detail record. Only finite positive
-- or zero numbers can be serialized, and decimal formatting is locale-neutral.
local stat_fields = {
    "penaltiesScored", "freeKicksScored", "shots", "shotsOnTarget", "passes",
    "successfulPasses", "crosses", "fouls", "offsides", "freeKicks", "cornerKicks",
    "interceptions", "minutesPlayed", "touches", "distanceDribbledMeters",
    "averageSpeedKmh", "tackles", "tacklesWon", "clearances", "shotsFaced",
    "shotsFacedOnTarget", "saves",
}

local function json_detail(stats)
    local fields = {}
    if type(stats) == "table" then
        for _, key in ipairs(stat_fields) do
            local value = stats[key]
            if type(value) == "number" and value >= 0 and value <= 1000000 then
                local scaled = math.floor(value * 10 + 0.5)
                local serialized = string.format("%d.%d", math.floor(scaled / 10), scaled % 10)
                fields[#fields + 1] = '"' .. key .. '":' .. serialized
            end
        end
    end
    return "{" .. table.concat(fields, ",") .. "}"
end

local function json_heatmap(heatmap)
    if type(heatmap) == "table" and heatmap.schemaVersion == 2 then
        if heatmap.width ~= 64 or heatmap.height ~= 40 or heatmap.orientation ~= "team-normalized"
            or heatmap.source ~= "live-position" or heatmap.unit ~= "samples" or heatmap.samplingHz ~= 10
            or not integer(heatmap.sampleCount, 0, 0xffffffff) or type(heatmap.bins) ~= "table"
            or #heatmap.bins > 5120 or #heatmap.bins % 2 ~= 0 then return nil end
        local bins, total, previous = {}, 0, -1
        for offset = 1, #heatmap.bins, 2 do
            local index, count = heatmap.bins[offset], heatmap.bins[offset + 1]
            if not integer(index, previous + 1, 2559) or not integer(count, 1, 0xffffffff) then return nil end
            previous, total = index, total + count
            bins[#bins + 1], bins[#bins + 2] = string.format("%.0f", index), string.format("%.0f", count)
        end
        if total ~= heatmap.sampleCount then return nil end
        return string.format('{"schemaVersion":2,"width":64,"height":40,"orientation":"team-normalized",' ..
            '"source":"live-position","unit":"samples","samplingHz":10,"sampleCount":%.0f,"bins":[%s]}',
            total, table.concat(bins, ","))
    end
    if type(heatmap) ~= "table" or heatmap.schemaVersion ~= 1 or heatmap.width ~= 14 or heatmap.height ~= 10
        or heatmap.orientation ~= "pes-normalized" or heatmap.source ~= "pes-native" or heatmap.unit ~= "samples"
        or not integer(heatmap.sampleCount, 0, 0xffffffff) or type(heatmap.cells) ~= "table" or #heatmap.cells ~= 140 then return nil end
    local cells, total = {}, 0
    for index = 1, 140 do
        local value = heatmap.cells[index]
        if not integer(value, 0, 0xffffffff) then return nil end
        total = total + value
        cells[index] = string.format("%.0f", value)
    end
    if total ~= heatmap.sampleCount then return nil end
    return string.format('{"schemaVersion":1,"width":14,"height":10,"orientation":"pes-normalized",' ..
        '"source":"pes-native","unit":"samples","sampleCount":%.0f,"cells":[%s]}', total, table.concat(cells, ","))
end

local function json_individual_records(records)
    local rows = {}
    for _, entry in ipairs(records) do
        local rating = "null"
        if entry.played and entry.rating ~= nil then
            local scaled = math.floor(entry.rating * 10 + 0.5)
            rating = string.format("%d.%d", math.floor(scaled / 10), scaled % 10)
        end
        local heatmap = json_heatmap(entry.heatmap)
        rows[#rows + 1] = string.format('{"playerId":%d,"side":"%s","played":%s,' ..
            '"goals":%d,"assists":%d,"rating":%s,"details":%s%s}', entry.playerId, entry.side,
            entry.played and "true" or "false", entry.goals, entry.assists, rating, json_detail(entry.details),
            heatmap and ',"heatmap":' .. heatmap or "")
    end
    return "[" .. table.concat(rows, ",") .. "]"
end

local function write_capture(request, score, player, details, individual_records, heatmap)

    local timestamp = string.format("%.0f", os.time())
    local capture_id
    local result_path
    local ready_path
    -- A request may be captured again for correction. Every capture has new files.
    -- Also skip existing files after a Sider/module restart resets the counter.
    for attempt = 1, 10000 do
        capture_sequence = capture_sequence + 1
        local candidate = "capture-" .. request.id .. "-" .. timestamp .. "-" .. tostring(capture_sequence)
        local candidate_json = bridge_root .. candidate .. ".json"
        local candidate_ready = bridge_root .. candidate .. ".ready"
        if not exists(candidate_json) and not exists(candidate_ready) then
            capture_id = candidate
            result_path = candidate_json
            ready_path = candidate_ready
            break
        end
    end
    if not capture_id then
        status = "No unused capture filename is available."
        return false
    end

    -- Identifiers are restricted ASCII, so they need no arbitrary JSON escaping.
    local payload = string.format(
        '{"schemaVersion":1,"requestId":"%s","captureId":"%s",' ..
        '"source":"%s","homeTeamId":%d,"awayTeamId":%d,' ..
        '"homeScore":%d,"awayScore":%d,"period":%s,' ..
        '"clockMinutes":%s,"clockSeconds":%s,"completionVerified":%s',
        request.id, capture_id, player and "sider-native" or "sider-key",
        request.home_id, request.away_id,
        score.home_score, score.away_score,
        json_integer_or_null(score.period),
        json_integer_or_null(score.clock_minutes),
        json_integer_or_null(score.clock_seconds), player and "true" or "false"
    )
    if player then
        local rating = "null"
        if player.played ~= false and player.rating ~= nil then
            local scaled = math.floor(player.rating * 10 + 0.5)
            rating = string.format("%d.%d", math.floor(scaled / 10), scaled % 10)
        end
        payload = payload .. string.format(
            ',"nativeBuild":"%s","controlledPlayerId":%d,' ..
            '"played":%s,"goals":%d,"assists":%d,"rating":%s,"playerStats":%s',
            runtime_profile.native_build, player.playerId, player.played == false and "false" or "true",
            player.goals, player.assists, rating, details
        )
        if individual_records then payload = payload .. ',"individualRecords":' .. individual_records end
        if heatmap then payload = payload .. ',"playerHeatmap":' .. heatmap end
    end
    payload = payload .. "}\n"
    local written, write_error = write_closed(result_path, payload)
    if not written then
        status = "Score export failed. See sider.log."
        log("Wonderkid Career result write failed: " .. tostring(write_error))
        return false
    end

    -- Sider strips os.rename/remove. A separate marker replaces atomic rename:
    -- Node must read the JSON only after this marker exists and is valid.
    local marker = string.format(
        '{"schemaVersion":1,"requestId":"%s","captureId":"%s"}\n',
        request.id, capture_id
    )
    local ready, ready_error = write_closed(ready_path, marker)
    if not ready then
        status = "Score file written, but not committed. See sider.log."
        log("Wonderkid Career ready marker write failed: " .. tostring(ready_error))
        return false
    end
    if player then
        status = string.format("Final score and player record exported: %d-%d.", score.home_score, score.away_score)
    else
        status = string.format("Exported current score %d-%d; match end unverified.", score.home_score, score.away_score)
    end
    log("Wonderkid Career " .. (player and "native full-time capture: " or "unverified score capture: ") .. capture_id)
    return true
end

local function reset_match(clear_tracking)
    if clear_tracking then clear_position_tracking() end
    observed_match = nil
    half_time_pending = nil
    pending_result = nil
    highlight_kickoff_clock = nil
end

-- Sider stores registered callbacks outside the module's Lua table. Keep
-- every registered function reachable from the returned module.
m.context_reset = function() reset_match(true) end

local flow_path = "common/script/flow/match/"
local exhibition_kickoff = "common/script/flow/exhibition/exhibimatchinit.json"
local menu_flows = {
    ["common/script/flow/intro/menupretitle.json"] = "pre-title",
    ["common/script/flow/intro/menutitle.json"] = "title",
    ["common/script/flow/intro/procsystemdataload.json"] = "system-data",
    ["common/script/flow/topmenu/topmenu.json"] = "top-menu",
    ["common/script/flow/topmenu/topmenunew.json"] = "main",
    ["common/script/flow/topmenu/topmenumodeinit.json"] = "mode",
    ["common/script/flow/exhibition/exhibiflowinit.json"] = "local-match",
    ["common/script/flow/exhibition/exhibisidesetting.json"] = "side-selection",
    ["common/script/flow/exhibition/exhibiugccheck.json"] = "ugc-check",
    ["common/script/flow/exhibition/exhibiteamsel.json"] = "team-selection",
    ["common/script/flow/exhibition/exhibichangecompedesignkind.json"] = "competition-design",
    ["common/script/flow/exhibition/exhibimatchmenu.json"] = "pre-match-menu",
    ["common/script/flow/exhibition/exhibimatchinit.json"] = "match-init",
}
local last_menu_trace

local function trace_menu_asset(ctx, flow)
    local menu = menu_flows[flow]
    local request = current_request
    if not menu or not request then return end
    -- Data-ready means the file loaded, not that the menu is on screen. This
    -- trace measures event order before any automated controller is enabled.
    local line = string.format("Wonderkid Career menu asset: %s request=%s teams=%s/%s matches=%s",
        menu, request.id:sub(1, 8), tostring(ctx.home_team), tostring(ctx.away_team),
        tostring(ctx.home_team == request.home_id and ctx.away_team == request.away_id))
    if last_menu_trace ~= line then
        last_menu_trace = line
        log(line)
    end
end

local function clock_rewound(score, previous)
    return score.clock_minutes < previous.minutes
        or (score.clock_minutes == previous.minutes and integer(score.clock_seconds, 0, 59)
            and integer(previous.seconds, 0, 59) and score.clock_seconds < previous.seconds)
end

local function owns_score(ctx, request, score)
    return (fixed_kickoff_seen and observed_match and request and score and score.ptr
        and observed_match.id == request.id and observed_match.ptr == score.ptr
        and integer(score.clock_minutes, 1, 150)
        and (not clock_rewound(score, observed_match)
            or (half_time_pending and half_time_pending.verified and score.clock_minutes == 45
                and score.clock_seconds == 0 and (score.period == 1 or score.period == 2)))
        and ctx.home_team == request.home_id and ctx.away_team == request.away_id) == true
end

-- A separate, narrower first-minute lease for replay observation only. The
-- result/statistics authority above still requires its original live clock.
local function highlight_owns_kickoff(ctx, request, score)
    if not wonderkid_highlight_events or not fixed_kickoff_seen or not request or not score
        or not same_request(request, fixed_request) or not same_request(request, launched_request)
        or ctx.is_edit_mode or ctx.home_team ~= request.home_id or ctx.away_team ~= request.away_id
        or not score.ptr or score.clock_minutes ~= 0 or score.period ~= 1
        or not integer(score.clock_seconds, 0, 59) or not wonderkid_fixed_player then
        highlight_kickoff_clock = nil; return false
    end
    local lock = wonderkid_fixed_player.status()
    if lock.state ~= "applied" or lock.playerId ~= request.player_id or lock.bench ~= false
        or not integer(lock.slot, 0, 21) or lock.cameraReadbackVerified ~= true
        or lock.cameraReadbackStage ~= "committed" then
        highlight_kickoff_clock = nil; return false
    end
    local previous = highlight_kickoff_clock
    highlight_kickoff_clock = {id=request.id,ptr=score.ptr,seconds=score.clock_seconds}
    return (previous and previous.id == request.id and previous.ptr == score.ptr
        and score.clock_seconds > previous.seconds) == true
end

local function derived_period_jitter(ctx, request, score)
    -- Sider 7.3.3 sider_match_get_stats derives period from clock_minutes and
    -- is_injury_time. It is not the game's native half/match lifecycle:
    -- 45..89 produces 1/2, and 90..104 produces 2/3 as that flag updates.
    if not observed_match or not request or not score or score.ptr ~= observed_match.ptr
        or observed_match.id ~= request.id or not same_request(request, launched_request)
        or ctx.home_team ~= request.home_id or ctx.away_team ~= request.away_id
        or not integer(score.clock_seconds, 0, 59) or not integer(observed_match.seconds, 0, 59)
        or clock_rewound(score, observed_match) then return false end
    if fixed_kickoff_seen and same_request(request, fixed_request) and observed_match.firstHalfObserved
        and not observed_match.halfTimePassed and integer(observed_match.minutes, 45, 89)
        and integer(score.clock_minutes, 45, 89)
        and integer(observed_match.period, 1, 2) and integer(score.period, 1, 2) then return true end
    -- The live tracker stops before minute 90. A later 3/2 injury-time change
    -- therefore never becomes a stored phase regression; final capture still
    -- requires its separate native result flow and finalized player record.
    return false
end

local function verified_regulation_period(ctx, request, score)
    -- Sider maps match_stage 0x10 to period 5 even during a normal penalty.
    -- Keep that raw value in diagnostics, but do not promote it into a half
    -- transition when the published native MatchInfo proves the same half.
    -- Missing/changed native evidence preserves the original fail-closed path.
    if not observed_match or not request or not score or score.period ~= 5
        or not fixed_kickoff_seen or not same_request(request, fixed_request)
        or not same_request(request, launched_request) or observed_match.id ~= request.id
        or observed_match.ptr ~= score.ptr or ctx.home_team ~= request.home_id or ctx.away_team ~= request.away_id
        or not integer(score.clock_seconds, 0, 59) or not integer(observed_match.seconds, 0, 59)
        or clock_rewound(score, observed_match) or not wonderkid_native_stats
        or type(wonderkid_native_stats.read_match_phase) ~= "function" then return nil end
    local expected_phase
    if observed_match.firstHalfObserved and not observed_match.halfTimePassed
        and integer(observed_match.period, 1, 2) and integer(score.clock_minutes, 1, 89) then expected_phase = 1
    elseif observed_match.halfTimePassed and observed_match.period == 2
        and integer(score.clock_minutes, 45, 99) then expected_phase = 3 end
    if not expected_phase then return nil end
    local native = wonderkid_native_stats.read_match_phase(request.home_id, request.away_id, request.player_id, request.player_side)
    if not native or native.phase ~= expected_phase or native.source ~= "native-MATCH-INFO"
        or native.homeTeamId ~= request.home_id or native.awayTeamId ~= request.away_id
        or native.playerId ~= request.player_id or native.playerSide ~= request.player_side then return nil end
    if observed_match.rawPeriod ~= 5 then
        log("Wonderkid Career preserved native regulation half during Sider period 5: phase=" .. tostring(native.phase)
            .. " player=" .. tostring(native.playerId) .. " minute=" .. tostring(score.clock_minutes))
    end
    return observed_match.period
end

local function reconcile_half_time_clock(ctx, request, score, now)
    if not observed_match then return end
    local same_match = fixed_kickoff_seen and request and score and score.ptr
        and same_request(request, launched_request) and same_request(request, fixed_request)
        and observed_match.id == request.id and observed_match.ptr == score.ptr
        and ctx.home_team == request.home_id and ctx.away_team == request.away_id
        and not observed_match.halfTimePassed and observed_match.firstHalfObserved
        and integer(observed_match.period, 1, 2)
        -- The stock short-match clock can extend the first half past 59.
        -- Match the live observation tracker's <90 range, while the target
        -- remains exactly 45:00 and still needs the native halftime proof.
        and integer(observed_match.minutes, 44, 89)
    local boundary_clock = score and score.clock_minutes == 45 and score.clock_seconds == 0
        and (score.period == 1 or score.period == 2)
    local view = same_match and wonderkid_menu_native and wonderkid_menu_native.observe and wonderkid_menu_native.observe()
    local halftime_view = view and (view.screen == "half-time" or view.screen == "match-team-stats")
        and view.phase == 0 and view.teamsMatch == true
        and view.homeTeamId == request.home_id and view.awayTeamId == request.away_id
    -- The native HALFTIME enum is 2 (FL27 466045..466054). Some
    -- TeamStats screens retain first-half injury time until play resumes.
    -- Only the exact ready native page can establish this alternate witness;
    -- later views retain the same score, request and native halftime phase.
    local added_clock = same_match and score.period == 1 and integer(score.clock_minutes, 45, 89)
        and integer(score.clock_seconds, 0, 59) and not boundary_clock
    local added_entry = added_clock and not clock_rewound(score, observed_match)
        and view and view.screen == "match-team-stats" and halftime_view and view.ready == true
        and view.statsAction == "a" and type(view.statsToken) == "string"
        and #view.statsToken > 0 and #view.statsToken <= 256
    local prior_added = half_time_pending and half_time_pending.addedTimeMinutes
    local added_same = added_clock and prior_added and half_time_pending.verified
        and score.clock_minutes == prior_added and score.clock_seconds == half_time_pending.addedTimeSeconds
    local native_half, native_second_transition
    if (added_entry or added_same) and wonderkid_native_stats and wonderkid_native_stats.read_match_phase then
        local witness = wonderkid_native_stats.read_match_phase(request.home_id, request.away_id, request.player_id, request.player_side)
        local identity = witness and integer(witness.playing, 0, 3) and witness.source == "native-MATCH-INFO"
            and witness.homeTeamId == request.home_id and witness.awayTeamId == request.away_id
            and witness.playerId == request.player_id and witness.playerSide == request.player_side
        native_half = identity and witness.phase == 2
        native_second_transition = identity and witness.phase == 3
    end
    added_entry = added_entry and native_half
    -- Merely crossing 45:00 can produce period 2 before first-half injury
    -- time is published. Require native halftime UI or an actual clock reset
    -- before holding the lifecycle for a bounded native-UI transition.
    local new_boundary = same_match and ((boundary_clock and (halftime_view or clock_rewound(score, observed_match))) or added_entry)
    if not same_match or (not half_time_pending and not new_boundary) then
        if half_time_pending then return "rejected" end
        return
    end
    if not half_time_pending then
        half_time_pending = { deadline = now + 30, lastAt = now, requestId = request.id,
            ptr = score.ptr, homeId = request.home_id, awayId = request.away_id }
    end
    local pending = half_time_pending
    if now < pending.lastAt or (not pending.verified and now > pending.deadline) then return "rejected" end
    pending.lastAt = now
    if added_same and native_second_transition then
        -- Native phase can advance before Sider publishes its second-half
        -- clock. Retain no input authorization and never renew this deadline.
        return now <= pending.lastViewAt + 30 and "pending" or "rejected"
    end
    if (added_entry or added_same) and native_half then
        if prior_added and not added_same then return "rejected" end
        local records = not halftime_view and wonderkid_menu_native.observe_player_records
            and wonderkid_menu_native.observe_player_records(request)
        local ready_child = (halftime_view and view.ready == true)
            or (view and view.screen == "game-plan" and view.phase == 0 and view.ready == true
                and view.teamsMatch == true and view.homeTeamId == request.home_id and view.awayTeamId == request.away_id)
            or (records and records.ready == true and records.screen == "player-records" and records.requestId == request.id)
        if ready_child then
            pending.verified, pending.lastViewAt = true, now
            pending.addedTimeMinutes, pending.addedTimeSeconds = score.clock_minutes, score.clock_seconds
            pending.addedTimeNativePhase = 2
            if view and view.screen == "match-team-stats" then pending.addedTimeStatsToken = view.statsToken end
            return "boundary"
        end
        if pending.verified and now <= pending.lastViewAt + 30 then return "pending" end
        return "rejected"
    end
    if boundary_clock and halftime_view then
        pending.addedTimeMinutes, pending.addedTimeSeconds, pending.addedTimeNativePhase, pending.addedTimeStatsToken = nil, nil, nil, nil
        -- Sider can briefly report 2 then 1 while this same native halftime
        -- screen owns 45:00. Preserve the live lease and actual observations;
        -- do not commit period 2 until play resumes. A user's verified halftime
        -- menu may remain open indefinitely without exhausting a UI-load timer.
        pending.verified, pending.lastViewAt = true, now
        return "boundary"
    end
    if boundary_clock and pending.verified and view and view.screen == "game-plan"
        and view.phase == 0 and view.teamsMatch == true
        and view.homeTeamId == request.home_id and view.awayTeamId == request.away_id then
        -- Normal users can edit halftime tactics for longer than a loading
        -- transition. This exact owned child menu preserves an already verified
        -- boundary, but cannot establish one or authorize a menu input itself.
        pending.lastViewAt = now
        return "boundary"
    end
    if boundary_clock and pending.verified and wonderkid_menu_native.observe_player_records then
        local records = wonderkid_menu_native.observe_player_records(request)
        if records and records.ready == true and records.screen == "player-records"
            and records.requestId == request.id then
            -- A typed, roster-bound child view may retain an existing halftime
            -- lease. It cannot establish the boundary or authorize an input.
            pending.lastViewAt = now
            return "boundary"
        end
    end
    if pending.verified and not halftime_view and score.period == 2 then
        local progressed = integer(score.clock_minutes, 45, 59) and integer(score.clock_seconds, 0, 59)
            and (score.clock_minutes > 45 or score.clock_seconds > 0)
        local footer = boundary_clock and wonderkid_menu_native.observe_match_footer
            and wonderkid_menu_native.observe_match_footer()
        local resumed = footer and footer.screen == "match-footer" and footer.ready and footer.teamsMatch == true
            and footer.homeTeamId == request.home_id and footer.awayTeamId == request.away_id
        if progressed or resumed then
            observed_match.minutes, observed_match.seconds = 45, 0
            observed_match.period, observed_match.halfTimePassed = 2, true
            half_time_pending = nil
            log("Wonderkid Career verified native halftime clock boundary: same-match native halftime -> second-half play.")
            return "accepted"
        end
    end
    if not boundary_clock then return "rejected" end
    local deadline = pending.verified and pending.lastViewAt + 30 or pending.deadline
    if now <= deadline then return "pending" end
    return "rejected"
end

local function diagnostic_snapshot(ctx, score, stage, force, score_error)
    if not test_options or not wonderkid_diagnostics then return end
    local request = launched_request
    local function load_status(helper, method, requested)
        local state, count = "not-requested", 0
        if requested then
            state = "unavailable"
            if helper and type(helper[method]) == "function" then state, count = helper[method]() end
        end
        return { requested = requested == true, state = state,
            appliedLoads = integer(count, 0, 0xffffffff) and count or 0 }
    end
    local celebration = load_status(wonderkid_celebration, "status", request and request.celebration_2 ~= nil)
    celebration.playerId = request and request.player_id
    celebration.celebrationId = request and request.celebration_2
    local players = load_status(wonderkid_celebration, "commentary_status", request and request.commentary_players ~= nil)
    players.expectedPlayers = request and request.commentary_players and #request.commentary_players or 0
    if players.requested and wonderkid_celebration and type(wonderkid_celebration.commentary_readback) == "function" then
        local readback = wonderkid_celebration.commentary_readback()
        players.controlledAppliedLoads = readback.controlledAppliedLoads
        players.controlledPlayerId = readback.controlledPlayerId
        players.controlledCallnameId = readback.controlledCallnameId
    end
    local teams = load_status(wonderkid_team_commentary, "status", request and request.commentary_players ~= nil)
    teams.homeTeamId, teams.awayTeamId = request and request.home_id, request and request.away_id
    wonderkid_diagnostics.record(ctx, score, {
        celebration = celebration, commentary = { players = players, teams = teams },
        liveAssets = live_asset_snapshot(),
        wonderkidUi = wonderkid_ui and wonderkid_ui.status(),
        webHeatmap = wonderkid_ui_heatmap and wonderkid_ui_heatmap.status(),
        readNativeMatchPhase = function()
            if request and wonderkid_native_stats and wonderkid_native_stats.read_match_phase then
                return wonderkid_native_stats.read_match_phase(request.home_id, request.away_id, request.player_id, request.player_side)
            end
            return nil, "Native match phase reader unavailable"
        end,
        performance = wonderkid_performance and wonderkid_performance.status(),
        control = wonderkid_fixed_player and wonderkid_fixed_player.status(),
        roles = wonderkid_match_roles and wonderkid_match_roles.status(),
        gamePlan = wonderkid_game_plan and wonderkid_game_plan.status(),
        mental = wonderkid_mental and wonderkid_mental.status(),
        emotionProbe = emotion_probe_armed and wonderkid_emotion_probe.status() or nil,
        positionTracking = wonderkid_position_tracking and wonderkid_position_tracking.status(),
        heatmapMotion = wonderkid_menu_navigation.heatmap_motion_status and wonderkid_menu_navigation.heatmap_motion_status(request),
        input = wonderkid_menu_input and wonderkid_menu_input.stats and wonderkid_menu_input.stats(),
        startup = {
            navigation = menu_session and wonderkid_menu_navigation.snapshot and wonderkid_menu_navigation.snapshot(menu_session)
                or startup_navigation,
            native = wonderkid_startup_native and wonderkid_startup_native.status(),
            logo = wonderkid_startup_logo_native and wonderkid_startup_logo_native.status(),
            flow = wonderkid_startup_flow and wonderkid_startup_flow.status(),
            direct = wonderkid_direct_match and wonderkid_direct_match.status(),
            kickoffExit = wonderkid_kickoff_exit and wonderkid_kickoff_exit.status(),
        },
        clockOwned = owns_score(ctx, current_request, score),
        scoreError = score_error,
    }, stage, force)
end

function m.data_ready(ctx, filename)
    if wonderkid_ui then wonderkid_ui.data_ready(filename) end
    if type(filename) ~= "string" then return end
    if wonderkid_startup_flow then wonderkid_startup_flow.data_ready(filename) end
    if wonderkid_startup_logo_native then wonderkid_startup_logo_native.observe_asset(filename, true) end
    local asset = overlay_asset(filename)
    if asset and asset.redirected then asset.dataReady = true end
    local flow = filename:gsub("\\", "/"):lower()
    trace_menu_asset(ctx, flow)
    if flow == exhibition_kickoff then hud_colors_applied = false end
    if flow == exhibition_kickoff and wonderkid_kickoff_exit then wonderkid_kickoff_exit.disarm() end
    if fixed_request and (fixed_menu_ready or (test_options and menu_session and menu_session.preMatchVerified))
        and flow == exhibition_kickoff then
        local request = refresh_request()
        if same_request(request, fixed_request)
            and ctx.home_team == fixed_request.home_id and ctx.away_team == fixed_request.away_id then
            local enabled, reason = wonderkid_fixed_player.enable()
            if enabled then
                fixed_kickoff_seen = true
                initial_guide_window_closed = false
                reset_match(true) -- discard a stale pre-match scoreboard before owning its clock
                bench_entry_minute = nil
                if performance_armed and not wonderkid_performance.enable() then
                    log("Wonderkid Career performance unavailable: the initial match lease did not enable.")
                end
                if mental_armed and not wonderkid_mental.enable() then log("Wonderkid Career tactical affinity did not enable.") end
                if emotion_probe_armed then wonderkid_emotion_probe.mark_playing(request.id) end
                if roles_armed and not wonderkid_match_roles.enable() then log("Wonderkid Career native match roles did not enable.") end
                log("Wonderkid Career fixed player trial waiting for controller setup.")
            else
                log("Wonderkid Career fixed player trial not enabled: " .. tostring(reason or "not armed"))
            end
        else
            stop_fixed_player()
            log("Wonderkid Career fixed player trial cancelled: kickoff does not match the preparation.")
        end
        fixed_menu_ready = false
    end
    if flow == exhibition_kickoff and native_supported and wonderkid_position_tracking then
        local request = refresh_request()
        if same_request(request, launched_request) and request.home_player_ids and request.away_player_ids
            and request.id ~= exported_native_request and not ctx.is_edit_mode
            and ctx.home_team == request.home_id and ctx.away_team == request.away_id then
            local armed, reason = wonderkid_position_tracking.arm(request)
            if armed then
                position_tracking_request, position_tracking_frozen = request, false
                log("Wonderkid Career position tracking armed for the prepared squads.")
            else log("Wonderkid Career position tracking unavailable: " .. tostring(reason)) end
        else clear_position_tracking() end
    end
    if flow:sub(1, #flow_path) ~= flow_path then return end
    flow = flow:sub(#flow_path + 1)
    if flow == "matchdiscontinue.json" or flow == "matchdiscontinueteam.json" or flow == "matchend.json" then
        if fixed_kickoff_seen then
            if not fixed_reported and wonderkid_fixed_player.status().state == "armed" then
                fixed_reported = true
                log("Wonderkid Career fixed player trial did not reach a matching controller setup.")
            end
            stop_fixed_player()
        end
        reset_match(true)
        return
    end
    if flow ~= "matchstatsresult.json" or not observed_match or pending_result then return end
    local request = refresh_request()
    local score = current_score(ctx, request)
    if not request or not request.player_id or not score or request.id == exported_native_request
        or observed_match.id ~= request.id or score.ptr ~= observed_match.ptr
        or not score.clock_minutes or score.clock_minutes < 89 then
        return
    end
    pending_result = { id = request.id, ptr = score.ptr, deadline = os.clock() + 15 }
    stop_fixed_player()
    log("Wonderkid Career full-time flow observed at minute " .. tostring(score.clock_minutes))
end

function m.set_match_time(ctx, minutes)
    if test_options and launched_request and same_request(current_request, launched_request)
        and ctx.home_team == current_request.home_id and ctx.away_team == current_request.away_id then
        -- Isolated bench acceptance needs a longer natural stoppage window
        -- after its scheduled entry. Normal launches never register this hook.
        return (current_request.player_bench or test_options.heatmapMotion == true) and 5 or 2
    end
end

function m.set_teams(ctx, home, away)
    hud_colors_applied = false
    reset_match(true)
    apply_hud_colors(ctx)
    local request = refresh_request()
    if (fixed_menu_ready or fixed_kickoff_seen) and (home ~= fixed_request.home_id or away ~= fixed_request.away_id) then
        stop_fixed_player()
        log("Wonderkid Career fixed player trial cancelled: teams changed after preparation.")
    end
    if request then
        log(string.format("Wonderkid Career menu teams: request=%s teams=%s/%s matches=%s",
            request.id:sub(1, 8), tostring(home), tostring(away),
            tostring(home == request.home_id and away == request.away_id)))
    end
end

local function stadium_request(ctx)
    local request = refresh_request()
    if launched_request and same_request(request, launched_request) and request.stadium_id
        and ctx.home_team == request.home_id and ctx.away_team == request.away_id
        and not ctx.is_edit_mode then return request end
end

function m.set_stadium(ctx, _)
    local request = stadium_request(ctx)
    if request then
        log("Wonderkid Career stadium requested: " .. request.stadium_id .. " / " .. request.stadium_name)
        -- Sider 7.3.3 pops twice for a numeric return, losing a Lua root.
        -- Its table branch balances the stadium field and result table.
        return { stadium = request.stadium_id }
    end
end

function m.get_stadium_name(ctx, _, stadium_id, schedule_entry)
    local request = stadium_request(ctx)
    if request and not schedule_entry and stadium_id == request.stadium_id then return request.stadium_name end
end

-- Keep frame services in their own closure: LuaJIT permits at most 60
-- upvalues per function, including this generation's isolated dependencies.
local function display_frame_services(ctx)
    apply_hud_colors(ctx)
    if wonderkid_kickoff_exit then wonderkid_kickoff_exit.update(not launch_request_invalidated and launched_request or nil) end
    -- Replay publication continues after the finalized score has been exported.
    if wonderkid_highlight_events then wonderkid_highlight_events.display_frame(ctx, current_request) end
    if wonderkid_kickoff_exit and wonderkid_kickoff_exit.update_match_result
        and wonderkid_kickoff_exit.update_match_result(not launch_request_invalidated and launched_request or nil,
            exported_native_request) then
        status = "Saving the match result before closing Football Life."
    end
    if wonderkid_ui_heatmap then wonderkid_ui_heatmap.display_frame(ctx, current_request,
        not launch_request_invalidated and launched_request or nil) end
    if menu_session then
        local result, reason = wonderkid_menu_navigation.step(menu_session)
        if test_options and menu_session.preMatchVerified and not fixed_kickoff_seen then fixed_menu_ready = true end
        if result then
            status = result == "kickoff" and "Background acceptance match is starting."
                or result == "ready"
                and "Prepared teams are set. Choose Kick Off when ready."
                or "Automatic setup stopped. Continue in the game menus."
            log("Wonderkid Career menu " .. result .. ": " .. tostring(reason))
            if fixed_request then
                fixed_menu_ready = result == "ready" or (result == "kickoff" and not fixed_kickoff_seen)
                if not fixed_menu_ready and not fixed_kickoff_seen then wonderkid_fixed_player.disarm() end
            end
            startup_navigation = wonderkid_menu_navigation.snapshot and wonderkid_menu_navigation.snapshot(menu_session)
            if wonderkid_startup_flow then wonderkid_startup_flow.stop() end
            if wonderkid_startup_native then wonderkid_startup_native.disarm() end
            if wonderkid_startup_logo_native then wonderkid_startup_logo_native.disarm() end
            if wonderkid_direct_match then wonderkid_direct_match.disarm() end
            menu_session = nil
        end
    end
end

function m.display_frame(ctx)
    display_frame_services(ctx)
    local request = current_request
    if not request or not request.player_id or request.id == exported_native_request then return end
    if position_tracking_request and not position_tracking_frozen then
        if same_request(request, position_tracking_request) and same_request(request, launched_request)
            and ctx.home_team == request.home_id and ctx.away_team == request.away_id and not ctx.is_edit_mode then
            -- Independent native frame gate samples at 10 Hz; the scoreboard
            -- reader below intentionally remains on its existing 0.2s cadence.
            wonderkid_position_tracking.sample()
        else clear_position_tracking() end
    end
    local now = os.clock()
    if now < next_sample then return end
    next_sample = now + 0.2
    local score, score_error = current_score(ctx, request)
    if wonderkid_highlight_events then
        wonderkid_highlight_events.observe_owned(request, owns_score(ctx, request, score)
            or highlight_owns_kickoff(ctx, request, score))
    end
    local half_time_clock = reconcile_half_time_clock(ctx, request, score, now)
    if half_time_clock == "boundary" then
        if test_options and wonderkid_menu_navigation.continue_half_time then
            local continued, detail = wonderkid_menu_navigation.continue_half_time(
                request, wonderkid_menu_native, wonderkid_menu_input, test_options, now, score, half_time_pending)
            if continued == "continued" then log("Wonderkid Career background halftime input: " .. tostring(detail)) end
        end
        diagnostic_snapshot(ctx, score, "playing", nil, score_error)
        return
    elseif half_time_clock == "pending" then
        diagnostic_snapshot(ctx, score, "playing", nil, score_error)
        return
    elseif half_time_clock == "rejected" then
        stop_fixed_player()
        reset_match(true)
        log("Wonderkid Career halftime clock transition could not be verified; native match lease closed.")
        diagnostic_snapshot(ctx, score, "prepared", nil, score_error)
        return
    end
    if fixed_kickoff_seen and score and integer(score.clock_minutes, 1, 150) then
        initial_guide_window_closed = true
    end
    if test_options and fixed_kickoff_seen
        and (not initial_guide_window_closed or owns_score(ctx, request, score))
        and wonderkid_menu_navigation.dismiss_operation_guide
        and same_request(request, launched_request) and same_request(request, fixed_request)
        and ctx.home_team == request.home_id and ctx.away_team == request.away_id then
        -- Isolated tests can encounter the same native tutorial class at a
        -- later set piece. After kickoff, require our live score ownership;
        -- the driver still gates exact class, focus, teams and guide identity.
        local dismissed, detail = wonderkid_menu_navigation.dismiss_operation_guide(
            request, wonderkid_menu_native, wonderkid_menu_input, test_options, now)
        if dismissed == "dismissed" then
            log("Wonderkid Career background operation guide input: " .. tostring(detail))
        end
    end
    if test_options and fixed_kickoff_seen and not initial_guide_window_closed
        and not request.player_bench and wonderkid_menu_navigation.start_match_play
        and same_request(request, launched_request) and same_request(request, fixed_request)
        and ctx.home_team == request.home_id and ctx.away_team == request.away_id then
        -- Test-only opening pass: the driver additionally binds a stable 0:00
        -- score pointer, actual Fixed ownership and the unobstructed native
        -- match Footer. It is a single input, never a gameplay automation loop.
        local sent, detail = wonderkid_menu_navigation.start_match_play(
            request, wonderkid_menu_native, wonderkid_menu_input, test_options, now, score, wonderkid_fixed_player.status())
        if sent == "sent" then log("Wonderkid Career background opening pass: " .. tostring(detail)) end
    end
    if test_options and fixed_kickoff_seen and not request.player_bench
        and wonderkid_menu_navigation.start_second_half_play
        and same_request(request, launched_request) and same_request(request, fixed_request)
        and owns_score(ctx, request, score) and observed_match.halfTimePassed and score.period == 2 then
        -- The test driver also requires its own successful halftime continuation,
        -- stable score/control identity and an unobstructed native match Footer.
        -- Feed later owned clock samples too, so any progress permanently closes
        -- its bounded 45:00 retry window before a stale same-minute rewind.
        local sent, detail = wonderkid_menu_navigation.start_second_half_play(
            request, wonderkid_menu_native, wonderkid_menu_input, test_options, now, score, wonderkid_fixed_player.status())
        if sent == "sent" then log("Wonderkid Career background second-half opening pass: " .. tostring(detail)) end
    end
    if test_options and test_options.heatmapMotion == true and fixed_kickoff_seen
        and wonderkid_menu_navigation.drive_heatmap_motion and same_request(request, launched_request)
        and same_request(request, fixed_request) and owns_score(ctx, request, score) then
        wonderkid_menu_navigation.drive_heatmap_motion(
            request, wonderkid_menu_native, wonderkid_menu_input, test_options, now, score, wonderkid_fixed_player.status())
    end
    diagnostic_snapshot(ctx, score, menu_session and "menu" or fixed_kickoff_seen and "playing" or "prepared", nil, score_error)
    local in_play = score and score.ptr and integer(score.clock_minutes, 1, 150)
    local role = roles_armed and wonderkid_match_roles.status()
    if role and fixed_kickoff_seen then
        local role_state = table.concat({ role.captainState or "unavailable", role.benchState or "unavailable",
            tostring(role.controlTransferred) }, ":")
        if roles_reported ~= role_state then
            roles_reported = role_state
            log(string.format("Wonderkid Career roles: captain=%s roster=%s slot=%s bench=%s slot=%s control=%s",
                tostring(role.captainState), tostring(role.captainRosterIndex), tostring(role.captainSlot),
                tostring(role.benchState), tostring(role.playerSlot), tostring(role.controlTransferred)))
        end
    end
    local effect = performance_armed and wonderkid_performance.status()
    if request.player_bench and in_play and not bench_entry_minute
        and ((role and role.benchState == "entered") or (effect and effect.conditionApplied)) then
        bench_entry_minute = score.clock_minutes
    end
    local initial_window_finished = not request.player_bench or (bench_entry_minute and
        (effect and (effect.staminaApplied or effect.staminaState == 3) or score.clock_minutes > bench_entry_minute))
    if performance_armed and fixed_kickoff_seen and in_play and not performance_reported and initial_window_finished then
        wonderkid_performance.close_initial_window()
        effect = wonderkid_performance.status()
        performance_reported = true
        log(string.format("Wonderkid Career performance: condition=%s arrow=%s->%s stamina=%s units=%s->%s verified=%s state=%s calls=%s",
            tostring(effect.conditionApplied), tostring(effect.baseArrow), tostring(effect.appliedArrow),
            tostring(effect.staminaApplied), tostring(effect.originalUnits), tostring(effect.requestedUnits),
            tostring(effect.verifiedUnits), tostring(effect.staminaState), tostring(effect.calls)))
    end
    local lock = fixed_kickoff_seen and wonderkid_fixed_player.status()
    if lock and not fixed_reported then
        local stage = lock.stage and (" stage=" .. lock.stage) or ""
        if lock.state == "applied" then
            local camera_pending = lock.cameraState == "pending" or lock.cameraState == "applying"
            if not camera_pending or in_play then
                fixed_reported = true
                log(string.format("Wonderkid Career fixed player trial applied: player=%d slot=%d controller=%d camera=%s%s",
                    lock.playerId, lock.slot, lock.controllerIndex,
                    camera_pending and "setup not observed" or lock.cameraState or "inactive", stage))
            end
        elseif lock.state == "unmatched" or lock.state == "unavailable" then
            fixed_reported = true
            log("Wonderkid Career fixed player trial did not apply: " .. (lock.reason or lock.state) .. stage)
        elseif lock.state == "armed" and in_play then
            fixed_reported = true
            stop_fixed_player()
            local detail = lock.reason or "no matching controller setup"
            if lock.setupCalls then
                local caller = lock.callerRva and string.format("0x%x", lock.callerRva) or "unknown"
                detail = detail .. string.format(" Calls=%d, caller=%s.", lock.setupCalls, caller)
            end
            log("Wonderkid Career fixed player trial did not apply before play: " .. detail .. stage)
        end
    end
    if lock and lock.refreshStage and (lock.refreshStage ~= fixed_refresh_stage or lock.refreshCount ~= fixed_refresh_count) then
        local count_increased = lock.refreshCount > fixed_refresh_count
        fixed_refresh_stage = lock.refreshStage
        fixed_refresh_count = lock.refreshCount
        if lock.refreshStage == "controller-verified" and count_increased then
            log(string.format("Wonderkid Career fixed player restored after %s: player=%d slot=%d refresh=%d",
                lock.refreshKind == "substitution" and "substitution"
                    or lock.refreshKind == "pause" and "pause settings" or "halftime",
                lock.playerId, lock.refreshSlot, lock.refreshCount))
        elseif lock.refreshStage ~= "controller-verified" then
            log("Wonderkid Career fixed player could not be restored after a match settings rebuild: stage=" .. lock.refreshStage)
        end
    end
    if lock and lock.cameraRefreshCount and lock.cameraRefreshCount > fixed_camera_refresh_count then
        fixed_camera_refresh_count = lock.cameraRefreshCount
        log(string.format("Wonderkid Career Player camera restored after pause settings: player=%d refresh=%d",
            lock.playerId, fixed_camera_refresh_count))
    end
    if not score or not score.ptr or not score.clock_minutes then
        -- Missing pre-kickoff score data is normal. Losing an already owned
        -- scoreboard invalidates all accumulated position provenance.
        reset_match(observed_match ~= nil or pending_result ~= nil)
        return
    end
    local verified_period = verified_regulation_period(ctx, request, score)
    if observed_match and (observed_match.ptr ~= score.ptr or observed_match.id ~= request.id
        or clock_rewound(score, observed_match)
        or (score.period and observed_match.period and score.period < observed_match.period
            and not derived_period_jitter(ctx, request, score))) then
        stop_fixed_player()
        reset_match(true)
    end
    if not pending_result then
        -- Require the very same scoreboard to have been seen in a live match.
        if score.clock_minutes >= 1 and score.clock_minutes < 90 then
            observed_match = { id = request.id, ptr = score.ptr, minutes = score.clock_minutes,
                seconds = score.clock_seconds, period = verified_period or score.period, rawPeriod = score.period,
                firstHalfObserved = (observed_match and observed_match.firstHalfObserved)
                    or (score.period == 1 and score.clock_minutes < 45),
                halfTimePassed = observed_match and observed_match.halfTimePassed or false }
            if roles_armed and fixed_kickoff_seen and integer(score.clock_minutes, 1, 150)
                and (not request.player_bench or (observed_match.halfTimePassed and integer(score.period, 2, 4))) then
                wonderkid_match_roles.advance(score.clock_minutes)
            end
        end
        return
    end
    if now > pending_result.deadline then
        status = "Could not verify a native full-time player record. See sider.log."
        log("Wonderkid Career native result unavailable: " .. (pending_result.error or "unstable result"))
        reset_match(true)
        return
    end
    if request.id ~= pending_result.id or score.ptr ~= pending_result.ptr then
        reset_match(true)
        return
    end
    -- LiveCPK may report the normal final screen just before the scoreboard
    -- advances. Do not read/commit until the same match reaches full time.
    if score.clock_minutes < 90 then return end
    local player, reason = wonderkid_native_stats.read_player(request.home_id, request.away_id,
        request.player_id, request.player_side)
    local team_score = request.player_side == "home" and score.home_score or score.away_score
    local played_minutes = player and type(player.playerStats) == "table" and player.playerStats.minutesPlayed or nil
    -- The finalized native reader distinguishes a short, unrated appearance
    -- from an unused substitute. Preserve its absent grade without inventing
    -- a zero score or discarding the player's minutes and match events.
    local unrated = player and player.played == true and player.rating == nil
        and integer(played_minutes, 1, 90)
    if not player or player.playerId ~= request.player_id or not integer(player.goals, 0, team_score)
        or not integer(player.assists, 0, team_score - player.goals)
        or (player.played == false and (not request.player_bench or player.rating ~= nil
            or player.goals ~= 0 or player.assists ~= 0 or type(player.playerStats) ~= "table"
            or player.playerStats.minutesPlayed ~= 0))
        or (player.played ~= false and not (unrated
            or (type(player.rating) == "number" and player.rating >= 1 and player.rating <= 10))) then
        pending_result.error = (reason or "invalid player counters or rating") .. string.format(
            " (playerId=%s expected=%s played=%s goals=%s assists=%s teamScore=%s rating=%s minutesPlayed=%s)",
            tostring(player and player.playerId), tostring(request.player_id), tostring(player and player.played),
            tostring(player and player.goals), tostring(player and player.assists), tostring(team_score),
            tostring(player and player.rating), tostring(played_minutes))
        pending_result.sample = nil
        return
    end
    if position_tracking_request and not position_tracking_frozen then
        wonderkid_position_tracking.freeze()
        position_tracking_frozen = true
    end
    if position_tracking_request then
        player.heatmap = wonderkid_position_tracking.heatmap(player.playerId, request.player_side, player.played) or player.heatmap
    end
    local details = json_detail(player.playerStats)
    local heatmap = player.played ~= false and json_heatmap(player.heatmap) or nil
    local individual_records
    if request.home_player_ids and type(wonderkid_native_stats.read_players) == "function" then
        local records, records_error = wonderkid_native_stats.read_players(request.home_id, request.away_id,
            request.home_player_ids, request.away_player_ids)
        if records then
            local valid = #records == 46
            local totals = { home = { goals = 0, assists = 0 }, away = { goals = 0, assists = 0 } }
            for _, entry in ipairs(records) do
                if position_tracking_request then
                    entry.heatmap = wonderkid_position_tracking.heatmap(entry.playerId, entry.side, entry.played) or entry.heatmap
                end
                local goals = entry.side == "home" and score.home_score or score.away_score
                if not integer(entry.goals, 0, goals) or not integer(entry.assists, 0, goals - entry.goals)
                    or (entry.playerId == player.playerId and (entry.played ~= (player.played ~= false)
                        or entry.goals ~= player.goals or entry.assists ~= player.assists or entry.rating ~= player.rating
                        or json_detail(entry.details) ~= details
                        or (entry.played and json_heatmap(entry.heatmap) ~= heatmap))) then valid = false end
                totals[entry.side].goals = totals[entry.side].goals + entry.goals
                totals[entry.side].assists = totals[entry.side].assists + entry.assists
            end
            if totals.home.goals > score.home_score or totals.home.assists > score.home_score
                or totals.away.goals > score.away_score or totals.away.assists > score.away_score then valid = false end
            if valid then individual_records = json_individual_records(records)
            else records_error = "Squad rows do not agree with the score or controlled player." end
        end
        if not individual_records and not pending_result.records_warning then
            log("Wonderkid Career optional Individual Records unavailable: " .. tostring(records_error))
            pending_result.records_warning = true
        end
    end
    local sample = table.concat({ tostring(player.recordAddress), score.home_score, score.away_score,
        tostring(player.played ~= false), player.goals, player.assists, tostring(player.rating), details,
        individual_records or "", heatmap or "" }, "|")
    if pending_result.sample ~= sample then
        pending_result.sample = sample
        return
    end
    local latest = refresh_request()
    if not same_request(latest, request) then
        reset_match(true)
        return
    end
    if write_capture(latest, score, player, details, individual_records, heatmap) then
        exported_native_request = latest.id
        diagnostic_snapshot(ctx, score, "captured", true, score_error)
    end
    reset_match()
end

function m.show(ctx)
    refresh_request()
end

function m.key_up(ctx, vkey)
    if vkey == 0x78 then -- VK_F9; no autorepeat on key_up.
        local request = refresh_request()
        local score, err = current_score(ctx, request)
        if score then write_capture(request, score) else status = err end
    end
end

function m.overlay_on(ctx)
    if not launched_request then return "Wonderkid Career\n" .. status end
    local request = current_request
    if not request then
        return "Wonderkid Career\n" .. (request_error or "No prepared match request.") ..
            "\nPrepare the match in the career app, then reopen this overlay."
    end
    local score, err = current_score(ctx, request)
    local live_text = err
    if score then
        live_text = string.format("Current score: %d-%d", score.home_score, score.away_score)
        if score.clock_minutes ~= nil and score.clock_seconds ~= nil then
            live_text = live_text .. string.format(" | Clock: %d:%02d", score.clock_minutes, score.clock_seconds)
        end
    end
    return string.format(
        "Wonderkid Career | Request %s\nHome %d / Away %d\n%s\n%s\n%s",
        request.id:sub(1, 8), request.home_id, request.away_id, live_text,
        native_supported and request.player_id
            and "The final score and player record will transfer automatically."
            or "Automatic capture unavailable for this build or request. F9: diagnostic score.",
        status
    )
end

function m.init(ctx)
    if type(ctx.sider_dir) ~= "string" or #ctx.sider_dir == 0 then return end
    local sider_root = ctx.sider_dir
    local last = sider_root:sub(-1)
    if last ~= "\\" and last ~= "/" then sider_root = sider_root .. "\\" end
    bridge_root = sider_root .. "content\\wonderkid-career\\"
    local request = refresh_request()
    if not request or not wonderkid_menu_navigation then return end
    runtime_profile = wonderkid_game_profile and wonderkid_game_profile.current()
    if not runtime_profile or request.native_build ~= runtime_profile.native_build then
        log("Wonderkid Career request does not match the running Football Life build.")
        return
    end
    local edit_prefix, launch_options = wonderkid_menu_navigation.claim(bridge_root, request.id, wonderkid_menu_navigation.remove_marker,
        os.time(), wonderkid_menu_navigation.parent_pid(), request.native_build)
    if not edit_prefix then return end
    test_options = launch_options
    if test_options and wonderkid_diagnostics then wonderkid_diagnostics.arm(bridge_root, request.id, runtime_profile.native_build) end
    ctx.register("overlay_on", m.overlay_on)
    local isolated, isolation_error
    if wonderkid_edit_isolation then isolated, isolation_error = wonderkid_edit_isolation.arm(edit_prefix) end
    if not isolated then
        status = "Prepared match unavailable: EDIT isolation could not be verified."
        log("Wonderkid Career EDIT isolation unavailable: " .. tostring(isolation_error or "isolation module missing"))
        return
    end
    if request.celebration_2 ~= nil or request.commentary_players then
        local armed, why
        if wonderkid_celebration then armed, why = wonderkid_celebration.arm(request) end
        if not armed then
            status = "Prepared match unavailable: player commentary/motion could not be assigned."
            log("Wonderkid Career player commentary/motion unavailable: " .. tostring(why or "player module missing"))
            return
        end
        player_fields_armed = true
        log("Wonderkid Career player commentary/motion armed for the prepared roster.")
    end
    if request.commentary_players then
        local why
        if wonderkid_team_commentary then team_commentary_armed, why = wonderkid_team_commentary.arm(request) end
        if not team_commentary_armed then
            if player_fields_armed then wonderkid_celebration.disarm(); player_fields_armed = false end
            status = "Prepared match unavailable: team commentary could not be assigned."
            log("Wonderkid Career team commentary unavailable: " .. tostring(why or "team module missing"))
            return
        end
        log("Wonderkid Career team commentary armed for the prepared teams.")
    end
    launched_request = request
    if wonderkid_kickoff_exit and wonderkid_kickoff_exit.arm_match_result then
        wonderkid_kickoff_exit.arm_match_result(request, sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\")
    end
    if wonderkid_ui then
        local armed, why = wonderkid_ui.arm(request, sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\")
        log("Wonderkid UI: " .. (armed and "request-owned theme enabled" or tostring(why)))
    end
    if wonderkid_ui_heatmap then
        wonderkid_ui_heatmap.init(ctx, request, sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\",
            wonderkid_ui and wonderkid_ui.status(), wonderkid_menu_native, wonderkid_position_tracking)
    end
    inventory_overlay(sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\", request)
    ctx.register("livecpk_make_key", m.livecpk_make_key)
    ctx.register("livecpk_get_filepath", m.livecpk_get_filepath)
    ctx.register("show", m.show)
    ctx.register("key_up", m.key_up)
    ctx.register("set_stadium", m.set_stadium)
    ctx.register("get_stadium_name", m.get_stadium_name)
    if test_options then ctx.register("set_match_time", m.set_match_time) end
    log("Wonderkid Career prepared database enabled: " .. request.id:sub(1, 8))
    local reason
    if wonderkid_native_stats then native_supported, reason = wonderkid_native_stats.supported() end
    if native_supported and not test_options and wonderkid_highlight_events then
        wonderkid_highlight_events.arm(ctx, request, {validatedMenuLease=true, launcherPid=wonderkid_menu_navigation.parent_pid()})
    end
    if native_supported and request.condition_shift ~= nil then
        local why
        if wonderkid_performance then performance_armed, why = wonderkid_performance.arm(request) end
        if not performance_armed then log("Wonderkid Career native performance unavailable: " .. tostring(why or "helper missing")) end
    end
    if native_supported and request.tactical_affinity ~= nil then
        local why
        if wonderkid_mental then mental_armed, why = wonderkid_mental.arm(request) end
        if not mental_armed then log("Wonderkid Career native mental channels unavailable: " .. tostring(why or "helper missing")) end
    end
    if native_supported and test_options and test_options.emotionProbe == true and wonderkid_emotion_probe then
        local why
        emotion_probe_armed, why = wonderkid_emotion_probe.arm(request, { enabled = true, requestId = request.id,
            backgroundDesktop = test_options.backgroundDesktop, nonce = test_options.nonce })
        if emotion_probe_armed then wonderkid_emotion_probe.enable(request.id) end
        if not emotion_probe_armed then log("Wonderkid Career emotion probe unavailable: " .. tostring(why)) end
    end
    if request.player_side then
        local menu_error
        local direct_armed, direct_error
        if wonderkid_direct_match and request.native_build == "fl27-27.0.0.0" then
            direct_armed, direct_error = wonderkid_direct_match.arm(request, edit_prefix,
                sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\")
        end
        if direct_armed and wonderkid_direct_match.status().stage == "all" then
            local guarded, why
            if wonderkid_kickoff_exit then guarded, why = wonderkid_kickoff_exit.arm(request) end
            if not guarded then
                wonderkid_direct_match.disarm()
                direct_armed, direct_error = false, why or "Kick Off exit confirmation unavailable"
            else
                log("Wonderkid Career Kick Off exit confirmation armed.")
            end
        end
        if wonderkid_direct_match and wonderkid_direct_match.status().requested and not direct_armed then
            menu_error = direct_error or "direct match factories unavailable"
        else
            menu_session, menu_error = wonderkid_menu_navigation.start(request, wonderkid_menu_native, wonderkid_menu_input, os.clock,
                function(message) log("Wonderkid Career menu: " .. message) end, test_options,
                direct_armed and wonderkid_direct_match or nil)
        end
        if menu_session then
            status = "Preparing Local Match. The game will wait at Kick Off."
            log("Wonderkid Career automatic menu setup armed: " .. request.id:sub(1, 8))
            if direct_armed then log("Wonderkid Career direct match factories armed: " .. wonderkid_direct_match.status().stage)
            elseif wonderkid_direct_match and direct_error ~= "not requested" and request.native_build == "fl27-27.0.0.0" then
                log("Wonderkid Career direct match unavailable: " .. tostring(direct_error))
            end
            if request.native_build == "fl27-27.0.0.0" then
                local direct_title = false
                if wonderkid_startup_flow and wonderkid_startup_native then
                    local started, why = wonderkid_startup_flow.arm(request,
                        sider_root .. "livecpk\\wonderkid-career\\" .. request.id .. "\\")
                    direct_title = started == true
                    log("Wonderkid Career title flow: " .. (started and "direct system-data load armed" or tostring(why)))
                end
                if wonderkid_startup_native then
                    local started, why = wonderkid_startup_native.arm(request, edit_prefix, { skipTitle = direct_title })
                    log("Wonderkid Career intro bypass: " .. (started and "native no-video path armed" or tostring(why)))
                    if started and direct_title and wonderkid_startup_logo_native then
                        local logo_started, logo_why = wonderkid_startup_logo_native.arm(request, edit_prefix)
                        log("Wonderkid Career static logo bypass: " .. (logo_started and "stock manager readiness path armed" or tostring(logo_why)))
                    end
                    if direct_title and not started then
                        wonderkid_startup_flow.stop()
                        log("Wonderkid Career title flow kept stock: native startup state could not be preserved.")
                    end
                end
            end
            if native_supported and wonderkid_fixed_player then
                local armed, why = wonderkid_fixed_player.arm(request)
                if armed then
                    fixed_request = request
                    local plan_reason
                    if wonderkid_game_plan then game_plan_armed, plan_reason = wonderkid_game_plan.arm(request) end
                    if not game_plan_armed then
                        log("Wonderkid Career Game Plan policy unavailable: " .. tostring(plan_reason or "helper missing"))
                    end
                    -- Every career player needs identity tracking after a
                    -- substitution, including starters without a captain role.
                    local role_reason
                    if wonderkid_match_roles then roles_armed, role_reason = wonderkid_match_roles.arm(request) end
                    if not roles_armed then
                        log("Wonderkid Career native match roles unavailable: " .. tostring(role_reason or "helper missing"))
                    end
                else log("Wonderkid Career fixed player trial unavailable: " .. tostring(why)) end
            end
        else
            if direct_armed then wonderkid_direct_match.disarm() end
            if wonderkid_kickoff_exit then wonderkid_kickoff_exit.disarm() end
            status = "Automatic setup unavailable. Continue in the game menus."
            log("Wonderkid Career automatic menu setup unavailable: " .. tostring(menu_error))
        end
    end
    if native_supported then
        ctx.register("set_teams", m.set_teams)
        ctx.register("context_reset", m.context_reset)
        ctx.register("livecpk_data_ready", m.data_ready)
        log("Wonderkid Career native full-time capture enabled for " .. runtime_profile.native_build .. ".")
    else
        log("Wonderkid Career native capture unavailable: " .. (reason or "native reader missing"))
    end
    if native_supported or menu_session then ctx.register("display_frame", m.display_frame) end
    diagnostic_snapshot(ctx, nil, "armed", true)
end

return m
