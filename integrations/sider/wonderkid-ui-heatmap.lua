-- Request-owned, optional web heatmap inside the existing player-records pitch.
-- Uses Sider's existing render-thread/backbuffer ownership. UpdateSubresource
-- changes only an opaque bounded pixel rectangle, not shaders/context state,
-- executable code, camera, native statistics, controller input or window state.
-- API constraints: https://learn.microsoft.com/windows/win32/api/d3d11/nf-d3d11-id3d11devicecontext-updatesubresource
local wonderkid_ui_heatmap = (function()
    local api,state,method_types={},{},{}
    local protect=type(pcall)=='function' and pcall or function(operation,...) return true,operation(...) end
    local signatures={
        {0x144d2,'488b8424d8000000488b00488905cc381900488b8424c8000000488905ad381900488b15a6381900488d0d3f961400e82aa10200488b05a3381900488b004c8d0589381900488d1512bb1400488b0d8b381900ff5038'},
        {0x145ac,'488b05ed3719004889053e381900488b05ef37190048890540381900488b0529381900488b00488d1527381900488b0d18381900ff9040010000'},
        {0x147c0,'44894424188954241048894c24084881ec48010000488b05ac0419004833c44889842430010000'},
    }
    local function integer(n,lo,hi) return type(n)=='number' and n==math.floor(n) and n>=lo and n<=hi end
    local function addr(p)
        local value=tonumber(ffi.cast('uintptr_t',p))
        return integer(value,0x10000,0x7fffffffffff) and value or nil
    end
    local function read(at,count)
        local s=state
        if not s.k or not integer(at,0x10000,0x7fffffffffff-count) or not integer(count,1,512) then return nil end
        s.got[0]=0
        if s.k.ReadProcessMemory(s.process,ffi.cast('const void *',at),s.buffer,count,s.got)==0
            or tonumber(s.got[0])~=count then return nil end
        return ffi.string(s.buffer,count)
    end
    local function number(at,ctype,count)
        local bytes=read(at,count);if not bytes then return nil end
        ffi.copy(state.buffer,bytes,count);return tonumber(ffi.cast(ctype..' *',state.buffer)[0])
    end
    local function ptr(at) return number(at,'uintptr_t',8) end
    local function method(object,index,signature)
        local address=addr(object);local vt=address and ptr(address);local fn=vt and ptr(vt+index*8)
        if not fn or not read(fn,1) then return nil end
        local ctype=method_types[signature]
        if not ctype then ctype=ffi.typeof(signature);method_types[signature]=ctype end
        return ffi.cast(ctype,fn)
    end
    local function release(object)
        if object~=nil and object~=ffi.NULL then
            local call=method(object,2,'unsigned long (__stdcall *)(void *)')
            if call then call(object) end
        end
    end
    function api.stop(reason)
        local s=state
        if not s.enabled or s.stopped then return end
        release(s.context);release(s.device)
        s.context,s.device,s.pitchCache,s.pendingPitch,s.paper=nil,nil,nil,nil,nil
        s.stopped,s.visible,s.reason=true,false,reason
        if type(log)=='function' then log('Wonderkid web heatmap stopped: '..tostring(reason or 'session ended')) end
    end
    local function matches(request)
        local e=state.expected
        return e and type(request)=='table' and request.id==e.id and request.native_build==e.native_build
            and request.home_id==e.home_id and request.away_id==e.away_id and request.player_id==e.player_id
    end
    local function trace(stage)
        local s=state
        s.stage=stage;s.traceStages=s.traceStages or {}
        if not s.traceStages[stage] then
            s.traceStages[stage]=true
            if type(log)=='function' then log('Wonderkid web heatmap stage: '..stage) end
        end
    end
    -- Coordinates are measured from the page edges on a 1920 x 1080 canvas.
    -- Keep the previous print for local recipes that still request that version.
    local previous_print = [[
L dce0dc -5000,-100 463,-100 112,1180 -5000,1180
L c8cfca -5000,-100 168,-100 -170,1180 -5000,1180
L b2bbb6 -26,430 54,430 99,595 144,480 189,595 234,430 314,430 234,710 164,710 144,645 124,710 54,710
R e3e6e2 -53,-100 5000,-100 5000,1180 -418,1180
R cbd1cc 75,-100 5000,-100 5000,1180 -288,1180
R 883746 0,386 45,386 -47,709 -92,709
R be1821 -94,709 -48,709 -62,757 -108,757
]]
    -- The open touchline and corner arc sit in the left margin. The short red
    -- strip across the page follows the same diagonal as the match typography.
    -- The native menu texture also reads these polygons.
    local matchday_print = [[
L dce0dc -5000,-100 404,-100 120,1180 -5000,1180
L c8cfca -5000,-100 130,-100 -154,1180 -5000,1180
L eef0ed 47,515 51,515 51,776 254,776 253,780 47,780
L eef0ed 49,704 68,706 86,713 102,725 114,741 121,759 123,778 119,778 117,760 110,743 99,728 84,717 67,710 49,708
R e3e6e2 -55,-100 5000,-100 5000,1180 -339,1180
R cbd1cc 80,-100 5000,-100 5000,1180 -204,1180
R f4f5f3 -1,360 2,360 -83,742 -86,742
R 883746 -17,494 3,494 -40,686 -60,686
R be1821 -61,692 -41,692 -49,729 -69,729
]]
    local prints={['matchday-print-v4']=previous_print,['matchday-print-v5']=matchday_print}
    local function print_rows(art,height,width,scale,ox,oy,bgra)
        local rows={}
        for y=0,height-1 do rows[y]={} end
        for side,hex,points in art:gmatch('([LR]) (%x+) ([^\n]+)') do
            local red,green,blue=hex:match('(%x%x)(%x%x)(%x%x)')
            red,green,blue=tonumber(red,16),tonumber(green,16),tonumber(blue,16)
            local color=0xff000000+green*256+(bgra and red*65536+blue or blue*65536+red)
            local origin=side=='L' and ox*0.48 or width-ox*0.48
            local vertices={};local top,bottom=height,0
            for x,y in points:gmatch('(-?%d+),(-?%d+)') do
                local py=oy+tonumber(y)*scale
                vertices[#vertices+1]={origin+tonumber(x)*scale,py}
                top,bottom=math.min(top,py),math.max(bottom,py)
            end
            for y=math.max(0,math.ceil(top-0.5)),math.min(height-1,math.ceil(bottom-0.5)-1) do
                local scan=y+0.5;local intersections={}
                local a=vertices[#vertices]
                for _,b in ipairs(vertices) do
                    if (a[2]<=scan and scan<b[2]) or (b[2]<=scan and scan<a[2]) then
                        intersections[#intersections+1]=a[1]+(scan-a[2])*(b[1]-a[1])/(b[2]-a[2])
                    end
                    a=b
                end
                table.sort(intersections)
                for j=1,#intersections,2 do
                    rows[y][#rows[y]+1]={math.ceil(intersections[j]-0.5),math.ceil(intersections[j+1]-0.5),color}
                end
            end
        end
        return rows
    end
    local function paper_regions(width,height,scale,ox,oy,count,format,records_paper,studio)
        -- Native card bounds, checked against AFP and full-resolution captures.
        -- The outermost fractional pixels contain transparent atlas gutters,
        -- not glyphs. Replace those with paper instead of preserving stadium
        -- fringes. Internal header/body edges overlap to avoid a white hairline.
        -- The existing native footer size plate is enabled in this theme; its
        -- buttons and their native icons still render above the unchanged plate.
        local protected={{105,47,663.008,176+42*count},
            {681,47.1,1815.524,134.1,false,true},
            {681,134.1,1245.063,932.147,true,false},
            {1251,134.1,1815.063,932.147,true,false},
            {105,980,1814.9609375,1030}}
        local left,top=math.ceil(ox),math.ceil(oy)
        local right,bottom=math.floor(ox+1920*scale),math.floor(oy+1080*scale)
        if records_paper then
            -- UI coordinates stay in the game's safe area. The page background
            -- also covers the side gutters on an ultrawide backbuffer.
            left,top,right,bottom=0,0,width,height
        end
        local cuts={top,bottom}
        for _,rect in ipairs(protected) do
            rect[1]=math.max(left,math.ceil(ox+rect[1]*scale))
            rect[2]=math.max(top,(rect[5] and math.floor or math.ceil)(oy+rect[2]*scale))
            rect[3]=math.min(right,math.floor(ox+rect[3]*scale))
            rect[4]=math.min(bottom,(rect[6] and math.ceil or math.floor)(oy+rect[4]*scale))
            cuts[#cuts+1]=rect[2];cuts[#cuts+1]=rect[4]
        end
        table.sort(cuts)
        local output={}
        local art=prints[studio]
        local print=art and print_rows(art,height,width,scale,ox,oy,format==87 or format==91)
        local function append(x1,y1,x2,y2)
            if x2<=x1 or y2<=y1 then return end
            local w,h=x2-x1,y2-y1
            local pixels=ffi.new('uint32_t[?]',w*h)
            local color=(format==87 or format==91) and 0xfff4f5f3 or 0xfff3f5f4
            for index=0,w*h-1 do pixels[index]=color end
            if studio then
                local bgra=format==87 or format==91
                local function span(y,a,b,color)
                    local first=math.max(x1,math.floor(a))
                    local last=math.min(x2,math.ceil(b))
                    local row=(y-y1)*w-x1
                    for x=first,last-1 do pixels[row+x]=color end
                end
                if print then
                    for y=y1,y2-1 do
                        for _,band in ipairs(print[y]) do span(y,band[1],band[2],band[3]) end
                    end
                else
                    for y=y1,y2-1 do
                        local v=(y-oy)/scale
                        local cut=(1080-v)*0.3*scale
                        span(y,0,cut,bgra and 0xffe9ecea or 0xffeaece9)
                        span(y,cut+13*scale,cut+16*scale,bgra and 0xffdbe0dd or 0xffdde0db)
                        span(y,width-324*scale+cut,width,bgra and 0xffeceeec or 0xffeceeec)
                        span(y,width-340*scale+cut,width-337*scale+cut,bgra and 0xffdee2df or 0xffdfe2de)
                        local mark=v>=1014 and v<1020 and 17*scale or v>=60 and v<66 and width-51*scale
                        if mark then
                            local inset=(4-(v-(v>=1014 and 1014 or 60))*0.8)*scale
                            span(y,mark+inset,mark+inset+30*scale,bgra and 0xff993b42 or 0xff423b99)
                        end
                    end
                end
            end
            local box=ffi.new('WonderkidUIHeatmapBox[1]',{{x1,y1,0,x2,y2,1}})
            output[#output+1]={pixels=pixels,box=box,pitch=w*4}
        end
        for i=1,#cuts-1 do
            local y1,y2=cuts[i],cuts[i+1]
            if y2>y1 then
                local spans={}
                for _,rect in ipairs(protected) do
                    if rect[2]<y2 and rect[4]>y1 then spans[#spans+1]={rect[1],rect[3]} end
                end
                table.sort(spans,function(a,b)return a[1]<b[1] end)
                local x=left
                for _,span in ipairs(spans) do append(x,y1,span[1],y2);x=math.max(x,span[2]) end
                append(x,y1,right,y2)
            end
        end
        if records_paper then
            -- Extend the roster card to the same baseline as the statistics
            -- columns. The number of real rows can change after a substitution.
            local y=math.ceil(oy+(176+42*count)*scale)
            local x=math.ceil(ox+105*scale)
            local r,b=math.floor(ox+663*scale),math.floor(oy+932*scale)
            if y<b and x<r then
                append(x,y,r,b)
                local tile=output[#output]
                local color=(format==87 or format==91) and 0xffe6e9e8 or 0xffe8e9e6
                for i=0,(r-x)*(b-y)-1 do tile.pixels[i]=color end
            end
        end
        return output
    end
    function api.init(ctx,request,root,theme,native,tracker)
        if state.enabled or type(ffi)~='table' or not ffi.abi('64bit') or type(request)~='table'
            or request.native_build~='fl27-27.0.0.0' or type(request.id)~='string' or #request.id~=32
            or not request.id:match('^[a-f0-9]+$') or type(root)~='string' or not root:match('^[a-zA-Z]:\\')
            or root:find('..',1,true) or root:sub(-34)~='\\'..request.id..'\\'
            or type(theme)~='table' or theme.active~=true or type(theme.manifestSha256)~='string'
            or #theme.manifestSha256~=64 or not theme.manifestSha256:match('^[a-f0-9]+$')
            or not native or type(native.observe_player_records)~='function'
            or not tracker or type(tracker.heatmap)~='function' or not wonderkid_web_heatmap_field then return false end
        local file=io.open(root..'wonderkid-web-heatmap.ini','rb');if not file then return false end
        local marker=file:read(257);file:close()
        local prefix='wonderkid-web-heatmap-v1|'..theme.manifestSha256
        local style=marker:match('^wonderkid%-web%-heatmap%-v1|%x+|([%w-]+)\n$')
        local studio=style and marker==prefix..'|'..style..'\n' and (prints[style] and style or style=='records-studio-v3')
        local records_paper=studio or marker==prefix..'|records-paper-v2\n'
        if not records_paper and marker~=prefix..'\n' then return false end
        ffi.cdef[[
            typedef struct { uint32_t Width,Height,MipLevels,ArraySize,Format,SampleCount,SampleQuality;
                uint32_t Usage,BindFlags,CPUAccessFlags,MiscFlags; } WonderkidUIHeatmapDesc;
            typedef struct { uint32_t left,top,front,right,bottom,back; } WonderkidUIHeatmapBox;
            typedef struct { uint32_t Data1;uint16_t Data2,Data3;uint8_t Data4[8]; } WonderkidUIHeatmapGuid;
            void *GetModuleHandleA(const char *);void *GetCurrentProcess(void);
            int ReadProcessMemory(void *,const void *,void *,size_t,size_t *);
            unsigned long GetCurrentThreadId(void);unsigned long long GetTickCount64(void);
        ]]
        local k=ffi.load('kernel32')
        state={enabled=true,recordsPaper=records_paper,studioPaper=studio,k=k,process=k.GetCurrentProcess(),native=native,tracker=tracker,
            expected={id=request.id,native_build=request.native_build,home_id=request.home_id,
                away_id=request.away_id,player_id=request.player_id},manifestSha256=theme.manifestSha256,
            sider=addr(k.GetModuleHandleA('sider.dll')),buffer=ffi.new('uint8_t[512]'),got=ffi.new('size_t[1]'),
            out=ffi.new('void *[1]'),desc=ffi.new('WonderkidUIHeatmapDesc[1]'),box=ffi.new('WonderkidUIHeatmapBox[1]'),
            iid=ffi.new('WonderkidUIHeatmapGuid',{0x6f15aaf2,0xd208,0x4e89,{0x9a,0xb4,0x48,0x95,0x35,0xd3,0x4f,0x9c}}),
            frames=0,renders=0,visible=false,source='live-position',renderer='web-density-v1'}
        local s=state;local pe=s.sider and number(s.sider+0x3c,'uint32_t',4)
        if not pe or read(s.sider,2)~='MZ' or read(s.sider+pe,4)~='PE\0\0'
            or number(s.sider+pe+4,'uint16_t',2)~=0x8664 or number(s.sider+pe+8,'uint32_t',4)~=0x678df856
            or number(s.sider+pe+0x50,'uint32_t',4)~=0x1c3000 then api.stop('Unsupported Sider build');return false end
        for _,guard in ipairs(signatures) do
            local expected=guard[2]:gsub('..',function(pair)return string.char(tonumber(pair,16))end)
            if read(s.sider+guard[1],#expected)~=expected then api.stop('Sider render signature changed');return false end
        end
        if type(log)=='function' then log('Wonderkid web heatmap armed: '..request.id) end
        return true
    end
    -- Keep completed CPU rasters only within this request. At 440x672 the
    -- budget covers both starting lineups. Larger screens evict older entries.
    local pitch_budget=32*1024*1024
    local function same_map(entry,key,map)
        if not entry or entry.key~=key or #entry.bins~=#map.bins then return false end
        for i=1,#entry.bins do if entry.bins[i]~=map.bins[i] then return false end end
        return true
    end
    local function selected_pitch(s,selected,map,width,height,format)
        local player=selected.side..':'..selected.playerId
        local key=table.concat({player,map.sampleCount,width,height,format},':')
        s.pitchCache=s.pitchCache or {}
        s.pitchBytes=s.pitchBytes or 0
        s.pitchTick=(s.pitchTick or 0)+1
        local cached=s.pitchCache[player]
        if same_map(cached,key,map) then
            s.pendingPitch=nil
            cached.used=s.pitchTick
            return cached
        end
        if cached then
            s.pitchCache[player]=nil
            s.pitchBytes=s.pitchBytes-cached.size
        end
        local started=os.clock()
        local job=s.pendingPitch
        if not same_map(job,key,map) then
            local why
            job,why=wonderkid_web_heatmap_field.begin(map,width,height,format,s.recordsPaper)
            if not job then return nil,why end
            job.key,job.bins,job.elapsed,job.slices=key,{},0,0
            for i=1,#map.bins do job.bins[i]=map.bins[i] end
            s.pendingPitch=job
        end
        -- Cooperative slice, not a timer or another thread. The native pitch
        -- remains visible until the selected player's entire raster is ready.
        local pixels,pitch=wonderkid_web_heatmap_field.advance(job,function() return os.clock()-started>=0.004 end)
        job.elapsed,job.slices=job.elapsed+os.clock()-started,job.slices+1
        if not pixels then return nil end
        local entry={pixels=pixels,pitch=pitch,key=key,bins=job.bins,used=s.pitchTick,size=pitch*height,
            ms=math.floor(job.elapsed*1000+0.5),slices=job.slices}
        s.pendingPitch=nil
        while s.pitchBytes+entry.size>pitch_budget do
            local oldest
            for name,item in pairs(s.pitchCache) do
                if not oldest or item.used<s.pitchCache[oldest].used then oldest=name end
            end
            s.pitchBytes=s.pitchBytes-s.pitchCache[oldest].size
            s.pitchCache[oldest]=nil
        end
        s.pitchCache[player]=entry
        s.pitchBytes=s.pitchBytes+entry.size
        s.renders=s.renders+1
        return entry,nil,true
    end
    local function render(ctx,request,launched)
        local s=state
        if not s.enabled or s.stopped then return end
        s.visible,s.backgroundVisible=false,false
        if not matches(request) then api.stop('Request changed');return end
        if not matches(launched) then return end
        local selected,selection_reason=s.native.observe_player_records(request)
        if not selected or not selected.ready then s.pendingPitch=nil;s.reason=selection_reason or 'Player records not ready';return end
        trace('selected-player-ready')
        if selected.canvas.width~=1920 or selected.canvas.height~=1080 or selected.pitch.x~=1368
            or selected.pitch.y~=386.1 or selected.pitch.width~=330 or selected.pitch.height~=504 then
            api.stop('Native pitch geometry changed');return
        end
        if not integer(selected.count,1,17) then api.stop('Native roster geometry changed');return end
        local map=s.tracker.heatmap(selected.playerId,selected.side,true)
        local measured=map and wonderkid_web_heatmap_field.validate(map)
        trace(measured and 'measured-data-ready' or 'native-data-fallback')
        local thread=tonumber(s.k.GetCurrentThreadId())
        if s.thread and s.thread~=thread then api.stop('Render thread changed');return end
        s.thread=thread
        local swap=ptr(s.sider+0x1a7db0)
        if not swap or swap~=ptr(s.sider+0x1a7e08) then return end
        local vt=ptr(swap)
        if not vt or ptr(vt+8*8)~=s.sider+0x147c0 then api.stop('Sider Present ownership changed');return end
        local getbuffer=method(ffi.cast('void *',swap),9,'long (__stdcall *)(void *,unsigned int,const WonderkidUIHeatmapGuid *,void **)')
        if not getbuffer then api.stop('Missing owned backbuffer');return end
        s.out[0]=nil
        if getbuffer(ffi.cast('void *',swap),0,s.iid,s.out)<0 or s.out[0]==nil then return end
        local backbuffer=s.out[0]
        trace('backbuffer-acquired')
        local function work()
            local getdesc=method(backbuffer,10,'void (__stdcall *)(void *,WonderkidUIHeatmapDesc *)')
            if not getdesc then return false,'Missing buffer description' end
            getdesc(backbuffer,s.desc);local d=s.desc[0]
            trace('backbuffer-described')
            if d.Width<640 or d.Width>8192 or d.Height<360 or d.Height>4320 or d.SampleCount~=1
                or d.MipLevels~=1 or d.ArraySize~=1 or d.Usage~=0
                or not (d.Format==28 or d.Format==29 or d.Format==87 or d.Format==91) then return false,'Unsupported render surface' end
            local getdevice=method(backbuffer,3,'void (__stdcall *)(void *,void **)')
            if not getdevice then return false,'Missing render device' end
            s.out[0]=nil;getdevice(backbuffer,s.out)
            local current_device=s.out[0]
            trace('device-acquired')
            if current_device==nil then return false,'Missing render device' end
            if s.device then
                local same=addr(current_device)==addr(s.device)
                release(current_device)
                if not same then return false,'Render device changed' end
            else
                s.device=current_device
            end
            if not s.context then
                local getcontext=method(s.device,40,'void (__stdcall *)(void *,void **)')
                if not getcontext then return false,'Missing immediate context' end
                s.out[0]=nil;getcontext(s.device,s.out);s.context=s.out[0]
                trace('immediate-context-acquired')
                s.update=method(s.context,48,'void (__stdcall *)(void *,void *,unsigned int,const WonderkidUIHeatmapBox *,const void *,unsigned int,unsigned int)')
                if not s.update then return false,'Missing bounded texture upload' end
            end
            local scale=math.min(tonumber(d.Width)/1920,tonumber(d.Height)/1080)
            local ox,oy=(tonumber(d.Width)-1920*scale)/2,(tonumber(d.Height)-1080*scale)/2
            local x=math.floor(ox+selected.pitch.x*scale+0.5);local y=math.floor(oy+selected.pitch.y*scale+0.5)
            local right=math.floor(ox+(selected.pitch.x+330)*scale+0.5)
            local bottom=math.floor(oy+(selected.pitch.y+504)*scale+0.5)
            local width,height=right-x,bottom-y
            if x<0 or y<0 or right>d.Width or bottom>d.Height or width<32 or height<32 then return false,'Pitch outside viewport' end
            local paper_key=table.concat({tonumber(d.Width),tonumber(d.Height),selected.count,tonumber(d.Format)},':')
            if s.paperKey~=paper_key then
                s.paper=paper_regions(tonumber(d.Width),tonumber(d.Height),scale,ox,oy,selected.count,tonumber(d.Format),s.recordsPaper,s.studioPaper)
                s.paperKey=paper_key
            end
            local pitch,why,fresh
            if measured then
                pitch,why,fresh=selected_pitch(s,selected,map,width,height,tonumber(d.Format))
                if why then return false,why end
            else
                s.pendingPitch=nil
            end
            -- Selection is read again after computation; never paint a previous
            -- player's map over a menu/player that changed in the meantime.
            local again=s.native.observe_player_records(request)
            if not again or not again.ready or again.count~=selected.count then return true end
            local same_player=again.token==selected.token
            if not s.recordsPaper and not same_player then return true end
            trace('raster-and-selection-verified')
            for _,region in ipairs(s.paper or {}) do
                s.update(s.context,backbuffer,0,region.box,region.pixels,region.pitch,0)
            end
            s.backgroundVisible=true
            trace('paper-uploaded')
            if not same_player then s.reason='Player selection changed';return true end
            if not measured then s.reason='Live heatmap unavailable';return true end
            if not pitch then s.reason='Preparing selected heatmap';return true end
            s.renderMs=pitch.ms
            s.playerId,s.side,s.sampleCount=selected.playerId,selected.side,map.sampleCount
            s.rectangle={x=x,y=y,width=width,height=height};s.backbufferSize={width=tonumber(d.Width),height=tonumber(d.Height)}
            if fresh and type(log)=='function' then log(string.format('Wonderkid web heatmap rendered player=%d side=%s samples=%d rect=%d,%d,%d,%d ms=%d slices=%d',s.playerId,s.side,s.sampleCount,x,y,width,height,s.renderMs,pitch.slices)) end
            s.box[0].left=x;s.box[0].top=y;s.box[0].front=0
            s.box[0].right=right;s.box[0].bottom=bottom;s.box[0].back=1
            s.update(s.context,backbuffer,0,s.box,pitch.pixels,pitch.pitch,0)
            trace('pitch-uploaded')
            s.frames=s.frames+1;s.visible=true;s.reason=nil
            return true
        end
        local ok,result,why=protect(work)
        release(backbuffer)
        if not ok then api.stop('Renderer error: '..tostring(result)) elseif not result then api.stop(why) end
    end
    function api.display_frame(ctx,request,launched)
        local ok,why=protect(render,ctx,request,launched)
        if not ok then api.stop('Renderer unavailable: '..tostring(why)) end
    end
    function api.status()
        local s=state
        return {enabled=s.enabled==true,stopped=s.stopped==true,visible=s.visible==true,backgroundVisible=s.backgroundVisible==true,
            renderer=s.renderer,source=s.source,frames=s.frames or 0,renders=s.renders or 0,
            playerId=s.playerId,side=s.side,sampleCount=s.sampleCount,rectangle=s.rectangle,
            renderMs=s.renderMs,reason=s.reason,stage=s.stage,manifestSha256=s.manifestSha256,buffer=s.backbufferSize}
    end
    return api
end)()
