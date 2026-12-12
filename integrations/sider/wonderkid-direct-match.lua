-- A request-owned opt-in coordinates independent, one-use FL27 factories.
-- arm() is called only after the coordinator consumes its cold-launch marker.
local wonderkid_direct_match = (function()
    local api = {}
    local stage, request_id, active, failure
    local installed = {}
    local stages = { top = { "top" }, ["top-side"] = { "top", "dispatch", "side" }, all = { "top", "dispatch", "side", "teams" } }
    local function helpers()
        return { top = wonderkid_direct_top, side = wonderkid_direct_side, teams = wonderkid_direct_teams, dispatch = wonderkid_direct_dispatch }
    end
    function api.disarm()
        local restored = true
        local dispatch
        for index = #installed, 1, -1 do
            local item = installed[index]
            if item.name == "dispatch" then dispatch = item.api
            elseif item.api.disarm() == false then restored = false end
        end
        -- Cancel every process-producing factory before removing its caller
        -- adapter. Pending constructors keep that adapter until they return.
        if dispatch and dispatch.disarm() == false then restored = false end
        active = false
        return restored
    end
    function api.arm(request, prefix, overlay_root)
        if stage then return false, "direct match already claimed" end
        if type(request) ~= "table" or request.native_build ~= "fl27-27.0.0.0"
            or type(request.id) ~= "string" or #request.id ~= 32 or not request.id:match("^[a-f0-9]+$")
            or type(prefix) ~= "string" or not prefix:match("^Z[A-Z][A-Z][A-Z]$")
            or (request.player_side ~= "home" and request.player_side ~= "away") then
            return false, "direct match needs a claimed FL27 launch"
        end
        local profile = wonderkid_game_profile and wonderkid_game_profile.current()
        if not profile or profile.native_build ~= request.native_build then return false, "direct match executable mismatch" end
        if type(overlay_root) ~= "string" or not overlay_root:match("^[A-Za-z]:\\")
            or overlay_root:find("..", 1, true) or overlay_root:sub(-34) ~= "\\" .. request.id .. "\\" then
            return false, "direct match asset root invalid"
        end
        local file = io.open(overlay_root .. "wonderkid-direct-match.ini", "rb")
        if not file then return false, "not requested" end
        local contents = file:read(513); file:close()
        if type(contents) ~= "string" or #contents > 512 then return false, "direct match marker invalid" end
        local selected
        for name in pairs(stages) do
            local expected = "schema_version=1\nrequest_id=" .. request.id .. "\nnative_build=" .. request.native_build
                .. "\nstage=" .. name .. "\nhome_id=" .. tostring(request.home_id) .. "\naway_id=" .. tostring(request.away_id)
                .. "\nplayer_side=" .. request.player_side .. "\n"
            if contents == expected then selected = name end
        end
        if not selected then return false, "direct match marker does not match the prepared fixture" end
        stage, request_id = selected, request.id
        local available = helpers()
        -- Install downstream factories first, then the top-menu shortcut. No
        -- target task is running while Sider initializes this cold session.
        for index = #stages[stage], 1, -1 do
            local name = stages[stage][index]
            local helper = available[name]
            if type(helper) ~= "table" or type(helper.arm) ~= "function"
                or type(helper.status) ~= "function" or type(helper.disarm) ~= "function" then
                failure = name .. " helper unavailable"; api.disarm(); return false, failure
            end
            installed[#installed + 1] = { name = name, api = helper }
            local ok, why = helper.arm(request, prefix, name == "dispatch" and stage or nil)
            if not ok then failure = name .. ": " .. tostring(why); api.disarm(); return false, failure end
        end
        active = true
        return true
    end
    function api.status()
        local result = { requested = stage ~= nil, stage = stage, requestId = request_id, armed = active == true, failure = failure }
        for _, item in ipairs(installed) do result[item.name] = item.api.status() end
        return result
    end
    function api.progress(request)
        if not active or type(request) ~= "table" or request.id ~= request_id
            or request.native_build ~= "fl27-27.0.0.0" then return nil, "direct match lease changed" end
        local proof = api.status()
        local top = proof.top
        local verified_top = top and top.requestId == request_id and top.unavailable ~= true
            and top.factoryReplacements == 1 and top.modeInitConstructed == 1 and top.modeInitCompleted == 1
            and top.currentMode == 8 and top.rejectedReturns == 0
        local side, teams, dispatch = proof.side, proof.teams, proof.dispatch
        if proof.failure or top and (top.unavailable or top.rejectedReturns ~= 0)
            or side and (side.unavailable or side.failureCode ~= 0)
            or teams and (teams.unavailable or teams.failed)
            or dispatch and (dispatch.unavailable or dispatch.rejected ~= 0) then
            return nil, "direct match native initialization rejected"
        end
        local verified_side = verified_top and side and side.requestId == request_id
            and dispatch and dispatch.requestId == request_id and dispatch.sideDispatches == 1
            and side.factoryHits == 1 and side.logicalCommitCount == 1 and side.completionCount == 1
            and side.constructorReturns == 1 and side.returnAcks == 1 and side.factoryPending == false
            and side.targetTaskVerified == true and side.unwindRegistered == true
            and side.controllerSide == request.player_side and side.controllerIndex == 0
            and (side.activeMask == 0 or side.activeMask == 1) and side.deviceConnected == 1
            and type(side.profileId) == "number" and side.profileId >= 0 and side.profileId < 32
            and side.startTickMs <= side.logicalCommitTickMs and side.logicalCommitTickMs <= side.completionTickMs
            and top.completionTickMs <= side.logicalCommitTickMs
            and side.completionTickMs <= dispatch.sideDispatchTickMs and dispatch.sideDispatchTickMs <= dispatch.deadlineTickMs
        local verified_teams = verified_side and teams and teams.requestId == request_id
            and dispatch.teamDispatches == 1
            and teams.attempts == 1 and teams.commits == 1 and teams.redirects == 1 and teams.factoryRequests == 1
            and teams.constructorReturns == 1 and teams.returnAcknowledgments == 1 and teams.inFlight == false
            and teams.unwindRegistered == true and teams.homeTeamId == request.home_id and teams.awayTeamId == request.away_id
            and teams.controllerSide == (request.player_side == "home" and 1 or 2) and teams.profileId == side.profileId
            and teams.nextTask > 0 and teams.startTickMs <= teams.commitTickMs and teams.commitTickMs <= teams.createdTickMs
            and side.completionTickMs <= teams.commitTickMs
            and dispatch.sideDispatchTickMs <= teams.commitTickMs and teams.createdTickMs <= dispatch.teamDispatchTickMs
            and dispatch.teamDispatchTickMs <= dispatch.deadlineTickMs
        return { top = verified_top == true, side = verified_side == true, teams = verified_teams == true }
    end
    function api.enabled(name)
        if not active or not stages[stage] then return false end
        for _, item in ipairs(stages[stage]) do if item == name then return true end end
        return false
    end
    return api
end)()
