-- FL27 static publisher-logo omission for a claimed Wonderkid cold start.
-- The manager takes its ordinary completed-logo state before allocating any
-- TitleLicense UI. Its stock readiness wait and Movie0 path remain unchanged.
-- Coordinator calls arm only after verified EDIT isolation and native startup.
-- No archive, executable file, key input or fabricated event is modified.
local wonderkid_startup_logo_native = (function()
    local api, state = {}, nil
    local observed = { requests = 0, loads = 0, staticRequests = 0, staticLoads = 0 }
    local corporate_prefix = "common\\menu\\general\\titlecorporate_tex\\"
    local site, original_hex = 0xa958c0, "40534883ec204883797000488bd9"
    local data_offset, reservation, ttl = 512, 576, 60000
    local signatures = {
        {0xa95870, "@WK_LOCAL_fa9c3833dc8fe658aaa57c1c02aaa4fdf0dd5fa206e3c0159a37e590c1193e53_HEX@"},
        {0xa958c0, "@WK_LOCAL_0abcdf0026857d9a8ac2565b0625ddf0d10836f5f4e0bd67f72161c334e2dd32_HEX@"},
        {0xa958e6, "@WK_LOCAL_ac86f22da3c1290b03b4364531d6ffe5c55d57066c7f5d9d1ab520bc4b96ab6f_HEX@"},
        {0xa95910, "4883c4205bc3"},
        {0xa9595d, "@WK_LOCAL_fc44e8e5232591f2740f4433f4a8ca7348af6c7130001384ebd3f6eea2137d5a_HEX@"},
        {0xa95760, "@WK_LOCAL_ac87f695ca808cdf6d67fcdd1631d4e856411a7de9ffc46686f0e363b0c48d74_HEX@"},
        {0x42ae449, "@WK_LOCAL_29b2bbad838c4afd92ffc925f40a56642ab9f63c140159bc95498a9e16a94422_HEX@"},
    }
    local function bytes(hex) return (hex:gsub("%x%x", function(x) return string.char(tonumber(x,16)) end)) end
    local function jump(to) return bytes("ff2500000000") .. memory.pack("u64",to) end
    local function integer(n,lo,hi) return type(n)=="number" and n==math.floor(n) and n>=lo and n<=hi end
    local function pointer(p)
        local n=tonumber(ffi.cast("uintptr_t",p))
        return integer(n,0x10000,0x7fffffffffff) and n or nil
    end
    local function valid(request,prefix)
        return type(request)=="table" and request.native_build=="fl27-27.0.0.0"
            and type(request.id)=="string" and #request.id==32 and request.id:match("^[0-9a-f]+$")~=nil
            and integer(request.home_id,1,0x3ffff) and integer(request.away_id,1,0x3ffff)
            and request.home_id~=request.away_id
            and type(prefix)=="string" and prefix:match("^Z[A-Z][A-Z][A-Z]$")~=nil
    end
    local function read(at,n)
        if not state or not integer(at,0x10000,0x7fffffffffff-n) or not integer(n,1,1024) then return nil end
        state.count[0]=0
        if state.kernel.ReadProcessMemory(state.process,ffi.cast("const void *",at),state.buffer,n,state.count)==0
            or tonumber(state.count[0])~=n then return nil end
        return ffi.string(state.buffer,n)
    end
    local function flush(at,n) return state.kernel.FlushInstructionCache(state.process,ffi.cast("const void *",at),n)~=0 end
    local function value(raw,kind,offset,size) return tonumber(memory.unpack(kind,raw:sub(offset+1,offset+size))) end
    local function build(base,data,tick)
        -- Reproduce the complete displaced prologue and CMP. The stock resume
        -- address starts with JNE; PUSHF/POPF keeps its original flags intact.
        local code,labels,fixups=bytes(original_hex),{},{ }
        local function emit(s) code=code..s end
        local function label(name) labels[name]=#code end
        local function branch(op,name)
            emit(bytes(op));fixups[#fixups+1]={offset=#code,name=name};emit(memory.pack("u32",0))
        end
        local restore=bytes("415b415a415941585a59589d")
        emit(bytes("9c505152415041514152415349bb")..memory.pack("u64",data))
        emit(bytes("41833b01"));branch("0f85","stock")
        emit(bytes("48b8"));labels.globalSlot=#code;emit(memory.pack("u64",base+0x36f5150))
        emit(bytes("483918"));branch("0f85","stock")
        emit(bytes("48b8")..memory.pack("u64",base+0x2656658)..bytes("483903"));branch("0f85","stock")
        emit(bytes("48837b7000"));branch("0f85","stock")
        emit(bytes("48837b7800"));branch("0f85","stock")
        emit(bytes("80bb8400000000"));branch("0f85","stock")
        -- Eight pushes and the replayed stock frame preserve Win64 alignment;
        -- only GetTickCount64 is called. No allocating C++ call runs in the cave.
        emit(bytes("4883ec2048b8"));labels.clock=#code
        emit(memory.pack("u64",tick)..bytes("ffd04883c42049bb")..memory.pack("u64",data))
        emit(bytes("493b4318"));branch("0f87","expired")
        emit(bytes("4989c1b80100000031d2f0410fb113"));branch("0f85","stock")
        -- Ordinary event1081012 clears70 (already guarded zero), then sets84.
        -- Leave manager-owned update A95760/ready wait/Movie factory untouched.
        emit(bytes("c6838400000001f041ff43044d894b2049895b28")..restore)
        labels.skipJump=#code;emit(jump(base+0xa95910))
        label("expired")
        emit(bytes("b80100000031d2f0410fb113"));branch("0f85","stock")
        emit(bytes("f041ff430c"))
        label("stock");emit(restore)
        labels.stockJump=#code;emit(jump(base+0xa958ce))
        for _,fix in ipairs(fixups) do
            code=code:sub(1,fix.offset)..memory.pack("u32",(labels[fix.name]-fix.offset-4)%0x100000000)..code:sub(fix.offset+5)
        end
        labels.codeEnd=#code
        assert(#code<=data_offset,"static logo cave overflow")
        return code..string.rep("\x90",data_offset-#code),labels
    end
    local function restore()
        if not state or not state.data then return true end
        memory.write(state.data,memory.pack("u32",0))
        if read(state.data,4)~=memory.pack("u32",0) then return false end
        if not state.address or not state.patch then return true end
        local present=read(state.address,#state.patch)
        if present==state.patch then
            memory.write(state.address,state.original)
            state.restored=read(state.address,#state.original)==state.original and flush(state.address,#state.original)
        else state.restored=present==state.original end -- never overwrite another module
        return state.restored
    end
    function api.arm(request,prefix)
        if state then return false,"already attempted" end
        if not valid(request,prefix) then return false,"request" end
        if not ffi or ffi.os~="Windows" or not ffi.abi("64bit") or not memory or not memory.allocate_codecave
            or not memory.pack or not memory.unpack or not memory.write then return false,"runtime" end
        ffi.cdef[[
            void *GetModuleHandleW(const wchar_t *name);
            unsigned long GetModuleFileNameA(void *module,char *name,unsigned long size);
            void *GetCurrentProcess(void);
            unsigned long long GetTickCount64(void);
            int ReadProcessMemory(void *process,const void *address,void *out,size_t size,size_t *read);
            int FlushInstructionCache(void *process,const void *address,size_t size);
        ]]
        local kernel=ffi.load("kernel32")
        local module,path=kernel.GetModuleHandleW(nil),ffi.new("char[1024]")
        local length=tonumber(kernel.GetModuleFileNameA(module,path,1024))
        if length<1 or length>=1024 then return false,"filename" end
        state={kernel=kernel,process=kernel.GetCurrentProcess(),base=pointer(module),requestId=request.id,
            buffer=ffi.new("uint8_t[1024]"),count=ffi.new("size_t[1]"),restored=false}
        if not state.base then return false,"module" end
        local profile=wonderkid_game_profile.identify(ffi.string(path,length),function(rva,n)return read(state.base+rva,n)end)
        if not profile or profile.id~="fl27" or profile.native_build~="fl27-27.0.0.0"
            or profile.checksum~=0x1b5af980 then return false,"profile" end
        for _,sig in ipairs(signatures) do
            local expected=bytes(sig[2]);if read(state.base+sig[1],#expected)~=expected then return false,"code signature "..string.format("%x",sig[1]) end
        end
        if read(state.base+0x2656678,8)~=memory.pack("u64",state.base+0x14a0130)
            or read(state.base+0x2656670,8)~=memory.pack("u64",state.base+0xa95710)
            or read(state.base+0x36f5150,8)~=memory.pack("u64",0) then return false,"manager already exists or class mismatch" end
        local allocation=memory.allocate_codecave(reservation)
        local cave,tick=allocation and pointer(allocation),pointer(kernel.GetTickCount64)
        if not cave or not tick then return false,"allocation" end
        state.data=cave+data_offset;state.start=tonumber(kernel.GetTickCount64())
        local body=build(state.base,state.data,tick)..string.rep("\0",16)
            ..memory.pack("u64",state.start)..memory.pack("u64",state.start+ttl)..string.rep("\0",32)
        memory.write(cave,body)
        if read(cave,#body)~=body or not flush(cave,#body) then return false,"cave readback" end
        state.address=state.base+site;state.original=bytes(original_hex);state.patch=jump(cave)
        if read(state.address,#state.original)~=state.original then return false,"site changed" end
        memory.write(state.address,state.patch)
        if read(state.address,#state.patch)~=state.patch or not flush(state.address,#state.patch) then restore();return false,"patch readback" end
        memory.write(state.data,memory.pack("u32",1))
        if read(state.data,4)~=memory.pack("u32",1) then restore();return false,"arm readback" end
        return true
    end
    function api.observe_asset(filename, loaded)
        if not state or not state.data or type(filename) ~= "string" or type(loaded) ~= "boolean" then return end
        local name = filename:gsub("/", "\\"):lower()
        local key = loaded and "loads" or "requests"
        observed[key] = math.min(observed[key] + 1, 0x7fffffff)
        if name == "common\\menu\\general\\titlecorporate.bin"
            or name:sub(1, #corporate_prefix) == corporate_prefix then
            key = loaded and "staticLoads" or "staticRequests"
            observed[key] = math.min(observed[key] + 1, 0x7fffffff)
        end
    end
    function api.status()
        if not state or not state.data then return {armed=false,factorySkips=0,restored=false} end
        local raw=read(state.data,64)
        if not raw then return {armed=false,factorySkips=0,unavailable=true} end
        local count=value(raw,"u32",4,4)
        if count>0 or tonumber(state.kernel.GetTickCount64())>value(raw,"u64",24,8) then restore() end
        local finalized=count==1 and read(state.base+0x36f5150,8)==memory.pack("u64",0)
        if finalized and not state.finalizedTick then state.finalizedTick=tonumber(state.kernel.GetTickCount64()) end
        return {armed=read(state.data,4)==memory.pack("u32",1),factorySkips=count,expired=value(raw,"u32",12,4),
            startTickMs=value(raw,"u64",16,8),skipTickMs=value(raw,"u64",32,8),requestId=state.requestId,
            manager=value(raw,"u64",40,8),managerFinalized=finalized,finalizedTickMs=state.finalizedTick or 0,restored=state.restored==true,
            nativeBuild="fl27-27.0.0.0", assetRequestsObserved=observed.requests, assetLoadsObserved=observed.loads,
            staticAssetRequests=observed.staticRequests, staticAssetLoads=observed.staticLoads}
    end
    api.disarm=restore
    return api
end)()
