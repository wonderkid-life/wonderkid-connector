-- Included before wonderkid-career.lua. Coordinates only the prepared offline match.
local wonderkid_menu_navigation = (function()
    local nav = {}
    local max_arm_bytes = 384
    local lifetime = 90
    local buttons = { a = true, left = true, right = true, up = true, down = true }
    local half_time_attempt
    local half_time_stats_attempt
    local background_match
    local score_pointer

    local function valid_pid(pid)
        return type(pid) == "number" and pid >= 1 and pid <= 0xffffffff and pid == math.floor(pid)
    end

    function nav.claim(root, request_id, remove, now, launcher_pid, native_build)
        if not root or type(request_id) ~= "string" or #request_id ~= 32 or not request_id:match("^[0-9a-f]+$") then return end
        if not valid_pid(launcher_pid) then return end
        local filename = root .. "menu-" .. request_id .. ".ini"
        local file = io.open(filename, "rb")
        if not file then return end
        local data = file:read(max_arm_bytes + 1)
        local closed = file:close()
        if not closed or not data or #data > max_arm_bytes then return end
        local id, issued, expires, expected, edit_prefix = data:match(
            "^schema_version=1\nrequest_id=([0-9a-f]+)\nissued_at=(%d+)\nexpires_at=(%d+)\n"
            .. "launcher_pid=([1-9]%d*)\nedit_prefix=(Z[A-Z][A-Z][A-Z])\n$")
        local options
        if not id then
            local desktop, nonce
            local motion = data:sub(-17) == "heatmap_motion=1\n"
            local background_data = motion and data:sub(1, -18) or data
            local probe = background_data:sub(-16) == "emotion_probe=1\n"
            background_data = probe and background_data:sub(1, -17) or background_data
            id, issued, expires, expected, edit_prefix, desktop, nonce = background_data:match(
                "^schema_version=2\nrequest_id=([0-9a-f]+)\nissued_at=(%d+)\nexpires_at=(%d+)\n"
                .. "launcher_pid=([1-9]%d*)\nedit_prefix=(Z[A-Z][A-Z][A-Z])\n"
                .. "background_desktop=(WONDERKID_FL2[67]_TEST_[0-9a-f]+)\nnonce=([0-9a-f]+)\nauto_kickoff=1\n$")
            if not wonderkid_game_profile or not wonderkid_game_profile.desktop_matches(desktop, native_build or "fl26-26.2.0.3")
                or not nonce or #nonce ~= 32 then return end
            options = { backgroundDesktop = desktop, nonce = nonce, autoKickoff = true,
                emotionProbe = probe, heatmapMotion = motion }
        end
        issued, expires = tonumber(issued), tonumber(expires)
        if id ~= request_id or expected ~= tostring(launcher_pid) or not issued or not expires or issued > now or expires < now
            or expires - issued ~= lifetime then return end
        if not remove(filename) then return end
        return edit_prefix, options
    end

    function nav.parent_pid()
        if not ffi or ffi.os ~= "Windows" or not ffi.abi("64bit") then return end
        ffi.cdef[[
            void *GetCurrentProcess(void);
            long NtQueryInformationProcess(void *, int, void *, unsigned long, unsigned long *);
        ]]
        -- Win64 PROCESS_BASIC_INFORMATION has six pointer-aligned fields.
        local info = ffi.new("uintptr_t[6]")
        local length = ffi.new("unsigned long[1]")
        local size = ffi.sizeof(info)
        local ntdll = ffi.load("ntdll")
        if ntdll.NtQueryInformationProcess(ffi.C.GetCurrentProcess(), 0, info, size, length) ~= 0
            or length[0] ~= size then return end
        local parent = tonumber(info[5])
        if valid_pid(parent) then return parent end
    end

    function nav.remove_marker(filename)
        if not ffi or ffi.os ~= "Windows" then return false end
        ffi.cdef[[
            int __stdcall MultiByteToWideChar(unsigned int, unsigned long, const char *, int, wchar_t *, int);
            int __stdcall DeleteFileW(const wchar_t *);
        ]]
        -- Stock Sider may already have declared the third parameter char*.
        local utf8 = ffi.new("char[?]", #filename + 1)
        ffi.copy(utf8, filename, #filename)
        local size = ffi.C.MultiByteToWideChar(65001, 8, utf8, -1, nil, 0)
        if size <= 1 or size > 32768 then return false end
        local path = ffi.new("wchar_t[?]", size)
        if ffi.C.MultiByteToWideChar(65001, 8, utf8, -1, path, size) ~= size then return false end
        return ffi.C.DeleteFileW(path) ~= 0
    end

    local function direct_proof(request, direct)
        if request.native_build ~= "fl27-27.0.0.0" or type(direct) ~= "table"
            or type(direct.status) ~= "function" or type(direct.progress) ~= "function" then return end
        local proof = direct.status()
        if type(proof) == "table" and proof.requestId == request.id and proof.armed == true
            and (proof.stage == "top" or proof.stage == "top-side" or proof.stage == "all") then return proof end
    end

    function nav.start(request, native, input, clock, trace, options, direct)
        if type(native) ~= "table" or type(input) ~= "table" then return nil, "menu driver missing" end
        if options ~= nil and (type(options) ~= "table" or type(options.backgroundDesktop) ~= "string"
            or not wonderkid_game_profile or not wonderkid_game_profile.desktop_matches(options.backgroundDesktop, request.native_build or "fl26-26.2.0.3")
            or type(options.nonce) ~= "string" or #options.nonce ~= 32 or not options.nonce:match("^[0-9a-f]+$")
            or options.autoKickoff ~= true) then return nil, "invalid background test lease" end
        local compatible, reason = native.supported()
        if not compatible then return nil, reason or "game build unavailable" end
        local proof = direct and direct_proof(request, direct)
        if direct and not proof then return nil, "direct match navigation lease refused" end
        -- Direct side assignment must observe the real devices. A bootstrap
        -- XInput hook would temporarily report an absent controller as present.
        if not options and not (proof and proof.stage ~= "top") then
            local hooked, input_error = input.start()
            if not hooked then return nil, input_error or "controller unavailable" end
        end
        local armed, team_error = native.arm_team_selection(request.home_id, request.away_id)
        if not armed then
            input.stop()
            return nil, team_error or "team selector unavailable"
        end
        local started = clock()
        local session = {
            request = request, native = native, input = input, clock = clock, trace = trace,
            started = started, deadline = started + 75, next_sample = 0, rank = 0, presses = 0,
            startedUnix = os.time(), states = {}, pressesByScreen = {},
            had_top = false, had_side = false, had_teams = false,
            options = options,
        }
        if direct then session.direct, session.direct_stage = direct, proof.stage end
        return session
    end

    function nav.stop(session, result, reason)
        if session.result then return session.result, session.reason end
        session.stopped = session.clock()
        if session.trace and session.input.pollCount then
            session.trace("input polls before stop: " .. tostring(session.input.pollCount()))
        end
        local retained = session.options and result == "kickoff" and session.input.finishMenu and session.input.finishMenu()
        if retained and session.preMatchVerified and session.kickoffPending then
            background_match = { requestId = session.request.id, homeId = session.request.home_id,
                awayId = session.request.away_id, playerId = session.request.player_id,
                options = session.options, native = session.native, input = session.input }
        end
        if not retained then
            session.input.stop()
        end
        session.native.disarm_team_selection()
        session.result, session.reason = result, reason
        return result, reason
    end

    local ranks = {
        ["pre-title"] = 1, title = 2, ["top-menu"] = 3,
        ["side-selection"] = 4, ["team-selection"] = 5, ["pre-match"] = 6,
    }

    function nav.attach_direct(session, direct)
        if session.result or session.direct then return false end
        local proof = direct_proof(session.request, direct)
        if not proof then return false end
        if not session.options and proof.stage ~= "top" and session.input.stop() == false then return false end
        session.direct, session.direct_stage = direct, proof.stage
        return true
    end

    function nav.snapshot(session)
        if type(session) ~= "table" or type(session.started) ~= "number" or type(session.clock) ~= "function" then return end
        local result = {
            startedUnix = session.startedUnix,
            elapsedSeconds = (session.stopped or session.clock()) - session.started,
            states = {}, pressesByScreen = {}, presses = session.presses,
            preMatchVerified = session.preMatchVerified == true,
            result = session.result,
            directStage = session.direct_stage,
        }
        if session.preMatchController then
            local controller = session.preMatchController
            result.preMatchController = { side = controller.side, profileId = controller.profileId,
                index = controller.index, count = controller.count, verified = controller.verified }
        end
        -- Only the six known startup screens can enter the immutable snapshot.
        -- Counts belong to the navigation session, so switching input hooks
        -- cannot reset evidence of a title confirmation already sent.
        for screen in pairs(ranks) do
            local state = session.states[screen]
            if state then result.states[screen] = { at = state.at, readyAt = state.readyAt } end
            result.pressesByScreen[screen] = session.pressesByScreen[screen] or 0
        end
        return result
    end

    local function top_button(session, state)
        if state.topAction then return state.topAction, state.topToken end
        if not session.native.read_u32 then return end
        local u32, address = session.native.read_u32, state.address
        local depth = u32(address + 0x98)
        local page = u32(address + 0xf0)
        local parent = u32(address + 0x9c)
        local selected = depth == 0 and parent or depth == 1 and u32(address + 0xa0)
        if (depth ~= 0 and depth ~= 1) or page ~= depth or not selected or selected > 0x80 then return end
        local token = "top:" .. depth .. ":" .. tostring(parent) .. ":" .. selected
        if depth == 0 and selected == 0 then return "a", token end
        if depth == 1 and parent == 0 and selected == 1 then return "a", token end
        local ptr, u8 = session.native.read_ptr, session.native.read_u8
        if not ptr or not u8 then return end
        local first, limit, wanted
        if depth == 0 then
            first, limit, wanted = ptr(address + 0xb8), ptr(address + 0xc0), 0
        elseif parent == 0 then
            local head = ptr(address + 0xd0)
            local node = head and ptr(head + 8)
            for _ = 1, 16 do
                if not node or node == head or u8(node + 0x19) ~= 0 then break end
                local key = u32(node + 0x20)
                if key == 0 then
                    first, limit, wanted = ptr(node + 0x28), ptr(node + 0x30), 1
                    break
                end
                if key == nil then break end
                node = ptr(node) -- search for the minimum key (0)
            end
        end
        if not first or not limit or limit <= first or limit - first > 64 * 4 or (limit - first) % 4 ~= 0 then return end
        local target_at, selected_at
        for at = first, limit - 4, 4 do
            local id = u32(at)
            if id == wanted then target_at = at end
            if id == selected then selected_at = at end
        end
        if target_at and selected_at and target_at ~= selected_at then
            if depth == 0 then return target_at < selected_at and "left" or "right", token end
            return target_at < selected_at and "up" or "down", token
        end
    end

    function nav.step(session)
        if session.result then return session.result, session.reason end
        local now = session.clock()
        if now >= session.deadline then return nav.stop(session, "stopped", "menu navigation timed out") end
        if now < session.next_sample then return end
        session.next_sample = now + 0.08
        if session.kickoffSent and now >= session.kickoffSent + 0.35 then
            return nav.stop(session, "kickoff", "verified Kick Off input delivered; awaiting native match evidence")
        end

        if session.options and not session.input_selected then
            local available, unavailable = session.input.keyboardAvailable("background-keyboard")
            if not available then
                if unavailable and unavailable ~= "keyboard-not-ready" then
                    return nav.stop(session, "stopped", unavailable)
                end
                return
            end
            local started, reason = session.input.start("background-keyboard", session.options.backgroundDesktop)
            if not started then return nav.stop(session, "stopped", reason or "isolated keyboard unavailable") end
            session.input_selected, session.keyboard = true, true
            if session.trace then session.trace("isolated synthetic keyboard selected; physical input is not read") end
        end

        if session.direct then
            local progress, why = session.direct.progress(session.request)
            if not progress then return nav.stop(session, "stopped", why or "direct match initialization unavailable") end
            -- Native evidence is current, not a latch: a later rejected or
            -- mismatched factory completion must invalidate the final gate.
            session.had_top = progress.top == true
            if session.direct_stage ~= "top" then session.had_side = progress.side == true end
            if session.direct_stage == "all" then session.had_teams = progress.teams == true end
        end
        if not session.options and session.direct_stage == "top-side" and not session.input_selected
            and session.input.keyboardAvailable and session.input.keyboardAvailable() then
            local started, why = session.input.start("keyboard")
            if not started then return nav.stop(session, "stopped", why or "keyboard unavailable") end
            session.input_selected, session.keyboard = true, true
        end
        local state = session.native.observe()
        if not state then return end -- the game may be between active tasks
        local rank = ranks[state.screen]
        if not rank then
            if state.unexpected then return nav.stop(session, "stopped", "an unexpected menu opened") end
            return
        end
        local observed = session.states[state.screen]
        if not observed then
            observed = { at = now - session.started }
            session.states[state.screen] = observed
        end
        if state.ready and observed.readyAt == nil then observed.readyAt = now - session.started end
        if session.direct_stage and (state.screen == "top-menu"
            or session.direct_stage ~= "top" and state.screen == "title"
            or session.direct_stage ~= "top" and state.screen == "side-selection"
            or session.direct_stage == "all" and state.screen == "team-selection") then
            return nav.stop(session, "stopped", "a bypassed menu was unexpectedly created")
        end
        local state_token = state.screen .. ":" .. tostring(state.phase) .. ":" .. tostring(state.ready)
            .. ":" .. tostring(state.controllerSide) .. ":" .. tostring(state.teamToken)
            .. ":" .. tostring(state.homeTeamId) .. ":" .. tostring(state.awayTeamId)
        if session.trace and state_token ~= session.last_trace then
            session.trace("observed " .. state_token .. string.format(" at +%.3fs", now - session.started))
            session.last_trace = state_token
        end
        -- Normal launches stop here. The explicitly leased isolated test can
        -- confirm only a native reader's verified Kick Off row.
        if state.screen == "pre-match" then
            if not session.options then session.input.stop() end
            if not state.ready or not state.homeTeamId or not state.awayTeamId then return end
            local request = session.request
            if session.direct_stage and (not session.had_top or not session.had_side or not session.had_teams) then
                return nav.stop(session, "stopped", "direct match initialization is not verified")
            end
            if session.direct_stage and session.direct_stage ~= "top" then
                session.preMatchController = { side = state.controllerSide, profileId = state.controllerProfileId,
                    index = state.controllerIndex, count = state.controllerCount,
                    verified = state.controllerAssignmentsValid == true and state.controllerSide == request.player_side }
                if not session.preMatchController.verified then
                    return nav.stop(session, "stopped", "pre-match controller does not match the prepared side")
                end
            end
            if session.had_teams and state.homeTeamId == request.home_id and state.awayTeamId == request.away_id then
                session.preMatchVerified = true
                if not session.options then
                    return nav.stop(session, "ready", "both teams verified at the pre-match menu")
                end
            else
                return nav.stop(session, "stopped", "pre-match teams do not match the prepared fixture")
            end
        end
        if not state.ready then return end
        if rank < session.rank then
            return nav.stop(session, "stopped", "the game returned to an earlier menu")
        end
        session.rank = rank
        if not session.options and session.direct_stage == "top-side" and not session.input_selected then return end

        -- Keyboard devices are created after the Sider module initializes.
        -- Prefer the stock keyboard chain once we can verify it, then stick
        -- with that input path for the rest of this launch.
        if not session.input_selected and (state.screen == "title" or state.screen == "top-menu"
            or session.direct_stage and (state.screen == "side-selection" or state.screen == "team-selection")) then
            session.input_selected = true
            if session.input.keyboardAvailable and session.input.keyboardAvailable() then
                local previous_polls = session.input.pollCount and session.input.pollCount() or 0
                session.input.stop()
                local keyboard, reason = session.input.start("keyboard")
                if not keyboard then
                    local fallback, failure = session.input.start()
                    if not fallback then return nav.stop(session, "stopped", failure or reason or "no menu input") end
                end
                session.keyboard = keyboard == true
                if session.trace then
                    session.trace((keyboard and "keyboard" or "controller") .. " input selected; previous controller polls="
                        .. tostring(previous_polls))
                end
            end
        end

        local button, token
        if state.screen == "pre-title" then
            return -- the loading menu advances itself
        elseif state.screen == "title" then
            button, token = "a", "title"
        elseif state.screen == "top-menu" then
            session.had_top = true
            -- The native reader must identify the Local Match row or an
            -- unambiguous navigation step toward it; never confirm an unknown tile.
            button, token = top_button(session, state)
        elseif state.screen == "side-selection" then
            if not session.had_top then return nav.stop(session, "stopped", "Local Match was not observed") end
            session.had_side = true
            local side = state.controllerSide
            if state.controllerActive and (side == "home" or side == "away" or side == "neutral") then
                if side == session.request.player_side then button = "a"
                elseif session.request.player_side == "home" then button = "left"
                else button = "right" end
                token = "side:" .. side
            end
        elseif state.screen == "team-selection" then
            if not session.had_side then return nav.stop(session, "stopped", "controller side was not observed") end
            if state.homeTeamId == session.request.home_id and state.awayTeamId == session.request.away_id then
                session.had_teams = true
                if state.activeSide or state.homeFocused or state.awayFocused or state.confirmTeams then
                    button, token = "a", "teams:" .. tostring(state.teamToken or state.phase)
                end
            end
        elseif state.screen == "pre-match" and session.options and not session.kickoffSent then
            button, token = state.kickoffAction, state.kickoffToken
        end
        if not buttons[button] or token == nil then return end
        local key = tostring(state.address) .. ":" .. tostring(token)
        local repeat_confirm = session.keyboard and button == "a" and key == session.last_press
            and session.alternate_key ~= key and now >= session.after_press + 2
            and (state.screen == "title" or state.screen == "top-menu" or state.screen == "side-selection")
        if (key == session.last_press and not repeat_confirm) or now < (session.after_press or 0) then return end
        if session.presses >= 24 then return nav.stop(session, "stopped", "menu input budget reached") end
        local input_button = button
        if session.keyboard and button == "a" and (state.screen == "title") == (repeat_confirm == true) then
            input_button = "confirm" -- keyboard X; title's primary is Return
        end
        local sent, why = session.input.press(input_button, state.guardSlot, state.guardValue)
        if sent then
            if repeat_confirm then session.alternate_key = key end
            if session.trace then session.trace("input " .. input_button .. " for " .. tostring(token)) end
            session.last_press, session.after_press = key, now + 0.28
            session.presses = session.presses + 1
            session.pressesByScreen[state.screen] = (session.pressesByScreen[state.screen] or 0) + 1
            if state.screen == "pre-match" and button == "a" then
                session.kickoffPending, session.kickoffSent = true, now
            end
        elseif why and why ~= "busy" and why ~= "not-focused" and why ~= "focus" then
            return nav.stop(session, "stopped", why)
        end
    end

    local function valid_test_call(request, native, input, options, now)
        if type(options) ~= "table" or options.autoKickoff ~= true
            or type(options.backgroundDesktop) ~= "string"
            or not wonderkid_game_profile or not wonderkid_game_profile.desktop_matches(options.backgroundDesktop,
                type(request) == "table" and (request.native_build or "fl26-26.2.0.3"))
            or type(options.nonce) ~= "string" or #options.nonce ~= 32 or not options.nonce:match("^[0-9a-f]+$")
            or type(request) ~= "table" or type(request.id) ~= "string" or #request.id ~= 32
            or not request.id:match("^[0-9a-f]+$") or not valid_pid(request.home_id) or not valid_pid(request.away_id)
            or request.home_id == request.away_id
            or type(now) ~= "number" or now ~= now or now < 0 or now > 1e12
            or type(native) ~= "table" or type(native.observe) ~= "function"
            or type(input) ~= "table" or type(input.stats) ~= "function" or type(input.press) ~= "function"
            then return false end
        local stats = input.stats()
        return type(stats) == "table" and stats.mode == "background-keyboard"
    end

    function nav.dismiss_operation_guide(request, native, input, options, now)
        if not valid_test_call(request, native, input, options, now) then return nil, "no isolated guide input lease" end
        local lease = background_match
        if not lease or lease.requestId ~= request.id or lease.homeId ~= request.home_id or lease.awayId ~= request.away_id
            or lease.options ~= options or lease.native ~= native or lease.input ~= input then
            return nil, "no verified background Kick Off for this guide"
        end
        if (lease.guideCount or 0) >= 72 then return end
        local state = native.observe()
        if not state or state.screen ~= "operation-guide" or not state.ready or state.guideAction ~= "a"
            or type(state.guideToken) ~= "string" or #state.guideToken == 0 or #state.guideToken > 256
            or type(state.guideIndex) ~= "number" or state.guideIndex < 0 or state.guideIndex > 3
            or state.guideIndex ~= math.floor(state.guideIndex)
            or type(state.guideType) ~= "number" or state.guideType < 1 or state.guideType > 18
            or state.guideType ~= math.floor(state.guideType)
            or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id then return end
        -- The native guide sequence is reused by later tutorial kinds (for
        -- example a first in-match set piece). Bound the 18 x 4 identities and
        -- confirm each once; neither a new task nor a changed token resets it.
        local identity = state.guideType * 4 + state.guideIndex
        if lease.guides and lease.guides[identity] then return end
        local sent, reason = input.press("confirm", state.guardSlot, state.guardValue)
        if not sent then return nil, reason end
        lease.guides = lease.guides or {}
        lease.guides[identity], lease.guideCount = true, (lease.guideCount or 0) + 1
        return "dismissed", "verified operation guide " .. state.guideType .. ":" .. state.guideIndex
            .. " confirmed once; awaiting the native match clock"
    end

    function nav.continue_half_time(request, native, input, options, now, score, boundary)
        if not valid_test_call(request, native, input, options, now) then
            return nil, "no isolated half-time input lease"
        end
        if half_time_attempt and half_time_attempt.requestId ~= request.id then return nil, "half-time request changed" end
        local lease = background_match
        if not lease or lease.requestId ~= request.id or lease.homeId ~= request.home_id or lease.awayId ~= request.away_id
            or lease.options ~= options or lease.native ~= native or lease.input ~= input then
            return nil, "no verified background Kick Off for this halftime"
        end
        local owned_boundary = type(boundary) == "table" and boundary.verified == true
            and type(score) == "table" and boundary.ptr == score.ptr and boundary.requestId == request.id
            and boundary.homeId == request.home_id and boundary.awayId == request.away_id
        local halftime_period = type(score) == "table" and (score.period == 2 or (score.period == 1 and owned_boundary))
        local state = native.observe()
        if state and state.screen == "match-team-stats" then
            -- The same class occurs after full time. The alternate witness
            -- is an owned native HALFTIME phase retaining its exact injury clock.
            local added = owned_boundary and boundary.addedTimeNativePhase == 2 and score.period == 1
                and score.clock_minutes == boundary.addedTimeMinutes and score.clock_seconds == boundary.addedTimeSeconds
                and type(score.clock_minutes) == "number" and score.clock_minutes >= 45 and score.clock_minutes < 90
                and type(score.clock_seconds) == "number" and score.clock_seconds >= 0 and score.clock_seconds < 60
                and boundary.addedTimeStatsToken == state.statsToken
            if half_time_attempt or type(score) ~= "table" or not score.ptr or not halftime_period
                or (not added and (score.clock_minutes ~= 45 or score.clock_seconds ~= 0)) or not state.ready
                or state.statsAction ~= "a" or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id
                or type(state.statsToken) ~= "string" or #state.statsToken == 0 or #state.statsToken > 256 then return end
            local attempt = half_time_stats_attempt
            if attempt and (attempt.requestId ~= request.id or attempt.count >= 2 or attempt.token ~= state.statsToken
                or now < attempt.sentAt + 2) then return end
            local sent, reason = input.press(attempt and "a" or "confirm", state.guardSlot, state.guardValue)
            if not sent then return nil, reason end
            half_time_stats_attempt = { requestId = request.id, token = state.statsToken,
                sentAt = now, count = attempt and 2 or 1 }
            return "continued", "verified halftime team statistics proceed input sent; awaiting the native halftime menu"
        end
        if not state or state.screen ~= "half-time" or not state.ready or state.continueAction ~= "a"
            or type(state.continueToken) ~= "string" or #state.continueToken == 0 or #state.continueToken > 256
            or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id then return end
        local attempt = half_time_attempt
        local added = owned_boundary and boundary.addedTimeNativePhase == 2 and score.period == 1
            and score.clock_minutes == boundary.addedTimeMinutes and score.clock_seconds == boundary.addedTimeSeconds
        local pointer = halftime_period and (added or (score.clock_minutes == 45 and score.clock_seconds == 0))
            and score_pointer(score.ptr) or nil
        if attempt and (attempt.lease ~= lease or attempt.token ~= state.continueToken
            or (attempt.scorePointer and attempt.scorePointer ~= pointer)) then
            lease.secondPlayClosed = true
            return
        end
        if attempt and (attempt.count >= 2 or now < attempt.sentAt + 2) then return end
        local sent, reason = input.press(attempt and "a" or "confirm", state.guardSlot, state.guardValue)
        if not sent then return nil, reason end
        half_time_attempt = { requestId = request.id, lease = lease, token = state.continueToken,
            scorePointer = pointer, sentAt = now, count = attempt and 2 or 1 }
        return "continued", "verified half-time continuation input sent; awaiting the second-half clock"
    end

    score_pointer = function(value)
        if type(value) == "userdata" or type(value) == "cdata" then
            if not ffi or type(ffi.cast) ~= "function" then return end
            local function convert() return tonumber(ffi.cast("uintptr_t", value)) end
            if type(pcall) == "function" then
                local ok, converted = pcall(convert)
                if not ok then return end
                value = converted
            else
                -- Stock Sider's sandbox omits pcall. Its own match.stats().ptr
                -- is a lightuserdata address; uintptr_t conversion is supported.
                value = convert()
            end
        end
        if type(value) == "string" and #value <= 18 and value:match("^0x[0-9a-fA-F]+$") then value = tonumber(value) end
        return type(value) == "number" and value >= 0x10000 and value < 0x800000000000
            and value == math.floor(value) and value % 8 == 0 and value or nil
    end

    function nav.start_match_play(request, native, input, options, now, score, control)
        if not valid_test_call(request, native, input, options, now) then return nil, "no isolated match input lease" end
        local lease = background_match
        if not lease or lease.playClosed or lease.passSent then return end
        if lease.requestId ~= request.id or lease.homeId ~= request.home_id or lease.awayId ~= request.away_id
            or lease.playerId ~= request.player_id or not valid_pid(request.player_id)
            or lease.options ~= options or lease.native ~= native or lease.input ~= input then
            lease.playClosed = true
            return nil, "background match ownership changed"
        end
        if type(score) ~= "table" then return end
        local pointer = score_pointer(score.ptr)
        if not pointer then return end
        if score.period ~= 1 or score.clock_minutes ~= 0 or score.clock_seconds ~= 0
            or score.home_score ~= 0 or score.away_score ~= 0
            or (lease.scorePointer and lease.scorePointer ~= pointer) then
            lease.playClosed = true
            return nil, "initial kickoff score window closed"
        end
        if type(control) ~= "table" or control.state ~= "applied" or control.playerId ~= request.player_id
            or control.bench ~= false or type(control.slot) ~= "number" or control.slot < 0 or control.slot > 21
            or control.slot ~= math.floor(control.slot) or type(native.observe_match_footer) ~= "function" then return end
        local state = native.observe_match_footer()
        if not state or state.screen ~= "match-footer" or not state.ready
            or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id then
            lease.scoreStableAt = nil
            return
        end
        lease.scorePointer = pointer
        if not lease.scoreStableAt then lease.scoreStableAt = now; return end
        if now < lease.scoreStableAt then lease.playClosed = true; return end
        if now - lease.scoreStableAt < 0.4 then return end
        local sent, reason = input.press("confirm", state.guardSlot, state.guardValue) -- stock keyboard X: short pass
        if not sent then return nil, reason end
        lease.passSent = true
        return "sent", "one isolated first-kickoff short pass sent; awaiting the native match clock"
    end

    function nav.start_second_half_play(request, native, input, options, now, score, control)
        if not valid_test_call(request, native, input, options, now) then return nil, "no isolated match input lease" end
        local lease, continuation = background_match, half_time_attempt
        if not lease or lease.secondPlayClosed or (lease.secondPassCount or 0) >= 3 then return end
        if lease.requestId ~= request.id or lease.homeId ~= request.home_id or lease.awayId ~= request.away_id
            or lease.playerId ~= request.player_id or not valid_pid(request.player_id)
            or lease.options ~= options or lease.native ~= native or lease.input ~= input then
            lease.secondPlayClosed = true
            return nil, "background second-half ownership changed"
        end
        -- A real, successful native halftime continuation on this very lease
        -- must precede the second kickoff. A score alone never authorizes input.
        if not continuation or continuation.lease ~= lease or continuation.requestId ~= request.id
            or not continuation.scorePointer then return end
        if lease.secondObservedAt and now < lease.secondObservedAt then lease.secondPlayClosed = true; return end
        lease.secondObservedAt = now
        if type(score) ~= "table" then lease.secondStableAt = nil; return end
        local pointer = score_pointer(score.ptr)
        if pointer ~= continuation.scorePointer or score.period ~= 2
            or score.clock_minutes ~= 45 or score.clock_seconds ~= 0
            or type(score.home_score) ~= "number" or score.home_score < 0 or score.home_score > 99
            or score.home_score ~= math.floor(score.home_score)
            or type(score.away_score) ~= "number" or score.away_score < 0 or score.away_score > 99
            or score.away_score ~= math.floor(score.away_score) or now < continuation.sentAt
            or (lease.secondPassAt and now < lease.secondPassAt) then
            lease.secondPlayClosed = true
            return nil, "second kickoff score window closed"
        end
        if type(control) ~= "table" or control.state ~= "applied" or control.playerId ~= request.player_id
            or control.bench ~= false or type(control.slot) ~= "number" or control.slot < 0 or control.slot > 21
            or control.slot ~= math.floor(control.slot) or type(control.controllerIndex) ~= "number"
            or control.controllerIndex < 0 or control.controllerIndex >= 24
            or control.controllerIndex ~= math.floor(control.controllerIndex)
            or type(native.observe_match_footer) ~= "function" then lease.secondStableAt = nil; return end
        local identity = table.concat({ continuation.token, control.playerId, control.slot, control.controllerIndex }, ":")
        if lease.secondIdentity and lease.secondIdentity ~= identity then lease.secondPlayClosed = true; return end
        local state = native.observe_match_footer()
        if not state or state.screen ~= "match-footer" or not state.ready
            or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id then
            lease.secondStableAt = nil
            return
        end
        lease.secondIdentity = identity
        if not lease.secondStableAt then lease.secondStableAt = now; return end
        if now < lease.secondStableAt then lease.secondPlayClosed = true; return end
        if now - lease.secondStableAt < 0.4 then return end
        -- The Footer can become ready before kickoff accepts gameplay input.
        -- Retry only this unchanged 45:00 window, at most three guarded pulses
        -- separated by three seconds; any observed clock progress closes it.
        if lease.secondPassAt and now - lease.secondPassAt < 3 then return end
        local sent, reason = input.press("confirm", state.guardSlot, state.guardValue) -- existing 80ms short-pass pulse
        if not sent then return nil, reason end
        lease.secondPassCount, lease.secondPassAt = (lease.secondPassCount or 0) + 1, now
        return "sent", "isolated second-kickoff short pass " .. lease.secondPassCount
            .. "/3 sent; awaiting the native match clock"
    end

    -- A disposable acceptance match can exercise ordinary movement through the
    -- existing owned keyboard lease. This never changes positions or reads the
    -- user's keyboard. The input backend still enforces its 80ms pulse, 120ms
    -- neutral interval, exact menu guard and isolated-desktop deadline.
    function nav.drive_heatmap_motion(request, native, input, options, now, score, control)
        if type(options) ~= "table" or options.heatmapMotion ~= true then return end
        if not valid_test_call(request, native, input, options, now) then return nil, "no isolated motion input lease" end
        local lease = background_match
        if not lease then return end
        local motion = lease.motion
        if motion and motion.state == "closed" then return end
        if lease.requestId ~= request.id or lease.homeId ~= request.home_id or lease.awayId ~= request.away_id
            or lease.playerId ~= request.player_id or not valid_pid(request.player_id)
            or lease.options ~= options or lease.native ~= native or lease.input ~= input then
            if motion then motion.state = "closed" end
            return nil, "background motion ownership changed"
        end
        if not motion then
            motion = { state = "waiting", startedAt = now, presses = 0, directionPresses = 0, passPresses = 0,
                directions = { right = 0, down = 0, left = 0, up = 0 }, periods = { first = 0, second = 0 } }
            lease.motion = motion
        end
        if (motion.observedAt and now < motion.observedAt) or now - motion.startedAt > 840 or motion.presses >= 2400 then
            motion.state = "closed"
            return nil, "background motion budget closed"
        end
        motion.observedAt = now
        if type(score) ~= "table" then motion.state, motion.stableAt = "waiting", nil; return end
        local pointer = score_pointer(score.ptr)
        if not pointer or (lease.scorePointer and pointer ~= lease.scorePointer)
            or (motion.scorePointer and pointer ~= motion.scorePointer) then
            motion.state = "closed"
            return nil, "background motion score ownership changed"
        end
        local period, minutes, seconds = score.period, score.clock_minutes, score.clock_seconds
        if period == 3 or period == 4 then motion.state = "closed"; return end
        if (period ~= 1 and period ~= 2) or type(minutes) ~= "number" or minutes ~= math.floor(minutes)
            or minutes < (period == 2 and 45 or 0) or minutes > (period == 1 and 49 or 99)
            or type(seconds) ~= "number" or seconds ~= math.floor(seconds) or seconds < 0 or seconds > 59 then
            motion.state = "waiting"; return
        end
        -- Only a real owned halftime continuation can authorize second-half
        -- movement; the 45:00 kickoff itself belongs to its bounded pass helper.
        if period == 2 and (not half_time_attempt or half_time_attempt.lease ~= lease
            or half_time_attempt.scorePointer ~= pointer) then motion.state, motion.stableAt = "waiting", nil; return end
        local clock = minutes * 60 + seconds
        if motion.period and (period < motion.period or (period == motion.period and clock < motion.clock)) then
            motion.state = "closed"
            return nil, "background motion clock rewound"
        end
        if (period == 1 and clock == 0) or (period == 2 and clock == 2700) then motion.state = "waiting"; return end
        local advancing = motion.period == period and motion.clock and clock > motion.clock
        motion.period, motion.clock, motion.lastClockMinutes = period, clock, minutes
        if type(control) ~= "table" or control.state ~= "applied" or control.playerId ~= request.player_id
            or control.bench ~= false or type(control.slot) ~= "number" or control.slot < 0 or control.slot > 21
            or control.slot ~= math.floor(control.slot) or type(control.controllerIndex) ~= "number"
            or control.controllerIndex < 0 or control.controllerIndex >= 24
            or control.controllerIndex ~= math.floor(control.controllerIndex)
            or type(native.observe_match_footer) ~= "function" then motion.state, motion.stableAt = "waiting", nil; return end
        local identity = table.concat({ control.playerId, control.slot, control.controllerIndex }, ":")
        if motion.identity and motion.identity ~= identity then
            motion.state = "closed"
            return nil, "background motion control changed"
        end
        local state = native.observe_match_footer()
        if not state or state.screen ~= "match-footer" or not state.ready
            or state.homeTeamId ~= request.home_id or state.awayTeamId ~= request.away_id then
            motion.state, motion.stableAt = "waiting", nil; return
        end
        -- The opponent can take kickoff before the scoreboard is available,
        -- so an opening pass is not required. Bind the same owned score and
        -- control independently, with a stable Footer and real clock progress.
        motion.identity, motion.scorePointer = identity, pointer
        if not motion.stableAt then motion.stableAt = now; motion.state = "waiting"; return end
        if not advancing or now - motion.stableAt < 0.4 then motion.state = "waiting"; return end
        if motion.sentAt and now - motion.sentAt < 0.2 then return end
        -- Twenty seconds per direction at the coordinator's 5Hz cadence. A
        -- short pass every six seconds lets the owned player release the ball.
        local directions = { "right", "down", "left", "up" }
        local direction = directions[math.floor(motion.directionPresses / 100) % 4 + 1]
        local button = (motion.presses + 1) % 30 == 0 and "confirm" or direction
        local sent, reason = input.press(button, state.guardSlot, state.guardValue)
        if not sent then return nil, reason end
        motion.state, motion.sentAt = "moving", now
        motion.presses = motion.presses + 1
        motion.periods[period == 1 and "first" or "second"] = motion.periods[period == 1 and "first" or "second"] + 1
        if button == "confirm" then motion.passPresses = motion.passPresses + 1
        else
            motion.directionPresses = motion.directionPresses + 1
            motion.directions[direction] = motion.directions[direction] + 1
            motion.lastDirection = direction
        end
        return "sent", button
    end

    function nav.heatmap_motion_status(request)
        local lease = background_match
        if type(request) ~= "table" or not lease or lease.requestId ~= request.id
            or not lease.options or lease.options.heatmapMotion ~= true then return end
        local motion = lease.motion
        if not motion then return { requestId = request.id, state = "waiting", presses = 0,
            directionPresses = 0, passPresses = 0, directions = { right = 0, down = 0, left = 0, up = 0 },
            periods = { first = 0, second = 0 } } end
        return { requestId = request.id, state = motion.state, presses = motion.presses,
            directionPresses = motion.directionPresses, passPresses = motion.passPresses,
            directions = { right = motion.directions.right, down = motion.directions.down,
                left = motion.directions.left, up = motion.directions.up },
            periods = { first = motion.periods.first, second = motion.periods.second },
            lastDirection = motion.lastDirection, lastClockMinutes = motion.lastClockMinutes }
    end

    return nav
end)()
