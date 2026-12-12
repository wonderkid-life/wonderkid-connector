-- Prepared FL27-only flow asset. No native task writes or simulated input.
-- arm() is called only after the coordinator claims its one-use launch lease.
local wonderkid_startup_flow = (function()
    local api, active, evidence = {}, nil, nil
    local member = "common\\script\\flow\\intro\\menupretitle.json"
    local payload = '{\n\t"events":{\n\t\t"proceed":{\n\t\t\t"to":"Intro/ProcSystemDataLoad",\n\t\t\t"go":"forward",\n\t\t\t"clear":"all",\n\t\t\t"fadeStart":"",\n\t\t\t"fadeEnd":"do",\n\t\t\t"bgType":"none"\n\t\t}\n\t},\n\t"data":{\n\t\t"type":"menu",\n\t\t"bgId":"BG_ID_NONE",\n\t\t"dialog":"",\n\t\t"mark":"home"\n\t}\n\n}\n'
    local function canonical(filename)
        return type(filename) == "string" and filename:gsub("/", "\\"):lower() or nil
    end
    function api.arm(request, overlay_root)
        if evidence then return false, "startup flow already claimed" end
        if type(request) ~= "table" or request.native_build ~= "fl27-27.0.0.0"
            or type(request.id) ~= "string" or #request.id ~= 32 or not request.id:match("^[a-f0-9]+$") then
            return false, "startup flow profile unavailable"
        end
        local profile = wonderkid_game_profile and wonderkid_game_profile.current()
        if not profile or profile.native_build ~= request.native_build then return false, "startup executable mismatch" end
        local root = canonical(overlay_root)
        if not root or not root:match("^[a-z]:\\") or root:find("..", 1, true)
            or root:sub(-34) ~= "\\" .. request.id .. "\\" then return false, "startup asset root invalid" end
        local filename = overlay_root .. "common\\script\\flow\\Intro\\MenuPreTitle.json"
        local file = io.open(filename, "rb")
        if not file then return false, "startup asset unavailable" end
        local contents = file:read(#payload + 1)
        file:close()
        if contents ~= payload then return false, "startup asset bytes changed" end
        active = { path = filename, key = "wonderkid-startup-title:" .. request.id }
        evidence = { prepared = true, requested = false, redirected = false, dataReady = false,
            titleAssetSeen = false, systemDataAssetSeen = false }
        return true
    end
    function api.make_key(filename)
        if active and canonical(filename) == member then
            evidence.requested = true
            return active.key
        end
    end
    function api.get_filepath(filename, key)
        if active and canonical(filename) == member and key == active.key then
            evidence.redirected = true
            return active.path
        end
    end
    function api.data_ready(filename)
        if not evidence then return end
        local name = canonical(filename)
        if name == member and evidence.redirected then
            evidence.dataReady = true
            active = nil -- the override applies only to this cold-start load
        elseif name == "common\\script\\flow\\intro\\menutitle.json" then evidence.titleAssetSeen = true
        elseif name == "common\\script\\flow\\intro\\procsystemdataload.json" then evidence.systemDataAssetSeen = true end
    end
    function api.status()
        local result = { armed = active ~= nil }
        for key, value in pairs(evidence or {}) do result[key] = value end
        return result
    end
    function api.stop() active = nil end
    return api
end)()
