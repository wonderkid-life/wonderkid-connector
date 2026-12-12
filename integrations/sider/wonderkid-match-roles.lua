-- FL26 prepared-match captain and coach substitution integration.
-- All mutations execute on native match threads through verified stock paths.
-- Never swap live roster slots: 51f5f0 queues a normal engine substitution.
local wonderkid_match_roles = (function()
    local roles = {}
    local installed
    local site = 0x1fc22eb
    local original_hex = "@WK_LOCAL_47a971a4f8164f306766762b6978b16b2b1ff6f49f9ec2d253f2bb31666a2c8c_SPACE@"
    local bench_site = 0x520985
    local bench_hex = "@WK_LOCAL_9fc8119f9b4e81340b9ab278e78c08942a99093f4074de5edf47e9e50617771b_SPACE@"
    local flow_site = 0x449d20
    local flow_hex = "@WK_LOCAL_222bfd57bc47ab85377fc971039101c3481c3ff91c006795f2c82279a61195d0_SPACE@"
    local signatures = {
        { site, original_hex }, { bench_site, bench_hex }, { flow_site, flow_hex },
        { 0x8e1320, "0f b6 81 16 02 00 00 c3" },
        { 0x8e1380, "0f b6 81 15 02 00 00 c3" },
        { 0x8e2cd0, "83 fa 28 7d 06 88 91 15 02 00 00 c3" },
        { 0x8c5020, "8b 81 38 14 00 00 c3" },
        { 0x8c5c50, 20, "d02bdb34365c4c02278d617001161c2195104d107d3c070ed73b46b1920e1494" },
        { 0x8c5c20, "83 fa 03 77 06 89 91 60 14 00 00 c3" },
        { 0x8e1af0, "48 8b 05 a9 1d e1 02 c3" },
        { 0xa489d0, 23, "d2b3f51edece1c49f3692bd238a17c7442ae5067aeb89022ca48b7e79aaf5e24" },
        { 0xa48a30, 23, "6a717689f73622ad7a70e9d3dddcaaeef4ad7b8d829806bebecf7e9b0c9cae63" },
        { 0x51f5f0, 24, "c87a4c23a44060b8eab8d80ad2ac08fbda8c961120052640ab26e933d11ff67a" },
        { 0x51f669, 26, "2b3830915f7b5ece9f024d41125e6cac61fa2e01ad94516250dda7ba92f8cc23" },
        { 0x521000, 16, "b9e9839bf2b606adfa8539594d4b9c60c86554644703f6f63f208d78698851d6" },
        { 0x520350, 16, "34d2c5949de3046e3d8ccbdb0ac7f564d31bc8deac4d5c1cda2eeea9c21530a8" },
        { 0xa3ac20, 16, "d360c2e8a1d1b3ce9c07db84e9d7e11400bdc63b3816f5338fb6fc3a6f184721" },
        { 0xa3b320, 16, "c230aa5991a2b6622d5e67489ba179dfbaaff8e7c8e80843458f3285f5c9c2bb" },
        { 0x43b870, 16, "262c81d2cc3b763b8448e2f29a99cd0b3faea0d1bdc9978867471878e75f8303" },
        { 0x1084130, "0f b6 41 5c c3" },
        { 0xa3e570, 24, "263297a380d14c21054d8c190d634c341e164194a6f3a6b36ff74da1af5937c8" },
        { 0xa3e8a0, "48 8d 81 d0 50 07 00 c3" },
        { 0x8c71e0, 33, "f97b26cced894f9477e6f9bc78116ca4e994534fff35b17e3bffe3474252f4a6" },
        { 0x521090, 17, "6f43a718413757d5f597005fd7120ccba544379af34f72c753dbf6340502c08b" },
        { 0x52094c, 23, "47ff7497ad68f47ebb53280ce0fbb134d229b1295dc989e6cee31742393851f2" },
        { 0x520985, "48 8b d5 48 8b cf e8 50 ba 4e 00" },
        { 0x4f7a0e, 26, "b51b82b36bf5250ad20f8c8ad43730689cbfb428df0baf6db8f1cd2e39a750b9" },
        { 0x41e87f, "4c 89 35 12 57 2d 03" },
        { 0x41ed7e, "48 8b 43 08 48 8b 48 10 48 81 c1 48 c1 00 00" },
        { 0x5238bf, 21, "1f9e8f591bd901ace15c51913e397b36727f507dbf9d19f5cf41946bb265ceff" },
        { 0xa3efa0, "48 83 ec 18 8b 01 83 f8 06 73 25" },
        { 0xa3b095, "49 63 00 83 f8 28 7d 32 48 69 c0 28 01 00 00" },
    }
    local function bytes(hex)
        return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
    end
    local function integer(value, lo, hi)
        return type(value) == "number" and value >= lo and value <= hi and value == math.floor(value)
    end
    local function pointer(value)
        local number = tonumber(ffi.cast("uintptr_t", value))
        return integer(number, 0x10000, 0x7fffffffffff) and number or nil
    end
    local function read(state, address, length)
        if not integer(address, 0x10000, 0x7fffffffffff - length) or length > 4096 then return nil end
        state.read_count[0] = 0
        if state.kernel.ReadProcessMemory(state.process, ffi.cast("const void *", address),
            state.read_buffer, length, state.read_count) == 0 or tonumber(state.read_count[0]) ~= length then return nil end
        return ffi.string(state.read_buffer, length)
    end
    local function value(raw, format, start, length)
        return tonumber(memory.unpack(format, raw:sub(start + 1, start + length)))
    end
    local function exact_executable(state, filename)
        if not wonderkid_game_profile or not wonderkid_game_profile.identify(filename, function(rva, size)
            return read(state, state.base + rva, size)
        end) then return false end
        for _, signature in ipairs(signatures) do
            local length, expected, matches = wonderkid_game_profile.comparison_for(signature, bytes)
            if not matches(read(state, state.base + signature[1], length), length, expected) then return false end
        end
        return true
    end

    local function make_stub(base, request, transfer)
        local code, labels, fixups = "", {}, {}
        local side = request.player_side == "away" and 1 or 0
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) labels[label] = #code end
        local function relative(prefix, label, suffix)
            emit(prefix); local at = #code; code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = { at = at, finish = #code, label = label }
        end
        local function field(label, format, data) mark(label); code = code .. memory.pack(format, data) end
        local function save()
            emit("9c 50 51 52 41 50 41 51 41 52 41 53 48 81 ec 80 00 00 00")
            emit("0f 11 44 24 20 0f 11 4c 24 30 0f 11 54 24 40 0f 11 5c 24 50 0f 11 64 24 60 0f 11 6c 24 70")
        end
        local function restore()
            emit("0f 10 44 24 20 0f 10 4c 24 30 0f 10 54 24 40 0f 10 5c 24 50 0f 10 64 24 60 0f 10 6c 24 70")
            emit("48 81 c4 80 00 00 00 41 5b 41 5a 41 59 41 58 5a 59 58 9d")
        end
        local function db_gate(fail)
            relative("48 8b 05", "db_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", fail)
            emit("48 8b 40 50 48 85 c0"); relative("0f 84", fail)
            emit("8b 88 98 5a 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9")
            code = code .. memory.pack("u32", request.home_id); relative("0f 85", fail)
            emit("8b 88 28 61 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9")
            code = code .. memory.pack("u32", request.away_id); relative("0f 85", fail)
        end
        -- R10 = compact Team; find unique target/outgoing formation positions.
        -- R11D target position, EAX target roster index; all indices are bounded.
        local function scan(prefix, fail)
            emit("45 33 c0 41 bb ff ff ff ff")
            relative("c7 05", "out_position", "ff ff ff ff")
            relative("c7 05", "out_roster", "ff ff ff ff")
            mark(prefix .. "_loop")
            emit("43 8b 54 82 04 83 fa 28"); relative("0f 82", prefix .. "_valid")
            emit("81 fa ff 00 00 00"); relative("0f 85", fail); relative("e9", prefix .. "_next")
            mark(prefix .. "_valid")
            emit("69 ca 28 01 00 00 41 8b 8c 0a dc 00 00 00 81 f9")
            code = code .. memory.pack("u32", request.player_id)
            relative("0f 85", prefix .. "_out")
            emit("41 83 fb ff"); relative("0f 85", fail)
            emit("45 8b d8 8b c2")
            mark(prefix .. "_out")
            if request.player_bench then
                -- Captain-only requests have no outgoing player. Zero is an
                -- empty roster row, never a substitute identity to search for.
                emit("81 f9"); code = code .. memory.pack("u32", request.substitute_out_player_id)
                relative("0f 85", prefix .. "_next")
                relative("83 3d", "out_position", "ff"); relative("0f 85", fail)
                relative("44 89 05", "out_position")
                relative("89 15", "out_roster")
            end
            mark(prefix .. "_next")
            emit("41 ff c0 41 83 f8 28"); relative("0f 82", prefix .. "_loop")
            emit("41 83 fb ff"); relative("0f 84", fail)
        end
        local function compare_pending(prefix, equal, different)
            emit("48 8d 47 20 48 8b 97 70 03 00 00 48 81 c2 90 00 00 00")
            emit("44 8b 10 45 85 d2"); relative("0f 84", different)
            emit("41 83 fa 06"); relative("0f 87", different)
            emit("44 3b 12"); relative("0f 85", different)
            emit("48 83 c0 04 48 83 c2 04 45 33 db")
            mark(prefix .. "_loop")
            emit("48 8b 08 48 3b 0a"); relative("0f 85", different)
            emit("8b 48 08 3b 4a 08"); relative("0f 85", different)
            emit("48 83 c0 0c 48 83 c2 0c 41 ff c3 45 3b da")
            relative("0f 82", prefix .. "_loop"); relative("e9", equal)
        end
        local function read_pending(prefix, count_field, owned_field)
            relative("c7 05", count_field, "ff 00 00 00")
            relative("c7 05", owned_field, "00 00 00 00")
            relative("48 8b 05", "runtime_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", prefix .. "_done")
            emit("48 8b 80"); code = code .. memory.pack("u32", (0xa1 + side) * 40)
            emit("48 85 c0"); relative("0f 84", prefix .. "_done")
            emit("44 8b 90 90 00 00 00 41 83 fa 06"); relative("0f 87", prefix .. "_done")
            relative("44 89 15", count_field)
            emit("48 05 94 00 00 00 45 33 db")
            mark(prefix .. "_loop")
            emit("45 3b da"); relative("0f 83", prefix .. "_done")
            emit("83 38 06"); relative("0f 85", prefix .. "_next")
            emit("8b 48 04"); relative("3b 0d", "queue_outgoing"); relative("0f 85", prefix .. "_next")
            emit("8b 48 08"); relative("3b 0d", "queue_incoming"); relative("0f 85", prefix .. "_next")
            relative("ff 05", owned_field)
            mark(prefix .. "_next"); emit("48 83 c0 0c 41 ff c3"); relative("e9", prefix .. "_loop")
            mark(prefix .. "_done")
        end

        -- Native plan -> live tactics conversion, on its original call thread.
        -- First replay stock captain assignment; optional override is additive.
        emit("48 8b ce"); relative("ff 15", "get_captain")
        emit("8b d0 49 8b cf"); relative("ff 15", "set_captain")
        save()
        relative("83 3d", "enabled", "01"); relative("0f 85", "captain_restore")
        db_gate("captain_restore")
        relative("48 8b 05", "plan_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", "captain_restore")
        emit("48 05"); code = code .. memory.pack("u32", 0x14 + side * 0x248)
        emit("48 3b c6"); relative("0f 85", "captain_restore")
        emit("48 8b 84 24 28 01 00 00 4c 8b 90"); code = code .. memory.pack("u32", side * 8)
        emit("4d 85 d2"); relative("0f 84", "captain_restore")
        emit("41 83 3a " .. (side == 1 and "01" or "00")); relative("0f 85", "captain_restore")
        scan("captain", "captain_restore")
        if request.player_captain then
            emit("41 83 fb 0b"); relative("0f 83", "captain_restore")
            emit("88 86 15 02 00 00 8b d0 49 8b cf")
            relative("89 05", "captain_roster")
            relative("44 89 1d", "captain_slot")
            relative("ff 15", "set_captain")
            emit("41 8b 87 38 14 00 00")
            relative("3b 05", "captain_roster"); relative("0f 85", "captain_restore")
            relative("c7 05", "captain_state", "02 00 00 00")
        end
        do
            -- Enable native automatic substitutions for the career coach. Native queue retains
            -- quota, duplicate and change-in-progress checks (51f5f0).
            -- This also applies to starters: view-only Game Plan delegates
            -- substitution decisions to the coach for the entire match.
            -- The same converter reads plan+0x216 again at 1fc2352 after
            -- this hook. Keep its subsequent native copy consistent.
            emit("c6 86 16 02 00 00 01 49 8b cf ba 01 00 00 00")
            relative("ff 15", "set_auto_sub")
            emit("41 83 bf 60 14 00 00 01"); relative("0f 85", "captain_restore")
            relative("c7 05", "auto_sub_state", "02 00 00 00")
        end
        mark("captain_restore"); restore(); relative("ff 25", "captain_resume")

        -- TeamMemberChange's regular update, after its transient queue clear
        -- and BEFORE event dispatch. An owned, still-pending request gets the
        -- native duplicate protection before later tactical AI suggestions.
        -- Unlike an event callback this also runs when the event ring is empty.
        -- The original continuation transfers the stock queue into mutable AI
        -- data and retains stoppage timing, animations and player models.
        mark("bench_entry"); save()
        relative("c7 05", "preserving", "00 00 00 00")
        relative("83 3d", "enabled", "01"); relative("0f 85", "bench_restore")
        relative("ff 05", "tick_calls")
        emit("83 7f 08 " .. (side == 1 and "01" or "00")); relative("0f 85", "bench_restore")
        db_gate("bench_restore")
        -- 41ecf0 supplies Sub+488 as context and its side's writable buffer.
        -- A48a30 exposes a separate read buffer: pointer equality with +370
        -- would reject valid native double-buffered updates.
        relative("48 8b 05", "sub_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", "bench_restore")
        emit("48 8b 88"); code = code .. memory.pack("u32", 0x450 + side * 8)
        emit("48 85 c9"); relative("0f 84", "bench_restore")
        emit("48 8d 91 08 0c 00 00 48 3b d7"); relative("0f 85", "bench_restore")
        emit("83 79 08 " .. (side == 1 and "01" or "00")); relative("0f 85", "bench_restore")
        emit("48 8d 90 88 04 00 00 4c 3b ea"); relative("0f 85", "bench_restore")
        emit("48 39 97 68 03 00 00"); relative("0f 85", "bench_restore")
        emit("48 39 91 48 6d 00 00"); relative("0f 85", "bench_restore")
        emit("48 8b 97 70 03 00 00 48 85 d2"); relative("0f 84", "bench_restore")
        emit("48 39 91 50 6d 00 00"); relative("0f 85", "bench_restore")
        emit("48 39 90"); code = code .. memory.pack("u32", 0x988 + side * 0x28)
        relative("0f 85", "bench_restore")
        emit("48 8b 88"); code = code .. memory.pack("u32", 0x978 + side * 0x28)
        emit("48 85 c9"); relative("0f 84", "bench_restore")
        emit("48 8b 49 10 48 85 c9"); relative("0f 84", "bench_restore")
        emit("48 81 c1 48 c1 00 00 48 3b ca"); relative("0f 85", "bench_restore")
        relative("48 8b 05", "runtime_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", "bench_restore")
        -- a489d0's exact side-indexed compact Team getter.
        emit("4c 8b 90"); code = code .. memory.pack("u32", (0xa3 + side) * 40)
        emit("4d 85 d2"); relative("0f 84", "bench_restore")
        emit("41 83 3a " .. (side == 1 and "01" or "00")); relative("0f 85", "bench_restore")
        emit("4d 3b e2"); relative("0f 85", "bench_restore")
        relative("ff 05", "owned_ticks")
        read_pending("bench_read_pending", "read_pending_count", "read_owned_matches")
        -- The diagnostic uses volatile R10; reload the native compact Team.
        emit("4d 8b d4")
        scan("bench", "bench_restore")
        relative("44 89 1d", "player_position")
        relative("89 05", "player_roster")
        -- Control follows this identity for every career request. A unique
        -- formation position outside the XI is positive off-pitch evidence;
        -- a missing, duplicate or invalid roster never reaches this call.
        relative("48 8b 05", "transfer_control")
        emit("48 85 c0"); relative("0f 84", "control_synced")
        emit("41 8b cb 83 f9 0b"); relative("0f 82", "control_on_pitch")
        emit("b9 ff 00 00 00"); relative("e9", "control_call")
        mark("control_on_pitch"); emit("83 c1 " .. string.format("%02x", side * 11))
        mark("control_call")
        emit("ba"); code = code .. memory.pack("u32", side)
        emit("41 b8"); code = code .. memory.pack("u32", request.player_id)
        emit("ff d0"); relative("89 05", "control_transferred")
        mark("control_synced")
        -- Starter tracking must never manufacture a bench-entry request.
        relative("83 3d", "bench_enabled", "01"); relative("0f 85", "bench_restore")
        relative("44 8b 1d", "player_position")
        emit("41 83 fb 0b"); relative("0f 82", "entered")
        relative("83 3d", "entry_due", "01"); relative("0f 85", "bench_restore")
        relative("83 3d", "bench_state", "02"); relative("0f 87", "bench_restore")
        relative("83 3d", "out_position", "0b"); relative("0f 83", "pending_cancelled")
        -- Never republish across native emergency/cancel, reset or commit
        -- events. The original dispatch receives every event unchanged.
        emit("48 85 ed"); relative("0f 84", "bench_restore")
        -- This equality uses the proven context rather than a fresh global.
        emit("49 3b ad e0 00 00 00"); relative("0f 85", "bench_restore")
        emit("44 8b 95 f0 71 02 00 41 83 fa 40"); relative("0f 87", "bench_restore")
        emit("45 33 db")
        mark("event_loop")
        emit("45 3b da"); relative("0f 83", "history_begin")
        emit("48 8b cd 41 8b d3"); relative("ff 15", "event_at")
        emit("48 85 c0"); relative("0f 84", "bench_restore")
        emit("8b 00 83 f8 01"); relative("0f 86", "event_deferred")
        emit("83 f8 04"); relative("0f 84", "event_deferred")
        emit("83 f8 27"); relative("0f 87", "event_deferred")
        emit("41 ff c3"); relative("e9", "event_loop")
        mark("event_deferred"); relative("ff 05", "event_deferrals"); relative("e9", "bench_restore")
        mark("history_begin")
        emit("44 0f b6 95 a4 05 18 00 41 83 fa 0c"); relative("0f 87", "bench_restore")
        emit("45 33 db")
        mark("history_loop")
        emit("45 3b da"); relative("0f 83", "pending_begin")
        emit("48 8d 8d d0 50 07 00 41 8b d3"); relative("ff 15", "history_at")
        emit("48 85 c0"); relative("0f 84", "bench_restore")
        emit("83 78 04 " .. (side == 1 and "01" or "00")); relative("0f 85", "history_next")
        emit("8b 48 14"); relative("3b 0d", "player_roster"); relative("0f 85", "history_conflicts")
        emit("8b 48 18"); relative("3b 0d", "out_roster"); relative("0f 85", "history_conflicts")
        relative("83 3d", "queue_verified", "01"); relative("0f 85", "pending_cancelled")
        -- History publication may precede the actor/roster update. A matching
        -- committed request is consumed, never cancelled or queued again.
        relative("c7 05", "bench_state", "06 00 00 00"); relative("e9", "bench_restore")
        mark("history_conflicts")
        for _, offset in ipairs({ "14", "18" }) do
            emit("8b 48 " .. offset)
            relative("3b 0d", "player_roster"); relative("0f 84", "pending_cancelled")
            relative("3b 0d", "out_roster"); relative("0f 84", "pending_cancelled")
        end
        mark("history_next"); emit("41 ff c3"); relative("e9", "history_loop")
        mark("pending_begin")
        relative("c7 05", "preserving", "00 00 00 00")
        relative("83 3d", "bench_state", "01"); relative("0f 84", "eligibility_begin")
        relative("83 3d", "queue_verified", "01"); relative("0f 85", "pending_cancelled")
        emit("48 8b 87 70 03 00 00 44 8b 90 90 00 00 00 41 83 fa 06"); relative("0f 87", "pending_cancelled")
        emit("48 05 94 00 00 00 45 33 db 45 33 c9")
        mark("pending_loop")
        emit("45 3b da"); relative("0f 83", "pending_end")
        emit("83 38 06"); relative("0f 85", "pending_next")
        emit("8b 48 04"); relative("3b 0d", "out_roster"); relative("0f 85", "pending_next")
        emit("8b 48 08"); relative("3b 0d", "player_roster"); relative("0f 85", "pending_next")
        emit("41 ff c1")
        mark("pending_next"); emit("48 83 c0 0c 41 ff c3"); relative("e9", "pending_loop")
        mark("pending_end"); emit("41 83 f9 01"); relative("0f 85", "pending_cancelled")
        relative("c7 05", "preserving", "01 00 00 00")
        mark("eligibility_begin")
        -- Stock reason-6 callers check BOTH player eligibilities before using
        -- the queue builder; 51f5f0 itself only enforces team/queue constraints.
        for _, entry in ipairs({ { "player_position", "incoming_eligible" }, { "out_position", "outgoing_eligible" } }) do
            relative("48 8b 05", "runtime_global"); emit("48 8b 00 48 85 c0"); relative("0f 84", "bench_restore")
            emit("4c 8b 80 80 01 00 00 4d 85 c0"); relative("0f 84", "bench_restore")
            emit("49 8b cc"); relative("8b 15", entry[1]); relative("ff 15", "player_eligible")
            emit("0f b6 c0"); relative("89 05", entry[2])
        end
        relative("83 3d", "incoming_eligible", "01"); relative("0f 85", "bench_restore")
        relative("83 3d", "outgoing_eligible", "01"); relative("0f 85", "bench_restore")
        -- Check availability via native AI; do not bypass the substitution cap.
        emit("48 8b cf"); relative("ff 15", "can_change")
        emit("84 c0"); relative("0f 84", "bench_restore")
        relative("83 3d", "preserving", "01"); relative("0f 84", "preserve_list")
        -- A first career proposal must also retain existing independent NPC
        -- pending decisions. Native duplicate/quota checks then arbitrate it.
        emit("48 8b 87 70 03 00 00 83 b8 90 00 00 00 06"); relative("0f 87", "bench_restore")
        emit("83 b8 90 00 00 00 00"); relative("0f 85", "preserve_list")
        mark("first_issue")
        emit("48 8b cf"); relative("8b 15", "player_position")
        relative("44 8b 05", "out_position")
        emit("41 b9 06 00 00 00"); relative("ff 15", "queue_change")
        emit("84 c0"); relative("0f 84", "bench_restore")
        -- Validate the actual native queue record, not just its AL result.
        -- A3efa0 stores [reason, outgoing roster index, incoming roster index].
        emit("8b 47 20 ff c8 83 f8 05"); relative("0f 87", "queue_mismatch")
        emit("6b c0 0c 48 8d 54 07 24 8b 0a")
        relative("89 0d", "queue_reason")
        emit("83 f9 06"); relative("0f 85", "queue_mismatch")
        emit("8b 4a 04"); relative("89 0d", "queue_outgoing")
        relative("3b 0d", "out_roster"); relative("0f 85", "queue_mismatch")
        emit("8b 4a 08"); relative("89 0d", "queue_incoming")
        relative("3b 0d", "player_roster"); relative("0f 85", "queue_mismatch")
        relative("c7 05", "queue_verified", "01 00 00 00")
        relative("ff 05", "queue_issue_count")
        relative("c7 05", "bench_state", "02 00 00 00")
        relative("e9", "bench_restore")
        mark("preserve_list")
        -- Retain EVERY already accepted pending record, not just ours. The
        -- transient queue still goes through the native bounded list builder.
        emit("83 7f 20 00"); relative("0f 85", "bench_restore")
        emit("48 8b 87 70 03 00 00 44 8b 90 90 00 00 00 44 0f b6 88 8d 00 00 00")
        emit("45 3b d1"); relative("0f 87", "bench_restore")
        emit("45 33 db")
        mark("preserve_loop")
        emit("45 3b da"); relative("0f 83", "preserve_verify")
        emit("41 6b c3 0c 48 03 87 70 03 00 00 48 05 94 00 00 00")
        emit("8b 10 44 8b 48 04 44 8b 40 08 48 8d 4f 20")
        relative("ff 15", "queue_append"); emit("84 c0"); relative("0f 84", "preserve_failed")
        emit("41 ff c3"); relative("e9", "preserve_loop")
        mark("preserve_verify")
        compare_pending("preserve_verify", "preserve_verified", "preserve_failed")
        mark("preserve_verified")
        relative("c7 05", "preserving", "02 00 00 00")
        relative("83 3d", "bench_state", "01"); relative("0f 84", "first_issue")
        relative("ff 05", "preservation_count"); relative("e9", "bench_restore")
        mark("preserve_failed")
        emit("48 8d 4f 20"); relative("ff 15", "queue_clear")
        relative("e9", "queue_mismatch")
        mark("pending_cancelled")
        relative("c7 05", "request_cancelled", "01 00 00 00")
        relative("c7 05", "bench_state", "05 00 00 00")
        relative("e9", "bench_restore")
        mark("queue_mismatch")
        relative("c7 05", "bench_state", "04 00 00 00")
        relative("e9", "bench_restore")
        mark("entered")
        relative("c7 05", "bench_state", "03 00 00 00")
        -- Control follows a genuinely entered player even when stock AI made
        -- the decision. Claim our request caused it only with native committed
        -- history for this exact pair, never a stale prior queue acceptance.
        relative("83 3d", "request_cancelled", "00"); relative("0f 85", "entry_control")
        relative("83 3d", "queue_verified", "01"); relative("0f 85", "entry_control")
        emit("48 85 ed"); relative("0f 84", "entry_control")
        emit("49 3b ad e0 00 00 00"); relative("0f 85", "entry_control")
        emit("44 0f b6 95 a4 05 18 00 41 83 fa 0c"); relative("0f 87", "entry_control")
        emit("45 33 db")
        mark("entry_history_loop")
        emit("45 3b da"); relative("0f 83", "entry_control")
        emit("48 8d 8d d0 50 07 00 41 8b d3"); relative("ff 15", "history_at")
        emit("48 85 c0"); relative("0f 84", "entry_control")
        emit("83 78 04 " .. (side == 1 and "01" or "00")); relative("0f 85", "entry_history_next")
        emit("8b 48 14"); relative("3b 0d", "player_roster"); relative("0f 85", "entry_history_next")
        emit("8b 48 18"); relative("3b 0d", "out_roster"); relative("0f 85", "entry_history_next")
        relative("c7 05", "owned_entry", "01 00 00 00"); relative("e9", "entry_control")
        mark("entry_history_next"); emit("41 ff c3"); relative("e9", "entry_history_loop")
        mark("entry_control")
        mark("bench_restore"); restore()
        emit("48 8b d5 48 8b cf"); relative("ff 15", "dispatch_events")
        save()
        relative("83 3d", "enabled", "01"); relative("0f 85", "publication_restore")
        relative("83 3d", "preserving", "02"); relative("0f 85", "publication_restore")
        compare_pending("publication", "publication_skip", "publication_restore")
        mark("publication_skip")
        -- Identical lists require no new publication. Clear only the native
        -- transient queue so the stock continuation leaves pending data and
        -- its +4c snapshot checkpoint completely untouched.
        emit("48 8d 4f 20"); relative("ff 15", "queue_clear")
        relative("ff 05", "publication_skips")
        mark("publication_restore"); restore()
        emit("48 8b 8f 70 03 00 00"); relative("ff 25", "bench_resume")

        -- Read-only diagnostics for the genuine native substitution flow 22.
        -- State 5 dispatches directly to the 449e57 pending-list collector.
        -- No game's state, pending record, eligibility or input is changed.
        mark("flow_entry"); save()
        relative("83 3d", "enabled", "01"); relative("0f 85", "flow_restore")
        relative("83 3d", "bench_enabled", "01"); relative("0f 85", "flow_restore")
        emit("4c 8b d1")
        db_gate("flow_restore")
        emit("4d 85 d2"); relative("0f 84", "flow_restore")
        emit("41 0f b6 82 f2 08 00 00 83 f8 0a"); relative("0f 87", "flow_restore")
        relative("89 05", "flow_state"); relative("ff 05", "flow_calls")
        emit("83 f8 05"); relative("0f 85", "flow_restore")
        relative("ff 05", "collector_calls")
        read_pending("collector_read_pending", "collector_pending_count", "collector_owned_matches")
        relative("83 3d", "collector_owned_matches", "01"); relative("0f 85", "flow_restore")
        relative("ff 05", "collector_owned_calls")
        mark("flow_restore"); restore()
        emit("48 89 54 24 10 53 56 48 83 ec 78")
        relative("48 8b 05", "runtime_global"); emit("48 8b 00")
        relative("ff 25", "flow_resume")
        mark("code_end"); while #code % 8 ~= 0 do emit("90") end
        field("get_captain", "u64", base + 0x8e1380)
        field("set_captain", "u64", base + 0x8c5c50)
        field("set_auto_sub", "u64", base + 0x8c5c20)
        field("can_change", "u64", base + 0x521000)
        field("player_eligible", "u64", base + 0x520350)
        field("dispatch_events", "u64", base + 0xa0c3e0)
        field("event_at", "u64", base + 0xa3e570)
        field("history_at", "u64", base + 0x8c71e0)
        field("queue_change", "u64", base + 0x51f5f0)
        field("queue_append", "u64", base + 0xa3efa0)
        field("queue_clear", "u64", base + 0xa3efe0)
        field("db_global", "u64", base + 0x3705e10)
        field("plan_global", "u64", base + 0x36f38a0)
        field("runtime_global", "u64", base + 0x36f3dc8)
        field("sub_global", "u64", base + 0x36f3f98)
        field("captain_resume", "u64", base + site + #bytes(original_hex))
        field("bench_resume", "u64", base + bench_site + #bytes(bench_hex))
        field("flow_resume", "u64", base + flow_site + #bytes(flow_hex))
        field("transfer_control", "u64", transfer or 0)
        field("enabled", "u32", 0)
        field("captain_state", "u32", request.player_captain and 1 or 0)
        field("captain_roster", "u32", 0xff)
        field("captain_slot", "u32", 0xff)
        field("bench_enabled", "u32", request.player_bench and 1 or 0)
        field("bench_state", "u32", request.player_bench and 1 or 0)
        field("entry_due", "u32", 0)
        field("player_position", "u32", 0xff)
        field("player_roster", "u32", 0xff)
        field("out_position", "u32", 0xffffffff)
        field("auto_sub_state", "u32", 0)
        field("control_transferred", "u32", 0)
        field("tick_calls", "u32", 0)
        field("owned_ticks", "u32", 0)
        field("out_roster", "u32", 0xffffffff)
        field("queue_reason", "u32", 0xff)
        field("queue_outgoing", "u32", 0xff)
        field("queue_incoming", "u32", 0xff)
        field("queue_verified", "u32", 0)
        field("incoming_eligible", "u32", 0xff)
        field("outgoing_eligible", "u32", 0xff)
        field("preserving", "u32", 0)
        field("queue_issue_count", "u32", 0)
        field("preservation_count", "u32", 0)
        field("event_deferrals", "u32", 0)
        field("request_cancelled", "u32", 0)
        field("owned_entry", "u32", 0)
        field("publication_skips", "u32", 0)
        field("read_pending_count", "u32", 0xff)
        field("read_owned_matches", "u32", 0)
        field("flow_calls", "u32", 0)
        field("flow_state", "u32", 0xffffffff)
        field("collector_calls", "u32", 0)
        field("collector_pending_count", "u32", 0xff)
        field("collector_owned_matches", "u32", 0)
        field("collector_owned_calls", "u32", 0)
        for _, fixup in ipairs(fixups) do
            local offset = assert(labels[fixup.label]) - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", offset) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end
    function roles.arm(request)
        if installed then return false, "Match roles was already installed this session." end
        if type(request) ~= "table" or not integer(request.player_id, 1, 0x3ffff)
            or not integer(request.home_id, 1, 0x1fffe) or not integer(request.away_id, 1, 0x1fffe)
            or request.home_id == request.away_id
            or (request.player_side ~= "home" and request.player_side ~= "away")
            or type(request.player_bench) ~= "boolean" or type(request.player_captain) ~= "boolean"
            or (request.player_bench and request.player_captain)
            or (request.player_bench and (not integer(request.substitute_out_player_id, 1, 0x3ffff)
                or request.substitute_out_player_id == request.player_id
                or not integer(request.substitute_after_minute, 45, 85))) then
            return false, "The native match role request is invalid."
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Match roles needs the Windows Sider LuaJIT extensions."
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
        local state = { base = pointer(module), kernel = kernel, process = kernel.GetCurrentProcess(),
            read_buffer = ffi.new("uint8_t[4096]"), read_count = ffi.new("size_t[1]") }
        if not state.base or not exact_executable(state, filename) then
            return false, "Match roles is unavailable for this Football Life executable."
        end
        local stub, labels = make_stub(state.base, request, wonderkid_fixed_player and wonderkid_fixed_player.transfer_address and wonderkid_fixed_player.transfer_address())
        local allocation = memory.allocate_codecave(#stub)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Could not allocate the roles trampoline." end
        memory.write(cave, stub)
        if read(state, cave, #stub) ~= stub
            or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not verify the roles trampoline."
        end
        local function patch_site(rva, hex, entry)
            local target, original = state.base + rva, bytes(hex)
            local patch = bytes("ff 25 00 00 00 00") .. memory.pack("u64", cave + entry)
                .. string.rep("\x90", #original - 14)
            if read(state, target, #original) ~= original then return false end
            memory.write(target, patch)
            if read(state, target, #patch) ~= patch
                or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", target), #patch) == 0 then
                memory.write(target, original)
                kernel.FlushInstructionCache(state.process, ffi.cast("const void *", target), #original)
                return false
            end
            return true
        end
        if not patch_site(site, original_hex, 0)
            or not patch_site(bench_site, bench_hex, labels.bench_entry)
            or (request.player_bench and not patch_site(flow_site, flow_hex, labels.flow_entry)) then
            -- A partially installed hook retains enabled=0 and stock behavior.
            return false, "Could not install the native match role hooks."
        end
        state.cave, state.labels, state.minute = cave, labels, request.substitute_after_minute
        installed = state
        return true
    end

    function roles.enable()
        if not installed or installed.enabled then return false end
        installed.enabled = true
        memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 1))
        return read(installed, installed.cave + installed.labels.enabled, 4) == memory.pack("u32", 1)
    end
    function roles.advance(minute)
        if not installed or not installed.enabled or not installed.minute
            or not integer(minute, 0, 150) or minute < installed.minute then return false end
        if installed.due then return true end
        memory.write(installed.cave + installed.labels.entry_due, memory.pack("u32", 1))
        installed.due = true
        return true
    end
    function roles.status()
        if not installed then return { state = "unavailable" } end
        local data = read(installed, installed.cave + installed.labels.enabled, 144)
        if not data then return { state = "unavailable" } end
        local captain, bench = value(data, "u32", 4, 4), value(data, "u32", 20, 4)
        local incoming, outgoing = value(data, "u32", 76, 4), value(data, "u32", 80, 4)
        return { state = value(data, "u32", 0, 4) == 1 and "armed" or "inactive",
            captainState = ({ [0] = "stock", "pending", "applied" })[captain],
            captainRosterIndex = value(data, "u32", 8, 4), captainSlot = value(data, "u32", 12, 4),
            benchState = ({ [0] = "not-requested", "waiting", "queued", "entered", "queue-mismatch", "cancelled", "committed" })[bench],
            playerSlot = value(data, "u32", 28, 4), playerRosterIndex = value(data, "u32", 32, 4),
            entryDue = value(data, "u32", 24, 4) == 1, outgoingSlot = value(data, "u32", 36, 4),
            autoSubstitutionsApplied = value(data, "u32", 40, 4) == 2,
            controlTransferred = value(data, "u32", 44, 4) == 1,
            tickCalls = value(data, "u32", 48, 4), ownedTicks = value(data, "u32", 52, 4),
            outgoingRosterIndex = value(data, "u32", 56, 4), queueReason = value(data, "u32", 60, 4),
            queuedOutgoingRosterIndex = value(data, "u32", 64, 4), queuedIncomingRosterIndex = value(data, "u32", 68, 4),
            queueVerified = value(data, "u32", 72, 4) == 1,
            eligibilityObserved = incoming <= 1 and outgoing <= 1,
            incomingEligible = incoming <= 1 and incoming == 1 or false,
            outgoingEligible = outgoing <= 1 and outgoing == 1 or false,
            queueIssueCount = value(data, "u32", 88, 4), preservationCount = value(data, "u32", 92, 4),
            eventDeferrals = value(data, "u32", 96, 4), requestCancelled = value(data, "u32", 100, 4) == 1,
            entryFromOwnedRequest = value(data, "u32", 104, 4) == 1,
            publicationSkips = value(data, "u32", 108, 4),
            readPendingCount = value(data, "u32", 112, 4), readOwnedPendingMatches = value(data, "u32", 116, 4),
            flowCalls = value(data, "u32", 120, 4), flowState = value(data, "u32", 124, 4),
            collectorCalls = value(data, "u32", 128, 4), collectorPendingCount = value(data, "u32", 132, 4),
            collectorOwnedPendingMatches = value(data, "u32", 136, 4), collectorOwnedCalls = value(data, "u32", 140, 4) }
    end
    function roles.disarm()
        if installed then
            installed.enabled = false
            memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 0))
        end
    end
    return roles
end)()
