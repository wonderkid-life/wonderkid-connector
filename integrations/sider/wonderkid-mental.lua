-- FL26 26.2.0.3: stock-derived Inspire readback and one-shot tactical affinity.
-- The native loader derives stars from abilities/skills (0x1513A50); AI reads
-- them with 0x8C75C0. Tactical affinity is a separate 3-tactic x 13-role table,
-- consumed by 0xA620E0 -> Array 1 at 0x92B46F. No Team Spirit or emotion setter
-- is guessed. This helper requires the same verified career match lease as
-- wonderkid-performance.lua and a real-match acceptance run before live certification.
local wonderkid_mental = (function()
    local mental = {}
    local installed
    local site = 0x92afd1
    local original_hex = "@WK_LOCAL_9d457c8a9e13fc7fe79dbd9055cc55c918e8f45acf28d2f614cf8c0b838d77a7_SPACE@"
    local consume_site = 0x92b27c
    local consume_hex = "4d 8b c7 89 87 90 c7 00 00 e8 56 6e 13 00"
    local reload_site = 0x1fc135f
    local reload_hex = "48 81 c4 48 01 00 00 41 5f 41 5e 41 5d 41 5c"
    local signatures = {
        { site, original_hex },
        { 0x8c75c0, 19, "90c954b839f0d0c98fd1a702c6c986bc19bc6c1c18faf8d0bb03e3d96426139b" },
        { 0x8c76f0, 31, "dbd8a32df7c2a8d36c581d8dbd71ffb51867f775eacd6612b8d52a4162c8b699" },
        { 0x1fe42e4, 30, "95d7028ce2adf2902e2e6476dbfe5034e608b095cdf1877363c72bfeb1d9682c" },
        { consume_site, consume_hex },
        { 0x8c7550, 31, "69a6041d810f63abade4a9a8f3a240621cfe26b535178b2d97da75aad64946e7" },
        { 0xa620e0, 18, "f33a0c5ad02e1e251da0466eac383e31fedaed2568b0adab6a4a99c5aa55d1e2" },
        { 0xa61bb0, 20, "313f5c98d34a72c9dc1ff11882bd35bba2e273c543de230ffe6bcc6ff2b7a2dc" },
        { 0xa489d0, 23, "d2b3f51edece1c49f3692bd238a17c7442ae5067aeb89022ca48b7e79aaf5e24" },
        { 0xa48a30, 23, "6a717689f73622ad7a70e9d3dddcaaeef4ad7b8d829806bebecf7e9b0c9cae63" },
        { 0xa3af90, "44 8b c2 4c 8b c9 83 fa 15 77 57 33 c0 85 d2" },
        { 0x8c51b0, 16, "8454c7eeaf3b4c8e749a86c7ce92bf69ce8b72c89dbb4665f22231c378a6df41" },
        { 0x8c5900, 19, "f0767390621515122dd70649cd08fff6b389f6979ea81094ed1dfbd1030687ae" },
        { reload_site, reload_hex },
        { 0x1fc3c3e, "e8 9d d5 ff ff" },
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

    -- Team Spirit is derived from these per-player affinity cells in the stock
    -- ML/myClub calculator. It is not a second performance scalar. Local Match
    -- initializes the cells to99; the career supplies one bounded value per
    -- player, and the existing native consumer applies its ordinary modifier.
    local function make_team_stub(base, request)
        local code, labels, fixups = "", {}, {}
        local side = request.player_side == "away" and 1 or 0
        local function emit(hex) code = code .. bytes(hex) end
        local function mark(label) labels[label] = #code end
        local function relative(prefix, label, suffix)
            emit(prefix); local at = #code; code = code .. string.rep("\0", 4)
            if suffix then emit(suffix) end
            fixups[#fixups + 1] = {at=at, finish=#code, label=label}
        end
        local function field(label, format, data) mark(label); code=code..memory.pack(format,data) end
        local function save()
            emit("9c 50 51 52 41 50 41 51 41 52 41 53 48 81 ec a0 00 00 00")
            emit("0f 11 44 24 40 0f 11 4c 24 50 0f 11 54 24 60 0f 11 5c 24 70")
            emit("0f 11 a4 24 80 00 00 00 0f 11 ac 24 90 00 00 00")
        end
        local function restore()
            emit("0f 10 44 24 40 0f 10 4c 24 50 0f 10 54 24 60 0f 10 5c 24 70")
            emit("0f 10 a4 24 80 00 00 00 0f 10 ac 24 90 00 00 00")
            emit("48 81 c4 a0 00 00 00 41 5b 41 5a 41 59 41 58 5a 59 58 9d")
        end
        local function gate(prefix, fail)
            relative("83 3d", "enabled", "01"); relative("0f 85",fail)
            emit("41 83 fc "..(side==0 and "00" or "01"));relative("0f 85",fail)
            emit("8b 47 18 83 f8 "..(side==0 and "0a" or "15"));relative("0f 87",fail)
            if side==1 then emit("83 f8 0b");relative("0f 82",fail) end
            emit("8b 47 20 41 3b 47 04");relative("0f 85",fail)
            relative("48 8b 05","db_global");emit("48 8b 00 48 85 c0");relative("0f 84",fail)
            emit("48 8b 40 50 48 85 c0");relative("0f 84",fail)
            emit("8b 88 98 5a 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9");code=code..memory.pack("u32",request.home_id);relative("0f 85",fail)
            emit("8b 88 28 61 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9");code=code..memory.pack("u32",request.away_id);relative("0f 85",fail)
            relative("48 8b 05","runtime_global");emit("48 8b 00 48 85 c0");relative("0f 84",fail)
            emit("48 8b 88");code=code..memory.pack("u32",(0xa3+side)*40)
            emit("48 85 c9");relative("0f 84",fail)
            emit("83 39 "..(side==0 and "00" or "01"));relative("0f 85",fail)
            -- R15 must be an aligned player block in this native team's roster.
            emit("4c 89 f8 48 29 c8 48 2d d8 00 00 00 48 3d")
            code=code..memory.pack("u32",40*0x128);relative("0f 83",fail)
            emit("33 d2 b9 28 01 00 00 48 f7 f1 48 85 d2");relative("0f 85",fail)
            emit("41 8b 47 04");relative("4c 8d 1d","rows");emit("b9 17 00 00 00")
            mark(prefix.."_lookup");emit("41 3b 03");relative("0f 84",prefix.."_found")
            emit("49 83 c3 60 ff c9");relative("0f 85",prefix.."_lookup");relative("e9",fail)
            mark(prefix.."_found");emit("4c 89 5c 24 20")
        end
        save();gate("early","early_restore")
        emit("f0 41 ff 43 24 41 83 7b 08 00");relative("0f 85","early_restore")
        emit("c7 87 8c c7 00 00 ff ff ff ff")
        mark("early_restore");restore();emit(original_hex);relative("ff 25","resume")

        mark("consume_entry");save();gate("consume","consume_restore")
        -- Actual stock role at original rsp+24. A per-ID/per-role attempted bit
        -- prevents repainting on subsequent frames or after returning to a role.
        emit("8b 84 24 04 01 00 00 83 f8 0c");relative("0f 87","consume_restore")
        emit("89 44 24 28 41 0f a3 43 08");relative("0f 82","consume_restore")
        for tactic=0,2 do
            emit("41 0f b6 8c 07");code=code..memory.pack("u32",0x5e+tactic*13)
            emit("83 f9 63");relative("0f 87","consume_restore")
            emit("41 89 4b "..string.format("%02x",44+tactic*4))
        end
        emit("f0 41 0f ab 43 08");relative("0f 82","consume_restore")
        emit("41 89 43 10 41 c7 43 50 01 00 00 00")
        for index=0,2 do
            emit("49 8b cf ba");code=code..memory.pack("u32",index);relative("ff 15","get_inspire")
            emit("4c 8b 5c 24 20 41 89 43 "..string.format("%02x",68+index*4))
            emit("83 f8 02");relative("0f 87","verify_failed")
        end
        for tactic=0,2 do
            emit("4c 8b 5c 24 20 49 8b cf 41 8b 53 04 41 b8");code=code..memory.pack("u32",tactic)
            emit("44 8b 4c 24 28");relative("ff 15","set_affinity")
            emit("8b 44 24 28 41 0f b6 8c 07");code=code..memory.pack("u32",0x5e+tactic*13)
            emit("4c 8b 5c 24 20 41 89 4b "..string.format("%02x",56+tactic*4))
            emit("41 3b 4b 04");relative("0f 85","verify_failed")
        end
        emit("8b 44 24 28 f0 41 0f ab 43 0c f0 41 ff 43 20 41 c7 43 50 02 00 00 00")
        relative("e9","consume_restore")
        mark("verify_failed");emit("4c 8b 5c 24 20 41 c7 43 50 03 00 00 00")
        mark("consume_restore");restore()
        emit("4d 8b c7 89 87 90 c7 00 00");relative("ff 15","consume_affinity")
        save();gate("observed","observed_restore")
        emit("0f b6 84 24 d0 00 00 00 41 89 43 18 8b 84 24 04 01 00 00 41 89 43 14 f0 41 ff 43 1c f0 41 ff 43 28")
        -- The real stock average derives from current starting formation and
        -- all active fluid roles. It is observed, never used as another bonus.
        relative("48 8b 05","runtime_global");emit("48 8b 08 48 8b 81")
        code=code..memory.pack("u32",(0xa1+side)*40);emit("48 85 c0");relative("0f 84","observed_restore")
        emit("ba");code=code..memory.pack("u32",side);relative("ff 15","get_team_average")
        emit("83 f8 63");relative("0f 87","average_invalid")
        relative("89 05","native_average");relative("c7 05","average_observed","01 00 00 00")
        relative("f0 ff 05","average_calls")
        -- Snapshot the exact native aggregate inputs on this same callback.
        -- This separates the current eleven from cumulative roster history.
        relative("f0 ff 05","lineup_sequence");relative("c7 05","lineup_valid","00 00 00 00")
        relative("48 8b 05","runtime_global");emit("48 8b 00 4c 8b 90")
        code=code..memory.pack("u32",(0xa1+side)*40)
        emit("4c 8b 88");code=code..memory.pack("u32",(0xa3+side)*40)
        emit("4d 85 d2");relative("0f 84","lineup_finish")
        emit("4d 85 c9");relative("0f 84","lineup_finish")
        emit("49 81 c2 08 8e 00 00 41 8b 12 83 fa 02");relative("0f 87","lineup_finish")
        relative("89 15","lineup_tactic")
        emit("41 0f b6 84 12 69 14 00 00 83 f8 01");relative("0f 87","lineup_finish")
        emit("8d 44 00 01");relative("89 05","lineup_phases")
        emit("6b ca 21 89 4c 24 30 6b d2 0d c7 44 24 38 00 00 00 00 45 33 c0")
        relative("4c 8d 1d","lineup_rows")
        mark("lineup_loop")
        emit("43 8b 4c 81 04 83 f9 27");relative("0f 87","lineup_finish")
        emit("41 89 4b 04 48 69 c1 28 01 00 00 4c 01 c8 48 05 d8 00 00 00 8b 48 04 41 89 0b")
        emit("41 8d 48 "..(side==0 and "00" or "0b").." 41 89 4b 08")
        for phase=0,2 do
            if phase>0 then
                emit("41 c7 43 "..string.format("%02x",12+phase*8).." ff ff ff ff 41 c7 43 "..string.format("%02x",16+phase*8).." ff ff ff ff")
                relative("83 3d","lineup_phases","03");relative("0f 85","lineup_phase_"..phase.."_end")
            end
            emit("43 8d 0c 40 03 4c 24 30 83 c1 "..string.format("%02x",phase).." 41 8b 4c 8a 28 83 f9 0c")
            relative("0f 87","lineup_finish")
            emit("41 89 4b "..string.format("%02x",12+phase*8).." 03 ca 0f b6 4c 08 5e 83 f9 63")
            relative("0f 87","lineup_finish")
            emit("41 89 4b "..string.format("%02x",16+phase*8).." 01 4c 24 38")
            if phase>0 then mark("lineup_phase_"..phase.."_end") end
        end
        emit("49 83 c3 28 41 ff c0 41 83 f8 0b");relative("0f 82","lineup_loop")
        emit("8b 44 24 38 33 d2");relative("8b 0d","lineup_phases");emit("6b c9 0b f7 f1")
        relative("3b 05","native_average");relative("0f 85","lineup_finish")
        relative("89 05","lineup_average")
        relative("c7 05","lineup_valid","01 00 00 00")
        mark("lineup_finish");relative("f0 ff 05","lineup_sequence");relative("e9","observed_restore")
        mark("average_invalid");relative("c7 05","average_observed","00 00 00 00")
        mark("observed_restore");restore();relative("ff 25","consume_resume")
        -- The native local-match roster rebuild writes all39 affinity cells
        -- again at substitutions. Renew only our per-player role lease after
        -- that exact completed load. This does not paint cells or undo ordinary
        -- changes made between native rebuilds. Its mutable roster can differ
        -- from A489D0's read roster until the native transaction is published.
        mark("reload_entry");save()
        relative("83 3d","enabled","01");relative("0f 85","reload_restore")
        emit("40 84 ed");relative("0f 85","reload_restore") -- stock calculator disabled/local99 path
        emit("48 8b 84 24 68 02 00 00");relative("48 3b 05","reload_caller");relative("0f 85","reload_restore")
        emit("83 bc 24 98 02 00 00 "..(side==0 and "00" or "01"));relative("0f 85","reload_restore")
        emit("8b 84 24 a0 02 00 00 83 f8 27");relative("0f 87","reload_restore")
        emit("48 69 d0 28 01 00 00 4c 89 f9 48 29 d1 48 81 e9 d8 00 00 00")
        emit("83 39 "..(side==0 and "00" or "01"));relative("0f 85","reload_restore")
        relative("48 8b 05","db_global");emit("48 8b 00 48 85 c0");relative("0f 84","reload_restore")
        emit("48 8b 40 50 48 85 c0");relative("0f 84","reload_restore")
        emit("8b 88 98 5a 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9");code=code..memory.pack("u32",request.home_id);relative("0f 85","reload_restore")
        emit("8b 88 28 61 03 00 c1 e9 0e 81 e1 ff ff 01 00 81 f9");code=code..memory.pack("u32",request.away_id);relative("0f 85","reload_restore")
        emit("41 8b 47 04");relative("4c 8d 1d","rows");emit("b9 17 00 00 00")
        mark("reload_lookup");emit("41 3b 03");relative("0f 84","reload_found")
        emit("49 83 c3 60 ff c9");relative("0f 85","reload_lookup");relative("e9","reload_restore")
        mark("reload_found")
        relative("f0 ff 05","lineup_sequence")
        for _,offset in ipairs({8,12,40,80}) do emit("41 c7 43 "..string.format("%02x",offset).." 00 00 00 00") end
        for _,offset in ipairs({16,20,24}) do emit("41 c7 43 "..string.format("%02x",offset).." ff ff ff ff") end
        emit("f0 41 ff 43 54")
        relative("c7 05","lineup_valid","00 00 00 00")
        relative("c7 05","average_observed","00 00 00 00")
        relative("f0 ff 05","lineup_sequence")
        mark("reload_restore");restore();emit(reload_hex);relative("ff 25","reload_resume")
        mark("code_end");while #code%8~=0 do emit("90") end
        field("resume","u64",base+site+#bytes(original_hex))
        field("consume_resume","u64",base+consume_site+#bytes(consume_hex))
        field("reload_resume","u64",base+reload_site+#bytes(reload_hex))
        field("reload_caller","u64",base+0x1fc3c43)
        field("consume_affinity","u64",base+0xa620e0)
        field("get_inspire","u64",base+0x8c75c0);field("set_affinity","u64",base+0x8c76f0)
        field("get_team_average","u64",base+0xa61bb0)
        field("runtime_global","u64",base+0x36f3dc8);field("db_global","u64",base+0x3705e10)
        field("enabled","u32",0);field("native_average","u32",0xffffffff)
        field("average_observed","u32",0);field("average_calls","u32",0)
        mark("rows")
        for index,id in ipairs(request.team_player_ids) do
            if id==request.player_id then labels.controlled_row=#code end
            field("row_"..index,"u32",id)
            code=code..memory.pack("u32",id==request.player_id and request.tactical_affinity or request.team_affinity)
            for offset=8,92,4 do code=code..memory.pack("u32",(offset==16 or offset==20 or offset==24) and 0xffffffff or 0) end
        end
        field("lineup_sequence","u32",0);field("lineup_valid","u32",0)
        field("lineup_phases","u32",0);field("lineup_tactic","u32",0xffffffff)
        field("lineup_average","u32",0xffffffff);field("lineup_reserved","u32",0)
        mark("lineup_rows");code=code..string.rep("\255",11*40)
        for _,fixup in ipairs(fixups) do
            local delta=assert(labels[fixup.label])-fixup.finish
            code=code:sub(1,fixup.at)..memory.pack("i32",delta)..code:sub(fixup.at+5)
        end
        return code,labels
    end

    local function make_stub(base, request)
        if request.team_player_ids then return make_team_stub(base,request) end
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
            mark(label); code = code .. memory.pack(format, data)
        end
        local function save()
            emit("9c 50 51 52 41 50 41 51 41 52 41 53 48 81 ec 80 00 00 00")
            emit("0f 11 44 24 20 0f 11 4c 24 30 0f 11 54 24 40 0f 11 5c 24 50 0f 11 64 24 60 0f 11 6c 24 70")
        end
        local function restore()
            emit("0f 10 44 24 20 0f 10 4c 24 30 0f 10 54 24 40 0f 10 5c 24 50 0f 10 64 24 60 0f 10 6c 24 70")
            emit("48 81 c4 80 00 00 00 41 5b 41 5a 41 59 41 58 5a 59 58 9d")
        end
        local function gate(finish)
            relative("83 3d", "enabled", "01"); relative("0f 85", finish)
            emit("41 81 7f 04"); code = code .. memory.pack("u32", request.player_id)
            relative("0f 85", finish)
            emit("41 83 fc " .. (request.player_side == "home" and "00" or "01")); relative("0f 85", finish)
            emit("83 7f 18 15"); relative("0f 87", finish)
        end
        -- The early path only makes the first native lookup unavoidable. The
        -- actual formation role is resolved later (including native role swaps).
        save(); gate("early_restore")
        relative("f0 ff 05", "calls")
        relative("83 3d", "apply_state", "00"); relative("0f 85", "early_restore")
        emit("c7 87 8c c7 00 00 ff ff ff ff")
        mark("early_restore"); restore(); emit(original_hex); relative("ff 25", "resume")

        mark("consume_entry"); save(); gate("consume_restore")
        -- Original rsp+0x24 contains the exact role the stock getter will use.
        -- 0xc0 bytes were pushed/reserved above. No career-position assumption.
        emit("8b 84 24 e4 00 00 00 83 f8 0c"); relative("0f 87", "consume_restore")
        relative("83 3d", "apply_state", "00"); relative("0f 85", "consume_restore")
        relative("89 05", "applied_position")
        for index = 0, 2 do
            emit("49 8b cf ba"); code = code .. memory.pack("u32", index)
            relative("ff 15", "get_inspire")
            emit("83 f8 02"); relative("0f 87", "consume_restore")
            relative("89 05", "inspire_" .. index)
        end
        for tactic = 0, 2 do
            relative("8b 05", "applied_position")
            emit("41 0f b6 84 07"); code = code .. memory.pack("u32", 0x5e + tactic * 13)
            emit("83 f8 63"); relative("0f 87", "consume_restore")
            relative("89 05", "before_" .. tactic)
        end
        emit("33 c0 ba 01 00 00 00")
        relative("f0 0f b1 15", "apply_state"); relative("0f 85", "consume_restore")
        for tactic = 0, 2 do
            emit("49 8b cf ba"); code = code .. memory.pack("u32", request.tactical_affinity)
            emit("41 b8"); code = code .. memory.pack("u32", tactic)
            relative("44 8b 0d", "applied_position")
            relative("ff 15", "set_affinity")
            relative("8b 05", "applied_position")
            emit("41 0f b6 84 07"); code = code .. memory.pack("u32", 0x5e + tactic * 13)
            relative("89 05", "after_" .. tactic)
            emit("3d"); code = code .. memory.pack("u32", request.tactical_affinity)
            relative("0f 85", "verify_failed")
        end
        relative("c7 05", "apply_state", "02 00 00 00"); relative("e9", "consume_restore")
        mark("verify_failed"); relative("c7 05", "apply_state", "03 00 00 00")
        mark("consume_restore"); restore()
        -- Replay stock instructions and observe its actual AL return value.
        emit("4d 8b c7 89 87 90 c7 00 00"); relative("ff 15", "consume_affinity")
        emit("9c 50 51"); gate("observed_restore")
        emit("0f b6 c8"); relative("89 0d", "consumed_affinity")
        emit("8b 44 24 3c"); relative("89 05", "actual_position")
        relative("f0 ff 05", "consumed_count")
        mark("observed_restore"); emit("59 58 9d"); relative("ff 25", "consume_resume")
        mark("code_end")
        while #code % 8 ~= 0 do emit("90") end
        field("resume", "u64", base + site + #bytes(original_hex))
        field("consume_resume", "u64", base + consume_site + #bytes(consume_hex))
        field("consume_affinity", "u64", base + 0xa620e0)
        field("get_inspire", "u64", base + 0x8c75c0)
        field("set_affinity", "u64", base + 0x8c76f0)
        field("enabled", "u32", 0)
        field("apply_state", "u32", 0)
        field("calls", "u32", 0)
        for _, prefix in ipairs({"inspire_", "before_", "after_"}) do
            for index = 0, 2 do field(prefix .. index, "u32", 0) end
        end
        field("applied_position", "u32", 0xffffffff)
        field("actual_position", "u32", 0xffffffff)
        field("consumed_affinity", "u32", 0xffffffff)
        field("consumed_count", "u32", 0)
        for _, fixup in ipairs(fixups) do
            local offset = assert(labels[fixup.label]) - fixup.finish
            code = code:sub(1, fixup.at) .. memory.pack("i32", offset) .. code:sub(fixup.at + 5)
        end
        return code, labels
    end

    function mental.arm(request)
        if installed then return false, "Mental integration was already installed this session." end
        if type(request) ~= "table" or not integer(request.player_id, 1, 0x3ffff)
            or (request.player_side ~= "home" and request.player_side ~= "away")
            or not integer(request.tactical_affinity, 90, 99) or not integer(request.position_index, 0, 12) then
            return false, "The native mental request is invalid."
        end
        if request.team_affinity ~= nil or request.team_player_ids ~= nil then
            if not integer(request.team_affinity,90,99) or type(request.team_player_ids)~="table"
                or #request.team_player_ids~=23 or not integer(request.home_id,1,0x1ffff)
                or not integer(request.away_id,1,0x1ffff) then
                return false,"The native team affinity request is invalid."
            end
            local seen,found={},false
            for _,id in ipairs(request.team_player_ids) do
                if not integer(id,1,0x3ffff) or seen[id] then return false,"The native team roster is invalid." end
                seen[id]=true;if id==request.player_id then found=true end
            end
            if not found then return false,"The controlled player is absent from the native team roster." end
        end
        if type(ffi) ~= "table" or ffi.os ~= "Windows" or not ffi.abi("64bit")
            or not memory or not memory.allocate_codecave or not memory.pack or not memory.unpack or not memory.write then
            return false, "Mental integration needs the Windows Sider LuaJIT extensions."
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
            return false, "Mental integration is unavailable for this Football Life executable."
        end
        local stub, labels = make_stub(state.base, request)
        if #stub>16384 then return false,"The native mental trampoline exceeds its verified bound." end
        local allocation = memory.allocate_codecave(#stub)
        local cave = allocation and pointer(allocation)
        if not cave then return false, "Could not allocate the mental trampoline." end
        memory.write(cave, stub)
        for offset=0,#stub-1,4096 do
            local part=stub:sub(offset+1,math.min(offset+4096,#stub))
            if read(state,cave+offset,#part)~=part then return false,"Could not verify the mental trampoline." end
        end
        if kernel.FlushInstructionCache(state.process, ffi.cast("const void *", cave), #stub) == 0 then
            return false, "Could not flush the mental trampoline."
        end
        local patches = {
            { address = state.base + site, original = bytes(original_hex), entry = cave },
            { address = state.base + consume_site, original = bytes(consume_hex), entry = cave + labels.consume_entry },
        }
        if request.team_player_ids then
            patches[#patches+1]={address=state.base+reload_site,original=bytes(reload_hex),entry=cave+labels.reload_entry}
        end
        for _, patch in ipairs(patches) do
            if read(state, patch.address, #patch.original) ~= patch.original then return false, "The native mental path changed." end
            patch.replacement = bytes("ff 25 00 00 00 00") .. memory.pack("u64", patch.entry)
                .. string.rep("\x90", #patch.original - 14)
        end
        for _, patch in ipairs(patches) do
            memory.write(patch.address, patch.replacement)
            if read(state, patch.address, #patch.replacement) ~= patch.replacement
                or kernel.FlushInstructionCache(state.process, ffi.cast("const void *", patch.address), #patch.replacement) == 0 then
                for _, rollback in ipairs(patches) do
                    memory.write(rollback.address, rollback.original)
                    kernel.FlushInstructionCache(state.process, ffi.cast("const void *", rollback.address), #rollback.original)
                end
                return false, "Could not install the mental trampolines."
            end
        end
        state.cave, state.labels = cave, labels
        state.request = { tactical_affinity = request.tactical_affinity, position_index = request.position_index,
            team_affinity=request.team_affinity,player_id=request.player_id }
        installed = state
        return true
    end

    function mental.enable()
        if not installed or installed.enabled then return false end
        installed.enabled = true
        memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 1))
        return read(installed, installed.cave + installed.labels.enabled, 4) == memory.pack("u32", 1)
    end
    function mental.status()
        if not installed then return { state = "unavailable" } end
        if installed.labels.rows then
            local initial_stamp=read(installed,installed.cave+installed.labels.lineup_sequence,4)
            local head=read(installed,installed.cave+installed.labels.enabled,16)
            local rows=read(installed,installed.cave+installed.labels.rows,23*96)
            if not head or not rows then return {state="unavailable"} end
            local players,by_id,applied_count,consumed_count,observed_count,total_roles={},{},0,0,0,0
            local controlled
            for index=0,22 do
                local row=rows:sub(index*96+1,index*96+96)
                local function v(offset) return value(row,"u32",offset,4) end
                local role,mask=v(20),v(12)
                local applied_role=integer(role,0,12) and math.floor(mask/2^role)%2==1
                local consumed=v(40)>0 and applied_role and v(24)==v(4)
                if v(32)>0 then applied_count=applied_count+1 end
                if v(28)>0 then observed_count=observed_count+1 end
                if v(28)>0 then consumed_count=consumed_count+1 end
                total_roles=total_roles+v(32)
                players[#players+1]={playerId=v(0),requested=v(4),appliedRoles=v(32),actualRole=role,
                    consumedAffinity=v(24),consumedCount=v(28),generationConsumedCount=v(40),reloadCount=v(84),applicable=consumed}
                by_id[v(0)]={requested=v(4),mask=mask,role=role,consumed=v(24),count=v(40)}
                if v(0)==installed.request.player_id then
                    controlled={applied=mask>0,applyState=v(80),calls=v(36),
                        inspire={dribble=v(68),lowPass=v(72),loftedPass=v(76),observed=mask>0},
                        tacticalAffinity={requested=v(4),positionIndex=installed.request.position_index,
                            appliedPositionIndex=applied_role and role or v(16),lastWrittenPositionIndex=v(16),
                            actualPositionIndex=role,consumedAffinity=v(24),
                            consumedCount=v(28),generationConsumedCount=v(40),reloadCount=v(84),observed=v(40)>0,applicable=consumed,
                            roleMismatch=v(40)>0 and role~=installed.request.position_index,
                            previous={v(44),v(48),v(52)},verified={v(56),v(60),v(64)}}}
                end
            end
            if not controlled then return {state="unavailable"} end
            controlled.state=value(head,"u32",0,4)==0 and "inactive" or "armed"
            controlled.teamSpirit={source="native-derived-affinity",requested=installed.request.team_affinity,
                controlledValue=installed.request.tactical_affinity,rosterSize=23,
                appliedPlayers=applied_count,observedPlayers=observed_count,consumedPlayers=consumed_count,
                appliedRoles=total_roles,averageObserved=value(head,"u32",8,4)==1,
                observedNativeAverage=value(head,"u32",4,4),averageCalls=value(head,"u32",12,4),players=players}
            local lineup=read(installed,installed.cave+installed.labels.lineup_sequence,24+11*40)
            local stamp=read(installed,installed.cave+installed.labels.lineup_sequence,4)
            local current,applied_current,consumed_current={},0,0
            local valid=initial_stamp and lineup and stamp and value(lineup,"u32",0,4)%2==0
                and value(initial_stamp,"u32",0,4)==value(lineup,"u32",0,4)
                and value(lineup,"u32",0,4)==value(stamp,"u32",0,4) and value(lineup,"u32",4,4)==1
            local phases=valid and value(lineup,"u32",8,4) or 0
            valid=valid and (phases==1 or phases==3)
            if valid then
                local seen={}
                for slot=0,10 do
                    local start=24+slot*40
                    local id=value(lineup,"u32",start,4)
                    local own=by_id[id]
                    local roles,values,all_applied,consumed={},{},own~=nil,false
                    if seen[id] or not own then valid=false end
                    seen[id]=true
                    for phase=0,phases-1 do
                        local role=value(lineup,"u32",start+12+phase*8,4)
                        local affinity=value(lineup,"u32",start+16+phase*8,4)
                        roles[#roles+1],values[#values+1]=role,affinity
                        all_applied=all_applied and integer(role,0,12) and math.floor(own.mask/2^role)%2==1 and affinity==own.requested
                        consumed=consumed or (own and own.count>0 and own.role==role and own.consumed==own.requested)
                    end
                    if all_applied then applied_current=applied_current+1 end
                    if all_applied and consumed then consumed_current=consumed_current+1 end
                    current[#current+1]={slot=value(lineup,"u32",start+8,4),playerId=id,
                        rosterIndex=value(lineup,"u32",start+4,4),roles=roles,values=values,
                        requested=own and own.requested or nil,applied=all_applied,consumed=all_applied and consumed}
                end
            end
            controlled.teamSpirit.lineupObserved=not not valid
            controlled.teamSpirit.currentAppliedPlayers=valid and applied_current or 0
            controlled.teamSpirit.currentConsumedPlayers=valid and consumed_current or 0
            controlled.teamSpirit.currentLineup=valid and current or {}
            controlled.teamSpirit.phaseCount=valid and phases or 0
            controlled.teamSpirit.activeTactic=valid and value(lineup,"u32",12,4) or nil
            if valid then controlled.teamSpirit.observedNativeAverage=value(lineup,"u32",16,4) end
            return controlled
        end
        local data = read(installed, installed.cave + installed.labels.enabled, 64)
        if not data then return { state = "unavailable" } end
        local applied = value(data, "u32", 4, 4)
        local applied_position, actual_position = value(data, "u32", 48, 4), value(data, "u32", 52, 4)
        local consumed, observed = value(data, "u32", 56, 4), value(data, "u32", 60, 4)
        local applicable = applied == 2 and observed > 0 and actual_position == applied_position
            and integer(actual_position, 0, 12) and consumed == installed.request.tactical_affinity
        return { state = value(data, "u32", 0, 4) == 0 and "inactive" or "armed",
            applied = applied == 2, applyState = applied, calls = value(data, "u32", 8, 4),
            inspire = { dribble = value(data, "u32", 12, 4), lowPass = value(data, "u32", 16, 4), loftedPass = value(data, "u32", 20, 4),
                observed = applied == 2 },
            tacticalAffinity = { requested = installed.request.tactical_affinity, positionIndex = installed.request.position_index,
                appliedPositionIndex = applied_position, actualPositionIndex = actual_position,
                consumedAffinity = consumed, consumedCount = observed, observed = observed > 0,
                applicable = applicable, roleMismatch = observed > 0 and actual_position ~= installed.request.position_index,
                previous = {value(data, "u32", 24, 4), value(data, "u32", 28, 4), value(data, "u32", 32, 4)},
                verified = {value(data, "u32", 36, 4), value(data, "u32", 40, 4), value(data, "u32", 44, 4)} } }
    end
    function mental.disarm()
        if installed then
            installed.enabled = true
            memory.write(installed.cave + installed.labels.enabled, memory.pack("u32", 0))
        end
    end
    return mental
end)()
