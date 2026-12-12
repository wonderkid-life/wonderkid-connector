-- Optional FL27 theme: only an owned Wonderkid session can mount these menu assets.
-- The Node preparer verifies hashes and copies an immutable per-request set.
local wonderkid_ui = (function()
    local api, assets, evidence, claimed, active = {}, {}, nil, false, false
    local opening_wallpaper = "common/menu/system/systemBg_tex/systemBgMlFavoritePlayers.bin"
    local kickoff_flow = "common\\script\\flow\\exhibition\\exhibimatchinit.json"
    local opening_asset
    local function canonical(name)
        return type(name) == "string" and name:gsub("/", "\\"):lower() or nil
    end
    local fonts = {}
    for face in ("ext pes match matchBold plname LPsm XLPsm numCard numExt numMatch numMid numSml numXl"):gmatch("%S+") do
        fonts["common/menu/font/" .. face .. "_fnt.bin"] = true
    end
    local function allowed(name)
        if not name or name:find("..", 1, true) or name:find("[^a-zA-Z0-9_/%-.]") then return false end
        if fonts[name] or name == "eng/string/all.str" or name == "tur/string/all.str" then return true end
        if name == "eng/menu/system/cmnIcon.bin" or name == "tur/menu/system/cmnIcon.bin" then return true end
        local category = name:match("^common/menu/([a-z]+)/")
        if category ~= "system" and category ~= "general" and category ~= "licence" and category ~= "mode" then return false end
        local lower = name:lower()
        return lower:sub(-4) == ".bin" and not lower:find("/camerasetting", 1, true)
            and not lower:find("/camera", 1, true) and not lower:find("matchmenuicon_camerasetting", 1, true)
    end
    function api.arm(request, root)
        if claimed then return false, "theme already claimed" end
        if type(request) ~= "table" or request.native_build ~= "fl27-27.0.0.0"
            or type(request.id) ~= "string" or #request.id ~= 32 or not request.id:match("^[a-f0-9]+$") then return false, "theme profile unavailable" end
        local normalized = canonical(root)
        if not normalized or not normalized:match("^[a-z]:\\") or normalized:find("..", 1, true)
            or normalized:sub(-34) ~= "\\" .. request.id .. "\\" then return false, "theme root invalid" end
        local file = io.open(root .. "wonderkid-ui.ini", "rb")
        if not file then return false, "theme not prepared" end
        local contents = file:read(65537); file:close()
        if not contents or #contents > 65536 then return false, "theme index size invalid" end
        local digest, body = contents:match("^wonderkid%-ui%-v1|([a-f0-9]+)\n(.*)$")
        if not digest or #digest ~= 64 or body:sub(-1) ~= "\n" then return false, "theme index invalid" end
        local selected, count = {}, 0
        for line in body:gmatch("([^\n]+)\n") do
            local member, size = line:match("^([^|]+)|([0-9]+)$")
            local opening = false
            if not member then
                member, size = line:match("^([^|]+)|([0-9]+)|opening$")
                if member ~= opening_wallpaper then return false, "opening theme member invalid" end
                opening = true
            end
            if not allowed(member) then return false, "theme member invalid" end
            local name = canonical(member); size = tonumber(size)
            if selected[name] or not size or size < 1 or size > 33554432 then return false, "theme member size invalid" end
            local filename = root .. member:gsub("/", "\\")
            local asset = io.open(filename, "rb")
            if not asset then return false, "theme member missing" end
            local observed = asset:seek("end"); asset:close()
            if observed ~= size then return false, "theme member size changed" end
            count = count + 1
            if count > 256 then return false, "theme count invalid" end
            selected[name] = { path = filename, key = "wonderkid-ui/" .. request.id .. "/" .. digest .. "/" .. name }
            if opening then selected[name].opening = true end
        end
        if count < 1 then return false, "empty theme" end
        assets, claimed, active = selected, true, true
        opening_asset = selected[canonical(opening_wallpaper)]
        evidence = { prepared = count, requested = 0, redirected = 0, dataReady = 0, manifestSha256 = digest }
        return true
    end
    function api.make_key(filename)
        local asset = assets[canonical(filename)]
        if asset and not asset.finished then
            if not asset.requested then asset.requested = true; evidence.requested = evidence.requested + 1 end
            return asset.key
        end
    end
    function api.get_filepath(filename, key)
        local asset = assets[canonical(filename)]
        if asset and asset.key == key then
            if not asset.redirected then
                asset.redirected = true; evidence.redirected = evidence.redirected + 1
                if type(log) == "function" then log("Wonderkid UI supplying " .. canonical(filename)) end
            end
            return asset.path
        end
    end
    function api.data_ready(filename)
        local name = canonical(filename)
        if name == kickoff_flow and opening_asset and opening_asset.opening then opening_asset.finished = true end
        local asset = assets[name]
        if asset and asset.redirected and not asset.loaded then asset.loaded = true; evidence.dataReady = evidence.dataReady + 1 end
    end
    function api.status()
        local result = { active = active }
        for key, value in pairs(evidence or {}) do result[key] = value end
        return result
    end
    function api.stop() assets = {}; opening_asset = nil; active = false end
    return api
end)()
