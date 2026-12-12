-- Optional FL26 26.2.0.3 trial for stock Fixed controls and the Player camera.
-- The overrides are scoped to the prepared match's runtime settings.
local wonderkid_fixed_player = (function()
    local fixed = {}
    local installed
    local callsite = 0x1fb9b25
    local original_hex = "@WK_LOCAL_ae7230b31a26345adc7c7ff68bb8cb463244e8da517b9b26807f423ced7f65aa_SPACE@"
    local camera_callsite = 0x1fb8c9a
    local camera_original_hex = "4d 8b c6 48 8d 55 bf 48 8b cb e8 17 a5 00 00"
    local camera_finalize_site = 0x1fb8ea5
    local camera_finalize_hex = "48 8b cb e8 03 35 fe ff 8b c8 e8 ac bd ab fe"
    local states = { [0] = "inactive", "armed", "applying", "applied", "unmatched", "unavailable" }
    local camera_states = { [0] = "pending", "applying", "applied", "unavailable", "inactive" }
    local failure_stages = {
        { "match-context", "The native match context was unavailable." },
        { "team-ref-registration", "The requested side's native Team reference was not registered." },
        { "team-ref-handle", "The requested side's native Team handle was unavailable." },
        { "team-ref-payload", "The requested side's native Team payload was unavailable." },
        { "team-ref-side", "The native Team payload did not identify the requested side." },
        { "starting-eleven-empty", "The native formation did not contain any valid starting slots." },
        { "player-not-starting", "The prepared player was absent from the native starting eleven." },
        { "player-ambiguous", "The prepared player appeared in multiple native starting slots." },
        { "controller-mode-copy", "The native controller did not retain Fixed mode." },
        { "controller-current-slot", "The native controller did not retain the current player slot." },
        { "controller-fixed-slot", "The native controller did not retain the fixed player slot." },
        { "starting-eleven-index", "The native formation contained an invalid roster index." },
    }
    local signatures = {
        { callsite, original_hex },
        { 0x1fb9040, "@WK_LOCAL_9dc700d9a55ddb8bace5dad1425b5c262db76659c52ac52ccd11db47d8273157_SPACE@" },
        { 0x1fe28bc, "49 8b cf e8 cc 0c 00 00" }, -- match-load phase 7 invokes controller setup
        { 0x1fe36ea, "@WK_LOCAL_455be81420dfa28e71925912cd7b849a4ee86083b4602658f81a228e4e277632_SPACE@" },
        { 0x1fd5b35, "4c 8b c6 48 8b d7 48 8b cb e8 4d 06 00 00" }, -- MatchPostHalfTime dispatcher
        { 0x1fd5b82, "4c 8b c6 48 8b d7 48 8b cb e8 00 06 00 00" },
        { 0x1fd6190, "@WK_LOCAL_604d0ecf1cc2d50b29bebf794779af01ed9618fc459eb03c31bb240c994c6e82_SPACE@" },
        { 0x1fd6c4b, "@WK_LOCAL_6cc8ebb957fbd606449d1a7f29dee81e6a3de494376ea7a1a04baf2029932636_SPACE@" },
        { 0x1fbf44e, "@WK_LOCAL_a6f47d38d67648135e7f4dddfd8803c198520bd7fc0245b2002230a1bc966987_SPACE@" },
        { 0x1fceb61, "e8 ca 05 00 00" }, -- pause menu's native settings rebuild
        { 0x1fcf130, "@WK_LOCAL_0834b27cd9ee6a87db929dc22358751cbe2d70c772e2ab630890c65ab6825e13_SPACE@" },
        { 0x1fcf2b7, "@WK_LOCAL_be2e469cea70e7a606df5138d5149a6ce51bfdafde8405c81931c505d9cdf6c9_SPACE@" },
        { 0x1fba69b, "0f b6 8c 31 35 f3 03 00" }, -- side assignment used by 1fba600
        { 0x1fb981b, "@WK_LOCAL_30c995db4283b2dd803519f55494f9490088633c7b7e1cbc49e7e22b40cc1fdc_SPACE@" },
        { 0x1fb985b, "@WK_LOCAL_bdab70d9a0ed7affeb1066c42c903ce227975b1b218bc1404de68ff038f208c3_SPACE@" },
        { 0x1fb7e87, "@WK_LOCAL_69059afc93eb4248d3b540400c42bc16ccc8ec7232eacb0ba2178456d6a18f54_SPACE@" },
        { 0xa3b095, "49 63 00 83 f8 28 7d 32 48 69 c0 28 01 00 00" },
        { 0x1fb9878, "@WK_LOCAL_e1c0032a5c2259f9103a5fc4c10a25a4176cf8e147f17b128e1a97a9b69a5c2b_SPACE@" }, -- stock off-field Fixed slot
        { 0xa571b0, "@WK_LOCAL_b38bce352aca77d69c4176abf522f9c4707393c45e69d379e7f13b36f66f5c5e_SPACE@" },
        { 0xa571d0, "48 83 c1 68 e9 57 75 01 00" },
        { 0x1b52380, "@WK_LOCAL_a8002f286d4aae0798ba53543b05cfbd7f4db6dfdd35e45f25ca9901895bf24b_SPACE@" },
    }
    local camera_signatures = {
        { camera_callsite, camera_original_hex },
        { 0x1fe37fa, "33 d2 48 8b cf e8 ec 52 fd ff" }, -- initial match-load parent
        { 0x1fb8af0, "@WK_LOCAL_e53763d595e21f022dad07adfda1bc766a0081c0a0810e0973caad5d9a5b718f_SPACE@" },
        { 0x1fb8c85, "66 c7 45 bf 0a 01" }, -- stock Player camera and follow mode
        { 0x1fc31d9, "@WK_LOCAL_ad3874ea2514732e689f71a42a8b4543837e33ba4b34f3d2672b76a4f07fde86_SPACE@" },
        { 0x1fc08a0, "26 08 fc 01" }, -- camera preset 10 maps to runtime mode 4
        { 0x1fc0826, "ba 04 00 00 00 8b c2 c3" },
        { 0x1fbf54c, "33 d2 48 8b ce e8 9a 95 ff ff" }, -- in-match camera settings
        { 0x1fceb54, "84 c0 74 09 b2 01 e8 91 9f fe ff eb 38" }, -- pause camera-only copy
        { 0x1fcfbba, "b2 01 49 8b ce e8 2c 8f fe ff" }, -- camera after full settings rebuild
        { 0x1fb8e8b, "@WK_LOCAL_b488f884ddaa52df8309fcff9c53f308a98f1e9bc6450192f0b8d9f49adf703e_SPACE@" },
        { camera_finalize_site, camera_finalize_hex },
        { 0xa74240, "83 fa 0e 7d 02 88 11 c3" }, -- writes the active camera mode byte
        { 0xa74270, "83 fa 02 7d 03 88 51 01 c3" }, -- writes the active follow byte
        { 0x1fb8b77, "@WK_LOCAL_b55dabad9c969ece742b652884c9268109b2f050c882bd32182b58594e02dc70_HEX@" }, -- context camera and engine owners
        { 0x1fbf53f, "@WK_LOCAL_77cdb570bf617850014740d9d0cd358f76c7609b197ba255fa268f920d6687c7_HEX@" }, -- stock in-match camera rebuild
        { 0x1fb8eb4, "41884544" }, -- converted engine mode publication
        { 0xa74ccc, "914ca700" }, -- runtime Player mode 4 -> engine enum 8
        { 0xa74c91, "ba080000008bc2c3" },
        { 0x4511b4, "@WK_LOCAL_e69c91098d856bf0b219934121b543bffdd0e037042a5bae6e20719a3872cff6_HEX@" }, -- camera mutable payload +0x13
        { 0x1fb8f34, "488b4810f20f104113f20f114104" }, -- publish camera payload +0x13 to +4
        { 0x1fb8f42, "@WK_LOCAL_aa73c48d1df1ee5b8e569562cb47ede79853af7272ceb6129bac172add3daf47_HEX@" },
        { 0x1fb8f57, "49c744242000000000" }, -- release mutable camera view
        { 0x1fb7e07, "@WK_LOCAL_6524b3c199072e7727b52a116ab031680a88e1ec2318aeda37ca57bc900165e8_HEX@" }, -- publish engine payload +0x94 to +4
        { 0x1fb7e75, "48c7412000000000" }, -- release mutable engine view
    }

    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end

    local function integer(value, lo, hi)
        return type(value) == "number" and value >= lo and value <= hi and value == math.floor(value)
    end

    local function pointer(value)
        local address = tonumber(ffi.cast("uintptr_t", value))
        return integer(address, 0x10000, 0x7fffffffffff) and address or nil
    end

    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or length > 128 then return nil end
        state.read_count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address),
            state.read_buffer, length, state.read_count) == 0 or tonumber(state.read_count[0]) ~= length then
            return nil
        end
        return ffi.string(state.read_buffer, length)
    end

    local function value(raw, format, start, length)
        return tonumber(memory.unpack(format, raw:sub(start + 1, start + length)))
    end

    local function signatures_match(state, list)
        for _, signature in ipairs(list) do
            local expected = bytes(signature[2])
            if read(state, state.base + signature[1], #expected) ~= expected then return false end
        end
        return true
    end

    local function exact_executable(state, filename)
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(state, state.base + rva, size)
        end) then return false end
        return signatures_match(state, signatures)
    end

    local function make_stub(base, request)
        local code, labels, fixups = "", {}, {}
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) labels[label] = #code end
        local function relative(prefix, label, suffix)
            emit(prefix)
            local at = #code
            code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = { at = at, finish = #code, label = label }
        end
        local function field(label, format, data)
            mark(label)
            code = code .. memory.pack(format, data)
        end
        local function checkpoint(stage)
            relative("c7 05", "failure_stage", string.format("%02x 00 00 00", stage))
        end
        local function release_refresh()
            emit("b8 02 00 00 00 b9 01 00 00 00")
            relative("f0 0f b1 0d", "refresh_lease") -- keep a concurrent disarm at 0
        end

        -- RSP is the stock function's aligned pre-call stack and its shadow
        -- space is available. Preserve all nonvolatile registers. RBP+0xb8
        -- is its caller return address (eight pushes, frame offset -0x78).
        relative("83 3d", "state", "01")
        relative("0f 85", "check_rebuild")
        relative("ff 05", "setup_calls")
        emit("48 8b 95 b8 00 00 00")
        relative("48 89 15", "setup_return")
        relative("48 8b 05", "initial_return")
        emit("48 39 d0")                                 -- exact initial local setup call
        relative("0f 85", "stock")
        relative("83 0d", "gates", "01")
        relative("e9", "check_controller")

        -- MatchPostHalfTime (0x105001e) goes through 1fd5ae0 -> 1fd6190.
        -- Its offline 24/24 rebuild reads the stock controller profile again.
        -- RBP+0x258 is the parent caller return: +0xc0 to its pre-call RSP,
        -- then +0x198 for the seven pushes and 0x160-byte local frame.
        mark("check_rebuild")
        relative("83 3d", "state", "03")
        relative("0f 85", "stock")
        relative("83 3d", "refresh_lease", "01")
        relative("0f 85", "stock")
        relative("48 8b 05", "halftime_return")
        emit("48 39 85 b8 00 00 00")
        relative("0f 85", "check_pause_rebuild")
        emit("48 8b 85 58 02 00 00")
        relative("48 3b 05", "halftime_parent_return")
        relative("0f 84", "refresh_identity")
        relative("48 3b 05", "halftime_alt_parent_return")
        relative("0f 84", "refresh_identity")
        relative("48 3b 05", "settings_parent_return")
        relative("0f 85", "stock")
        relative("e9", "refresh_identity")

        -- The offline pause rebuild takes the same full controller copy.
        -- Its eight pushes and 0x1a8 local frame put the parent at RBP+0x2a8.
        mark("check_pause_rebuild")
        relative("48 8b 05", "pause_return")
        emit("48 39 85 b8 00 00 00")
        relative("0f 85", "stock")
        relative("48 8b 05", "pause_parent_return")
        emit("48 39 85 a8 02 00 00")
        relative("0f 85", "stock")
        mark("refresh_identity")
        emit("48 8b 44 24 78")
        relative("48 3b 05", "applied_context")
        relative("0f 85", "stock")
        emit("48 8b 45 88")
        relative("48 3b 05", "applied_db")
        relative("0f 85", "stock")
        emit("8b 44 24 40")
        relative("3b 05", "controller")
        relative("0f 85", "stock")
        emit("8b 43 10")
        relative("3b 05", "applied_device")
        relative("0f 85", "stock")

        mark("check_controller")
        emit("83 7c 24 34 18")                           -- original all-controller args
        relative("0f 85", "stock")
        emit("83 7c 24 58 18")
        relative("0f 85", "stock")
        emit("80 7c 24 44 00")                           -- stock dummy/blocked-pad gate
        relative("0f 85", "stock")
        emit("80 7b 06 00")                               -- stock input-enabled controller
        relative("0f 85", "stock")
        emit("0f b6 03")                                 -- controller side, 0 home / 2 away
        relative("3b 05", "controller_side")
        relative("0f 85", "stock")
        emit("8b 4c 24 40 83 f9 18")                     -- native controller index
        relative("0f 83", "stock")
        relative("83 0d", "gates", "02")

        relative("48 8b 05", "db_global")
        emit("48 8b 00 48 85 c0")
        relative("0f 84", "stock")
        emit("48 8b 40 50 48 85 c0")
        relative("0f 84", "stock")
        emit("48 3b 45 88")                              -- same DB object used by native setup
        relative("0f 85", "stock")
        emit("8b 90 98 5a 03 00 c1 ea 0e 81 e2 ff ff 01 00")
        relative("3b 15", "home_id")
        relative("0f 85", "stock")
        emit("8b 90 28 61 03 00 c1 ea 0e 81 e2 ff ff 01 00")
        relative("3b 15", "away_id")
        relative("0f 85", "stock")
        relative("83 0d", "gates", "04")
        emit("0f b6 94 08 35 f3 03 00")                  -- DB side for this controller
        relative("3b 15", "db_side")
        relative("0f 85", "stock")
        relative("83 0d", "gates", "08")

        -- Same lowest connected device test as 1fb9723-1fb9744. Call the
        -- engine getter using the existing shadow space. With no device
        -- bits, use the first assigned native side controller set by
        -- 1fba600 before this exact match-load branch (keyboard path).
        relative("ff 15", "connected_mask")
        emit("25 ff 00 00 00")
        relative("0f 84", "keyboard")
        emit("0f bc c8 3b 4b 10")
        relative("0f 85", "stock")
        relative("e9", "connected")
        mark("keyboard")
        emit("48 8b 45 88")
        relative("8b 15", "side_index")
        emit("0f b6 8c 10 c4 fc 03 00 83 f9 08")
        relative("0f 83", "stock")
        emit("3b 4c 24 40")
        relative("0f 85", "stock")
        emit("3b 4b 10")
        relative("0f 85", "stock")
        mark("connected")
        relative("83 0d", "gates", "10")
        relative("83 3d", "state", "03")
        relative("0f 84", "claim_refresh")
        emit("b8 01 00 00 00 b9 02 00 00 00")
        relative("f0 0f b1 0d", "state")                -- claim 1 -> 2 atomically
        relative("0f 85", "stock")
        relative("e9", "find_player")
        mark("claim_refresh")
        emit("b8 01 00 00 00 b9 02 00 00 00")
        relative("f0 0f b1 0d", "refresh_lease")
        relative("0f 85", "stock")
        mark("find_player")
        relative("c7 05", "invalid_starters", "00 00 00 00")

        -- The stock Fixed branch at 1fb981b resolves the compact Team
        -- reference used by a3b370. Match-load 1fbac10 populates its
        -- positions and commits them with 1fb7e80 before controller setup.
        checkpoint(1)
        emit("48 8b 44 24 78 48 85 c0")
        relative("0f 84", "unavailable")
        relative("8b 15", "side_index")
        checkpoint(2)
        emit("6b d2 28 48 8d 8c 10 98 ae 01 00 80 79 08 00")
        relative("0f 84", "unavailable")
        emit("48 8b 41 18 48 85 c0")                     -- existing native resolved view
        relative("0f 85", "roster")
        checkpoint(3)
        emit("48 8b 41 10 48 85 c0")
        relative("0f 84", "unavailable")
        checkpoint(4)
        emit("48 8b 40 10 48 85 c0")
        relative("0f 84", "unavailable")
        emit("48 83 c0 08")
        mark("roster")
        checkpoint(5)
        emit("8b 10")
        relative("3b 15", "side_index")
        relative("0f 85", "unavailable")
        emit("45 33 c0 41 ba ff ff ff ff")               -- position 0, no match found
        mark("starter")
        emit("42 8b 54 80 04 83 fa 28")
        relative("0f 82", "valid_starter")
        checkpoint(12)
        emit("81 fa ff 00 00 00")                        -- 0xff is the stock empty-slot sentinel
        relative("0f 85", "unavailable")
        relative("ff 05", "invalid_starters")
        relative("e9", "next_starter")
        mark("valid_starter")
        emit("69 d2 28 01 00 00 8b 94 10 dc 00 00 00")
        relative("3b 15", "player_id")
        relative("0f 85", "next_starter")
        checkpoint(8)
        emit("41 83 fa ff")
        relative("0f 85", "unmatched")                  -- refuse ambiguous duplicate ID
        emit("45 8b d0")
        mark("next_starter")
        -- Follow identity across the entire formation, including a starter
        -- moved to the bench. The replaced pitch slot belongs to someone else.
        emit("41 ff c0 41 83 f8 28")
        relative("0f 82", "starter")
        emit("41 83 fa ff")
        relative("0f 85", "target_found")
        checkpoint(6)
        relative("83 3d", "invalid_starters", "28")
        relative("0f 84", "unavailable")
        checkpoint(7)
        relative("e9", "unmatched")
        mark("target_found")
        -- Native BAL uses mode 3 / slot 0xff when a3b370 finds the locked
        -- player outside the first eleven (1fb9878..1fb98e5). A bench lock
        -- therefore watches play until the native roster actually changes.
        emit("41 83 fa 0b")
        relative("0f 82", "on_pitch_target")
        emit("41 ba ff 00 00 00")
        relative("e9", "resolved_target")
        mark("on_pitch_target")
        relative("44 03 15", "side_offset")
        mark("resolved_target")
        relative("44 89 15", "candidate_slot")
        relative("83 3d", "state", "03")
        relative("0f 84", "set_fixed")
        relative("44 89 15", "slot")
        emit("8b 44 24 40")
        relative("89 05", "controller")
        emit("8b 43 10")
        relative("89 05", "applied_device")

        -- Same three runtime values as the normal Fixed branch at 1fb96c6.
        mark("set_fixed")
        emit("0f b6 44 24 20")
        relative("89 05", "prior_mode")
        emit("8b 43 20")
        relative("89 05", "prior_current")
        emit("8b 43 24")
        relative("89 05", "prior_fixed")
        emit("8b 43 28")
        relative("89 05", "prior_previous")
        emit("8b 43 38")
        relative("89 05", "prior_counter")
        emit("c6 44 24 20 03 44 89 53 24 41 8b d2 48 8b cb")
        relative("ff 15", "set_control_slot")
        emit("48 8d 54 24 20 48 8b cb")
        relative("ff 15", "copy_config")
        checkpoint(9)
        emit("80 7b 68 03")
        relative("0f 85", "postcheck_failed")
        relative("8b 05", "candidate_slot")
        checkpoint(10)
        emit("3b 43 20")
        relative("0f 85", "postcheck_failed")
        checkpoint(11)
        emit("3b 43 24")
        relative("0f 85", "postcheck_failed")
        relative("48 89 1d", "applied_controller")
        relative("83 3d", "state", "03")
        relative("0f 84", "refresh_success")
        emit("48 8b 45 88")
        relative("48 89 05", "applied_db")
        emit("48 8b 44 24 78")
        relative("48 89 05", "applied_context")
        relative("48 89 1d", "applied_controller")
        relative("c7 05", "state", "03 00 00 00")
        relative("e9", "resume")
        mark("refresh_success")
        relative("89 05", "refresh_slot")
        relative("c7 05", "refresh_stage", "0d 00 00 00")
        relative("48 8b 05", "pause_return")
        emit("48 39 85 b8 00 00 00")
        relative("0f 84", "pause_refreshed")
        relative("48 8b 05", "settings_parent_return")
        emit("48 39 85 58 02 00 00")
        relative("0f 84", "pause_refreshed")
        relative("c7 05", "refresh_kind", "01 00 00 00")
        relative("e9", "count_refresh")
        mark("pause_refreshed")
        relative("c7 05", "refresh_kind", "02 00 00 00")
        mark("count_refresh")
        relative("ff 05", "refresh_count")
        release_refresh()
        relative("e9", "resume")
        mark("unmatched")
        relative("83 3d", "state", "03")
        relative("0f 84", "refresh_failed")
        relative("c7 05", "state", "04 00 00 00")
        relative("e9", "stock")
        mark("postcheck_failed")
        relative("8b 05", "prior_mode")
        emit("88 44 24 20")
        relative("8b 05", "prior_current")
        emit("89 43 20")
        relative("8b 05", "prior_fixed")
        emit("89 43 24")
        relative("8b 05", "prior_previous")
        emit("89 43 28")
        relative("8b 05", "prior_counter")
        emit("89 43 38")
        mark("unavailable")
        relative("83 3d", "state", "03")
        relative("0f 84", "refresh_failed")
        relative("c7 05", "state", "05 00 00 00")
        relative("e9", "stock")
        mark("refresh_failed")
        relative("8b 05", "failure_stage")
        relative("89 05", "refresh_stage")
        release_refresh()
        mark("stock")
        emit("48 8d 54 24 20 48 8b cb")
        relative("ff 15", "copy_config")
        mark("resume")
        emit("8b 54 24 40")
        relative("ff 25", "resume_address")

        -- Called by the verified TeamMemberChange epilogue only after the
        -- prepared player is uniquely observed in the native formation.
        -- ECX global pitch slot, or 0xff for a confirmed off-pitch player;
        -- EDX side, R8D immutable player ID. Missing/invalid reads never call it.
        mark("transfer")
        relative("83 3d", "state", "03"); relative("0f 85", "transfer_no")
        relative("83 3d", "refresh_lease", "01"); relative("0f 85", "transfer_no")
        relative("3b 15", "side_index"); relative("0f 85", "transfer_no")
        relative("44 3b 05", "player_id"); relative("0f 85", "transfer_no")
        emit("81 f9 ff 00 00 00"); relative("0f 84", "transfer_owned")
        emit("83 f9 15"); relative("0f 87", "transfer_no")
        emit("8b c1"); relative("2b 05", "side_offset")
        emit("83 f8 0b"); relative("0f 83", "transfer_no")
        mark("transfer_owned")
        relative("4c 8b 15", "db_global"); emit("4d 8b 12 4d 85 d2")
        relative("0f 84", "transfer_no")
        emit("4d 8b 52 50"); relative("4c 3b 15", "applied_db")
        relative("0f 85", "transfer_no")
        relative("4c 8b 15", "applied_controller"); emit("4d 85 d2")
        relative("0f 84", "transfer_no")
        emit("41 80 7a 68 03"); relative("0f 85", "transfer_no")
        emit("41 8b 42 10"); relative("3b 05", "applied_device")
        relative("0f 85", "transfer_no")
        emit("41 3b 4a 20"); relative("0f 85", "transfer_set")
        emit("41 3b 4a 24"); relative("0f 85", "transfer_set")
        relative("3b 0d", "candidate_slot"); relative("0f 84", "transfer_yes")
        mark("transfer_set")
        emit("48 83 ec 28 89 4c 24 20 8b d1 41 89 4a 24 49 8b ca")
        relative("ff 15", "set_control_slot")
        emit("8b 44 24 20 48 83 c4 28")
        relative("4c 8b 15", "applied_controller")
        emit("41 3b 42 20"); relative("0f 85", "transfer_no")
        emit("41 3b 42 24"); relative("0f 85", "transfer_no")
        relative("89 05", "candidate_slot"); relative("89 05", "refresh_slot")
        relative("c7 05", "refresh_stage", "0d 00 00 00")
        relative("c7 05", "refresh_kind", "03 00 00 00")
        relative("ff 05", "refresh_count")
        mark("transfer_yes")
        -- Reuse the engine's complete setup on the same match thread for both
        -- entry and departure. Spectating uses the stored stock preset; the
        -- camera hook applies Player mode only while the target is on pitch.
        relative("83 3d", "camera_transfer_available", "01"); relative("0f 85", "transfer_done")
        relative("81 3d", "candidate_slot", "ff 00 00 00"); relative("0f 85", "transfer_player_camera")
        relative("83 3d", "camera_state", "02"); relative("0f 85", "transfer_done")
        relative("e9", "transfer_camera_setup")
        mark("transfer_player_camera")
        relative("83 3d", "camera_state", "00"); relative("0f 85", "transfer_done")
        mark("transfer_camera_setup")
        relative("48 8b 0d", "applied_context"); emit("48 85 c9"); relative("0f 84", "transfer_done")
        emit("80 b9 d9 00 00 00 00"); relative("0f 84", "transfer_done")
        emit("48 83 ec 28 33 d2")
        relative("ff 15", "camera_setup")
        mark("bench_camera_return")
        emit("48 83 c4 28")
        relative("81 3d", "candidate_slot", "ff 00 00 00"); relative("0f 85", "transfer_done")
        relative("c7 05", "camera_state", "00 00 00 00")
        mark("transfer_done"); emit("b8 01 00 00 00 c3")
        mark("transfer_no"); emit("33 c0 c3")

        -- An in-flight copy may finish. No future rebuild can claim a lease.
        mark("disable")
        emit("33 c0")
        relative("87 05", "refresh_lease")
        emit("b8 01 00 00 00 33 c9")
        relative("f0 0f b1 0d", "state")
        emit("8b d0 33 c0 b9 04 00 00 00")
        relative("f0 0f b1 0d", "camera_state")
        emit("8b c2")
        emit("c3")

        -- 1fb8af0 saves its entry RSP minus 0x5f in RBP. The same native
        -- match-load parent builds the controller, then copies the camera.
        -- Force only the verified match-load and in-match settings copies.
        mark("camera_entry")
        relative("83 3d", "state", "03")
        relative("0f 85", "camera_stock")
        relative("83 3d", "refresh_lease", "01")
        relative("0f 85", "camera_stock")
        relative("4c 3b 35", "applied_db")
        relative("0f 85", "camera_stock")
        relative("48 3b 35", "applied_context")
        relative("0f 85", "camera_stock")
        emit("48 85 db")
        relative("0f 84", "camera_stock")
        relative("48 8b 05", "camera_return")
        emit("48 39 45 5f")
        relative("0f 84", "initial_camera")
        relative("48 8d 05", "bench_camera_return")
        emit("48 39 45 5f")
        relative("0f 84", "initial_camera")
        for _, caller in ipairs({ "pause_camera_return", "pause_rebuild_camera_return", "settings_camera_return" }) do
            relative("48 8b 05", caller)
            emit("48 39 45 5f")
            relative("0f 84", "refresh_camera")
        end
        relative("e9", "camera_stock")
        mark("initial_camera")
        relative("48 89 1d", "observed_camera")
        relative("4c 89 2d", "observed_engine")
        relative("81 3d", "candidate_slot", "ff 00 00 00")
        relative("0f 84", "camera_stock")
        emit("33 c0")
        relative("e9", "claim_camera")
        mark("refresh_camera")
        relative("48 89 1d", "observed_camera")
        relative("4c 89 2d", "observed_engine")
        relative("81 3d", "candidate_slot", "ff 00 00 00")
        relative("0f 84", "camera_stock")
        emit("b8 02 00 00 00")
        mark("claim_camera")
        emit("b9 01 00 00 00")
        relative("f0 0f b1 0d", "camera_state")
        relative("0f 85", "camera_stock")
        emit("0f b7 45 bf")
        relative("89 05", "camera_prior_pair")
        emit("66 c7 45 bf 0a 01")
        emit("4d 8b c6 48 8d 55 bf 48 8b cb")
        relative("ff 15", "camera_copy")
        emit("66 81 3b 04 01")                          -- runtime Player mode and follow
        relative("0f 85", "camera_rollback")
        relative("c7 05", "camera_state", "02 00 00 00")
        relative("48 8b 05", "camera_return")
        emit("48 39 45 5f")
        relative("0f 84", "camera_resume")
        relative("ff 05", "camera_refresh_count")
        relative("e9", "camera_resume")
        mark("camera_rollback")
        relative("8b 05", "camera_prior_pair")
        emit("66 89 45 bf")
        relative("48 8b 05", "camera_return")
        emit("48 39 45 5f")
        relative("0f 85", "keep_camera_available")
        relative("c7 05", "camera_state", "03 00 00 00")
        relative("e9", "camera_stock")
        mark("keep_camera_available")
        relative("c7 05", "camera_state", "02 00 00 00")
        mark("camera_stock")
        emit("4d 8b c6 48 8d 55 bf 48 8b cb")
        relative("ff 15", "camera_copy")
        mark("camera_resume")
        relative("ff 25", "camera_resume_address")

        -- The pause form (DL=1) can copy another preset after camera_entry.
        -- Keep the chosen active pair before the engine publishes the mode.
        -- The stack pair proves this invocation selected Player; do not edit
        -- the stored camera presets or any other parameters.
        mark("camera_finalize")
        relative("83 3d", "state", "03")
        relative("0f 85", "finalize_stock")
        relative("83 3d", "refresh_lease", "01")
        relative("0f 85", "finalize_stock")
        relative("83 3d", "camera_state", "02")
        relative("0f 85", "finalize_stock")
        relative("48 3b 35", "applied_context")
        relative("0f 85", "finalize_stock")
        emit("66 81 7d bf 0a 01")
        relative("0f 85", "finalize_stock")
        relative("48 8b 05", "pause_camera_return")
        emit("48 39 45 5f")
        relative("0f 84", "finalize_player")
        relative("48 8b 05", "pause_rebuild_camera_return")
        emit("48 39 45 5f")
        relative("0f 85", "finalize_stock")
        mark("finalize_player")
        emit("66 c7 03 04 01")
        mark("finalize_stock")
        emit("48 8b cb")
        relative("ff 15", "camera_active_mode")
        emit("8b c8")
        relative("ff 15", "camera_engine_mode")
        relative("ff 25", "camera_finalize_resume")

        code = code .. string.rep("\0", (8 - #code % 8) % 8)
        local side = request.player_side == "away" and 1 or 0
        field("initial_return", "u64", base + 0x1fe3703)
        field("halftime_return", "u64", base + 0x1fd6c64)
        field("halftime_parent_return", "u64", base + 0x1fd5b90)
        field("halftime_alt_parent_return", "u64", base + 0x1fd5b43)
        field("settings_parent_return", "u64", base + 0x1fbf465)
        field("pause_return", "u64", base + 0x1fcf2d0)
        field("pause_parent_return", "u64", base + 0x1fceb66)
        field("db_global", "u64", base + 0x3705e10)
        field("connected_mask", "u64", base + 0x1b52380)
        field("set_control_slot", "u64", base + 0xa571b0)
        field("copy_config", "u64", base + 0xa571d0)
        field("resume_address", "u64", base + callsite + 17)
        field("camera_return", "u64", base + 0x1fe3804)
        field("pause_camera_return", "u64", base + 0x1fceb5f)
        field("pause_rebuild_camera_return", "u64", base + 0x1fcfbc4)
        field("settings_camera_return", "u64", base + 0x1fbf556)
        field("camera_copy", "u64", base + 0x1fc31c0)
        field("camera_resume_address", "u64", base + camera_callsite + 15)
        field("camera_active_mode", "u64", base + 0x1f9c3b0)
        field("camera_engine_mode", "u64", base + 0xa74c60)
        field("camera_finalize_resume", "u64", base + camera_finalize_site + 15)
        field("camera_setup", "u64", base + 0x1fb8af0)
        field("applied_db", "u64", 0)
        field("applied_context", "u64", 0)
        field("applied_controller", "u64", 0)
        field("home_id", "u32", request.home_id)
        field("away_id", "u32", request.away_id)
        field("player_id", "u32", request.player_id)
        field("side_index", "u32", side)
        field("side_offset", "u32", side * 11)
        field("db_side", "u32", side + 1)
        field("controller_side", "u32", side * 2)
        field("state", "u32", 0)
        field("slot", "u32", 0xffffffff)
        field("controller", "u32", 0xffffffff)
        field("applied_device", "u32", 0xffffffff)
        field("candidate_slot", "u32", 0xffffffff)
        field("refresh_lease", "u32", 1)
        field("refresh_count", "u32", 0)
        field("refresh_stage", "u32", 0)
        field("refresh_slot", "u32", 0xffffffff)
        field("refresh_kind", "u32", 0)
        field("prior_mode", "u32", 0)
        field("prior_current", "u32", 0)
        field("prior_fixed", "u32", 0)
        field("prior_previous", "u32", 0)
        field("prior_counter", "u32", 0)
        field("setup_calls", "u32", 0)
        field("gates", "u32", 0)
        field("setup_return", "u64", 0)
        field("failure_stage", "u32", 0)
        field("invalid_starters", "u32", 0)
        field("camera_state", "u32", 0)
        field("camera_refresh_count", "u32", 0)
        field("camera_prior_pair", "u32", 0)
        field("bench_request", "u32", request.player_bench == true and 1 or 0)
        field("camera_transfer_available", "u32", 0)
        code = code .. string.rep("\0", (8 - #code % 8) % 8)
        field("observed_camera", "u64", 0)
        field("observed_engine", "u64", 0)
        for _, fixup in ipairs(fixups) do
            local delta = labels[fixup.label] - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", delta) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end

    local function code_matches(state, address, code)
        for offset = 0, #code - 1, 128 do
            local block = code:sub(offset + 1, offset + 128)
            if read(state, address + offset, #block) ~= block then return false end
        end
        return true
    end

    local function install_jump(state, site, original_hex_bytes, destination)
        local target = state.base + site
        local original = bytes(original_hex_bytes)
        local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", destination)
            .. string.rep("\x90", #original - 14)
        if read(state, target, #original) ~= original then return false end
        local address = ffi.cast("const void *", target)
        memory.write(target, patch)
        if read(state, target, #patch) == patch
            and state.kernel.FlushInstructionCache(state.process, address, #patch) ~= 0 then
            return true
        end
        memory.write(target, original)
        state.kernel.FlushInstructionCache(state.process, address, #original)
        return false
    end

    function fixed.arm(request)
        if installed then return false, "Fixed Player was already installed this session." end
        if type(request) ~= "table" or not integer(request.home_id, 1, 0x1fffe)
            or not integer(request.away_id, 1, 0x1fffe) or request.home_id == request.away_id
            or not integer(request.player_id, 1, 0xffffffff)
            or (request.player_side ~= "home" and request.player_side ~= "away") then
            return false, "The Fixed Player request is invalid."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.write then
            return false, "Fixed Player needs the Windows Sider LuaJIT extensions."
        end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module, char *filename, unsigned long size);
            void *GetCurrentProcess(void);
            int ReadProcessMemory(void *process, const void *address, void *output, size_t size, size_t *read);
            int FlushInstructionCache(void *process, const void *address, size_t size);
        ]]
        local kernel = ffi.load("kernel32")
        local module = kernel.GetModuleHandleW(nil)
        local path = ffi.new("char[1024]")
        local length = tonumber(kernel.GetModuleFileNameA(module, path, 1024))
        local filename = length > 0 and length < 1024 and ffi.string(path, length):match("[^\\/]+$")
        local state = {
            base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            read_buffer = ffi.new("uint8_t[128]"), read_count = ffi.new("size_t[1]"),
            player_id = request.player_id,
        }
        if not state.base or not exact_executable(state, filename) then
            return false, "Fixed Player is unavailable for this Football Life executable."
        end
        local stub, labels = make_stub(state.base, request)
        local allocation = memory.allocate_codecave(#stub)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Could not allocate the Fixed Player trampoline." end
        memory.write(cave, stub)
        if not code_matches(state, cave, stub)
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the Fixed Player trampoline."
        end
        if not install_jump(state, callsite, original_hex, cave) then
            return false, "Could not install the Fixed Player trampoline."
        end
        state.camera_available = signatures_match(state, camera_signatures)
            and install_jump(state, camera_finalize_site, camera_finalize_hex, cave + labels.camera_finalize)
            and install_jump(state, camera_callsite, camera_original_hex, cave + labels.camera_entry)
        if state.camera_available then
            local available = memory.pack("u32", 1)
            memory.write(cave + labels.camera_transfer_available, available)
            state.camera_available = read(state, cave + labels.camera_transfer_available, 4) == available
        end
        state.slot = cave + labels.state
        state.diagnostics = cave + labels.setup_calls
        state.failure = cave + labels.failure_stage
        state.camera = cave + labels.camera_state
        state.observed_camera = cave + labels.observed_camera
        state.observed_engine = cave + labels.observed_engine
        state.applied_db_slot = cave + labels.applied_db
        state.applied_context_slot = cave + labels.applied_context
        state.applied_controller_slot = cave + labels.applied_controller
        state.lease_slot = cave + labels.refresh_lease
        state.candidate_slot = cave + labels.candidate_slot
        state.refresh = cave + labels.refresh_count
        state.transfer = cave + labels.transfer
        state.disable = ffi.cast("int (*)(void)", cave + labels.disable)
        installed = state
        return true
    end

    function fixed.status()
        if not installed then return { state = "inactive", cameraState = "inactive" } end
        local raw = read(installed, installed.slot, 12)
        local status = raw and states[value(raw, "u32", 0, 4)] or "unavailable"
        local result = { state = status, playerId = installed.player_id }
        if status == "applied" then
            result.stage = "controller-verified"
            result.slot = value(raw, "u32", 4, 4)
            result.controllerIndex = value(raw, "u32", 8, 4)
            result.bench = result.slot == 0xff
            local refresh = read(installed, installed.refresh, 16)
            if refresh then
                result.refreshCount = value(refresh, "u32", 0, 4)
                local stage = value(refresh, "u32", 4, 4)
                local detail = failure_stages[stage]
                if stage == 13 then
                    result.refreshStage = "controller-verified"
                    result.refreshSlot = value(refresh, "u32", 8, 4)
                    result.bench = result.refreshSlot == 0xff
                    result.refreshKind = ({ [1] = "halftime", "pause", "substitution" })[value(refresh, "u32", 12, 4)]
                elseif detail then
                    result.refreshStage, result.refreshReason = detail[1], detail[2]
                end
            end
        elseif status == "armed" then
            local diagnostic = read(installed, installed.diagnostics, 16)
            if diagnostic then
                local calls = value(diagnostic, "u32", 0, 4)
                local gates = value(diagnostic, "u32", 4, 4)
                local caller = value(diagnostic, "u64", 8, 8)
                result.setupCalls = calls
                result.callerRva = caller ~= 0 and caller - installed.base or nil
                if calls == 0 then
                    result.stage = "setup-not-called"
                    result.reason = "The native controller setup was not called after kickoff."
                elseif gates < 1 then
                    result.stage = "setup-caller"
                    result.reason = "The controller setup came from an unverified match-load path."
                elseif gates < 2 then
                    result.stage = "controller-eligibility"
                    result.reason = "The initial setup did not build an eligible controller on the requested side."
                elseif gates < 4 then
                    result.stage = "match-database"
                    result.reason = "The match database or teams did not match the preparation."
                elseif gates < 8 then
                    result.stage = "controller-side"
                    result.reason = "The controller was assigned to a different side in match data."
                else
                    result.stage = "input-device"
                    result.reason = "The first assigned input device could not be verified."
                end
            end
        elseif status == "unmatched" or status == "unavailable" then
            local failure = read(installed, installed.failure, 8)
            local detail = failure and failure_stages[value(failure, "u32", 0, 4)]
            if detail then
                result.stage, result.reason = detail[1], detail[2]
                result.invalidStarterCount = value(failure, "u32", 4, 4)
            else
                result.stage = "verification-unavailable"
                result.reason = "The native verification details could not be read."
            end
        end
        local camera = installed.camera_available and read(installed, installed.camera, 8)
        result.cameraState = camera and camera_states[value(camera, "u32", 0, 4)] or "unavailable"
        result.cameraRefreshCount = camera and value(camera, "u32", 4, 4) or 0
        if result.cameraState == "pending" and status ~= "applied" then result.cameraState = "inactive" end
        -- The hook sees the transaction's mutable views. Native publication
        -- copies them to payload+4, then clears wrapper+0x20. Resolve the stable
        -- handle/payload owners and read their committed views, never a cleared
        -- write cache or a stale mutable value. The observed mutable pointers
        -- must still identify these exact owners.
        result.cameraReadbackVerified = false
        result.cameraReadbackStage = "inactive"
        local function pointer_at(at)
            local raw_pointer = at and read(installed, at, 8)
            local target = raw_pointer and value(raw_pointer, "u64", 0, 8)
            return integer(target, 0x10000, 0x7fffffffffff - 256) and target or nil
        end
        local lease = installed.lease_slot and read(installed, installed.lease_slot, 4)
        if installed.camera_available and status == "applied" and lease and value(lease, "u32", 0, 4) == 1 then
            result.cameraReadbackStage = "ownership"
            local camera_object = pointer_at(installed.observed_camera)
            local engine_object = pointer_at(installed.observed_engine)
            local applied_db = pointer_at(installed.applied_db_slot)
            local context = pointer_at(installed.applied_context_slot)
            local camera_handle = context and pointer_at(context + 0x1b078 + 0x10)
            local camera_payload = camera_handle and pointer_at(camera_handle + 0x10)
            local engine_handle = context and pointer_at(context + 0x1ae20 + 0x10)
            local engine_payload = engine_handle and pointer_at(engine_handle + 0x10)
            local engine_mode = engine_payload and read(installed, engine_payload + 4 + 0x44, 1)
            local holder = pointer_at(installed.base + 0x3705e10)
            local current_db = holder and pointer_at(holder + 0x50)
            local controller = pointer_at(installed.applied_controller_slot)
            local controls = controller and read(installed, controller, 0x69)
            local candidate_raw = installed.candidate_slot and read(installed, installed.candidate_slot, 4)
            local candidate = candidate_raw and value(candidate_raw, "u32", 0, 4)
            local pair = camera_payload and read(installed, camera_payload + 4, 2)
            if pair and engine_mode and camera_object == camera_payload + 0x13
                and engine_object == engine_payload + 0x94
                and current_db and applied_db == current_db and controls
                and value(controls, "u8", 0x68, 1) == 3
                and value(controls, "u32", 0x20, 4) == candidate
                and value(controls, "u32", 0x24, 4) == candidate
                and pointer_at(installed.observed_camera) == camera_object
                and pointer_at(installed.observed_engine) == engine_object
                and pointer_at(installed.applied_context_slot) == context
                and pointer_at(context + 0x1b078 + 0x10) == camera_handle
                and pointer_at(camera_handle + 0x10) == camera_payload
                and pointer_at(context + 0x1ae20 + 0x10) == engine_handle
                and pointer_at(engine_handle + 0x10) == engine_payload
                and pointer_at(holder + 0x50) == current_db then
                result.cameraCurrentMode = value(pair, "u8", 0, 1)
                result.cameraCurrentFollow = value(pair, "u8", 1, 1)
                result.cameraEngineMode = value(engine_mode, "u8", 0, 1)
                result.cameraReadbackVerified = result.cameraState == "applied" and integer(candidate, 0, 21)
                    and result.cameraCurrentMode == 4 and result.cameraCurrentFollow == 1 and result.cameraEngineMode == 8
                result.cameraReadbackStage = result.cameraReadbackVerified and "committed" or "camera-value"
            end
        end
        return result
    end

    function fixed.transfer_address()
        return installed and installed.transfer
    end

    function fixed.enable()
        if not installed or installed.enabled or fixed.status().state ~= "inactive" then return false end
        installed.enabled = true
        memory.write(installed.slot, memory.pack("u32", 1))
        return fixed.status().state ~= "inactive"
    end

    function fixed.disarm()
        if not installed then return end
        installed.enabled = true
        -- Leave the verified code path stock-preserving until process exit.
        installed.disable()
    end

    return fixed
end)()
