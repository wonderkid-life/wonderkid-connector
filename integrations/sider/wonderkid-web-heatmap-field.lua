-- Numeric port of public/performance-page.mjs: measured rectangles, sigma2.7m,
-- identical half-metre peak sampling and paper/amber/orange/burgundy ramp.
-- No game memory, input, file I/O, or inferred movement is used here.
local wonderkid_web_heatmap_field = (function()
    local api, weights_cache = {}, {}
    local markings_cache
    local sigma, nx, ny = 2.7, 211, 137
    local palette = {{237,243,224},{244,205,100},{224,125,58},{163,40,45}}
    local function integer(n,lo,hi) return type(n)=='number' and n==math.floor(n) and n>=lo and n<=hi end
    local function erf(v)
        if v==0 then return 0 end
        local sign=v<0 and -1 or 1
        local x=math.abs(v);local t=1/(1+0.3275911*x)
        return sign*(1-(((((1.061405429*t-1.453152027)*t)+1.421413741)*t-0.284496736)*t+0.254829592)*t*math.exp(-x*x))
    end
    local function weights(length,bins)
        local key=length..':'..bins
        if weights_cache[key] then return weights_cache[key] end
        local out,step,denominator={},length/bins,math.sqrt(2)*sigma
        for sample=0,length*2 do
            local row,position={},sample/2
            for bin=0,bins-1 do
                row[bin+1]=math.max(0,(erf(((bin+1)*step-position)/denominator)-erf((bin*step-position)/denominator))/2)
            end
            out[sample+1]=row
        end
        weights_cache[key]=out;return out
    end
    function api.validate(map)
        if type(map)~='table' or map.schemaVersion~=2 or map.width~=64 or map.height~=40
            or map.orientation~='team-normalized' or map.source~='live-position' or map.unit~='samples'
            or map.samplingHz~=10 or not integer(map.sampleCount,0,0xffffffff)
            or type(map.bins)~='table' or #map.bins>5120 or #map.bins%2~=0 then return false end
        local total,previous=0,-1
        for i=1,#map.bins,2 do
            local index,count=map.bins[i],map.bins[i+1]
            if not integer(index,0,2559) or index<=previous or not integer(count,1,0xffffffff) then return false end
            total,previous=total+count,index
        end
        return total==map.sampleCount
    end
    local function begin_field(map)
        if not api.validate(map) then return nil,'Invalid measured heatmap' end
        return {map=map,xw=weights(105,64),yw=weights(68,40),horizontal={},values={},
            bin=1,row=1,maximum=0,peak=0}
    end
    -- The same separable convolution as the web view. Preserve accumulation
    -- order, but skip empty rows and exact zero weights from the Gaussian tails.
    local function advance_field(job,due)
        local map,xw,yw,horizontal=job.map,job.xw,job.yw,job.horizontal
        for i=job.bin,#map.bins,2 do
            local index,count=map.bins[i],map.bins[i+1]
            local column,row=index%64+1,math.floor(index/64)+1
            local density=count*2560/map.sampleCount
            job.maximum=math.max(job.maximum,density)
            local line=horizontal[row]
            if not line then
                line={};horizontal[row]=line
                for x=1,nx do line[x]=0 end
            end
            for x=1,nx do line[x]=line[x]+density*xw[x][column] end
            job.bin=i+2
            if due and i%32==31 and due() then return false end
        end
        for y=job.row,ny do
            local row={};job.values[y]=row
            for x=1,nx do row[x]=0 end
            local peak=job.peak
            for source=1,40 do
                local weight,line=yw[y][source],horizontal[source]
                if weight>0 and line then
                    for x=1,nx do
                        local value=row[x]+line[x]*weight
                        row[x]=value;if value>peak then peak=value end
                    end
                end
            end
            job.peak,job.row=peak,y+1
            if due and y%4==0 and due() then return false end
        end
        local peak,maximum=job.peak,job.maximum
        job.field={values=job.values,maximum=maximum,smoothedMaximum=peak,
            alphaSlope=peak>0 and maximum/peak or 1,sampleCount=map.sampleCount,
            width=nx,height=ny,metresPerSample=0.5,sigma=sigma}
        job.horizontal=nil
        return true
    end
    function api.build(map)
        local job,why=begin_field(map)
        if not job then return nil,why end
        advance_field(job)
        return job.field
    end
    function api.color(value)
        local t=math.max(0,math.min(1,value))*3
        local index=math.min(2,math.floor(t));local f=t-index
        local a,b=palette[index+1],palette[index+2]
        return a[1]*(1-f)+b[1]*f,a[2]*(1-f)+b[2]*f,a[3]*(1-f)+b[3]*f
    end
    local function segment_distance(x,y,x1,y1,x2,y2)
        local dx,dy=x2-x1,y2-y1
        local t=math.max(0,math.min(1,((x-x1)*dx+(y-y1)*dy)/(dx*dx+dy*dy)))
        return math.sqrt((x-x1-t*dx)^2+(y-y1-t*dy)^2)
    end
    local function markings(width,height)
        if markings_cache and markings_cache.width==width and markings_cache.height==height then
            return markings_cache.pixels
        end
        -- Store only painted pixels. An unmarked area can never overwrite the
        -- heatmap, even when a cached mask is reused for the next player.
        local pixels={}
        local aa=math.max(105/height,68/width)*0.5
        local edge=0.175+aa
        local function paint(x0,y0,x1,y1,distance)
            local top=math.max(0,math.floor((105-x1-edge)*height/105))
            local bottom=math.min(height-1,math.ceil((105-x0+edge)*height/105))
            local left=math.max(0,math.floor((y0-edge)*width/68))
            local right=math.min(width-1,math.ceil((y1+edge)*width/68))
            for py=top,bottom do
                local x=105-(py+0.5)*105/height
                for px=left,right do
                    local y=(px+0.5)*68/width
                    local d=distance(x,y)
                    if d<edge then
                        local row=pixels[py] or {}
                        pixels[py]=row
                        row[px]=math.max(row[px] or 0,math.min(1,(edge-d)/(2*aa)))
                    end
                end
            end
        end
        local function line(x1,y1,x2,y2)
            paint(math.min(x1,x2),math.min(y1,y2),math.max(x1,x2),math.max(y1,y2),function(x,y)
                return segment_distance(x,y,x1,y1,x2,y2)
            end)
        end
        local function circle(cx,radius,minx,maxx)
            paint(minx,34-radius,maxx,34+radius,function(x,y)
                if x<minx or x>maxx then return math.huge end
                return math.abs(math.sqrt((x-cx)^2+(y-34)^2)-radius)
            end)
        end
        local function spot(cx)
            paint(cx-0.175,33.825,cx+0.175,34.175,function(x,y)
                return math.sqrt((x-cx)^2+(y-34)^2)-0.175
            end)
        end
        line(0,0,105,0);line(0,68,105,68)
        line(0,0,0,68);line(105,0,105,68);line(52.5,0,52.5,68)
        circle(52.5,9.15,52.5-9.15-edge,52.5+9.15+edge);spot(52.5)
        for side=0,1 do
            local origin=side*105
            local sign=side==0 and 1 or -1
            local function box(depth,y1,y2)
                local front=origin+sign*depth
                line(origin,y1,front,y1);line(front,y1,front,y2);line(front,y2,origin,y2)
            end
            box(16.5,13.84,54.16);box(5.5,24.84,43.16)
            local cx=origin+sign*11
            circle(cx,9.15,side==0 and 16.5 or cx-9.15-edge,side==0 and cx+9.15+edge or 88.5)
            spot(cx)
        end
        markings_cache={width=width,height=height,pixels=pixels}
        return pixels
    end
    local function supported(width,height,format)
        return type(ffi)=='table' and integer(width,32,2048) and integer(height,32,3072)
            and width*height<=4194304 and (format==28 or format==29 or format==87 or format==91)
    end
    local function prepare_raster(job)
        local width,height,format=job.width,job.height,job.format
        job.lines=markings(width,height)
        job.pixels=ffi.new('uint8_t[?]',width*height*4)
        job.bluefirst=format==87 or format==91
        local r,g,b=237,243,224
        if job.paper then r,g,b=244,245,243 end
        if job.bluefirst then r,b=b,r end
        job.base=string.rep(string.char(r,g,b,255),width)
        job.column,job.fraction,job.strip,job.py={},{},{},0
        for px=0,width-1 do
            local gy=(px+0.5)*68/width*2
            local iy=math.floor(gy)
            job.column[px],job.fraction[px]=iy+1,gy-iy
        end
    end
    -- A portrait scanline shares a single longitudinal coordinate. Interpolate
    -- that axis once per field row instead of four table reads per output pixel.
    local function advance_raster(job,due)
        local field,pixels,width,height=job.field,job.pixels,job.width,job.height
        local strip,column,fraction=job.strip,job.column,job.fraction
        local bluefirst,peak=job.bluefirst,field.smoothedMaximum
        local first,last=bluefirst and 77 or 82,bluefirst and 82 or 77
        local floor=math.floor
        for py=job.py,height-1 do
            local gx=(105-(py+0.5)*105/height)*2
            local ix=floor(gx)
            local fx=gx-ix
            local offset=py*width*4
            ffi.copy(pixels+offset,job.base,width*4)
            if peak>0 then
                local maximum=0
                for y=1,ny do
                    local row=field.values[y]
                    local value=row[ix+1]*(1-fx)+row[ix+2]*fx
                    strip[y]=value
                    if value>maximum then maximum=value end
                end
                -- Below 1/1024 of peak even the steepest channel changes by
                -- less than half a byte. Retain the exact neutral pixel.
                if maximum>=peak/1024 then
                    for px=0,width-1 do
                        local i,fy=column[px],fraction[px]
                        local v=(strip[i]*(1-fy)+strip[i+1]*fy)/peak
                        if v>=1/1024 then
                            local r,g,b=api.color(v)
                            if job.paper and v<1/3 then
                                local empty=1-v*3
                                r,g,b=r+7*empty,g+2*empty,b+19*empty
                            end
                            local at=offset+px*4
                            pixels[at]=floor((bluefirst and b or r)+0.5)
                            pixels[at+1]=floor(g+0.5)
                            pixels[at+2]=floor((bluefirst and r or b)+0.5)
                        end
                    end
                end
            end
            local lines=job.lines[py]
            if lines then
                for px,coverage in pairs(lines) do
                    local at=offset+px*4
                    local keep=1-coverage
                    pixels[at]=floor(pixels[at]*keep+first*coverage+0.5)
                    pixels[at+1]=floor(pixels[at+1]*keep+100*coverage+0.5)
                    pixels[at+2]=floor(pixels[at+2]*keep+last*coverage+0.5)
                end
            end
            job.py=py+1
            if due and py%4==3 and py+1<height and due() then return false end
        end
        return true
    end
    function api.raster(field,width,height,format,native_paper)
        if not supported(width,height,format) or type(field)~='table' or field.width~=nx or field.height~=ny then
            return nil,'Unsupported pitch raster'
        end
        local job={field=field,width=width,height=height,format=format,paper=native_paper}
        prepare_raster(job)
        advance_raster(job)
        return job.pixels,width*4
    end
    -- The Sider sandbox has no coroutines. Keep only numeric state between
    -- frames. No render device, backbuffer, or previous selection is retained.
    function api.begin(map,width,height,format,native_paper)
        if not supported(width,height,format) then return nil,'Unsupported pitch raster' end
        local job,why=begin_field(map)
        if not job then return nil,why end
        job.width,job.height,job.format,job.paper=width,height,format,native_paper
        return job
    end
    function api.advance(job,due)
        if not job.field and not advance_field(job,due) then return false end
        if not job.pixels then
            if due() then return false end
            prepare_raster(job)
        end
        if due() or not advance_raster(job,due) then return false end
        return job.pixels,job.width*4
    end
    api.sigma=sigma
    return api
end)()
