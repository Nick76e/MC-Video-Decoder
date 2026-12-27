-- MineTV 1.3I / Phase 2
-- MineTV build 1309
-- Start tv on the main computer. Run tv pair once on each wired renderer.
-- Press P on each renderer for automatic wake. Share its wired modem.
-- Renderers power off when the controller exits or misses four seconds of heartbeats.
-- Press Q on an idle renderer for shell access. Use tv unpair to remove its hook.
-- The controller remembers the monitor names and order. Tap Edit layout to change.
-- Media comes only from the configured public GitHub repository.
-- CC cannot cancel a GET. Close any response that arrives after leaving a movie.
local orphaned,serial={},0
local function discard(e,url,b,c)
  if (e=="http_success" or e=="http_failure") and orphaned[url] then
    local handle=c
    if e=="http_success" then handle=b end
    if handle and handle.close then pcall(handle.close) end
    orphaned[url]=nil
    return true
  end
end
-- MineTV on-demand player. Caller supplies a validated raw GitHub folder URL ending in /.
-- Optional wrapped monitors are ordered left to right.
-- Text cells per movie, paired monitor count, ideal display scale, and label.
local modes={
  [64]={h=24,panels=1,scale=1,label="Low"},
  [80]={h=30,panels=1,scale=1,label="Mid"},
  [160]={h=60,panels=1,scale=0.5,label="High"},
  [72]={h=20,panels=2,scale=2,label="Low"},
  [144]={h=40,panels=2,scale=1,label="Mid"},
  [288]={h=80,panels=2,scale=0.5,label="High"}
}
local inks={0xeff4fc,0xffa56c,0xf67680,0x79a8ff,0xffda77,0x98d775,0xc793e9,0x47546b,
  0x9baabe,0x5bd9c1,0x268988,0x26334a,0x895640,0x356144,0x1a2130,0x0c111b}
-- One 48 kHz mono decode feeds all local and wired speakers. Each output
-- tracks its own queue against the movie clock, including delayed dispatch.
local floor,min,max=math.floor,math.min,math.max
local vol,lastVolume,muted=15,15,false
local audio={list={},byName={},trim={},prior={},nextScan=0}
local hissFilter=0
local cfg="/.minetv-audio"
local function safeName(s)
  return type(s)=="string" and #s<=96 and s:match("^[%w_.%-]+$") and s~="master"
end
local function readPrefs(path)
  if not fs or not fs.exists(path) then return end
  local f=fs.open(path,"r")
  if not f then return end
  local data=f.read(16385)
  f.close()
  if not data or #data>16384 or data:sub(1,15)~="MineTV audio 1\n" then return end
  return data
end
local function loadPrefs()
  local text=readPrefs(cfg) or readPrefs(cfg..".bak")
  if not text then return end
  for name,value in text:gmatch("\n([%w_.%-]+)=(%d+)") do
    local n=tonumber(value)
    if n and name=="master" and n<=30 then
      vol=n if n>0 then lastVolume=n end
    elseif n and name=="hissFilter" and n<=2 then hissFilter=n
    elseif n and safeName(name) and n<=20 then audio.trim[name]=n end
  end
end
pcall(loadPrefs)
local function savePrefs()
  if not audio.dirty then return true end
  local ok=pcall(function()
    if not fs or fs.isReadOnly(cfg) then error("read-only") end
    local tmp,bak=cfg..".tmp",cfg..".bak"
    local exists=fs.exists(cfg)
    if (exists and not readPrefs(cfg)) or fs.exists(tmp) then error("occupied") end
    if fs.exists(bak) then
      if not readPrefs(bak) then error("occupied") end
      if exists then fs.delete(bak) else fs.move(bak,cfg) exists=true end
    end
    local rows={}
    for n,g in pairs(audio.trim) do
      if safeName(n) and g~=10 then rows[#rows+1]=n.."="..g end
    end
    table.sort(rows)
    local data="MineTV audio 1\nmaster="..vol.."\nhissFilter="..hissFilter.."\n"..table.concat(rows,"\n").."\n"
    assert(#data<=16384)
    local f=assert(fs.open(tmp,"w"))
    local wrote=pcall(f.write,data)
    local closed=pcall(f.close)
    if not wrote or not closed or readPrefs(tmp)~=data then
      if fs.exists(tmp) then fs.delete(tmp) end
      error("write failed")
    end
    if exists then fs.move(cfg,bak) end
    fs.move(tmp,cfg)
    if exists then fs.delete(bak) end
  end)
  if ok then audio.dirty=nil end
  return ok
end
local function master(action)
  if action=="mute" then
    if vol==0 then vol=lastVolume muted=false audio.dirty=true else muted=not muted end
  else
    vol=max(0,min(30,vol+(action=="up" and 1 or -1)))
    if vol>0 then lastVolume=vol end
    muted=false audio.dirty=true
  end
end
local function gain(d)
  return audio.trim[d.name] or 10
end
local function levelOf(d)
  if muted then return 0 end
  return min(3,vol*gain(d)/100)
end
local function stopOne(d)
  if d.active then pcall(d.dev.stop) end
  d.active,d.last,d.fault,d.busy=nil,nil,nil,nil
  d.endAt,d.endPos,d.pending,d.previous,d.review,d.correct=nil,nil,nil,nil,nil,nil
end
local function silence()
  audio.nextCheck=nil
  for _,d in ipairs(audio.list) do stopOne(d) end
end
local function discover()
  local found={}
  for _,dev in ipairs({peripheral.find("speaker")}) do
    local valid,name=pcall(peripheral.getName,dev)
    if valid and name and type(dev.playAudio)=="function" then found[name]=dev end
  end
  return found
end
local function rescan(detached)
  local tick=os.epoch("utc")
  audio.nextScan=tick+5000
  local ok,found=pcall(discover)
  local changed=false
  if not ok then audio.nextScan=tick+750 end
  for name,d in pairs(audio.byName) do
    if name==detached or (ok and not found[name]) then
      stopOne(d) audio.byName[name]=nil changed=true
    end
  end
  if ok then
    for name,dev in pairs(found) do
      if name~=detached then
        local d=audio.byName[name]
        if d then d.dev=dev
        else audio.byName[name]={name=name,dev=dev} changed=true end
      end
    end
  end
  if changed then
    local list={}
    for _,d in pairs(audio.byName) do list[#list+1]=d end
    table.sort(list,function(a,b)return a.name<b.name end)
    audio.list=list
  end
  return changed
end
local function send(d,samples,volume)
  local ok,yes=pcall(d.dev.playAudio,samples,volume)
  if not ok then
    if yes=="Terminated" then error(yes,0) end
    stopOne(d)
    d.fault=os.epoch("utc")+700
    audio.nextScan=min(audio.nextScan,d.fault)
    return false
  end
  if yes then d.active=true d.busy=nil d.fault=nil return true end
  d.busy=true
  return false
end

-- Local, tapered two-note chime. No downloads or film required.
local tone
local function chime()
  if not tone then
    tone={}
    for i=0,19199 do
      local j=i%9600
      local amp=min(1,j/480,max(0,(8800-j)/2400))
      tone[i+1]=floor(47*amp*math.sin(j*math.pi*(i<9600 and 660 or 880)/24000)+.5)
    end
  end
  return tone
end

-- Same mixer on a monitor or directly on the computer with "tv speakers".
local function mixer(screen,name,other,onWall)
  silence()
  rescan()
  local sw,sh=screen.getSize()
  assert(sw>=36 and sh>=16,"Use tv speakers on the computer.")
  local w,h=min(72,sw-2),min(32,sh-2)
  -- The wall keeps its video text scale. Enlarge the touch areas instead of
  -- firing resize events on the monitor which normally belongs to renderer 2.
  local scale=onWall and 2 or 1
  local ox,oy=floor((sw-w*scale)/2),floor((sh-h*scale)/2)
  local size=max(1,floor((h-9)/2))
  local selected,page,loop,dirty=0,1,false,true
  local note=onWall and "Tap Test to locate a speaker. Back returns to the paused frame." or "T tests selected. L loops all."
  local alarm,repeatId,scanId,job
  local function put(x,y,s,fg,bg)
    screen.setTextColor(2^(fg or 0))
    -- Keep the built-in computer palette intact during standalone tests.
    if not name and bg==14 then bg=7 end
    screen.setBackgroundColor(2^(bg or 15))
    local text=s:sub(1,w-x+1)
    local left,top=ox+1+(x-1)*scale,oy+1+(y-1)*scale
    if onWall then
      local width=2*#text
      local label=text:match("^%s*(.-)%s*$")
      local skip=x==1 and 1 or floor((width-#label)/2)
      screen.setCursorPos(left,top)
      screen.write((" "):rep(width))
      text=(" "):rep(skip)..label..(" "):rep(width-skip-#label)
    end
    screen.setCursorPos(left,top+scale-1)
    screen.write(text)
  end
  local function box(x,y,n,s,fg,bg)
    local r=math.max(0,math.floor((n-#s)/2))
    put(x,y,((" "):rep(r)..s..(" "):rep(n)):sub(1,n),fg,bg)
  end
  local function row(i,y)
    local d=audio.list[i]
    local on=i==selected
    local g=d and gain(d) or vol
    local off=g==0 or (not d and muted)
    local title=d and d.name or "Master"
    if #title>w-29 then title="~"..title:sub(-(w-30)) end
    put(1,y,(on and ">" or " ")..title..(" "):rep(w-2-#title),on and 15 or 0,on and 9 or 14)
    local x=w-25
    box(x,y,4,"-",0,11)
    box(x+4,y,6,off and "Off" or (g*10).."%",off and 1 or 0,15)
    box(x+10,y,4,"+",0,11)
    box(x+14,y,6,off and "On" or "Mute",off and 15 or 0,off and 1 or 7)
    box(x+20,y,6,d and "Test" or "All",15,9)
  end
  local function show()
    local n=#audio.list
    selected=min(selected,n)
    page=min(page,max(1,1+floor((n-1)/size)*size))
    if selected>0 then page=1+floor((selected-1)/size)*size end
    screen.setBackgroundColor(32768) screen.clear()
    put(1,2,"SPEAKERS  /  "..n.." found",9)
    if w>=45 then box(w-29,2,20,"Hiss filter  "..({"Off","Low","High"})[hissFilter+1],hissFilter>0 and 15 or 0,hissFilter>0 and 9 or 11) end
    box(w-7,2,8,"Back",15,1)
    row(0,4)
    if n==0 then
      put(1,6,"No speakers connected.",1)
      put(1,8,"Enable the modem on each speaker.",8)
    end
    for i=page,min(page+size-1,n) do row(i,6+(i-page)*2) end
    local d=audio.list[selected]
    local hint
    if d then
      hint=("Output %d%%  /  %s"):format(floor(levelOf(d)*100+.5),d.name)
    else hint="Each level scales the master." end
    put(1,h-3,hint,8)
    put(1,h-2,note,loop and 1 or 9)
    local opts={"< Prev",(" %d/%d "):format(1+floor((page-1)/size),max(1,math.ceil(n/size))),
      "Next >",loop and "Stop" or "Loop","Scan"}
    for j,v in ipairs(opts) do
      local x=1+floor((j-1)*w/5)
      box(x,h,floor(j*w/5)-x+1,v,j==4 and 15 or 0,j==4 and (loop and 1 or 9) or (j==2 and 14 or 11))
    end
    dirty=false
  end
  local function cancel()
    if alarm then os.cancelTimer(alarm) alarm=nil end
    if repeatId then os.cancelTimer(repeatId) repeatId=nil end
    silence()
  end
  local function schedule(which)
    cancel()
    job=which
    alarm=os.startTimer(.1)
    note="Preparing tone..."
  end
  local function test()
    local sent,enabled=0,0
    for _,d in ipairs(audio.list) do
      if (not job or job==d.name) and levelOf(d)>0 then
        enabled=enabled+1
        if send(d,chime(),levelOf(d)) then sent=sent+1 end
      end
    end
    if enabled==0 then note="No active output. Check levels."
    elseif job and sent==1 then note="Test  "..job
    else note=("Tone sent to %d/%d active"):format(sent,enabled) end
    if loop then repeatId=os.startTimer(1.8) end
  end
  local function change(key)
    local d=audio.list[selected]
    if not d then master(key)
    else
      local g=gain(d)
      if key=="mute" then
        if g>0 then audio.prior[d.name]=g g=0 else g=audio.prior[d.name] or 10 end
      else
        g=max(0,min(20,g+(key=="up" and 1 or -1)))
      end
      audio.trim[d.name]=g audio.dirty=true
    end
    if loop then schedule(nil) else cancel() note="Output is capped at 300%." end
  end
  local function refresh(removed,manual)
    local d=audio.list[selected]
    if rescan(removed) or manual then
      if d then
        selected=0
        for i,v in ipairs(audio.list) do if v.name==d.name then selected=i end end
      end
      note="Speaker list updated." dirty=true
    end
  end
  local function tap(x,y)
    x,y=math.ceil((x-ox)/scale),math.ceil((y-oy)/scale)
    if x<1 or x>w or y<1 or y>h then return end
    if y<=3 and x>=w-7 then return "back" end
    if w>=45 and y<=3 and x>=w-29 and x<w-9 then return "filter" end
    if y==h or y==h-1 then
      return ({"prev",false,"next","loop","scan"})[math.ceil(x*5/w)]
    end
    if y<4 or y>h-4 then return end
    local i=y<=5 and 0 or (page+floor((y-6)/2))
    if i>#audio.list or i>=page+size then return end
    selected=i dirty=true
    local j=x-(w-25)
    if j<0 then return "select" elseif j<4 then return "down"
    elseif j<10 then return "select" elseif j<14 then return "up"
    elseif j<20 then return "mute" else return "test" end
  end
  local function start()
    screen.setCursorBlink(false)
    if name then for i,v in ipairs(inks) do screen.setPaletteColor(2^(i-1),v) end end
    scanId=os.startTimer(5)
    show()
  end
  local function handle(e,a,b,c)
    local action
    if discard(e,a,b,c) then
      -- Late movie response.
    elseif e=="timer" then
      if a==alarm then alarm=nil test() dirty=true
      elseif a==repeatId then repeatId=nil test() dirty=true
      elseif a==scanId then refresh() scanId=os.startTimer(5) end
    elseif e=="peripheral" or e=="peripheral_detach" then
      if e=="peripheral_detach" and (a==name or a==other) then error("Monitor detached",0) end
      refresh(e=="peripheral_detach" and a or nil)
    elseif (e=="monitor_resize" and (a==name or a==other)) or (e=="term_resize" and not name) then
      local cw,ch=screen.getSize()
      if cw~=sw or ch~=sh then error("Display changed. Restart tv.",0) end
    elseif (name and e=="monitor_touch" and a==name) or (not name and e=="mouse_click" and a==1) then
      action=tap(b,c)
    elseif e=="key" then
      if a==keys.up then action="prior"
      elseif a==keys.down then action="following"
      elseif a==keys.left or a==keys.minus then action="down"
      elseif a==keys.right or a==keys.equals then action="up"
      elseif not b then
        if a==keys.s or a==keys.q or a==keys.backspace then action="back"
        elseif a==keys.t or a==keys.enter then action="test"
        elseif a==keys.l then action="loop"
        elseif a==keys.r then action="scan"
        elseif a==keys.m then action="mute"
        elseif a==keys.pageUp then action="prev"
        elseif a==keys.pageDown then action="next" end
      end
    end
    if action then
      dirty=true
      if action=="back" then return true
      elseif action=="prior" then selected=max(0,selected-1)
      elseif action=="following" then selected=min(#audio.list,selected+1)
      elseif action=="prev" and page>1 then selected=page-size
      elseif action=="next" and page+size<=#audio.list then selected=page+size
      elseif action=="filter" then
        hissFilter=(hissFilter+1)%3 audio.dirty=true
        note=({"Original audio.","Reduces hiss in very quiet sections.","Stronger filter. May soften quiet details."})[hissFilter+1]
      elseif action=="scan" then refresh(nil,true)
      elseif action=="test" then
        loop=false schedule(selected>0 and audio.list[selected].name or nil)
      elseif action=="loop" then
        loop=not loop
        if loop then schedule(nil) else cancel() note="Loop stopped." end
      elseif action=="up" or action=="down" or action=="mute" then change(action) end
    end
    if dirty then show() end
  end
  local function finish()
    cancel()
    if scanId then os.cancelTimer(scanId) scanId=nil end
    return savePrefs()
  end
  -- The wall event loop must continue servicing link heartbeats, timers and
  -- in-flight HTTP requests for as long as the viewer stays in the mixer.
  if onWall then
    start()
    return {handle=handle,finish=finish}
  end
  local function run()
    start()
    while not handle(os.pullEvent()) do end
  end
  local ok,err=pcall(run)
  local saved=finish()
  if not ok then error(err,0) end
  return saved
end

-- Optional output cleanup for existing clips, before sending the same PCM
-- to each speaker. Leave the decoder's predictor and sample count intact.
-- Measure AC energy (not DC offset) and sample-to-sample variation in 10 ms
-- windows. Preserve smooth low notes even when they sit below the noise floor.
local function cleanAudio(pcm,st,level)
  if level==0 then return pcm end
  if level~=st.level then st.gain,st.hold,st.level=1,0,level end
  local gain,hold=st.gain,st.hold
  local threshold=level==1 and 0.90 or 3.80
  local edge=level==1 and 0.30 or 0.16
  for at=1,#pcm,480 do
    local last=min(at+479,#pcm)
    local n=last-at+1
    local sum,power,diff,prev,hot=0,0,0,pcm[at],false
    -- Ordinary passages typically exceed this limit in the first few
    -- samples, so they don't pay the cost of scanning the whole block.
    for j=at,last do
      local x=pcm[j]
      if x>9 or x< -9 then hot=true break end
      local d=x-prev
      sum=sum+x power=power+x*x diff=diff+d*d prev=x
    end
    local energy=power-sum*sum/n
    local quiet=not hot and energy<=n*threshold and
      (energy<=0.01*n or diff>=edge*energy)
    if not quiet then hold=level==1 and 6 or 4
    elseif hold>0 then hold=hold-1 end
    local target=quiet and hold==0 and max(0,gain-(level==1 and .2 or .25)) or 1
    if gain==0 and target==0 then
      for j=at,last do pcm[j]=0 end
    elseif gain~=1 or target~=1 then
      -- Fast opening protects consonants. Fade down slowly through quiet tails.
      local length=target>gain and min(72,n) or n
      local step=(target-gain)/length
      for j=at,at+length-1 do
        gain=gain+step
        local v=pcm[j]*gain
        pcm[j]=v<0 and -floor(.5-v) or floor(.5+v)
      end
    end
    gain=target
  end
  st.gain,st.hold=gain,hold
  return pcm
end

-- PCM8 in the index means signed 48 kHz mono bytes. Older indices omit
-- the marker and retain their original DFPWM predictors and reset points.
local function audioFormat(text)
  local stripped,n=text:gsub(" PCM8\n$","\n")
  return stripped,n==1
end
local signed={}
for b=0,255 do signed[b]=b<128 and b or b-256 end
local function pcmBlock(q,k,state)
  if q.pcm[k] then return true end
  -- PCM seeks directly. Expand only one quarter-second at a time and
  -- reuse it for every speaker, including when a speaker needs a retry.
  local raw=q.audio[k]
  if not raw then return false end
  local out,byte={},string.byte
  for i=1,#raw,8 do
    local a,b,c,d,e,f,g,h=byte(raw,i,i+7)
    out[i],out[i+1],out[i+2],out[i+3]=signed[a],signed[b],signed[c],signed[d]
    out[i+4],out[i+5],out[i+6],out[i+7]=signed[e],signed[f],signed[g],signed[h]
  end
  q.pcm={[k-1]=q.pcm[k-1],[k]=cleanAudio(out,state,hissFilter)}
  return true
end

-- Both playback paths use the same movie clock for all speakers. CC reports
-- a free input buffer, not the sample currently audible on a Minecraft client.
do
  local interval,onset,tolerance=10000,50,60
  local function check(d,origin)
    -- Compare like endpoints. A healthy block queued early is not drift.
    local lag=d.endAt-origin-d.endPos-onset
    d.correct=lag>=tolerance and 1 or lag<=-tolerance and -1 or nil
  end
  function audio.dispatched(name)
    local d=audio.byName[name]
    if not d or not d.pending then return end
    -- A server tick can hold a packet even after playAudio returned true.
    -- Dispatch may overlap earlier audio. Never count that overlap twice.
    local tick=os.epoch("utc")
    local previous=d.previous
    d.previous=nil
    if previous and tick-previous.at<onset then
      -- On the first tick after a hitch, the frame timer can run before
      -- the previous packet's ready event. That packet had to leave by
      -- the time the next one was accepted. Keep the new packet pending.
      d.endAt=max(d.endAt,previous.at+previous.duration+d.pending)
      if previous.review then check(d,previous.review) end
      return
    end
    d.endAt=max(d.endAt,tick+d.pending)
    d.pending=nil
    if d.review then check(d,d.review) d.review=nil end
  end

  -- Shorten or lengthen one decoded quarter-second by at most 8 ms. Blend
  -- across a low-difference window, leaving pitch and block edges intact.
  -- Never edit the decoder cache, which other speakers and retries reuse.
  local function splice(pcm,shift)
    local best,at=math.huge,1200
    for start=1200,10200,600 do
      local cost=0
      for j=start+1,start+384,8 do
        local diff=pcm[j]-pcm[j+shift]
        cost=cost+diff*diff
        if cost>=best then break end
      end
      if cost<best then best,at=cost,start end
    end
    local out={}
    for j=1,at do out[j]=pcm[j] end
    for j=at+1,at+384 do
      out[j]=floor(pcm[j]+(pcm[j+shift]-pcm[j])*(j-at)/384+0.5)
    end
    for j=at+385,#pcm-shift do out[j]=pcm[j+shift] end
    return out
  end

  function audio.play(queue,blocks,decode,pos,origin)
    if #audio.list==0 then return end
    local current=floor(pos/250)
    local q,k=queue[1+floor(current/blocks)],1+current%blocks
    -- Keep the predictor current during mute and across chunk boundaries.
    if not q or not q.audio[k] or not decode(q,k) or muted or vol==0 then return end
    local tick=os.epoch("utc")
    audio.nextCheck=audio.nextCheck or pos+interval
    local due=pos>=audio.nextCheck
    if due then
      audio.nextCheck=audio.nextCheck+(1+floor((pos-audio.nextCheck)/interval))*interval
    end
    local late=pos-current*250
    local pcm,cut,nextPcm,adjusted=q.pcm[k],nil,nil,nil
    for _,d in ipairs(audio.list) do
      local level=levelOf(d)
      if level>0 and (not d.fault or d.fault<=tick) then
        if due and d.endAt then
          if d.endAt>tick then check(d,origin) else d.correct=nil end
          -- A delayed dispatch may arrive just after the check's timer.
          if d.pending then d.review=origin end
        end
        local last=d.last or -2
        local block,buffer=current,nil
        if last<current then
          -- A drained or newly attached speaker joins at the current sample.
          buffer=pcm
          if late>35 or (last~=current-1 and late>0) then
            if not cut then
              cut={}
              for j=1+floor(late*6)*8,#pcm do cut[#cut+1]=pcm[j] end
            end
            buffer=cut
          end
        elseif last==current and late>=125 then
          block=current+1
          if nextPcm==nil then
            local other,n=queue[1+floor(block/blocks)],1+block%blocks
            nextPcm=other and other.audio[n] and decode(other,n) and other.pcm[n] or false
          end
          buffer=nextPcm
        end
        if buffer and #buffer>=8 then
          local endPos=block*250+(buffer==cut and #pcm or #buffer)/48
          local shift=0
          if d.correct and #buffer==12000 and d.endAt>tick+onset then
            -- Recompute before each step so ordinary late joins, retries or
            -- a drained queue cannot cause a second correction for one hitch.
            local left=(d.endAt-origin-block*250-onset)*d.correct
            if left>0 then
              shift=d.correct*min(384,8*floor(left*6+0.5))
              if shift~=0 then
                adjusted=adjusted or {}
                adjusted[shift]=adjusted[shift] or splice(buffer,shift)
                buffer=adjusted[shift]
              end
            end
          end
          if send(d,buffer,level) then
            local sent,duration=os.epoch("utc"),#buffer/48
            d.previous=d.pending and {at=sent,duration=d.pending,review=d.review}
            d.endAt=max(d.endAt or 0,sent+onset)+duration
            d.pending,d.endPos,d.last,d.review=duration,endPos,block,nil
            if math.abs(shift)<384 then d.correct=nil end
          end
        end
      end
    end
  end
end

local function runMovie(base,primary,secondary)
  local mon=primary or peripheral.find("monitor",function(_,m) return m.isColor() end)
  if not mon or not mon.isColor() then return false,"Connect an Advanced Monitor first." end
  if not http or not http.get then return false,"The HTTP API is unavailable." end
  rescan()
  local name=peripheral.getName(mon)
  local rightName=secondary and peripheral.getName(secondary)
  local right,restoreRight
  local function save(display)
    local scale=display.getTextScale()
    local fg,bg=display.getTextColor(),display.getBackgroundColor()
    local cx,cy=display.getCursorPos()
    local blink=display.getCursorBlink()
    local saved={}
    for i=0,15 do saved[i]={display.getPaletteColor(2^i)} end
    return function()
      display.setTextScale(scale)
      for i=0,15 do
        local p=saved[i]
        display.setPaletteColor(2^i,p[1],p[2],p[3])
      end
      display.setTextColor(fg) display.setBackgroundColor(bg)
      display.clear() display.setCursorPos(cx,cy) display.setCursorBlink(blink)
    end
  end
  local restore=save(mon)
  local timer,touched
  local responses,fetching,pending={},{},{}
  local summary,backToLibrary="Stopped",false
  local floor,min,max,byte=math.floor,math.min,math.max,string.byte
  local function now() return os.epoch("utc") end
  local function close(slot)
    local r=responses[slot]
    if r then pcall(r.close) responses[slot]=nil end
  end
  local stop=silence
  -- Two workers share three slots, counting both completed and in-flight data.
  local width,height,fps,total,per,track,id
  local videoSize,audioSize,span,duration,chunks,blocks,audioReset,pcm8
  local queue,current,loaded={},1,0
  local working={}
  local function inWindow(i)
    return not i or (i>=current and i<current+3)
  end
  local function release(i)
    local old=queue[i]
    if not old then return end
    for j=1,old.count do old[j]=nil end
    old.audio,old.pcm,old.decoder=nil,nil,nil
    queue[i]=nil
  end
  local function manifest(s)
    s=s:gsub("\r\n","\n")
    s,pcm8=audioFormat(s)
    -- Regrouped classic clips preserve each original DFPWM reset.
    if s:sub(1,5)=="MTV7\n" then
      assert(not pcm8,"MTV7 requires DFPWM audio")
      local reset=s:match(" ([124])\n$")
      assert(reset,"Invalid classic audio period")
      audioReset=tonumber(reset)*4
      s=s:gsub("^MTV7","MTV6"):gsub(" %d+\n$","\n")
    end
    local ident,w,h,f,n,p,a=s:match("^MTV6\n([0-9a-f]+) (%d+) (%d+) (%d+) (%d+) (%d+) ([01])\n$")
    assert(ident and #ident==8,"Invalid MTV6 index")
    id=ident
    width,height,fps,total,per,track=tonumber(w),tonumber(h),tonumber(f),tonumber(n),tonumber(p),a=="1"
    local mode=modes[width]
    assert(mode and mode.h==height,"Unsupported movie dimensions")
    if mode.panels==2 and secondary then
      assert(name~=rightName and secondary.isColor(),"Pair two different Advanced Monitors")
      right=secondary
    else
      assert(width~=288,"High Cinema needs the 2-screen layout.")
      rightName=nil
    end
    assert(fps==5 or fps==10 or fps==15 or fps==20,"Unsupported FPS")
    local seconds=per/fps
    assert(seconds==1 or seconds==2 or seconds==4 or seconds==8 or seconds==12,"Bad chunk interval")
    assert(total>=1 and total<=per*99999,"Invalid frame count")
    videoSize=48+2*width*height
    assert(not pcm8 or track,"PCM8 requires audio")
    audioSize=track and (pcm8 and 48000 or 6000)/fps or 0
    assert(16+min(total,per)*(videoSize+audioSize)<=1800000,"Chunk over size limit")
    span,blocks=seconds*1000,seconds*4
    assert(not audioReset or (track and audioReset<blocks and blocks%audioReset==0),"Bad classic reset interval")
    duration=total*1000/fps
    chunks=math.ceil(total/per)
  end
  local function readN(response,n)
    local out=response.read(n)
    assert(out and #out>0 and #out<=n,"Short HTTP response")
    if #out==n then return out end
    local parts,got={out},#out
    while got<n do
      local s=response.read(n-got)
      assert(s and #s>0 and #s<=n-got,"Short HTTP response")
      parts[#parts+1]=s got=got+#s
    end
    return table.concat(parts)
  end
  local function chunk(response,i)
    local header=readN(response,16)
    local a,b,c,d=byte(header,13,16)
    assert(header:sub(1,12)=="MTV6"..id and ((a*256+b)*256+c)*256+d==i,
      "Mismatched movie ID or chunk number")
    -- Keep independent frames rather than copying a multi-MB response.
    local n=min(per,total-(i-1)*per)
    local q={audio={},pcm={},made=0,count=n}
    for k=1,n do q[k]=readN(response,videoSize) end
    local step=pcm8 and 12000 or 1500
    for remaining=n*audioSize,1,-step do
      q.audio[#q.audio+1]=readN(response,min(step,remaining))
    end
    assert((response.read(1) or "")=="","Extra data in video chunk")
    return q
  end
  local function request(slot,file,i)
    local url=base..file
    if orphaned[url] then
      serial=serial+1
      url=url.."?replay="..serial
    end
    pending[slot]=url
    local r,err,bad=http.get{url=url,binary=true,redirect=false,timeout=20,
      headers={["Accept-Encoding"]="identity"}}
    responses[slot]=r or bad
    if not r then
      if bad then error("HTTP "..bad.getResponseCode(),0) end
      error(err or "HTTP request failed",0)
    end
    local code=r.getResponseCode()
    if code~=200 then error("HTTP "..code,0) end
    if not inWindow(i) then return end
    if i then return chunk(r,i) end
    local parts,n={},0
    repeat
      local s=r.read(129-n)
      if not s or #s==0 then break end
      n=n+#s assert(n<=128,"Index too large")
      parts[#parts+1]=s
    until false
    return table.concat(parts)
  end
  local function fetch(slot,file,i)
    local reason
    for attempt=1,3 do
      if attempt>1 then
        fetching[slot]="Retry "..(i or "index")
        sleep(attempt-1)
      end
      if not inWindow(i) then fetching[slot]=nil return end
      fetching[slot]=i and tostring(i) or "Index"
      local ok,data=pcall(request,slot,file,i)
      pending[slot]=nil
      close(slot)
      fetching[slot]=nil
      if not inWindow(i) then return end
      if ok then return data end
      reason=tostring(data)
      if reason=="Terminated" then error(reason,0) end
      if reason:find("not permitted",1,true) or reason:match("^HTTP 3%d%d")
        or reason=="HTTP 403" or reason=="HTTP 401" or reason=="HTTP 429" then break end
    end
    error(file..": "..reason,0)
  end
  -- A seek can move the three-chunk window in either direction. Two
  -- workers retain their claims until the HTTP handles have been closed.
  local function downloader(slot)
    while true do
      local i=current
      local last=min(chunks,current+2)
      while i<=last and (queue[i] or working[i]) do i=i+1 end
      if i>last then
        os.pullEvent("timer")
      else
        working[i]=true
        local packet=fetch(slot,("%05d.mtv"):format(i),i)
        working[i]=nil
        if packet and inWindow(i) then
          queue[i]=packet
          while queue[loaded+1] do loaded=loaded+1 end
        end
        packet=nil
      end
    end
  end
  local function download()
    manifest(fetch(1,"index.txt"))
    parallel.waitForAny(function() downloader(1) end,function() downloader(2) end)
  end

  -- Each row stores sixel bytes and two packed palette indices per cell.
  local hi,lo={},{}
  for i=0,255 do
    hi[string.char(i)]=("%x"):format(floor(i/16))
    lo[string.char(i)]=("%x"):format(i%16)
  end
  local x,y,pal,mw,mh,rw,rh,ry
  local function setup()
    if right then restoreRight=save(right) end
    touched=true
    mon.setCursorBlink(false)
    local scale=right and modes[width].scale or (width>82 and 0.5 or 1)
    mon.setTextScale(scale)
    mw,mh=mon.getSize()
    if right then
      right.setCursorBlink(false)
      right.setTextScale(scale)
      rw,rh=right.getSize()
      assert(mw>=width/2 and rw>=width/2 and mh>=height and rh>=height,"Use two 8x6 Advanced Monitors")
      -- Flush to the seam. Put spare columns on the outer edges only.
      x,ry=mw-width/2+1,1+floor((rh-height)/2)
      right.setBackgroundColor(32768) right.clear()
    else
      if mw<width or mh<height then
        mon.setTextScale(0.5) mw,mh=mon.getSize()
      end
      assert(mw>=width and mh>=height,"Use an 8x6 Advanced Monitor")
      x=1+floor((mw-width)/2)
    end
    y=1+floor((mh-height)/2)
    mon.setBackgroundColor(32768) mon.clear()
    pal=nil
  end
  -- Keep controls legible even if the paused scene has no bright pixels.
  -- Reserve four ink slots in the still and remap those image colors.
  local ui={[0]=string.char(241,247,255),[1]=string.char(255,163,93),
    [9]=string.char(82,222,192),[15]=string.char(12,19,27)}
  local function still(p)
    local inks,remap={},{}
    for i=0,15 do
      local j=i*3+1
      inks[i+1]=ui[i] or p:sub(j,j+2)
      remap[i]=i
    end
    for i in pairs(ui) do
      local r,g,b=byte(p,3*i+1,3*i+3)
      local best=math.huge
      for j=1,16 do
        local a,c,d=byte(inks[j],1,3)
        local dist=(r-a)^2+2*(g-c)^2+(b-d)^2
        if dist<best then best=dist remap[i]=j-1 end
      end
    end
    local first,second={},{}
    for i=0,255 do
      first[string.char(i)]=("%x"):format(remap[floor(i/16)])
      second[string.char(i)]=("%x"):format(remap[i%16])
    end
    return table.concat(inks),first,second
  end
  local function draw(s,frozen)
    local p,fg,bg=s:sub(1,48),hi,lo
    if frozen then p,fg,bg=still(p) end
    if pal~=p then
      for i=0,15 do
        local j=3*i+1
        if not pal or p:sub(j,j+2)~=pal:sub(j,j+2) then
          local r,g,b=byte(p,j,j+2)
          mon.setPaletteColor(2^i,r/255,g/255,b/255)
          if right then right.setPaletteColor(2^i,r/255,g/255,b/255) end
        end
      end
      pal=p
    end
    local j=49
    if right then
      local half=width/2
      for row=0,height-1 do
        local c=s:sub(j+width,j+2*width-1)
        local f,b=c:gsub(".",fg),c:gsub(".",bg)
        mon.setCursorPos(x,y+row)
        mon.blit(s:sub(j,j+half-1),f:sub(1,half),b:sub(1,half))
        right.setCursorPos(1,ry+row)
        right.blit(s:sub(j+half,j+width-1),f:sub(half+1),b:sub(half+1))
        j=j+2*width
      end
      return
    end
    for row=0,height-1 do
      local c=s:sub(j+width,j+2*width-1)
      mon.setCursorPos(x,y+row)
      mon.blit(s:sub(j,j+width-1),c:gsub(".",fg),(c:gsub(".",bg)))
      j=j+2*width
    end
  end

  local paused=false
  local pos,origin,primed=0,nil,false
  local drawn,stalls,previous=0,0,-1
  local dfpwm
  local expected,missed=0,0
  local preview,barDirty,covered,preroll=false,false,false,false
  local function resync()
    stop()
  end
  local cleanupState={}
  local function decode(q,k)
    if pcm8 then return pcmBlock(q,k,cleanupState) end
    if q.made>=k and not q.pcm[k] then
      -- A rewind into a released PCM block replays this chunk's predictor.
      q.decoder=nil q.pcm={} q.made=0
    end
    if not q.decoder then
      dfpwm=dfpwm or require("cc.audio.dfpwm")
      q.decoder=dfpwm.make_decoder()
    end
    -- Bound catch-up CPU and keep only the two most recent PCM blocks.
    for j=q.made+1,min(k,q.made+2) do
      if audioReset and j>1 and (j-1)%audioReset==0 then q.decoder=dfpwm.make_decoder() end
      q.pcm[j]=cleanAudio(q.decoder(q.audio[j]),cleanupState,hissFilter) q.pcm[j-2]=nil q.made=j
    end
    return q.made>=k
  end
  local function stamp(t)
    if t>=3600000 then
      return ("%d:%02d:%02d"):format(floor(t/3600000),floor(t/60000)%60,floor(t/1000)%60)
    end
    return ("%02d:%02d"):format(floor(t/60000),floor(t/1000)%60)
  end
  local function barSize(h)
    return max(2,floor(h/16+0.5)),max(1,floor(h/40+0.5))
  end
  local function splitAt()
    return right and mw or floor(mw/2),mw+(right and rw or 0)
  end
  local function bar()
    local split,w=splitAt()
    local progress=min(1,pos/max(1,duration-1000/fps))
    local filled=1+floor(progress*(w-1))
    local function section(device,offset,n,h,isRight)
      local bh,th=barSize(h)
      local function paint(col,row,txt,fore,back)
        device.setCursorPos(col,row)
        device.blit(txt,fore:rep(#txt),back:rep(#txt))
      end
      local clock=stamp(pos).." / "..stamp(duration)
      local caption=isRight and "Volume" or (preview and "|| SEEKING" or "|| PAUSED")
      local title=" "..caption
      local endText=isRight and "Tap picture to play" or clock
      if n>=#title+#endText+15 then title=title.."  "..endText
      elseif not isRight then title=" "..clock end
      paint(1,h-bh-th,(title..(" "):rep(n)):sub(1,n-12),"0","f")
      paint(n-11,h-bh-th,"  Speakers  ","f","9")
      local length=max(0,min(n,filled-offset))
      local trackBG=("9"):rep(length)..("f"):rep(n-length)
      for j=h-bh-th+1,h-bh do
        device.setCursorPos(1,j)
        device.blit((" "):rep(length)..("-"):rep(n-length),("0"):rep(n),trackBG)
      end
      local function buttons(left,size,labels,playIndex)
        for i,label in ipairs(labels) do
          local start=left+floor((i-1)*size/#labels)
          local len=left+floor(i*size/#labels)-start
          local text=label:sub(1,len-1)
          local leading=floor((len-1-#text)/2)
          local line=(" "):rep(leading)..text..(" "):rep(len-1-leading-#text)
          local accent=i==playIndex and "9" or label=="Back" and "1" or "0"
          for j=1,bh do
            local row=h-bh+j
            paint(start,row,j==math.ceil(bh/2) and line or (" "):rep(len-1),"f",accent)
            paint(start+len-1,row," ","0","f")
          end
        end
      end
      if not isRight then buttons(1,split,{"<< 5s","> Play","5s >>"},2) end
      if isRight or not right then
        local level=not track and "Silent" or (#audio.list==0) and "No spkr" or
          (muted or vol==0) and "Muted" or (vol*10).."%"
        buttons(isRight and 1 or split+1,w-split,{"Vol -",level,"Vol +","Back"})
      end
    end
    section(mon,0,mw,mh,false)
    if right then section(right,mw,rw,rh,true) end
    covered=true barDirty=false
  end
  local function touch(side,col,row)
    if not paused or not covered then return "pause" end
    local second=right and side==rightName
    local h=second and rh or mh
    local bh,th=barSize(h)
    local px=col+(second and mw or 0)
    local split,w=splitAt()
    if row==h-bh-th and col>(second and rw or mw)-12 then return "speakers" end
    if row>h-bh then
      if px<=split then return ({"left","pause","right"})[math.ceil(px*3/split)] end
      return ({"down","mute","up","back"})[math.ceil((px-split)*4/(w-split))]
    elseif row>h-bh-th then
      return "seek",(px-1)/(w-1)*max(0,duration-1000/fps)
    end
    return "pause"
  end

  local function seek(ms)
    if not touched or not duration then return end
    local n=max(0,min(total-1,floor(ms*fps/1000+0.5)))
    pos=n*1000/fps
    current=1+floor(n/per)
    for i in pairs(queue) do if not inWindow(i) then release(i) end end
    loaded=current-1
    while queue[loaded+1] do loaded=loaded+1 end
    primed=false origin=nil previous=-1 expected=n
    preview=paused barDirty=paused preroll=true
    resync()
  end

  local function pump()
    if now()>=audio.nextScan and rescan() and paused then barDirty=true end
    if not chunks then return false end
    if not touched then
      if loaded<min(chunks,current+1) then return false end
      setup()
    end
    if paused then
      if preview and queue[current] then
        local f=max(0,min(total-1,current*per-1,floor(pos*fps/1000+0.5)))
        draw(queue[current][1+f%per],true)
        preview=false barDirty=true
      end
      if barDirty then bar() end
    end
    if preroll then
      local q=queue[current]
      if not q then return false end
      -- Restore the correct predictor before starting the clock after a jump.
      if track and #audio.list>0 and not decode(q,1+floor(pos/250)%blocks) then return false end
      preroll=false
    end
    if paused then return false end
    if not primed then
      if loaded<min(chunks,current+1) then return false end
      primed=true
    end
    local tick=now()
    origin=origin or tick-pos
    pos=min(duration,max(pos,tick-origin))
    while pos>=current*span and current<chunks do
      release(current)
      current=current+1
      if current>loaded then
        pos=(current-1)*span
        origin=nil primed=false stalls=stalls+1 resync()
        return false
      end
    end
    if pos>=duration then return true end
    local frame=min(total-1,current*per-1,floor((pos+min(12,200/fps))*fps/1000))
    if covered then
      mon.clear()
      if right then right.clear() end
      covered=false previous=-1
    end
    if frame~=previous then
      draw(queue[current][1+frame%per])
      -- Omit intentional jumps and redraws of the paused frame from FPS stats.
      if frame>=expected then
        missed=missed+frame-expected drawn=drawn+1 expected=frame+1
      end
      previous=frame
    end
    if track then audio.play(queue,blocks,decode,pos,origin) end
    return false
  end

  local lastStatus=0
  local function status(force)
    local tick=now()
    if not force and tick-lastStatus<350 then return end
    lastStatus=tick
    local state=paused and "Paused" or (primed and "Playing" or "Buffering")
    local ready=duration and max(0,min(duration,loaded*span)-pos)/1000 or 0
    local level=not track and "Silent" or (#audio.list==0) and "No speaker" or
      (vol==0 or muted) and "Muted" or ("%d spk %d%%"):format(#audio.list,vol*10)
    local a,b=fetching[1],fetching[2]
    local info=a and b and (a.."+"..b) or a or b
    local line=("%s %s/%s  %.1fs ready  %s"):format(state,stamp(pos),
      duration and stamp(duration) or "--:--",ready,not force and info and ("Fetch "..info) or level)
    if term and term.getSize and term.clearLine and term.write then
      local _,row=term.getCursorPos()
      term.setCursorPos(1,row) term.clearLine() term.write(line:sub(1,term.getSize()))
    elseif force then print(line) end
  end
  local function playback()
    status(true)
    timer=os.startTimer(0)
    while true do
      local e,a,b,c=os.pullEvent()
      if discard(e,a,b,c) then
        -- A request from the previous movie finished late.
      elseif e=="timer" and a==timer then
        timer=os.startTimer(paused and not preroll and 0.15 or 0)
        if pump() then
          print("")
          missed=missed+max(0,total-expected)
          summary=("Done: %.1f fps, %d skipped, %d stalls."):format(fps*drawn/max(1,drawn+missed),missed,stalls)
          return
        end
        status(false)
      elseif e=="speaker_audio_empty" then audio.dispatched(a)
      elseif e=="peripheral_detach" and (a==name or a==rightName) then error("Monitor detached",0)
      elseif e=="peripheral" or e=="peripheral_detach" then
        if rescan(e=="peripheral_detach" and a or nil) and paused then barDirty=true end
      elseif e=="monitor_resize" and touched and (a==name or a==rightName) then
        local w,h=(a==name and mon or right).getSize()
        if w~=(a==name and mw or rw) or h~=(a==name and mh or rh) then
          error("Display changed. Restart tv.",0)
        end
      elseif e=="key" or (e=="monitor_touch" and (a==name or a==rightName)) then
        local action,target
        if e=="monitor_touch" then
          if touched then action,target=touch(a,b,c) end
        elseif a==keys.q then action="quit"
        elseif a==keys.s and not b and touched then action="speakers"
        elseif a==keys.space and not b then action="pause"
        elseif a==keys.left then action="left"
        elseif a==keys.right then action="right"
        elseif a==keys.m and not b then action="mute"
        elseif a==keys.minus or a==keys.down then action="down"
        elseif a==keys.equals or a==keys.up then action="up" end
        if action=="quit" or action=="back" then
          backToLibrary=action=="back"
          print("") return
        elseif action=="speakers" and touched then
          paused=true origin=nil resync()
          preview=true barDirty=true
          pump()
          if timer then os.cancelTimer(timer) timer=nil end
          if right then
            local bh,th=barSize(rh)
            local text="Speaker controls on the left screen"
            local offset=math.max(0,floor((rw-#text)/2))
            local empty=(" "):rep(rw)
            local info=((" "):rep(offset)..text..empty):sub(1,rw)
            for row=rh-bh-th,rh do
              right.setCursorPos(1,row)
              right.blit(row==rh-bh and info or empty,("9"):rep(rw),("f"):rep(rw))
            end
          end
          local oldFilter=hissFilter
          local saved=mixer(mon,name,rightName)
          if oldFilter~=hissFilter then
            for _,q in pairs(queue) do q.decoder=nil q.pcm={} q.made=0 end
            cleanupState={}
          end
          mon.setBackgroundColor(32768) mon.clear()
          pal=nil preview=true barDirty=true covered=true
          if not saved then print("Speaker levels kept for this session only.") end
          timer=os.startTimer(0)
        elseif action=="pause" and touched then
          paused=not paused origin=nil resync()
          preview=paused barDirty=paused
        elseif action=="seek" then seek(target)
        elseif action=="left" then seek(pos-5000)
        elseif action=="right" then seek(pos+5000)
        elseif action=="mute" or action=="down" or action=="up" then
          master(action)
          if muted or vol==0 then resync() end
          barDirty=paused
        end
        if action then
          if paused and touched then pump() end
          if action=="pause" or action=="left" or action=="right" or action=="seek" then
            os.cancelTimer(timer)
            timer=os.startTimer(0)
          end
        end
        status(true)
      end
    end
  end
  print("Tap/Space pause | S speakers | M mute | +/- vol")
  print("Left/Right skip 5s | Q or Back returns")
  local ok,err=pcall(parallel.waitForAny,playback,download)
  stop() close(1) close(2)
  if not savePrefs() then print("Speaker levels kept for this session only.") end
  for url,expires in pairs(orphaned) do
    if now()>expires then orphaned[url]=nil end
  end
  for _,url in pairs(pending) do orphaned[url]=now()+60000 end
  if timer then pcall(os.cancelTimer,timer) end
  if touched then pcall(restore) end
  if restoreRight then pcall(restoreRight) end
  if not ok then
    local reason=tostring(err)
    if reason=="Terminated" then error(reason,0) end
    return false,reason
  end
  return true,summary,backToLibrary
end
-- MineTV 1.3I / monitor library. The catalog is plain data. No remote Lua runs.
local preset = "Nick76e/MC-Video-Decoder/main"
local host="https://raw.githubusercontent.com/"
local first,second=...
local floor,min,max=math.floor,math.min,math.max
local function source(s)
  s=s:match("^%s*(.-)%s*$")
  if s:sub(1,#host)==host then s=s:sub(#host+1) end
  s=s:gsub("/$",""):gsub("/index%.txt$",""):gsub("/catalog%.txt$","")
  s=s:gsub("^([^/]+/[^/]+)/refs/heads/","%1/")
  assert(#s<=1024 and s:match("^[a-zA-Z0-9%-]+/[^/]+/[^/]+") and not s:find("//",1,true),
    "Use OWNER/REPO/BRANCH or OWNER/REPO/BRANCH/Clips/FOLDER")
  for part in s:gmatch("[^/]+") do
    assert(part~="." and part~=".." and part:match("^[a-zA-Z0-9_.%-]+$"),
      "Use a plain GitHub path. No tokens or URL parameters.")
  end
  return s:match("^([^/]+/[^/]+/[^/]+)/*(.*)$")
end

local function parse(text)
  text=text:gsub("\r\n","\n")
  assert(text:sub(1,5)=="MTC1\n","Bad catalog header")
  local items,seen={},{}
  for line in text:sub(6):gmatch("[^\n]+") do
    local row,subtitle=line:match("^(.*)|([^|]*)$")
    -- Seven separators in the original rows. The eighth introduces a subtitle.
    local _,separators=line:gsub("|","")
    if separators<8 then row,subtitle=line,"" end
    assert(separators<=8 and #subtitle<=48 and not subtitle:find("[^ -~]"),"Invalid subtitle")
    local key,title,w,h,f,n,a,cover=row:match("^([%w_%-%.]+)|([^|]+)|(%d+)|(%d+)|(%d+)|(%d+)|([01])|?(%x*)$")
    assert(key and key~="." and key~=".." and #key<=64 and #title<=64 and not title:find("[^ -~]")
      and not seen[key] and #items<200,"Invalid catalog row")
    seen[key]=true
    w,h,f,n=tonumber(w),tonumber(h),tonumber(f),tonumber(n)
    local mode=modes[w]
    assert(mode and mode.h==h and f>=1 and f<=20 and n>0 and n<=24000000,"Invalid catalog dimensions")
    local t=floor(n/f+0.5)
    local duration=t>=3600 and ("%d:%02d:%02d"):format(floor(t/3600),floor(t/60)%60,t%60)
      or ("%d:%02d"):format(floor(t/60),t%60)
    local desc=("%s   %dx%d   %d fps   %s"):format(duration,2*w,3*h,f,a=="1" and "Sound" or "Silent")
    desc=desc.."   "..mode.label..(mode.panels==2 and " / Cinema" or " / 1 screen")
    items[#items+1]={key=key,panels=mode.panels,title=title,subtitle=subtitle,desc=desc,cover=#cover==384 and cover or nil}
  end
  return items
end

-- Only the menu requests change. GitHub may share a cache across query values,
-- so use its alternate branch URL for a manual refresh. Never send an ID or token.
local function getList(root,etag,manual,started)
  if not http or not http.get then return nil,"HTTP unavailable" end
  local headers={["Accept-Encoding"]="identity",["Cache-Control"]="no-cache, max-age=0",
    ["Pragma"]="no-cache"}
  local path,stamp
  if manual then
    path=root
    stamp=("r%.0f"):format(started)
  else
    path=root:gsub("/([^/]+)/$","/refs/heads/%1/")
    stamp=("%.0f"):format(floor(started/5000))
    if etag then headers["If-None-Match"]=etag end
  end
  local url=path.."Clips/catalog.txt?mtv="..stamp
  local r,reason,bad=http.get{url=url,binary=true,redirect=false,timeout=12,headers=headers}
  local resp=r or bad
  if not resp then return nil,reason or "No response" end
  local ok,items,tag,age=pcall(function()
    local status=resp.getResponseCode()
    if status==304 and etag and not manual then return false,etag end
    if status~=200 then return nil,"HTTP "..status end
    local parts,used={},0
    while true do
      local part=resp.read(min(8192,120001-used))
      if not part or #part==0 then break end
      used=used+#part
      assert(used<=120000,"Catalog too large")
      parts[#parts+1]=part
    end
    local hdr=resp.getResponseHeaders and resp.getResponseHeaders() or {}
    local e,seconds,proxyAge
    for k,v in pairs(hdr) do
      local key=tostring(k):lower()
      if key=="etag" then e=v
      elseif key=="source-age" then seconds=tonumber(v)
      elseif key=="age" then proxyAge=tonumber(v) end
    end
    if type(e)~="string" or #e>160 or e:find("[^ -~]") then e=nil end
    seconds=seconds or proxyAge
    if seconds and not (seconds>=0 and seconds<=86400) then seconds=nil end
    return parse(table.concat(parts)),e,seconds
  end)
  pcall(resp.close)
  if not ok then return nil,tostring(items) end
  return items,tag,age
end

local function library(m,other,root,fallback)
  local name=peripheral.getName(m)
  local scale,fg,bg=m.getTextScale(),m.getTextColor(),m.getBackgroundColor()
  local cx,cy=m.getCursorPos()
  local blink=m.getCursorBlink()
  local old={}
  for j=0,15 do old[j]={m.getPaletteColor(2^j)} end
  local function restore()
    m.setTextScale(scale)
    for j=0,15 do local p=old[j] m.setPaletteColor(2^j,p[1],p[2],p[3]) end
    m.setTextColor(fg) m.setBackgroundColor(bg)
    m.clear() m.setCursorPos(cx,cy) m.setCursorBlink(blink)
  end
  local ww,hh,wide,high,x0,y0,rows
  local items,selected,auto,etag={},1,true,nil
  local latestSource
  local mixing=false
  local status="Fetching library..."
  local function put(x,y,s,front,back)
    s=s:sub(1,wide-x+1)
    m.setCursorPos(x+x0,y+y0)
    m.blit(s,string.rep(front or "0",#s),string.rep(back or "f",#s))
  end
  local function bar(x,y,w,text,front,back)
    local left=floor(max(0,w-#text)/2)
    put(x,y,((" "):rep(left)..text..(" "):rep(w)):sub(1,w),front,back)
  end
  local function art(hex,y)
    if not hex then
      for row=0,5 do bar(3,y+row,16,row==2 and "  >  " or "","9","7") end
      return
    end
    for row=0,5 do
      local a,b,c="","",""
      for i=0,15 do
        local j=1+(row*16+i)*4
        local mask=tonumber(hex:sub(j,j+1),16)%32
        a=a..string.char(128+mask)
        b=b..hex:sub(j+2,j+2):lower()
        c=c..hex:sub(j+3,j+3):lower()
      end
      m.setCursorPos(x0+3,y0+y+row) m.blit(a,b,c)
    end
  end
  local function startPage() return floor((selected-1)/rows)*rows+1 end
  local function footer()
    if mixing then return end
    local y=high-3
    bar(1,y-1,wide,"","8","f")
    put(2,y-1,status:sub(1,wide-2),"8")
    local pages=max(1,math.ceil(#items/rows))
    local label={"< Prev",("Page %d/%d"):format(math.ceil(selected/rows),pages),"Next >","Refresh",auto and "Auto 5s ON" or "Auto 5s OFF","Home"}
    for i=1,6 do
      local x=1+floor((i-1)*wide/6)
      local span=floor(i*wide/6)-x
      local color=i==6 and "2" or (i==4 or (i==5 and auto)) and "9" or "b"
      for j=0,2 do bar(x,y+j,span,j==1 and label[i] or "",color=="b" and "0" or "f",color) end
    end
  end
  local function show()
    if mixing then return end
    m.setBackgroundColor(32768) m.clear()
    bar(1,1,wide,"","0","e")
    bar(1,2,wide,"","0","e")
    bar(1,3,wide,"","0","e")
    put(3,2," > MINE TV ","f","1")
    put(16,2,"VIDEO LIBRARY","0","e")
    local tag=other and "TWO PANELS" or "ONE PANEL"
    put(wide-#tag-2,2,tag,"9","e")
    put(3,5,"Tap a video to play","8")
    bar(wide-14,5,15,"Speakers [S]","f","9")
    if #items==0 then bar(1,9,wide,status:find("Fetching") and "Loading..." or "No movies listed yet","8") end
    local start=startPage()
    for k=start,min(#items,start+rows-1) do
      local item=items[k]
      local y=6+(k-start)*7
      local back=selected==k and "b" or "e"
      for j=0,5 do
        bar(2,y+j,wide-2,"","0",back)
        if selected==k then put(2,y+j," ","1","1") end
      end
      art(item.cover,y)
      put(21,y+1,item.title:sub(1,wide-30),"0",back)
      local extra=item.subtitle and item.subtitle~=""
      if extra then put(21,y+2,item.subtitle:sub(1,wide-23),"9",back) end
      local desc=item.desc
      if #desc>wide-23 then desc=desc:gsub("   "," ") end
      put(21,y+(extra and 4 or 3),desc:sub(1,wide-23),"8",back)
      put(wide-7,y+1," PLAY ","f",selected==k and "1" or "9")
    end
    footer()
  end
  local function setup()
    m.setCursorBlink(false) m.setTextScale(1)
    ww,hh=m.getSize()
    if ww<62 or hh<19 then m.setTextScale(0.5) ww,hh=m.getSize() end
    assert(ww>=62 and hh>=19,"Connect a larger Advanced Monitor")
    wide,high=min(ww,92),min(hh,54)
    x0,y0=floor((ww-wide)/2),floor((hh-high)/2)
    rows=max(1,floor((high-9)/7))
    for j=1,16 do m.setPaletteColor(2^(j-1),inks[j]) end
    show()
  end
  local function openMenu(initial)
    local wanted,busy,choice,timer=initial,false,nil,nil
    local function arm(delay)
      if timer then os.cancelTimer(timer) timer=nil end
      if auto and not busy then timer=os.startTimer(delay or 5) end
    end
    local manual,queued=false,false
    local function reload(byHand)
      if busy then
        -- Coalesce taps during the automatic check into one forced refresh.
        if byHand and not manual and not queued and not choice then
          queued=true
          status="Refresh queued..." footer()
        end
        return
      end
      if wanted then manual=manual or byHand or false return end
      manual=byHand or false
      wanted=true os.queueEvent("minetv_refresh")
    end
    local function input()
      arm()
      while true do
        local e,a,b,c=os.pullEvent()
        local pick,redraw=false,false
        if discard(e,a,b,c) then
          -- Closed by discard.
        elseif e=="timer" and a==timer then timer=nil reload()
        elseif e=="peripheral_detach" and a==name then error("Monitor disconnected",0)
        elseif e=="monitor_resize" and a==name then
          local w,h=m.getSize() if w~=ww or h~=hh then setup() end
        elseif e=="key" or (e=="monitor_touch" and a==name) then
          if e=="monitor_touch" then
            local x,y=b-x0,c-y0
            a=nil
            if x>=1 and x<=wide then
              if y>=4 and y<=5 and x>=wide-14 then a=keys.s
              elseif y>=high-3 and y<=high then
                for j=1,6 do
                  if x<=floor(j*wide/6) then
                    a=({keys.left,false,keys.right,keys.r,keys.a,keys.q})[j] break
                  end
                end
              elseif y>=6 and y<6+rows*7 and (y-6)%7<6 then
                local index=startPage()+floor((y-6)/7)
                if items[index] then selected=index pick=true end
              end
            end
          end
          if a==keys.q then return
          elseif a==keys.s and not (e=="key" and b) and not choice then
            mixing=true
            if timer then os.cancelTimer(timer) timer=nil end
            local saved=mixer(m,name,other and peripheral.getName(other))
            mixing=false
            if not saved then status="Levels kept for this session only." end
            setup() arm()
          elseif a==keys.a then auto=not auto arm() footer()
          elseif a==keys.r then reload(true)
          elseif a==keys.enter or a==keys.space then pick=true
          elseif a==keys.up then selected=max(1,selected-1) redraw=true
          elseif a==keys.down then selected=max(1,min(#items,selected+1)) redraw=true
          elseif a==keys.left then selected=max(1,selected-rows) redraw=true
          elseif a==keys.right then selected=max(1,min(#items,selected+rows)) redraw=true end
          if pick and items[selected] then
            choice=items[selected]
            if not busy then return end
            status="Starting "..choice.title.."..." footer()
          elseif redraw then show() end
        end
      end
    end
    local function sync()
      while true do
        if not wanted then os.pullEvent("minetv_refresh") end
        if wanted then
          busy=true wanted=false arm()
          local previousStatus=status
          if manual or initial then
            status=manual and "Refreshing from GitHub..." or "Checking for new movies..."
            footer()
          end
          local started=os.epoch("utc")
          local ok,data,tag,age=pcall(getList,root,etag,manual,started)
          initial=false busy=false
          if choice then return end
          if not ok and tostring(data)=="Terminated" then error(data,0) end
          if not ok or data==nil then
            local err=tostring(ok and tag or data)
            if err:find("429") or err:find("403") or err:find("not permitted",1,true) then auto=false end
            status="Refresh failed. "..err
            if #items==0 and fallback~="" then
              items={{key=fallback,title=fallback=="park" and "Park Walk" or fallback,desc="Paired movie  /  catalog offline"}}
            end
            show()
          else
            -- Estimate when GitHub cached the response using the same clock for
            -- both paths. Ages are in whole seconds. 304 has no new menu.
            local source=age and started-age*1000
            local older=data and source and latestSource and source+1000<latestSource
            if older then
              data=false
            elseif data then
              if source then latestSource=max(source,latestSource or source)
              elseif not tag or tag~=etag then latestSource=nil end
              etag=tag
            end
            if data then
              local compatible,found={},false
              for _,it in ipairs(data) do
                if it.panels==(other and 2 or 1) then
                  compatible[#compatible+1]=it
                  if it.key==fallback then found=true end
                end
              end
              if fallback~="" and not found then
                table.insert(compatible,1,{key=fallback,title="This export",desc=fallback})
              end
              data=compatible
            end
            local count=data and #data or #items
            status=("Library checked. %d %s."):format(count,count==1 and "movie" or "movies")
            if older and (not tag or tag~=etag) then
              status="Older GitHub copy ignored. Keeping the current list."
            elseif manual and age then
              status=status..(" Cache age %.0fs."):format(age)
            end
            if not manual and (previousStatus:find("^Done:") or previousStatus:find("^Playback failed")) then
              status=previousStatus
            end
            if data then
              local key=items[selected] and items[selected].key
              local same=#data==#items
              for i,v in ipairs(data) do
                local prior=items[i]
                if not prior or prior.key~=v.key or prior.title~=v.title or prior.subtitle~=v.subtitle or prior.desc~=v.desc or prior.cover~=v.cover then same=false end
              end
              items=data selected=1
              for i,v in ipairs(items) do if key==v.key then selected=i break end end
              if not same or #items==0 then show() elseif manual or previousStatus~=status then footer() end
            elseif manual or previousStatus~=status then footer() end
          end
          -- Never overlap requests. Give temporary failures a longer cooldown.
          local waitTime=max(1,5-(os.epoch("utc")-started)/1000)
          if queued and ok and data~=nil then
            manual,wanted=true,true
          else
            arm((not ok or data==nil) and 30 or waitTime)
          end
          queued=false
        end
      end
    end
    local ok,err=pcall(parallel.waitForAny,input,sync)
    if timer then os.cancelTimer(timer) end
    if not ok then error(err,0) end
    return choice
  end
  local function loop()
    setup()
    print("MineTV 1.3I  |  Video library  |  S speakers")
    print("Up/Down select | Enter play | R force refresh")
    print("A auto sync (5s) | Left/Right pages | Q Home")
    local initial=true
    while true do
      local item=openMenu(initial)
      if not item then return end
      initial=false
      status="Buffering "..item.title.."..." footer()
      print("Playing "..item.title)
      local ok,info=runMovie(root.."Clips/"..item.key.."/",m,other)
      status=(ok and "" or "Playback failed. ")..tostring(info)
      if ok then print(status) else printError(status) end
      setup()
    end
  end
  local ok,err=pcall(loop)
  silence()
  pcall(restore)
  if not ok then error(err,0) end
end
local exportLayout = 0
local function save(display)
  local scale=display.getTextScale()
  local fg,bg=display.getTextColor(),display.getBackgroundColor()
  local cx,cy=display.getCursorPos()
  local blink=display.getCursorBlink()
  local saved={}
  for i=0,15 do saved[i]={display.getPaletteColor(2^i)} end
  return function()
    display.setTextScale(scale)
    for i=0,15 do
      local p=saved[i]
      display.setPaletteColor(2^i,p[1],p[2],p[3])
    end
    display.setTextColor(fg) display.setBackgroundColor(bg)
    display.clear() display.setCursorPos(cx,cy) display.setCursorBlink(blink)
  end
end

local function now() return os.epoch("utc") end
local function wallPlayer(bus,role,pairNames,root,direct,ticket)
-- Cobalt counts the enclosing scopes while compiling nested functions.
-- Keep wall callbacks in private tables, scoped to this playback session.
local view,media,control,sync={},{},{},{}
local labels={"LEFT","CENTER","RIGHT"}
local lead=role==1
local testFPS=10
local function validKey(k)
  return type(k)=="string" and #k<=64 and k:match("^[%w_%-][%w_%.%-]*$")
end
local clips=host..root.."/Clips/"
local port=47160
local uid=os.getComputerID()
local boot=tostring(uid).."-"..tostring(now())
local modem,opened,side=bus.modem,false,bus.side
local panels,names,restore={},{},{}
-- The controller owns the menu on paired display 4 while the wall is idle.
-- During a movie the center renderer can lend its lower panel to the mixer.
local menuName,menuDisplay=pairNames[4],nil
local byte=string.byte
local function integer(v,a,b)
  return type(v)=="number" and v>=a and v<=b and v%1==0
end
function view.timecode(ms)
  local s=floor(ms/1000)
  return ("%02d:%02d:%02d"):format(floor(s/3600),floor(s/60)%60,s%60)
end
function view.fill(m,x,y,w,s,fg,bg)
  m.setTextColor(2^(fg or 0)) m.setBackgroundColor(2^(bg or 15))
  m.setCursorPos(x,y) m.write((s..(" "):rep(w)):sub(1,w))
end
function view.style(m)
  for i=0,15 do m.setPaletteColor(2^i,inks[i+1]) end
  m.setBackgroundColor(32768) m.setTextColor(1) m.setCursorBlink(false) m.clear()
end
function view.badge(j,sub)
  local m=panels[j]
  view.style(m)
  local line=labels[role].."    /    "..(j==1 and "TOP" or "BOTTOM")
  view.fill(m,57,37,52,"   MINE TV     /     WALL 06",9,14)
  view.fill(m,57,39,52,"   "..line,0,14)
  view.fill(m,57,41,52,"   "..names[j].."    /    PC "..uid,8,14)
  view.fill(m,57,43,52,"   "..sub,4,14)
end
function view.attach(a,j)
  local m=peripheral.wrap(a)
  if not m or not m.isColor or not m.isColor() or not m.setTextScale then
    return false,"Missing Advanced Monitor "..a
  end
  if role~=2 or j~=2 then restore[j]=save(m) end
  m.setTextScale(0.5)
  local w,h=m.getSize()
  if w~=164 or h~=81 then
    if restore[j] then restore[j]() restore[j]=nil end
    return false,a.." is "..w.."x"..h..". Use an 8x6 panel."
  end
  panels[j],names[j]=m,a
  return true
end
function view.pair()
  assert(modem,"Connect a wired modem to each computer")
  for j=1,2 do
    local ok,why=view.attach(pairNames[j],j)
    assert(ok,why)
    if role~=2 or j~=2 then view.badge(j,lead and "Library on lower center" or "Linked to left controller") end
  end
  if lead then
    menuDisplay=assert(peripheral.wrap(menuName),"Check bottom-center monitor")
    restore[3]=save(menuDisplay)
    menuDisplay.setTextScale(0.5)
    local w,h=menuDisplay.getSize()
    assert(w==164 and h==81,"Bottom-center must be an 8x6 Advanced Monitor")
  end
  if not modem.isOpen(port) then modem.open(port) opened=true end
  return true
end

-- Each computer holds at most three seconds of frames. Audio lives on column 1.
local queue,blocks,track,pos,dfpwm={},4,false,0,nil
local cleanupState={}
local function decode(q,k)
  if q.pcm8 then return pcmBlock(q,k,cleanupState) end
  if q.made>=k and not q.pcm[k] then
    -- A rewind into a released PCM block replays this chunk's predictor.
    q.decoder=nil q.pcm={} q.made=0
  end
  if not q.decoder then
    dfpwm=dfpwm or require("cc.audio.dfpwm")
    q.decoder=dfpwm.make_decoder()
  end
  -- Bound catch-up CPU and keep only the two most recent PCM blocks.
  for j=q.made+1,min(k,q.made+2) do
    q.pcm[j]=cleanAudio(q.decoder(q.audio[j]),cleanupState,hissFilter) q.pcm[j-2]=nil q.made=j
  end
  return q.made>=k
end
local hi,lo={},{}
for i=0,255 do
  hi[string.char(i)]=("%x"):format(floor(i/16))
  lo[string.char(i)]=("%x"):format(i%16)
end

local pal,dark,bright,drawn,previousImage=nil,15,0,-1,nil
function view.draw(s)
  local planar=type(s)=="table"
  local p=planar and s[1] or s:sub(1,48)
  if p~=pal then
    local low,high=1021,-1
    for i=0,15 do
      local j=i*3+1
      local r,g,b=byte(p,j,j+2)
      local v=r+2*g+b
      if v<low then low,dark=v,i end
      if v>high then high,bright=v,i end
      if not pal or p:sub(j,j+2)~=pal:sub(j,j+2) then
        panels[1].setPaletteColor(2^i,r/255,g/255,b/255)
        panels[2].setPaletteColor(2^i,r/255,g/255,b/255)
      end
    end
    pal=p
  end
  -- Updating the palette suffices when both character planes are unchanged.
  if planar then
    local prior=drawn>=0 and previousImage
    if not prior or s[2]~=prior[2] or s[3]~=prior[3] then
      local j=1
      for a=1,2 do
        local m=panels[a]
        for y=1,81 do
          local line,packed=s[2]:sub(j,j+163),s[3]:sub(j,j+163)
          if not prior or line~=prior[2]:sub(j,j+163) or packed~=prior[3]:sub(j,j+163) then
            m.setCursorPos(1,y)
            m.blit(line,packed:gsub(".",hi),(packed:gsub(".",lo)))
          end
          j=j+164
        end
      end
    end
    previousImage=s
  else
    previousImage=nil
    local j=49
    for a=1,2 do
      local m=panels[a]
      for y=1,81 do
        local packed=s:sub(j+164,j+327)
        m.setCursorPos(1,y)
        m.blit(s:sub(j,j+163),packed:gsub(".",hi),(packed:gsub(".",lo)))
        j=j+328
      end
    end
  end
end
-- Local moving calibration grid. The sweep crosses columns every 2 seconds.
function view.pattern(frame,fps,hz,lost)
  local sweep=floor(frame*82/fps)%492-(role-1)*164
  local scan=floor(frame*27/fps)%162
  for j,m in ipairs(panels) do
    for y=1,81 do
      local gy=y-1+(j-1)*81
      local c=gy==scan and 4 or ((y==1 or y==81) and 9 or (gy%9==0 and 7 or 15))
      local row=(("%x"):format(c)):rep(164)
      if c==15 then row=("7"..("f"):rep(19)):rep(8).."7fff" end
      row="9"..row:sub(2,163).."9"
      if sweep>=0 and sweep<164 then row=row:sub(1,sweep).."4"..row:sub(sweep+2) end
      m.setCursorPos(1,y) m.blit((" "):rep(164),("0"):rep(164),row)
    end
    view.fill(m,58,38,50,"  MINE TV    /    "..labels[role].."    /    "..(j==1 and "TOP" or "BOTTOM"),9,14)
    view.fill(m,58,40,50,("  %d FPS    /    FRAME %05d"):format(fps,frame+1),0,14)
    view.fill(m,58,42,50,"  "..names[j].."    /    PC "..uid,8,14)
    view.fill(m,58,44,50,("  %.1f drawn/s    /    %d missed"):format(hz,lost),4,14)
    view.fill(m,58,46,50,"  Tap the picture to pause",9,14)
  end
end
function media.manifest(s)
  assert(type(s)=="string" and #s<=128,"Invalid index size")
  local text,pcm8=audioFormat(s:gsub("\r\n","\n"))
  local span
  if text:sub(1,5)=="MTW3\n" then
    local tail=text:match(" (%d+)\n$")
    span=tonumber(tail)
    assert((span==5 or span==10 or span==12 or span==20 or span==30)
      and tostring(span)==tail,"Bad MTW3 bundle duration")
    text=text:gsub(" %d+\n$","\n")
  end
  local id,f,n,p,a,b=text:match("^MTW[123]\n(%x+) 492 162 (%d+) (%d+) (%d+) ([01]) ([01])\n$")
  f,n,p=tonumber(f),tonumber(n),tonumber(p)
  assert(id and #id==8 and (f==10 or f==15 or f==20) and p==f and n>=1 and n<=99999*p,
    "Use a six-screen Studio export (MTW1/2/3)")
  assert(not pcm8 or a=="1","PCM8 requires audio")
  return {id=id,f=f,n=n,count=math.ceil(n/f),duration=n*1000/f,a=a=="1",bezel=b=="1",index=s,
    pcm8=pcm8,blockBytes=pcm8 and 12000 or 1500,
    compressed=s:sub(1,4)~="MTW1",span=span}
end
function media.catalog(s)
  s=s:gsub("\r\n","\n")
  assert(s:sub(1,5)=="MTW1\n","Invalid six-screen catalog")
  local entries={}
  for line in s:sub(6):gmatch("[^\n]+") do
    local k,t,f,n,a,b,sub=line:match("^([^|]+)|([^|]+)|(%d+)|(%d+)|([01])|([01])|([^|]*)$")
    f,n=tonumber(f),tonumber(n)
    assert(validKey(k) and #t<=48 and #sub<=48 and not line:find("[^ -~]") and #entries<200
      and (f==10 or f==15 or f==20) and n>=1 and n<=99999*f,"Bad catalog entry")
    local info=view.timecode(n*1000/f).."    "..f.." fps    "..(a=="1" and "Sound" or "Silent")..
      (b=="1" and "    Bezel on" or "")
    entries[#entries+1]={key=k,title=t,sub=sub,info=info}
  end
  return entries
end
local function readN(response,n)
  local out=response.read(n)
  assert(out and #out>0 and #out<=n,"Short HTTP response")
  if #out==n then return out end
  local parts,got={out},#out
  while got<n do
    local s=response.read(n-got)
    assert(s and #s>0 and #s<=n-got,"Short HTTP response")
    parts[#parts+1]=s got=got+#s
  end
  return table.concat(parts)
end

function media.readText(r,limit)
  local parts,n={},0
  while n<=limit do
    local s=r.read(limit+1-n)
    if not s or #s==0 then return table.concat(parts) end
    n=n+#s parts[#parts+1]=s
  end
  error("Text response too large",0)
end
-- MTW2. Chunks are independently seekable. The first frame is a keyframe.
-- All control data is bounded before expansion. No code is loaded from clips.
local function u16(s,p)
  local a,b=byte(s,p,p+1)
  assert(b,"Short video record")
  return a*256+b
end
-- Release the private decoder names before compiling the event handlers.
do
local function expandPlane(s,prior,length)
  if #s==length then return s end
  if #s==0 then return assert(prior,"Missing keyframe plane") end
  assert(#s<length,"Oversized column plane")
  local last=u16(s,1)+2
  assert(last<=4482 and last<#s,"Bad run directory")
  local p=last+1
  local symbols=byte(s,p)
  p=p+1
  local literals
  if symbols>0 then
    local dict={}
    for j=1,symbols do
      local key=s:sub(p,p)
      local n=byte(s,p+1)
      assert((n==2 or n==4) and p+1+n<=#s and not dict[key],"Bad phrase")
      dict[key]=s:sub(p+2,p+1+n)
      p=p+2+n
    end
    literals=s:sub(p):gsub(".",dict)
  else literals=s:sub(p) end
  assert(#literals<=length,"Too many literals")
  if last==2 then
    assert(#literals==length,"Short literals")
    return literals
  end
  local out,at,used,ops={},0,0,0
  p=3
  while p<=last do
    ops=ops+1
    local skip=byte(s,p)
    p=p+1
    if skip==255 then skip=u16(s,p) p=p+2 end
    local tag=byte(s,p)
    assert(tag and ops<=640,"Bad run count")
    p=p+1
    local n=tag%128
    if n==127 then n=u16(s,p) p=p+2 end
    assert(n>0 and at+skip+n<=length and used+skip<=#literals,"Bad run bounds")
    if skip>0 then
      out[#out+1]=literals:sub(used+1,used+skip)
      used,at=used+skip,at+skip
    end
    if tag>=128 then
      assert(prior,"Delta in keyframe")
      out[#out+1]=prior:sub(at+1,at+n)
    else
      out[#out+1]=s:sub(p,p):rep(n)
      p=p+1
    end
    at=at+n
  end
  assert(p==last+1 and at+#literals-used==length,"Incomplete run data")
  out[#out+1]=literals:sub(used+1)
  return table.concat(out)
end

-- 256 local 4 x 2 character tiles, shared for just this second. Four small
-- native table expansions rebuild the two rows of characters and inks.
local function tiles(q,payload,k,previous)
  local p=51
  if k==1 then
    assert(#payload>=4147,"Missing tile table")
    local book={{},{},{},{}}
    for i=0,255 do
      local key=string.char(i)
      for part=1,4 do
        book[part][key]=payload:sub(p,p+3)
        p=p+4
      end
    end
    q.book=book
  end
  assert(q.book,"Missing tile keyframe")
  local map=expandPlane(payload:sub(p),q.map,3321)
  local pal=payload:sub(1,48)
  if q.map==map then return {pal,previous[2],previous[3]} end
  q.map=map
  local result={pal}
  for j=1,3,2 do
    local top=map:gsub(".",q.book[j])
    local bottom=map:gsub(".",q.book[j+1])
    local lines={}
    for y=1,13284,164 do
      lines[#lines+1]=top:sub(y,y+163)
      lines[#lines+1]=bottom:sub(y,y+163)
    end
    result[#result+1]=table.concat(lines)
  end
  return result
end
-- Extra MTW2 frame tags for reversible coding. Tables and residuals
-- refer only to the current column and current second.
-- Independent per-second canonical codebooks, with a bounded 11-bit prefix.
-- Literal groups may contain several bytes. A control copies an aligned run
-- from the preceding frame, or repeats the preceding byte of this plane.
local huffFrame
do
  local floor,byte,sub,concat=math.floor,string.byte,string.sub,table.concat
  local pow={}
  for i=0,31 do pow[i]=2^i end
  local function build(s,p)
    local code,counts,units,first,unit={},{},{},{},{}
    local tree={code,counts,units,first,unit}
    local lengths={}
    for v=0,351,2 do
      local pair=byte(s,p)
      local a,b=floor(pair/16),pair%16
      assert(a<=11 and b<=11,"Bad code length")
      lengths[v],lengths[v+1]=a,b
      p=p+1
    end
    local slot=0
    for bits=1,11 do
      local n=pow[11-bits]
      for v=0,351 do
        if lengths[v]==bits then
          local t
          if v<256 then t=string.char(v)
          elseif v<320 then t=v-255
          else t=319-v end
          assert(slot+n<=2048,"Oversubscribed code")
          for j=slot,slot+n-1 do
            first[j],unit[j]=t,bits
          end
          slot=slot+n
        end
      end
    end
    assert(slot==2048 or slot==1024 and unit[0]==1,"Incomplete code")
    for j=0,slot-1 do
      local v,len=first[j],unit[j]
      local size=0
      if type(v)=="string" then
        size=1
        while len<11 do
          local h=(j*pow[len])%2048
          local b=unit[h]
          if not b or len+b>11 or type(first[h])~="string" then break end
          v,len,size=v..first[h],len+b,size+1
        end
      end
      code[j],counts[j],units[j]=v,size,len
    end
    return tree
  end
  function huffFrame(q,payload,k,prev)
    local p=51
    if k==1 then
      assert(#payload>=404,"Short codebook")
      q.huff={build(payload,51),build(payload,227)}
      p=403
    end
    assert(q.huff,"Missing codebook")
    local result={payload:sub(1,48)}
    local cache={}
    local source=payload.."\0\0\0\0"
    for plane=1,2 do
      local tree=q.huff[plane]
      local code,counts,units,first,unit=tree[1],tree[2],tree[3],tree[4],tree[5]
      local prior=prev and prev[plane+1]
      local at,num,acc,bits=0,0,0,0
      local parts=cache
      while at<26568 do
        if bits<11 then
          local x,y=byte(source,p,p+1)
          acc=(acc%pow[bits])*65536+x*256+y
          bits,p=bits+16,p+2
        end
        local key=floor(acc/pow[bits-11])%2048
        local text,count=code[key],counts[key]
        num=num+1
        bits=bits-units[key]
        if count>0 then
          if at+count>26568 then
            text,count=first[key],1
            bits=bits+units[key]-unit[key]
          end
          parts[num]=text
          at=at+count
        else
          local n=text>0 and text or -text
          if text==64 or text==-32 then
            if bits<16 then
              local x,y=byte(source,p,p+1)
              acc=(acc%pow[bits])*65536+x*256+y
              bits,p=bits+16,p+2
            end
            bits=bits-16
            n=floor(acc/pow[bits])%65536
          end
          assert(n>0 and at+n<=26568,"Bad copy size")
          if text>0 then
            assert(prior,"Delta on first frame")
            parts[num]=sub(prior,at+1,at+n)
          else
            assert(num>1,"Missing run head")
            parts[num]=parts[num-1]:sub(-1):rep(n)
          end
          at=at+n
        end
      end
      -- Each plane ends on a byte boundary. Zero padding also lets the
      -- final 11-bit lookup see the next plane without consuming it.
      local whole=floor(bits/8)
      assert(floor(acc/pow[whole*8])%pow[bits%8]==0,"Bad padding")
      p=p-whole
      result[plane+1]=concat(parts,"",1,num)
    end
    assert(p==#payload+1,"Bad frame size")
    return result
  end
end

local deepDecode
do
local deepG,deepC={},{}
local nextG,nextC,lastG,lastC={},{},nil,nil
function deepDecode(payload,prev)
  local floor=math.floor
  local byte,sub,char,unpack=string.byte,string.sub,string.char,table.unpack or unpack
  local lens={43,43,43,43,26,26,26,26,25,22}
  local codes,starts,freq={},{},{}
  local pos=51
  for i=1,10 do
    local count=byte(payload,pos)
    pos=pos+1
    assert(count and count<=lens[i],"Bad model size")
    local at=(i-1)*256
    local stop=at+256
    for j=1,count do
      local code,f=byte(payload,pos,pos+1)
      pos=pos+2
      assert(f and code<lens[i] and at+f<stop,"Bad model record")
      for k=at,at+f do
        codes[k]=code
        starts[k]=k-at
        freq[k]=(f+1)/256
      end
      at=at+f+1
    end
    assert(count==0 or at==stop,"Incomplete model")
  end
  local a,b,d=byte(payload,pos,pos+2)
  pos=pos+3
  assert(d,"Short state")
  local z=a*65536+b*256+d
  assert(z>=32768 and z<8388608,"Bad state")
  local function take(base)
    local r=z%256
    local k=r+base
    z=(z-r)*freq[k]+starts[k]
    if z<32768 then
      z=z*256+byte(payload,pos)
      pos=pos+1
    end
    return codes[k]
  end
  local g,c,gl,cl=deepG,deepC,{},{}
  local pg,pc=prev and prev[2],prev and prev[3]
  local priorG,priorC=nextG,nextC
  if pg and (pg~=lastG or pc~=lastC) then
    for k=1,26568 do priorG[k],priorC[k]=byte(pg,k),byte(pc,k) end
  end
  lastG,lastC=nil,nil
  local l,m,last=32,0,0
  local i=1
  while i<=26568 do
    local p,q=l,m
    if pg then p,q=priorG[i],priorC[i] end
    local r=z%256
    local k=r+(p==32 and 256 or 0)+last
    z=(z-r)*freq[k]+starts[k]
    if z<32768 then z=z*256+byte(payload,pos) pos=pos+1 end
    local code=codes[k]
    if code<5 then
      local n=code
      if n==0 then
        local h=take(2048)
        n=5
        while h==0 do
          n=n+128
          assert(n<=26568,"Run overflow")
          h=take(2048)
        end
        local t=take(2048)
        assert(h<=8 and t>=9,"Bad run")
        n=n+(h-1)*16+t-9
      end
      if n==1 then
        l,m=p,q
        g[i],c[i]=l,m
      else
        local to=i+n-1
        assert(to<=26568,"Run overflow")
        if pg then
          for j=i,to do g[j],c[j]=priorG[j],priorC[j] end
          l,m=g[to],c[to]
        else
          for j=i,to do g[j],c[j]=l,m end
        end
      end
      last=512
      i=i+n
    else
      last=0
      local u,v=g[i-164] or 32,c[i-164] or 0
      if code==6 then l,m=u,v
      elseif code>=7 then
        if code==7 then l=p
        elseif code==8 then l=32
        elseif code==10 then l=u
        elseif code>=11 then l=117+code end
        r=z%256
        k=r+1024+(l==32 and 256 or 0)+(p==32 and 512 or 0)
        z=(z-r)*freq[k]+starts[k]
        if z<32768 then z=z*256+byte(payload,pos) pos=pos+1 end
        local b=codes[k]
        if b==0 then m=q
        elseif b==2 then m=v
        elseif b==3 then m=(q%16)*16+floor(q/16)
        elseif b>=4 then
          if b<20 then b=b-4
          elseif b==20 then b=q%16
          elseif b==21 then b=floor(q/16)
          elseif b==22 then b=m%16
          elseif b==23 then b=floor(m/16)
          elseif b==24 then b=v%16
          else b=floor(v/16) end
          local a=b
          if l~=32 then
            a=take(2304)
            if a==16 then a=floor(q/16)
            elseif a==17 then a=q%16
            elseif a==18 then a=floor(m/16)
            elseif a==19 then a=m%16
            elseif a==20 then a=floor(v/16)
            elseif a==21 then a=v%16 end
          end
          m=a*16+b
        end
      end
      g[i],c[i]=l,m
      i=i+1
    end
  end
  assert(pos==#payload+1 and z==32768,"Corrupted rANS stream")
  for j=1,26568,164 do
    gl[#gl+1]=char(unpack(g,j,j+163))
    cl[#cl+1]=char(unpack(c,j,j+163))
  end
  lastG,lastC=table.concat(gl),table.concat(cl)
  nextG,nextC,deepG,deepC=deepG,deepC,nextG,nextC
  return {sub(payload,1,48),lastG,lastC}
end
end

local function shifted(payload,prev)
  assert(prev and #payload>86,"Missing motion reference")
  local a,b={},{}
  for j=0,17 do
    local offset=u16(payload,51+2*j)-1024
    assert(offset>=-825 and offset<=825,"Bad motion offset")
    local p=(1476*j+offset)%26568+1
    local endPos=p+1475
    a[j+1],b[j+1]=prev[2]:sub(p,endPos),prev[3]:sub(p,endPos)
    if endPos>26568 then
      a[j+1]=a[j+1]..prev[2]:sub(1,endPos-26568)
      b[j+1]=b[j+1]..prev[3]:sub(1,endPos-26568)
    end
  end
  return deepDecode(payload:sub(1,50)..payload:sub(87),{false,table.concat(a),table.concat(b)})
end
local function unpackFrame(q,k)
  local payload,prev=q[k],q[k-1]
  if #payload==0 then return assert(prev,"Missing keyframe") end
  if #payload==53184 then
    local a,b={},{}
    for j=49,53184,328 do
      a[#a+1]=payload:sub(j,j+163)
      b[#b+1]=payload:sub(j+164,j+327)
    end
    return {payload:sub(1,48),table.concat(a),table.concat(b)}
  end
  local n=u16(payload,49)
  if n==65535 then return tiles(q,payload,k,prev) end
  if n==65534 then return deepDecode(payload,prev) end
  if n==65533 then return huffFrame(q,payload,k,prev) end
  if n==65532 then return shifted(payload,prev) end
  assert(n<=26568 and n+50<=#payload and not q.book,"Bad glyph length")
  local a=expandPlane(payload:sub(51,50+n),prev and prev[2],26568)
  local b=expandPlane(payload:sub(51+n),prev and prev[3],26568)
  return {payload:sub(1,48),a,b}
end

local function u32(s,p)
  return u16(s,p)*65536+u16(s,p+2)
end
function media.chunk(r,m,i)
  local h=readN(r,16)
  assert(h:sub(1,12)==(m.compressed and "MWD" or "MWC")..role..m.id and u32(h,13)==i,"Wrong column, ID or sequence")
  local n=min(m.f,m.n-(i-1)*m.f)
  local q={audio={},pcm={},made=0,pcm8=m.pcm8}
  if m.compressed then
    local lens=readN(r,n*2)
    q.n,q.next=n,1
    for k=1,n do
      local size=u16(lens,2*k-1)
      assert((size==0 and k>1) or (size>=50 and size<=53184),"Bad frame directory")
      q[k]=size==0 and "" or readN(r,size)
    end
  else
    for k=1,n do q[k]=readN(r,53184) end
  end
  if lead and m.a then
    local step=m.blockBytes
    for left=n*4*step/m.f,1,-step do q.audio[#q.audio+1]=readN(r,min(step,left)) end
  end
  assert((r.read(1) or "")=="","Extra bytes in column")
  return q
end
-- MTW3 wraps complete one-second GitHub Fit records. Keep compressed bytes
-- by second, and pass only the playback window to the regular MWD decoder.
function media.readBundle(r,m,first)
  local h=readN(r,16)
  assert(h:sub(1,12)=="MWB"..role..m.id and u32(h,13)==first,"Wrong bundle, column or ID")
  local count=min(m.span,m.count-first+1)
  local dir=readN(r,4*count)
  local parts={}
  for k=1,count do
    local i=first+k-1
    local n=min(m.f,m.n-(i-1)*m.f)
    local audioBytes=lead and m.a and n*4*m.blockBytes/m.f or 0
    local size=u32(dir,k*4-3)
    -- Fit may use a lossless keyframe instead of a tile book on simple shots.
    assert(size>=16+audioBytes and size<=4112+3373*n+audioBytes,"Bad bundle directory")
    local part=readN(r,size)
    local kind=part:sub(1,3)
    assert((kind=="MWR" or (kind=="MWD" and size>=16+2*n+50+audioBytes))
      and part:sub(4,12)==role..m.id and u32(part,13)==i,"Bad bundled second")
    parts[i]=part
  end
  assert((r.read(1) or "")=="","Extra bytes in bundle")
  return parts
end
local packedFit={}
do
  -- Fixed rANS models shared by Studio and the player. Build once, only if
  -- this renderer is sent a Fit+ packet. Decoding advances by one frame.
  local freq,delta,sym,chars
  local function init()
    local weights={
      330,151,46,41,36,35,29,23,23,18,18,15,13,13,11,9,8,6,7,4,4,3,3,2,1,1,1,1,1,1,1,1,1,1,166,
      247,1,87,67,54,44,37,31,27,23,20,17,15,13,11,9,8,7,5,5,4,3,2,2,2,1,1,1,1,1,1,1,1,1,274,
      783,89,17,15,11,10,9,8,6,6,5,4,4,4,3,2,2,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,26,
      458,1,81,62,49,39,32,26,21,18,16,13,11,9,7,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,143,
      719,114,21,17,15,12,10,9,8,7,8,7,4,4,5,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,38,
      450,1,83,62,50,39,31,26,22,18,15,13,11,9,7,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,149,
      977,10,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,3,
      857,1,26,20,15,12,9,8,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,31,
      456,221,53,45,27,29,19,21,12,14,7,13,11,4,3,9,2,1,4,2,4,2,1,1,2,1,1,1,1,1,1,1,1,1,52,
      424,1,102,78,64,46,36,27,24,18,17,15,11,9,9,6,5,4,4,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,104,
      738,137,21,15,14,16,6,7,8,4,5,5,5,5,5,2,1,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,12,
      674,1,86,56,40,31,21,14,12,8,8,6,5,4,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,33,
      712,165,23,16,14,14,11,7,2,5,5,6,3,4,3,2,1,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,13,
      710,1,77,53,37,27,17,13,11,8,6,6,4,4,3,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,26,
      961,23,3,2,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,2,
      926,1,22,15,10,7,5,3,3,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,5,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      1,1,102,36,27,21,16,13,11,10,9,9,9,8,7,8,8,8,9,8,8,9,8,8,8,8,8,8,9,9,10,10,10,10,580,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      18,18,52,18,18,18,18,52,18,18,18,17,17,17,17,52,17,52,17,52,17,17,17,17,17,17,52,17,17,17,17,17,17,17,227,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      1,1,55,14,11,10,9,9,7,3,6,1,5,1,5,5,5,6,4,3,1,2,2,1,2,4,1,2,1,1,1,1,1,1,842,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,650,
      242,65,56,45,39,34,29,26,23,21,19,17,16,14,13,12,11,10,9,8,7,7,6,5,5,4,4,3,3,3,2,2,2,2,260,
      361,1,75,61,49,42,36,32,27,24,21,19,16,14,12,11,9,8,7,6,5,5,4,4,3,3,2,2,2,2,1,1,1,1,157,
      424,100,53,42,35,30,25,22,19,17,15,14,12,11,9,8,8,6,6,5,5,4,4,3,2,2,2,2,2,1,1,1,1,1,132,
      554,1,66,53,41,35,29,24,21,18,16,13,11,10,8,7,6,5,4,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,77,
      423,99,52,42,35,29,25,22,19,17,15,14,12,11,10,8,8,7,6,5,4,4,3,3,3,2,2,2,1,1,1,1,1,1,136,
      556,1,68,51,42,34,28,24,21,18,15,13,11,10,8,7,6,5,4,4,3,2,2,2,2,1,1,1,1,1,1,1,1,1,78,
      546,120,40,33,27,22,19,17,15,13,12,10,9,8,7,6,5,5,4,3,3,2,2,2,2,1,1,1,1,1,1,1,1,1,83,
      686,1,53,41,32,27,22,18,15,13,11,9,8,7,5,4,4,3,3,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,45,
      385,98,68,51,45,37,31,26,21,18,16,13,13,11,9,9,8,6,6,6,5,4,4,3,3,3,2,2,2,2,1,1,1,1,113,
      567,1,82,62,48,39,30,24,19,16,14,12,11,10,7,5,5,5,4,4,3,2,2,1,1,1,1,1,1,1,1,1,1,1,41,
      581,123,51,41,30,25,20,16,13,11,9,8,7,6,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,44,
      764,1,59,41,29,21,17,13,11,8,7,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,11,
      572,126,53,43,32,25,20,16,14,11,9,8,7,6,5,4,4,3,3,2,2,2,2,1,1,1,1,1,1,1,1,1,1,1,44,
      768,1,58,41,30,21,16,12,9,8,7,6,5,4,4,3,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,11,
      684,137,36,28,20,16,13,10,8,6,6,5,4,3,3,2,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,23,
      882,1,34,23,15,12,8,6,5,4,3,3,2,2,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,4,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      1,1,96,38,28,21,16,14,12,10,9,8,9,8,8,8,8,8,8,8,8,8,8,8,8,9,8,9,9,9,10,10,10,11,580,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      66,10,10,28,28,10,10,10,10,9,9,9,9,9,28,9,28,9,9,9,28,9,9,9,9,9,9,9,9,9,9,9,9,9,560,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      2,1,63,19,12,13,5,7,5,4,4,5,3,3,4,5,1,6,1,3,4,1,1,1,1,1,1,1,1,1,1,2,1,1,840,
      30,30,30,30,30,30,30,30,30,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,29,
      24,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,736,
    }
    freq,delta,sym,chars={},{},{},{}
    for c=0,63 do
      local offset=0
      for j=0,34 do
        local n=weights[35*c+j+1]
        for d=offset,offset+n-1 do
          local p=1024*c+d
          freq[p],delta[p],sym[p]=n,d-offset,j
        end
        offset=offset+n
      end
      assert(offset==1024,"Invalid Fit+ model")
    end
    for j=0,255 do chars[j]=string.char(j) end
  end
  function packedFit.open(s,m,i,isLead)
    local n=min(m.f,m.n-(i-1)*m.f)
    local q={n=n,next=1,audio={},pcm={},made=0,pcm8=m.pcm8}
    local tail=#s-(isLead and m.a and n*4*m.blockBytes/m.f or 0)
    local at=17+2*n
    for k=1,n do
      local size=u16(s,15+2*k)
      assert((k==1 and size==4146 or k>1 and (size==50 or size==0))
        and (size==0 or u16(s,at+48)==65535),"Bad Fit+ header")
      q[k]=s:sub(at,at+size-1)
      at=at+size
    end
    assert(tail>=at+3 and byte(s,at)<=1 and byte(s,at+1)>0,"Bad Fit+ state")
    if not sym then init() end
    q.rans={source=s:sub(at+4,tail),ptr=1,base=byte(s,at)*32768,
      state=byte(s,at+1)*65536+u16(s,at+2),recent={},prev={},older={},work={},out={}}
    for j=tail+1,#s,m.blockBytes do q.audio[#q.audio+1]=s:sub(j,j+m.blockBytes-1) end
    return q
  end
  function packedFit.advance(q,k)
    local a=q.rans
    local state,s,ptr=a.state,a.source,a.ptr
    local base=a.base+(k==1 and 16384 or 0)
    local v,prev,older,r,out=a.work,a.prev,a.older,a.recent,a.out
    local byte,sub,floor=string.byte,string.sub,math.floor
    local freq,delta,sym,chars=freq,delta,sym,chars
    -- Carry the final 41 positions across the frame boundary. The encoder
    -- uses neighbors in the linear tile sequence, including on the first row.
    for j=-40,0 do v[j]=prev[3321+j] or 0 end
    for p=1,3321 do
      local t,t2=prev[p] or 0,older[p] or 0
      local l,u=v[p-1],v[p-41]
      local j=base+state%1024
      if t==t2 then j=j+1024 end
      if (prev[p-1] or 0)==l then j=j+2048 end
      if (prev[p-41] or 0)==u then j=j+4096 end
      if t==l or t==u then j=j+8192 end
      local code=sym[j]
      state=floor(state/1024)*freq[j]+delta[j]
      while state<65536 do state=state*256+byte(s,ptr) ptr=ptr+1 end
      local x
      if code==0 then x=t
      elseif code==1 then x=t2
      else
        local list=r[t] or ""
        if code==34 then
          x=byte(s,ptr) ptr=ptr+1
          r[t]=chars[x]..sub(list,1,31)
        elseif code==2 then x=byte(list,1)
        else
          x=byte(list,code-1)
          r[t]=chars[x]..sub(list,1,code-2)..sub(list,code)
        end
      end
      v[p]=x
      out[p]=chars[x]
    end
    local map=table.concat(out,"",1,3321)
    if #q[k]>0 then q[k]=q[k]..map
    else assert(q.map==map,"Invalid Fit+ repeat") end
    a.state,a.ptr=state,ptr
    a.older,a.prev,a.work=prev,v,older
    if k==q.n then assert(state==65536 and ptr==#s+1,"Corrupt Fit+ stream") end
  end
end
function media.fromBundle(part,m,i)
  if part:sub(1,3)=="MWR" then return packedFit.open(part,m,i,lead) end
  local p=1
  return media.chunk({read=function(n)
    local s=part:sub(p,p+n-1)
    p=p+#s
    return s
  end},m,i)
end
function media.nextFrame(q,k)
  if q.rans then packedFit.advance(q,k) end
  return unpackFrame(q,k)
end
end -- private decoder helpers
-- The host announces a future UTC start and a media offset. All three
-- machines derive their own frame number from the same anchor. No media or
-- executable code crosses the modem. A generation separates seeks and replays.
local movie,key,session
local mode,anchor,startAt,gen,seq="idle",0,0,0,0
local lastSeq,lastSeen,lastSend=-1,0,-10000
local peers={}
local problem,notice,hint=nil,"",""
local resultLine=""
local items,selected,menuDirty,nextPoll={},1,true,0
local menuHandoff=0
local pending,tries,waiting,staging={}, {}, {}, {}
local bundles={}
local indexKey,refreshing
local decodeStats={count=0,total=0,peak=0,method="MTW2"}
function view.decodeLine()
  local ds=decodeStats
  return ("%s   %.1f ms/frame   peak %d ms"):format(ds.method,ds.total/max(1,ds.count),ds.peak)
end
local framesShown,missed,stalls,lastFrame,rate=0,0,0,-1,0
local statsTime,statsFrames=0,0
local holding,barStamp,closed,linked=false,nil,false,false
local nextAudio=0
-- The lead requests the display and waits for a matching generation ACK.
-- Never let two computers draw on the same panel during a handoff.
local mix={pending=false,delegated=false}
function control.finishMixer()
  if mix.ui then
    local saved=mix.ui.finish()
    mix.ui=nil
    if not saved then print("Speaker levels kept for this session only.") end
    if mix.filter~=hissFilter then
      cleanupState={}
      for _,q in pairs(queue) do q.decoder=nil q.pcm={} q.made=0 end
    end
  end
  mix.pending=false
end
function control.position(t)
  if not movie then return 0 end
  -- Snap to the nearest nominal server tick to tolerate scheduling jitter
  -- between Lua machines. Derive time from the shared epoch on every frame.
  local elapsed=mode=="run" and max(0,50*floor((t-startAt+25)/50)) or 0
  return min(movie.duration,anchor+elapsed)
end
function control.current(ms)
  return min(movie.count,1+floor(ms/1000))
end
function control.firstOf(i)
  return i-(i-1)%movie.span
end
function control.trimBundles()
  local first=control.firstOf(control.current(pos))
  for i in pairs(bundles) do
    if i~=first and i~=first+movie.span then bundles[i]=nil end
  end
  return first
end
function control.through()
  if not movie then return 0 end
  if movie.test then return movie.count end
  local j=control.current(pos)
  while queue[j] do j=j+1 end
  return j-1
end
function control.newTimeline()
  if lead then control.finishMixer() end
  mix.delegated=false
  silence()
  cleanupState={}
  queue,tries,waiting,staging={},{},{},{}
  bundles={}
  previousImage=nil
  track=lead and movie and movie.a or false
  problem,pal,drawn,barStamp=nil,nil,-1,nil
  dark,bright=15,0
  statsTime,statsFrames,rate=now(),0,0
  decodeStats={count=0,total=0,peak=0,method="MTW2"}
  framesShown,missed,stalls,lastFrame=0,0,0,-1
  pos,lastSend,holding=0,-10000,false
  if movie and movie.test then for _,m in ipairs(panels) do view.style(m) end end
end
function control.transition(to,offset,at,hold)
  holding=hold==true
  mode,anchor,startAt=to,offset,at or 0
  pos=offset
  if to~="run" then silence() end
  if lead then gen=gen+1 end
  lastSend=-10000
  if barStamp and to=="run" then drawn=-1 barStamp=nil end
  lastFrame=-1
end
function control.speakers(t)
  if not movie or not lead then return end
  if mix.pending then
    control.finishMixer()
    control.transition("pause",anchor)
  elseif drawn>=0 and (mode=="run" or mode=="pause") then
    mix.pending=true
    mix.since=t
    mix.filter=hissFilter
    control.transition("pause",min(floor(control.position(t)),math.ceil(movie.duration)-1))
  end
end
function control.serviceMixer(t)
  if not mix.pending then return end
  local p=peers[2]
  local granted=p and p.session==boot and p.gen==gen and p.mixer==true and t-p.at<=1400
  if granted then
    if not mix.ui then mix.ui=mixer(menuDisplay,menuName,nil,true) end
    mix.since=t
  elseif t-mix.since>2000 then
    control.speakers(t)
    print("Check center renderer and install tv.lua 1.3I.")
  end
end
function control.library(note)
  -- Allow the center renderer to stop writing the shared menu panel.
  if lead and movie then menuHandoff=now()+400 end
  movie,key,indexKey=nil,nil,nil
  control.newTimeline()
  control.transition("idle",0)
  for j=1,2 do if role~=2 or j~=2 then view.badge(j,"Ready") end end
  notice,menuDirty,nextPoll=note or "",true,0
  if note and note~="Stopped" then resultLine=note end
end
function control.begin(folder,m)
  movie,key,indexKey=m,folder,nil
  control.newTimeline()
  control.transition("buffer",0)
  menuDirty=false
  for j=1,2 do view.badge(j,"Buffering    /    "..m.f.." fps") end
  print(("Wall 984x486   %d fps   %s"):format(m.f,m.test and "TEST" or folder))
end
function control.runTest(f)
  local s=("MTW1\n00000000 492 162 %d %d %d 0 0\n"):format(f,f*60,f)
  local m=media.manifest(s) m.test=true
  control.begin("",m)
end

-- Asynchronous HTTPS with two in-flight requests per machine. Stale handles
-- are still consumed and closed when a seek or menu change supersedes them.
function media.fail(job,reason)
  reason=tostring(reason):gsub("[%c]"," "):sub(-96)
  if job.kind=="list" then
    if direct and #items==0 then items[1]={key=direct,title="This export",info="Paired movie",sub=direct} end
    refreshing=false menuDirty=true
    notice="Catalog unavailable    /    "..reason
  elseif job.kind=="index" then
    indexKey=nil menuDirty=true notice="Index error    /    "..reason
  else
    local i=job.i
    if movie and movie.span then
      i=control.firstOf(i)
      bundles[i]=nil
    end
    tries[i]=(tries[i] or 0)+1
    if tries[i]<3 and not reason:find("not permitted",1,true) and not reason:match("HTTP 4%d%d") then
      waiting[i]=now()+750*tries[i]
      return
    end
    problem=("Part %d / %s"):format(i,reason)
    lastSend=-10000
  end
  print(reason)
end
function media.launch(url,kind,i)
  if pending[url] or (waiting[url] and pending[waiting[url]]) then return false end
  if orphaned[url] then
    if not waiting[url] then serial=serial+1 waiting[url]=url.."?replay="..serial end
    url=waiting[url]
    if pending[url] then return false end
  end
  local job={kind=kind,i=i,clip=movie,folder=indexKey}
  pending[url]=job
  local ok,queued,why=pcall(function()
    assert(http and http.request,"HTTP is unavailable")
    return http.request{url=url,binary=true,redirect=false,timeout=12,
      headers={["Accept-Encoding"]="identity"}}
  end)
  if not ok or queued==false then
    pending[url]=nil
    media.fail(job,ok and (why or "HTTP refused") or queued)
    return false
  end
  return true
end
function media.refresh(manual)
  if refreshing or indexKey or movie then return end
  nextPoll=now()+30000
  local url=clips.."catalog6.txt"
  if manual then
    url=host..root:gsub("^([^/]+/[^/]+)/","%1/refs/heads/").."/Clips/catalog6.txt"
  end
  refreshing,menuDirty=true,true
  if manual then notice="Refreshing..." end
  media.launch(url,"list")
end
function media.choose(k)
  if movie or indexKey or not validKey(k) then return end
  indexKey,notice,menuDirty=k,"Opening "..k,true
  nextPoll=now()+30000
  local url=clips..k.."/index.txt"
  if pending[url] then return end
  media.launch(url,"index")
end
function media.wanted(i)
  local j=control.current(pos)
  return i>=j and i<j+3 and i<=movie.count
end
function media.received(e,url,b,c)
  local job=pending[url]
  if not job then return end
  pending[url]=nil
  local r=c
  if e=="http_success" then r=b end
  local function useful()
    if job.kind=="list" then return true end
    if job.kind=="index" then return indexKey==job.folder end
    if not movie or movie~=job.clip then return false end
    if job.kind=="bundle" then
      local first=control.trimBundles()
      return job.i==first or job.i==first+movie.span
    end
    return media.wanted(job.i)
  end
  local function read()
    if not r then error(tostring(b),0) end
    local code=r.getResponseCode()
    if code~=200 then error("HTTP "..code,0) end
    if e=="http_failure" then error(tostring(b),0) end
    if job.kind=="list" then return media.catalog(media.readText(r,50000)) end
    if job.kind=="index" then return media.manifest(media.readText(r,128)) end
    if job.kind=="bundle" then return media.readBundle(r,movie,job.i) end
    return media.chunk(r,movie,job.i)
  end
  local active=useful()
  local ok,data
  if active then ok,data=pcall(read) end
  if r and r.close then pcall(r.close) end
  if not active then return end
  if not ok then media.fail(job,data) return end
  if job.kind=="list" then
    local old=items[selected] and items[selected].key
    items,refreshing,menuDirty=data,false,true
    selected=1
    if direct then
      local found=false
      for _,it in ipairs(items) do if it.key==direct then found=true end end
      if not found then table.insert(items,1,{key=direct,title="This export",info="Paired movie",sub=direct}) end
    end
    for j,v in ipairs(items) do if v.key==old then selected=j end end
    if not indexKey and not movie then
      notice=#items>0 and (#items.." six-screen titles    /    R refresh") or "No six-screen clips yet. Try T for the grid."
    end
  elseif job.kind=="index" then control.begin(job.folder,data)
  elseif job.kind=="bundle" then
    bundles[job.i],waiting[job.i]=data,nil
  else
    if data.next then staging[job.i]=data
    else queue[job.i]=data tries[job.i]=nil end
    waiting[job.i]=nil
    lastSend=-10000
  end
end
-- Spread decompression across the existing three-second window. A packet is
-- announced ready only after every reference and its soundtrack are valid.
function media.prepare(j)
  local since=now()
  local limit=mode=="run" and 2 or 6
  for pass=1,limit do
    local i=j
    while i<=j+2 and not staging[i] do i=i+1 end
    local q=staging[i]
    if not q then return end
    local k=q.next
    local ds,started=decodeStats,now()
    local ok,frame=pcall(media.nextFrame,q,k)
    if not ok then
      staging[i]=nil
      media.fail({kind="part",i=i},"Decode "..k.." / "..tostring(frame))
      return
    end
    local dt=max(0,now()-started)
    ds.count,ds.total,ds.peak=ds.count+1,ds.total+dt,max(dt,ds.peak)
    if #q[k]>=50 and #q[k]<53184 then
      local tag=u16(q[k],49)
      if tag==65534 or tag==65532 then ds.method="Deep"
      elseif tag==65533 and ds.method~="Deep" then ds.method="Huffman"
      elseif tag==65535 then ds.method=q.rans and "Fit+" or "GitHub Fit" end
    end
    q[k]=frame
    q.next=k+1
    if k==q.n then
      q.next,q.map,q.book,q.huff,q.rans=nil,nil,nil,nil,nil
      queue[i],staging[i],tries[i]=q,nil,nil
      lastSend=-10000
    end
    if now()-since>=(mode=="run" and 7 or 15) then return end
  end
end
function media.download(t)
  if not movie or movie.test or problem then return end
  local j=control.current(pos)
  for i in pairs(queue) do if not media.wanted(i) then queue[i]=nil end end
  for i in pairs(staging) do if not media.wanted(i) then staging[i]=nil end end
  local busy=0
  for _ in pairs(pending) do busy=busy+1 end
  if movie.span then
    -- Fetch the next file four seconds before the boundary. Seeks select
    -- the containing file directly, even in the last, partial bundle.
    local first=control.trimBundles()
    for start=first,min(j+4,movie.count),movie.span do
      if busy<2 and not bundles[start] and (waiting[start] or 0)<=t then
        local number=1+(start-1)/movie.span
        local url=clips..key.."/"..role..("/%05d.mtb"):format(number)
        if media.launch(url,"bundle",start) then busy=busy+1 end
      end
    end
    for i=j,min(j+2,movie.count) do
      local parts=bundles[control.firstOf(i)]
      if parts and not queue[i] and not staging[i] then
        local ok,data=pcall(media.fromBundle,parts[i],movie,i)
        if not ok then media.fail({kind="bundle",i=i},data) return end
        staging[i]=data
      end
    end
    return
  end
  for i=j,min(j+2,movie.count) do
    if busy>=2 then break end
    if not queue[i] and not staging[i] and (waiting[i] or 0)<=t then
      local bucket=movie.compressed and movie.count>3000 and ("/%03d"):format(floor((i-1)/1000)) or ""
      local url=clips..key.."/"..role..bucket..("/%05d.mtv"):format(i)
      if media.launch(url,"part",i) then busy=busy+1 end
    end
  end
end

-- Low-rate wired control. A dead link expires, stopping independent playback.
-- Frame counters report local blits. Minecraft clients can render fewer frames.
function sync.transmit(t,quit)
  seq=seq+1
  local msg={v="MTW1",codec=3,bundles=1,pcm8=true,role=role,uid=uid,boot=boot,root=root,gen=gen,seq=seq}
  if lead then
    msg.mode=quit and "quit" or mode
    msg.start,msg.offset=startAt,anchor
    msg.key,msg.index=key,movie and movie.index
    msg.test=movie and movie.test or false
    msg.hold=holding
    msg.center=peers[2] and peers[2].boot
    msg.right=peers[3] and peers[3].boot
    msg.volume=vol
    msg.muted=muted
    msg.mixer=mix.pending
  else
    msg.mixer=mix.delegated
    msg.top,msg.bottom=names[1],names[2]
    msg.session=session
    msg.through=control.through()
    if movie and movie.compressed then
      msg.avg=floor(decodeStats.total*10/max(1,decodeStats.count)+0.5)
      msg.skips=missed
    end
    msg.failure=problem
  end
  modem.transmit(port,port,msg)
  lastSend=t
end
function sync.status(t,i)
  local p=peers[i]
  if not p or t-p.at>1400 then return "Waiting for "..labels[i] end
  if p.root~=root then return labels[i].." has a different repository" end
  if movie and ((movie.pcm8 and p.pcm8~=true) or
      (movie.compressed and (p.codec~=3 or (movie.span and p.bundles~=1)))) then
    return "Update tv.lua on "..labels[i].." to v1.3I"
  end
  if p.session~=boot or p.gen~=gen then return "Syncing "..labels[i] end
  if p.failure then return labels[i].."  "..p.failure end
end
function sync.join(p,t)
  if p.boot==boot or p.uid==uid or p.role==1 then return end
  if not (safeName(p.top) and safeName(p.bottom) and p.top~=p.bottom
    and integer(p.through,0,99999)) then return end
  if p.failure and (type(p.failure)~="string" or #p.failure>150) then return end
  local old=peers[p.role]
  if old and old.boot~=p.boot and t-old.at<1400 then
    old.conflict=t return
  end
  if old and old.boot==p.boot and old.seq>=p.seq then return end
  if not old or old.boot~=p.boot then lastSend=-10000 end
  p.at,p.conflict=t,old and old.conflict
  peers[p.role]=p
end
function sync.follow(p,t)
  if p.role~=1 or p.root~=root then return end
  if (role==2 and p.center~=boot) or (role==3 and p.right~=boot) then return end
  if session and session~=p.boot and t-lastSeen<2000 then return end
  if session==p.boot and p.seq<=lastSeq then return end
  if p.mode=="quit" then if session==p.boot then closed=true end return end
  if p.mode~="idle" and p.mode~="run" and p.mode~="pause" and p.mode~="buffer" and p.mode~="seek" then return end
  local changed=session~=p.boot or p.gen~=gen or not linked
  if p.mode~="idle" then
    if not (validKey(p.key) or (p.test==true and p.key=="")) then return end
    if not integer(p.start,0,t+5000) or not integer(p.offset,0,99999000) then return end
    if not movie or movie.index~=p.index or key~=p.key or session~=p.boot then
      local ok,m=pcall(media.manifest,p.index)
      if not ok or p.offset>m.duration then return end
      m.test=p.test==true
      if m.test~=(p.key=="") then return end
      control.begin(p.key,m)
      changed=true
    end
    if p.offset>movie.duration then return end
  elseif movie then control.library() end
  session,lastSeen,lastSeq,linked=p.boot,t,p.seq,true
  if integer(p.volume,0,30) then vol=p.volume end
  muted=p.muted==true
  if changed then
    local handoff=p.mode=="pause" and p.mixer==true
    if mix.delegated and not handoff and movie then
      -- The mixer replaced the center palette and all of its bottom lines.
      -- Reblit even when the frame number hasn't changed.
      if role==2 then
        pal,drawn,previousImage=nil,-1,nil
        if movie.test then view.style(panels[2]) end
      end
      barStamp=nil
    end
    mix.delegated=handoff
    gen=p.gen
    control.transition(p.mode,p.offset,p.start,p.hold)
    pos=control.position(t)
  end
end
function sync.message(a,b,c,p,t)
  if a~=side or b~=port or c~=port or type(p)~="table" or p.v~="MTW1" then return end
  if not integer(p.role,1,3) or not integer(p.seq,1,1e12) or not integer(p.gen,0,1e12)
    or not integer(p.uid,0,1e12) or type(p.boot)~="string" or #p.boot>64 then return end
  if lead then sync.join(p,t) else sync.follow(p,t) end
end
function sync.ready(t)
  local seen={[names[1]]=true,[names[2]]=true}
  local earliest=control.through()
  for i=2,3 do
    local p=peers[i]
    local issue=sync.status(t,i)
    if issue then
      if p and p.failure and p.gen==gen and p.session==boot then problem=issue end
      return false,issue
    end
    if p.conflict and t-p.conflict<1500 then return false,"Two "..labels[i].." computers" end
    if seen[p.top] or seen[p.bottom] then return false,"Duplicate screen. Q and pair again." end
    seen[p.top],seen[p.bottom]=true,true
    earliest=min(earliest,p.through)
  end
  if mode=="seek" then return earliest>=control.current(pos),"Seeking all columns" end
  if mode=="buffer" then
    return earliest>=min(movie.count,control.current(pos)+1),"Buffering all columns"
  end
  return earliest>=movie.count or earliest*1000-pos>=350,"Waiting for column data"
end
-- The library is on the bottom-center monitor. During playback, every lower
-- monitor has the same touch targets so viewers can reach them from any seat.
local lastNotice
function view.menu()
  lastNotice=nil
  local m=menuDisplay
  view.style(m)
  local pg=floor((selected-1)/6)
  view.fill(m,7,5,152,"   MINE TV     /     SIX-SCREEN CINEMA                                       984 x 486     /     3 x 2",9,14)
  view.fill(m,7,7,152,"   "..resultLine,8)
  view.fill(m,7,9,152,"   "..notice,4)
  for j=0,5 do
    local ix=pg*6+j+1
    local row=items[ix]
    local y=14+j*9
    if row then
      local bg=ix==selected and 11 or 14
      for dy=0,6 do view.fill(m,7,y+dy,152,"",0,bg) end
      view.fill(m,10,y+2,60,(ix==selected and ">  " or "   ")..row.title,0,bg)
      view.fill(m,13,y+4,55,row.sub,8,bg)
      view.fill(m,74,y+2,80,row.info,9,bg)
      view.fill(m,74,y+4,80,row.key,8,bg)
    end
  end
  local buttons={"PREV","NEXT","REFRESH","TEST 10","TEST 15","TEST 20","HOME"}
  for i=1,7 do
    local text=buttons[i]
    local label=string.rep(" ",floor((20-#text)/2))..text
    for y=70,75 do view.fill(m,6+22*(i-1),y,20,y==72 and label or "",i==7 and 2 or 9,14) end
  end
  menuDirty=false
end
-- Each lower screen has a complete copy of the 164-position timeline.
-- Round to a source frame, then round milliseconds UP, including at 15 fps.
function view.scrubTime(x)
  local frame=floor((max(1,min(164,x))-1)*(movie.n-1)/163+0.5)
  return math.ceil(frame*1000/movie.f)
end
function view.bar()
  if role==2 and mix.delegated then return end
  local active=mix.pending or mix.delegated
  local s=mode..":"..vol..":"..tostring(muted)..":"..floor(pos)..":"..tostring(active)
  if s==barStamp then return end
  barStamp=s previousImage=nil
  local m=panels[2]
  local a,b=bright,dark
  if a==b then a,b=0,15 m.setPaletteColor(1,0xffffff) m.setPaletteColor(32768,0) pal=nil end
  local function button(x,y,w,text,fg,bg)
    view.fill(m,x,y,w,(" "):rep(max(0,floor((w-#text)/2)))..text,fg,bg)
  end
  if active then
    for y=67,81 do
      button(1,y,164,y==74 and "SPEAKERS    /    Use the bottom-center screen" or "",a,b)
    end
    return
  end
  local label=mode=="pause" and "PAUSED" or mode=="seek" and "SEEKING" or "BUFFERING"
  local level=(muted or vol==0) and "MUTED" or (vol*10).."%"
  local metadata=("   %s     %s / %s     %d fps     %s     VOL %s     Tap the timeline to seek"):format(
    label,view.timecode(pos),view.timecode(movie.duration),movie.f,movie.bezel and "BEZEL ON" or "BEZEL OFF",level)
  for y=67,70 do
    view.fill(m,1,y,109,y==69 and metadata or "",a,b)
    button(110,y,22,y==69 and ((muted or vol==0) and "UNMUTE" or "MUTE") or "",b,a)
    view.fill(m,132,y,1,"",a,b)
    button(133,y,32,y==69 and "SPEAKERS" or "",b,a)
  end
  local frame=min(movie.n-1,floor(pos*movie.f/1000))
  local mark=1+floor(163*frame/max(1,movie.n-1)+0.5)
  for y=71,74 do
    if mark>1 then view.fill(m,1,y,mark-1,"",b,a) end
    view.fill(m,mark,y,1,"|",a,b)
    if mark<164 then view.fill(m,mark+1,y,164-mark,y==73 and ("-"):rep(164-mark) or "",a,b) end
  end
  local row={mode=="pause" and "PLAY" or "WAIT","-5 SEC","+5 SEC","VOL -","VOL +","BACK"}
  for i=1,6 do
    local x=1+floor((i-1)*164/6)
    local w=floor(i*164/6)-x+1
    for y=75,81 do button(x,y,w,y==78 and row[i] or "",i%2==1 and b or a,i%2==1 and a or b) end
  end
end
function view.console(t)
  term.setBackgroundColor(32768) term.setTextColor(1)
  local function put(y,s,fg)
    term.setCursorPos(1,y) term.setTextColor(2^(fg or 0)) term.clearLine() term.write(s:sub(1,51))
  end
  put(1,"MINE TV    /    WALL 06    /    "..labels[role],9)
  put(3,names[1].."  +  "..names[2].."   |   PC "..uid)
  if lead then
    for i=2,3 do
      local p=peers[i]
      local issue=sync.status(t,i)
      put(i+3,issue or (labels[i].."   PC "..p.uid.."   "..p.top.." + "..p.bottom),issue and 4 or 5)
    end
  else
    put(5,linked and "Linked to left controller" or "Waiting for left controller",linked and 5 or 4)
    put(6,root,8)
  end
  local r=movie
  put(8,r and ("984x486   /   "..r.f.." fps   /   "..(r.test and "Grid" or key)) or "Six-screen library",9)
  put(9,r and (mode:upper().."  "..view.timecode(pos).." / "..view.timecode(r.duration)) or (lead and notice or "Paired. Start the next computer."),4)
  put(10,r and ("%.1f drawn/s   %d missed   %d stalls"):format(rate,missed,stalls) or
    (lead and items[selected] and ("> "..items[selected].title) or ""))
  put(11,problem or (r and (hint~="" and hint or ("Frame "..(drawn+1).."  /  "..r.n.."    Buffered to "..control.through().."s")) or ""),problem and 14 or 8)
  put(12,lead and (#audio.list.." speakers    /    "..(muted and "Muted" or (vol*10).."%")) or "Audio handled by left",8)
  if r and r.compressed then put(13,view.decodeLine(),9) else put(13,"") end
  put(14,lead and (r and "Space or tap pause   Arrows seek 5s" or "Up/down choose   Enter play   R refresh") or "Controls and audio on the left computer")
  put(15,lead and (r and "+/- volume   M mute   S speakers   B library" or "T test grid    Tap bottom-center to select") or "")
  put(16,lead and "Tap Home for layouts" or "Controls on the main screen",9)
  if lead and r and r.compressed then
    local text="Decode ms/frame"
    for i=2,3 do
      local p=peers[i]
      if p and integer(p.avg,0,999999) then text=text..("   %s %.1f"):format(labels[i],p.avg/10) end
    end
    put(17,text,8)
  else put(17,"") end
  put(18,lead and "Use the bottom-center monitor for controls." or "Leave tv running. Use Home on the controller.",8)
  if lead then
    local issue=sync.status(t,2) or sync.status(t,3)
    local msg=issue and (issue.."   /   Start tv on both renderers") or "Three computers linked   /   984 x 486"
    if not movie then
      if not menuDirty and lastNotice~=msg then view.fill(menuDisplay,7,11,150,"   "..msg,issue and 4 or 5) lastNotice=msg end
    elseif drawn<0 then
      view.fill(panels[1],33,48,100,msg,issue and 4 or 5)
      view.fill(panels[1],33,50,100,"Tap here to return to the library",9)
    end
  end
  term.setTextColor(1)
end
function control.act(action,t)
  if action=="quit" then closed=true return end
  if not lead then return end
  if action=="back" then control.library("Stopped") return end
  if not movie then
    if action=="test" then control.runTest(testFPS)
    elseif action=="play" and items[selected] then media.choose(items[selected].key)
    elseif action=="refresh" then media.refresh(true)
    elseif type(action)=="number" then
      selected=max(1,min(#items,selected+action)) menuDirty=true
    end
    return
  end
  pos=min(control.position(t),math.ceil(movie.duration)-1)
  if action=="play" then
    control.transition((mode=="pause" or mode=="seek") and "buffer" or "pause",floor(pos))
  elseif action=="forward" or action=="rewind" then
    local target=max(0,min(floor((movie.n-1)*1000/movie.f+0.999),floor(pos)+(action=="forward" and 5000 or -5000)))
    control.transition((mode=="pause" or mode=="seek") and "seek" or "buffer",target)
  elseif action=="up" or action=="down" or action=="mute" then
    master(action)
    if muted or vol==0 then silence() nextAudio=t+70 end
    lastSend=-10000
  end
end
function control.touch(name,x,y,t)
  if not movie then
    if name~=menuName then return end
    if y>=14 and y<=67 then
      local slot=floor((selected-1)/6)*6+floor((y-14)/9)+1
      if items[slot] then selected=slot control.act("play",t) end
    elseif y>=70 and y<=75 and x>=6 and x<160 then
      local button=1+floor((x-6)/22)
      if button>=4 and button<=6 then control.runTest((button-2)*5)
      else control.act(({-6,6,"refresh",false,false,false,"quit"})[button],t) end
    end
    return
  end
  local wall,bottom=name==names[1] or name==names[2],name==names[2]
  for i=2,3 do
    local p=peers[i]
    if p and (name==p.top or name==p.bottom) then wall=true bottom=p.bottom==name end
  end
  if not wall then return end
  if drawn<0 and mode~="run" then control.act("back",t) return end
  if mode~="run" and bottom and y>=67 then
    if y>=75 then
      control.act(({"play","rewind","forward","down","up","back"})[math.ceil(x*6/164)],t)
    elseif y>=71 then
      control.transition("seek",view.scrubTime(x))
    elseif x>=133 then control.speakers(t)
    elseif x>=110 then control.act("mute",t) end
  else control.act("play",t) end
end
function control.keypress(k,t)
  if k==keys.q then closed=true return end
  if not lead then return end
  if k==keys.space or k==keys.enter then control.act("play",t)
  elseif k==keys.s then control.speakers(t)
  elseif k==keys.b then control.act("back",t)
  elseif k==keys.left then control.act(movie and "rewind" or -6,t)
  elseif k==keys.right then control.act(movie and "forward" or 6,t)
  elseif k==keys.up then control.act(movie and "up" or -1,t)
  elseif k==keys.down then control.act(movie and "down" or 1,t)
  elseif k==keys.equals or k==keys.numPadAdd then control.act("up",t)
  elseif k==keys.minus or k==keys.numPadSubtract then control.act("down",t)
  elseif k==keys.m then control.act("mute",t)
  elseif k==keys.r then control.act("refresh",t)
  elseif k==keys.t then control.act("test",t) end
end
function control.play(t)
  pos=control.position(t)
  if lead then
    if pos>=movie.duration then
      local text=("Finished. %d drawn / %d missed / %d stalls"):format(framesShown,missed,stalls)
      if movie.compressed then
        text=text..("   /   Decode L %.1f"):format(decodeStats.total/max(1,decodeStats.count))
        for i=2,3 do
          local p=peers[i]
          if p and integer(p.avg,0,999999) and integer(p.skips,0,9999999) then
            text=text..("  %s %.1f (%d missed)"):format(i==2 and "C" or "R",p.avg/10,p.skips)
          end
        end
        text=text.." ms/frame"
      end
      print(text) control.library(text) return
    end
    hint=""
    if mode=="buffer" or mode=="seek" or (mode=="run" and t>=startAt) then
      local ok,why=sync.ready(t)
      if mode=="seek" and ok then
        control.transition("pause",floor(pos),t+200)
      elseif mode=="buffer" and ok then
        control.transition("run",floor(pos),t+600)
      elseif mode=="run" and not ok then
        stalls=stalls+1
        control.transition("buffer",floor(pos),0,true)
      end
      if not ok then hint=why end
    end
    if problem then
      local reason=problem
      control.library(reason) print("Playback stopped: "..reason) return
    end
  end
  if not lead and not linked then return end
  -- A due frame should not wait for the cost of decoding future frames.
  -- Keep filling the queue throughout pre-roll and when a packet is missing.
  local preroll=(mode=="run" or mode=="pause") and t<startAt-20
  local defer=not preroll and mode=="run" and queue[control.current(pos)]~=nil
  if not defer then
    media.download(t)
    if movie.compressed then media.prepare(control.current(pos)) end
  end
  if preroll or (role==2 and mix.delegated) then return end
  local frame=min(movie.n-1,floor(pos*movie.f/1000))
  local i,k=1+floor(frame/movie.f),1+frame%movie.f
  local s=queue[i] and queue[i][k]
  if mode=="run" or mode=="pause" or holding then
    if (s or movie.test) and frame~=drawn then
      if movie.test then view.pattern(frame,movie.f,rate,missed) else view.draw(s) end
      drawn,barStamp=frame,nil
      if mode=="run" then
        if lastFrame>=0 then missed=missed+max(0,frame-lastFrame-1) end
        lastFrame=frame framesShown=framesShown+1
      end
    end
    if lead and track and mode=="run" and t>=nextAudio then
      audio.play(queue,blocks,decode,pos,startAt-anchor)
    end
  end
  if defer then
    media.download(t)
    if movie.compressed then media.prepare(control.current(pos)) end
  end
  if mode~="run" and drawn>=0 then view.bar() end
  if t-statsTime>=1000 then
    rate=(framesShown-statsFrames)*1000/(t-statsTime)
    statsFrames,statsTime=framesShown,t
  end
end
local timer,screenAt
function control.loop()
  if not view.pair() then return end
  term.clear() term.setCursorPos(1,1)
  screenAt=0
  if lead then
    rescan()
    media.refresh(false)
  end
  timer=os.startTimer(0)
  while not closed do
    local e,a,b,c,d=os.pullEvent()
    local t=now()
    if not lead and (bus.endAll or bus.job~=ticket) then closed=true break end
    -- The full mixer is modal for input only. Downloads and heartbeats
    -- continue below even when it has been open for a long time.
    local modal=lead and mix.pending
    if modal and mix.ui and (e=="key" or e=="monitor_touch" or e=="peripheral"
        or e=="peripheral_detach" or (e=="timer" and a~=timer)) then
      if mix.ui.handle(e,a,b,c) then control.speakers(t) end
    elseif modal and e=="key" and not b and (a==keys.s or a==keys.q or a==keys.backspace) then
      control.speakers(t)
    end
    if e=="timer" and a==timer then
      timer=os.startTimer(0)
      if lead and mix.pending then control.serviceMixer(t) end
      if lead and not mix.ui and t>=audio.nextScan then rescan() end
      if not lead and linked and t-lastSeen>1500 then
        linked=false
        if movie then control.transition("buffer",floor(control.position(t))) end
        if movie and drawn>=0 then view.bar() end
      end
      if movie then control.play(t)
      elseif lead then
        if t>=nextPoll then media.refresh(false) end
        if menuDirty and (t>=menuHandoff or not sync.status(t,2)) then view.menu() end
      end
      if t>=screenAt then view.console(t) screenAt=t+500 end
    elseif e=="speaker_audio_empty" and lead then audio.dispatched(a)
    elseif e=="modem_message" then sync.message(a,b,c,d,t)
    elseif e=="http_success" or e=="http_failure" then
      if not discard(e,a,b,c) then media.received(e,a,b,c) end
    elseif e=="monitor_touch" and lead and not modal then control.touch(a,b,c,t)
    elseif e=="key" and not b and not modal then control.keypress(a,t)
    elseif e=="peripheral_detach" then
      if a==names[1] or a==names[2] or a==menuName or a==side then error("Wall hardware disconnected. Pair again.",0) end
      if lead and not mix.ui then rescan(a) end
    elseif e=="peripheral" and lead and not mix.ui then rescan()
    elseif e=="monitor_resize" and (a==menuName or a==names[1] or (role~=2 and a==names[2])) then
      local m=a==menuName and menuDisplay or panels[a==names[1] and 1 or 2]
      local w,h=m.getSize()
      if w~=164 or h~=81 then error("Monitor resized. Check your 8x6 panel.",0) end
    end
    if not closed and t-lastSend>=250 then sync.transmit(t) end
  end
end
local ok,reason=pcall(control.loop)
if mix.ui then pcall(control.finishMixer) end
if lead and modem and names[2] then pcall(sync.transmit,now(),true) end
if timer then os.cancelTimer(timer) end
if opened then pcall(modem.close,port) end
for url in pairs(pending) do orphaned[url]=now()+60000 end
silence()
if lead and not savePrefs() then print("Volume could not be saved.") end
for _,fn in ipairs(restore) do pcall(fn) end
term.setTextColor(1) term.setBackgroundColor(32768) term.setCursorPos(1,18)
print("MineTV wall closed.")
if not ok then error(reason,0) end
end

-- MineTV updater. Only the fixed HTTPS origin is trusted for release metadata.
-- File paths, download URLs and program arguments never come from the modem.
local function makeUpdater()
  local U={port=47161}
  local root="https://raw.githubusercontent.com/Nick76e/MC-Video-Decoder/main/"
  local player,backup,stage="/tv.lua","/tv.bak","/.minetv-update.part"
  local limit,chunk=350000,8192
  local function now() return os.epoch("utc") end
  local function check(ok,why)
    if not ok then error(why or "Update failed",0) end
    return ok
  end
  local function id(n)
    return type(n)=="number" and n>=0 and n<2147483648 and n%1==0
  end
  local function clean(s) return tostring(s):gsub("[^ -~]"," "):sub(1,110) end
  -- FIPS 180-4 SHA-256 over the exact downloaded bytes, including line endings.
  local function sha256(data,yieldFn)
    local K={
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    }
    local H={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}
    local xor,band,rot,shr=bit32.bxor,bit32.band,bit32.rrotate,bit32.rshift
    local byte,M,W=string.byte,4294967296,{}
    local function word(x)
      return string.char(shr(x,24),band(shr(x,16),255),band(shr(x,8),255),band(x,255))
    end
    local bits=#data*8
    data=data.."\128"..string.rep("\0",(55-#data)%64)..word(math.floor(bits/M))..word(bits%M)
    for p=1,#data,64 do
      if yieldFn and p>1 and p%4096==1 then yieldFn() end
      for i=1,16 do
        local n=p+4*(i-1)
        local a,b,c,d=byte(data,n,n+3)
        W[i]=((a*256+b)*256+c)*256+d
      end
      for i=17,64 do
        local x,y=W[i-15],W[i-2]
        W[i]=(W[i-16]+xor(rot(x,7),rot(x,18),shr(x,3))+W[i-7]+xor(rot(y,17),rot(y,19),shr(y,10)))%M
      end
      local a,b,c,d,e,f,g,h=H[1],H[2],H[3],H[4],H[5],H[6],H[7],H[8]
      for i=1,64 do
        local ch=xor(g,band(e,xor(f,g)))
        local maj=xor(band(a,b),band(xor(a,b),c))
        local t=h+xor(rot(e,6),rot(e,11),rot(e,25))+ch+K[i]+W[i]
        local u=xor(rot(a,2),rot(a,13),rot(a,22))+maj
        h,g,f,e,d,c,b,a=g,f,e,(d+t)%M,c,b,a,(t+u)%M
      end
      H[1],H[2],H[3],H[4]=(H[1]+a)%M,(H[2]+b)%M,(H[3]+c)%M,(H[4]+d)%M
      H[5],H[6],H[7],H[8]=(H[5]+e)%M,(H[6]+f)%M,(H[7]+g)%M,(H[8]+h)%M
    end
    local hex=""
    for i=1,8 do hex=hex..string.format("%08x",H[i]) end
    return hex
  end
  local function pause()
    os.queueEvent("minetv_yield")
    os.pullEvent("minetv_yield")
  end
  local function readLimited(h,max)
    local ok,bytes=pcall(function()
      local parts,n={},0
      repeat
        local s=h.read(math.min(16384,max+1-n))
        if not s or #s==0 then break end
        n=n+#s
        check(n<=max,"File too large")
        parts[#parts+1]=s
      until false
      return table.concat(parts)
    end)
    pcall(h.close)
    check(ok,bytes)
    return bytes
  end
  local function download(file,max)
    check(http and http.get,"HTTP unavailable")
    local h,err,bad=http.get{url=root..file,binary=true,redirect=false,timeout=20,
      headers={["Accept-Encoding"]="identity",["Cache-Control"]="no-cache"}}
    if not h then
      if bad then pcall(bad.close) end
      error("GitHub "..file.." / "..clean(err),0)
    end
    if h.getResponseCode()~=200 then pcall(h.close) error("GitHub HTTP error / "..file,0) end
    return readLimited(h,max)
  end
  local function readFile(path)
    check(not fs.isDir(path),path.." is a directory")
    local h=check(fs.open(path,"rb"),"Cannot read "..path)
    return readLimited(h,limit)
  end
  local function mine(data)
    return data and (data:match("^%-%- MineTV ")~=nil or data:match("^%-%- MineTV\n")~=nil)
  end
  local function build(data)
    return tonumber(data and data:sub(1,180):match("\n%-%- MineTV build (%d+)\r?\n")) or 0
  end
  local function manifest()
    local raw=download("tv.version",256)
    local number,version,size,hash=raw:match("^MTVU1 (%d+) ([%w%.%-]+) (%d+) ([0-9a-f]+)%s*$")
    check(number and #number<=9 and #version<=24 and #size<=6 and #hash==64,
      "Bad release file. Try again in a few minutes.")
    number,size=tonumber(number),tonumber(size)
    check(number>0 and size>=10000 and size<=limit,"Bad release size")
    return {number=number,version=version,size=size,hash=hash,count=math.ceil(size/chunk)}
  end
  local function inspect(tx)
    check(not fs.isReadOnly(player),"Read-only disk")
    check(not fs.exists("/tv"),"Rename /tv so /tv.lua can run")
    if fs.exists(player) then
      tx.old=readFile(player)
      check(mine(tx.old),"Protecting unrelated /tv.lua")
      check(tx.meta.number>=build(tx.old),"Older GitHub copy. Retry later.")
    end
    if fs.exists(backup) then check(mine(readFile(backup)),"Protecting unrelated /tv.bak") end
    check(not fs.exists(stage),"Another update or leftover .minetv-update.part")
  end
  local function verify(tx,bytes)
    local m=tx.meta
    check(#bytes==m.size and build(bytes)==m.number and
      bytes:sub(1,#m.version+11)=="-- MineTV "..m.version.." ","Version mismatch. Retry after GitHub refreshes.")
    check(sha256(bytes,pause)==m.hash,"Checksum mismatch. Retry after GitHub refreshes.")
    local fn,err=load(bytes,"@/tv.lua","t",{})
    check(fn,"Player compile failed / "..clean(err))
    if bytes==tx.old then tx.same=true return end
    local free=fs.getFreeSpace("/")
    check(type(free)~="number" or free>=#bytes+2048,"Not enough disk space for update")
    check(not fs.exists(stage),"Another update is running")
    local f=check(fs.open(stage,"wb"),"Cannot create staging file")
    tx.wrote=true
    local ok,why=pcall(f.write,bytes)
    local closed=pcall(f.close)
    check(ok and closed,why or "Write failed")
    check(readFile(stage)==bytes,"Staging file damaged")
    tx.verified=bytes
  end
  local function install(tx)
    if tx.same or tx.installed then return end
    check(tx.verified and readFile(stage)==tx.verified,"Staging file changed")
    if tx.old then
      check(fs.exists(player) and readFile(player)==tx.old,"Local player changed")
      if fs.exists(backup) then
        check(mine(readFile(backup)),"Unexpected backup")
        fs.delete(backup)
      end
      fs.move(player,backup)
      tx.saved=true
    else check(not fs.exists(player),"Local player changed") end
    fs.move(stage,player)
    tx.installed,tx.wrote=true,false
    check(readFile(player)==tx.verified,"Installed copy damaged")
  end
  local function rollback(tx)
    if not tx.final then
      if tx.installed and fs.exists(player) then fs.delete(player) end
      if tx.saved and not fs.exists(player) then fs.move(backup,player) end
    end
    if tx.wrote and fs.exists(stage) then fs.delete(stage) end
  end
  local function restore()
    check(fs.exists(backup),"No saved player")
    local bytes=readFile(backup)
    check(mine(bytes) and load(bytes,"@/tv.lua","t",{}),"Backup cannot compile")
    if not fs.exists(player) then
      fs.move(backup,player)
      return "Recovered /tv.lua from backup. Run tv."
    end
    check(not fs.exists(stage),"Check the staging file first")
    if fs.exists(player) then
      check(mine(readFile(player)),"Protecting unrelated /tv.lua")
      fs.move(player,stage)
    end
    local ok,msg=pcall(fs.move,backup,player)
    if not ok then
      if fs.exists(stage) and not fs.exists(player) then fs.move(stage,player) end
      error(msg,0)
    end
    if fs.exists(stage) then fs.move(stage,backup) end
    return "Previous player restored. Run tv."
  end
  local function send(tx,kind,i,data)
    local m=tx.meta
    tx.modem.transmit(U.port,U.port,{protocol="MineTV-UP1",kind=kind,from=tx.id,
      session=tx.session,group=tx.group,host=tx.host,a=tx.a,b=tx.b,
      hash=m and m.hash,i=i,data=data,same=tx.same or false})
  end
  function U.packet(side,e,a,b,c,p)
    return e=="modem_message" and a==side and b==U.port and c==U.port
      and type(p)=="table" and p.protocol=="MineTV-UP1" and id(p.from)
      and type(p.session)=="string" and #p.session<=80 and type(p.kind)=="string"
  end
  local function nextPacket(tx,wait)
    local timer=os.startTimer(wait)
    while true do
      local e,a,b,c,p=os.pullEvent()
      if tx.wall and tx.wall.endAll and not tx.final then
        os.cancelTimer(timer)
        error("Controller disconnected during update",0)
      end
      if e=="timer" and a==timer then return end
      if e=="peripheral_detach" and a==tx.side then error("Wired modem disconnected",0) end
      if e=="key" and keys and a==keys.q and not tx.final then error("Update cancelled",0) end
      if U.packet(tx.side,e,a,b,c,p) and p.from~=tx.id and p.group==tx.group
         and (not tx.session or (p.session==tx.session and p.host==tx.host)) then
        os.cancelTimer(timer)
        return p
      end
    end
  end
  -- One broadcast per piece, with independent acknowledgements and retries.
  local function exchange(tx,kind,want,i,data,timeout)
    local untilAt,retry=now()+timeout,0
    local seen={}
    while now()<untilAt do
      if now()>=retry then
        send(tx,kind,i,data)
        retry=now()+((kind=="verify" or kind=="hello") and 1200 or 450)
      end
      local p=nextPacket(tx,math.max(.05,(math.min(retry,untilAt)-now())/1000))
      if p and (not tx.targets or tx.targets[p.from]) then
        if p.kind=="fail" then error("PC "..p.from.." / "..clean(p.data),0) end
        if p.kind==want and p.i==i and p.hash==tx.meta.hash then
          seen[p.from]=true
          if kind=="hello" and not tx.targets then
            if not tx.a then tx.a=p.from
            elseif not tx.b and tx.a~=p.from then tx.b=p.from end
          end
          if want=="staged" then
            if not p.same then tx.changed=true end
          end
          if tx.a and tx.b and seen[tx.a] and seen[tx.b] then
            tx.targets={[tx.a]=true,[tx.b]=true}
            return true
          end
        end
      end
    end
    if kind=="finish" then return false end
    error(kind=="hello" and "Need two receivers. Run update receive on both."
      or ("Renderer timed out / "..kind.." "..tostring(i or "")),0)
  end
  local function host(tx,solo)
    tx.report("Checking GitHub release")
    tx.meta=manifest()
    inspect(tx)
    local m=tx.meta
    tx.report("Downloading "..m.version.." / "..math.ceil(m.size/1024).." KiB")
    local bytes=download("tv.lua",limit)
    tx.report("Checking player and disk")
    verify(tx,bytes)
    if solo then
      install(tx) tx.final=true
      return tx.same and "Already current." or "Installed "..m.version..". Run tv."
    end
    tx.host=tx.id
    tx.session=tx.id.."/"..tostring(now()).."/"..m.hash:sub(1,12)
    tx.report("Waiting for two wired renderers")
    exchange(tx,"hello","ready",nil,nil,32000)
    for i=1,m.count do
      if i==1 or i==m.count or i%3==0 then
        tx.report(("PC %d + %d    Sending %d / %d"):format(tx.a,tx.b,i,m.count))
      end
      exchange(tx,"data","ack",i,bytes:sub((i-1)*chunk+1,i*chunk),8000)
    end
    tx.report("Verifying both renderers")
    exchange(tx,"verify","staged",nil,nil,50000)
    tx.report("Installing on all three computers")
    exchange(tx,"commit","installed",nil,nil,10000)
    install(tx)
    tx.final=true
    local change=tx.changed or not tx.same
    local reboot=tx.auto and change and now()+3800 or 0
    if not exchange(tx,"finish","done",nil,reboot,2200) then
      return "Install sent. Check both renderers and restart tv."
    end
    if reboot>0 then return "All three updated to "..m.version..". Restarting...",reboot end
    return change and "Installed "..m.version.." on all three. Run tv."
      or "All three already have MineTV "..m.version.."."
  end
  local function receive(tx,hello)
    if not hello then
      tx.report("Waiting for controller (Q cancels)")
      local limitAt=now()+180000
      repeat
        local p=nextPacket(tx,1)
        if p and p.kind=="hello" and p.from==p.host then hello=p end
      until hello or now()>limitAt
      check(hello,"Controller not found")
    end
    tx.host,tx.session=hello.from,hello.session
    tx.report("Checking release with GitHub")
    if tx.wall then
      -- Don't leave an idle renderer stuck in a slow manifest request if
      -- its controller goes away. No staging file exists at this point.
      parallel.waitForAny(function() tx.meta=manifest() end,function()
        while not tx.wall.endAll do os.pullEvent() end
      end)
      check(tx.meta and not tx.wall.endAll,"Controller disconnected during update")
    else tx.meta=manifest() end
    local m=tx.meta
    check(hello.hash==m.hash,"Release mismatch. Try again later.")
    inspect(tx)
    send(tx,"ready")
    local parts,n,verified,installed={},0,false,false
    local expires=now()+55000
    local restart
    while now()<expires do
      local p=nextPacket(tx,1)
      if p and p.from==tx.host then
        local k=p.kind
        if k=="abort" and not tx.final then error("Controller cancelled",0) end
        if k=="hello" and not tx.final then send(tx,"ready")
        elseif (p.a==tx.id or p.b==tx.id) and p.hash==m.hash then
          if k=="data" and not verified and id(p.i) and p.i>=1 and p.i<=m.count then
            if p.i==n+1 and type(p.data)=="string" and #p.data==math.min(chunk,m.size-n*chunk) then
              parts[p.i]=p.data
              n=p.i
              expires=now()+55000
            end
            if p.i==n then send(tx,"ack",n) end
          elseif k=="verify" and n==m.count and not installed then
            if not verified then
              tx.report("Verifying player")
              verify(tx,table.concat(parts))
              parts={}
              verified=true expires=now()+55000
            end
            send(tx,"staged")
          elseif k=="commit" and verified and not tx.final then
            if not installed then
              install(tx)
              installed=true expires=now()+20000
            end
            send(tx,"installed")
          elseif k=="finish" and installed then
            if not tx.final then
              tx.final=true expires=now()+1250
              if tx.auto and type(p.data)=="number" and p.data>0 then restart=now()+4700 end
            end
            send(tx,"done")
          end
        end
      end
    end
    check(tx.final,"Update timed out. Previous player kept.")
    return "MineTV "..m.version.." ready on PC "..tx.id,restart
  end
  function U.run(mode,opt)
    opt=opt or {}
    local tx={id=os.getComputerID(),report=opt.report or print,group=opt.group or "setup",auto=opt.auto,wall=opt.wall}
    local function work()
      if mode=="restore" then return restore() end
      if mode~="solo" then
        tx.modem=opt.modem or peripheral.find("modem",function(_,m) return not m.isWireless() end)
        check(tx.modem and not tx.modem.isWireless(),"Connect a wired modem")
        tx.side=peripheral.getName(tx.modem)
        tx.opened=not tx.modem.isOpen(U.port)
        if tx.opened then tx.modem.open(U.port) end
      end
      if mode=="receive" then return receive(tx,opt.hello) end
      if opt.ids then
        tx.a,tx.b=opt.ids[1],opt.ids[2]
        check(id(tx.a) and id(tx.b) and tx.a~=tx.b and not opt.ids[3],"Need two idle renderers on this cable")
        tx.targets={[tx.a]=true,[tx.b]=true}
      end
      return host(tx,mode=="solo")
    end
    local ok,result,restart=pcall(work)
    if not ok then
      if tx.session and not tx.final then
        if tx.host==tx.id then
          for i=1,3 do pcall(send,tx,"abort") end
        else pcall(send,tx,"fail",nil,clean(result)) end
      end
      local recovered=pcall(rollback,tx)
      if not recovered then result="Check /tv.bak and /tv.lua before restarting." end
    end
    if tx.opened then pcall(tx.modem.close,U.port) end
    if not ok and tostring(result)=="Terminated" then error(result,0) end
    return ok,clean(result),restart
  end
  return U
end

-- Controller-only setup. No executable configuration, URLs or media on disk.
local layouts
local function homeMenu(last,warning,updateWall)
  local path="/.minetv-layouts"
  local counts={1,2,6}
  local titles={"Single","Cinema","Video wall"}
  local labels={[1]={"HOME"},[2]={"LEFT","RIGHT"},
    [6]={"TOP LEFT","BOTTOM LEFT","TOP CENTER","BOTTOM CENTER","TOP RIGHT","BOTTOM RIGHT"}}
  local function valid(n) return safeName(n) and n~="." and n~=".." end
  local function pack(t)
    return ("MineTV layouts 1\n%d\n%s\n%s\n%s\n"):format(t.last or 0,
      t[1][1],table.concat(t[2] or {},","),table.concat(t[6] or {},","))
  end
  local function read(file)
    if not fs or not fs.exists(file) then return end
    local h=fs.open(file,"r")
    if not h then return end
    local s=h.read(1025) h.close()
    if not s or #s>1024 then return end
    local prior,a,b,c=s:match("^MineTV layouts 1\n([0126])\n([^\n]+)\n([^\n]*)\n([^\n]*)\n$")
    if not valid(a) then return end
    local t={last=tonumber(prior),[1]={a}}
    for n,row in pairs({[2]=b,[6]=c}) do
      if #row>0 then
        local used={}
        t[n]={}
        for name in row:gmatch("[^,]+") do
          if not valid(name) or used[name] then return end
          used[name]=true t[n][#t[n]+1]=name
        end
        if #t[n]~=n then return end
      end
    end
    if pack(t)==s and (t.last==0 or t[t.last]) then return t end
  end
  if not layouts then
    local ok,t=pcall(function() return read(path) or read(path..".bak") end)
    layouts=ok and t or {}
  end
  if labels[last] and layouts[last] then layouts.last=last end
  local function store()
    local ok=pcall(function()
      local tmp,bak=path..".tmp",path..".bak"
      assert(fs and not fs.isReadOnly(path) and not fs.exists(tmp))
      local data=pack(layouts)
      if fs.exists(path) and pack(assert(read(path)))==data then return end
      if fs.exists(bak) then
        assert(read(bak))
        if fs.exists(path) then fs.delete(bak) else fs.move(bak,path) end
      end
      local h=assert(fs.open(tmp,"w"))
      local wrote=pcall(h.write,data)
      local closed=pcall(h.close)
      local copy=read(tmp)
      if not wrote or not closed or not copy or pack(copy)~=data then
        if fs.exists(tmp) then fs.delete(tmp) end
        error("Write failed")
      end
      if fs.exists(path) then fs.move(path,bak) end
      fs.move(tmp,path)
      if fs.exists(bak) then fs.delete(bak) end
    end)
    if not ok then return "Layout kept for this session only." end
  end

  local m,name,restore,ww,hh,w,h,ox,oy
  local avail,names={},{}
  local edit,mode,picks=false,nil,{}
  local function scan()
    avail,names={},{}
    peripheral.find("monitor",function(n,d)
      if valid(n) and d.setTextScale and d.isColor and d.isColor() then
        avail[n]=d names[#names+1]=n
      end
      return false
    end)
    table.sort(names,function(a,b)
      local l=tonumber(a:match("^monitor_(%d+)$")) or math.huge
      local r=tonumber(b:match("^monitor_(%d+)$")) or math.huge
      if l==r then return a<b end
      return l<r
    end)
  end
  local function release()
    if restore then pcall(restore) end
    m,name,restore=nil,nil,nil
  end
  local function focus(n)
    if not avail[n] then return false end
    local d=avail[n]
    local undo=save(d)
    d.setTextScale(1)
    local x,y=d.getSize()
    if x<82 or y<40 then d.setTextScale(.5) x,y=d.getSize() end
    if x<62 or y<19 then undo() return false end
    release()
    m,name,restore,ww,hh=d,n,undo,x,y
    w,h=min(x,82),min(y,40)
    ox,oy=floor((x-w)/2),floor((y-h)/2)
    layouts[1]={n}
    print("MineTV menu on "..n)
    return true
  end
  local function choose()
    release() scan()
    if layouts[1] and focus(layouts[1][1]) then return true end
    for _,n in ipairs(names) do if focus(n) then return true end end
    print("Connect a large Advanced Monitor and enable its wired modem, then relaunch MineTV.")
    return false
  end
  local function check(n,k)
    local d=avail[n]
    if not d then return "Missing display "..n end
    if k==6 then
      local scale=d.getTextScale()
      if scale~=.5 then d.setTextScale(.5) end
      local x,y=d.getSize()
      if scale~=.5 then d.setTextScale(scale) end
      if x~=164 or y~=81 then return n.." needs an 8 x 6 Advanced Monitor." end
    end
  end
  local function ready(k)
    if not layouts[k] then return false end
    for _,n in ipairs(layouts[k]) do if not avail[n] then return false end end
    return true
  end
  local function finish(k,t)
    layouts[k]=t layouts.last=k
    return k,{table.unpack(t)},store()
  end

  -- Each card contains a landscape sampled across the actual panel grid.
  local function bar(x,y,len,s,fg,bg)
    local pad=max(0,floor((len-#s)/2))
    local str=((" "):rep(pad)..s..(" "):rep(len)):sub(1,len)
    m.setCursorPos(x+ox,y+oy)
    m.blit(str,("%x"):format(fg or 0):rep(len),("%x"):format(bg or 15):rep(len))
  end
  local function block(x,y,len,rows,bg)
    for j=0,rows-1 do bar(x,y+j,len,"",0,bg) end
  end
  local function art(x,y,j,bg)
    local cols=({1,2,3})[j]
    local cw=({13,9,6})[j]
    local bh=j==2 and 5 or 7
    local sky=({"1","9","6"})[j]
    local land=({"c","a","b"})[j]
    local width=cols*(cw+1)-1
    for r=0,bh-1 do
      if j~=3 or r~=3 then
        local txt,fg,back="","",""
        for u=0,width-1 do
          if u%(cw+1)==cw then
            txt=txt.." " fg=fg.."0" back=back..("%x"):format(bg)
          else
            local mask=0
            for v=0,5 do
              local ax=(u*2+v%2)/(width*2)
              local ay=(r*3+floor(v/2))/(bh*3)
              local ridge=min(.31+math.abs(ax-.32)*1.4,.5+math.abs(ax-.8)*1.25)
              if ay>ridge then mask=mask+2^v end
            end
            local f,b=land,sky
            if mask==0 and u==floor(width*.72) and r==1 then f="0" mask=15 end
            if mask>31 then f,b=b,f mask=63-mask end
            txt=txt..string.char(128+mask) fg=fg..f back=back..b
          end
        end
        m.setCursorPos(ox+x+floor((24-width)/2),oy+y+r+(bh==5 and 1 or 0))
        m.blit(txt,fg,back)
      end
    end
  end
  local function fields()
    if w==82 and h==40 then return 4,24,10,26,30,34 end
    return 2,floor((w-4)/3),6,h-7,h-5,h-3
  end
  local function left(j)
    local a,len=fields()
    return a+(j-1)*(len+(a==4 and 2 or 1))
  end
  local function show()
    m.setCursorBlink(false)
    for i,v in ipairs(inks) do m.setPaletteColor(2^(i-1),v) end
    m.setBackgroundColor(32768) m.clear()
    local a,len,top,bottom,y1,y2=fields()
    local full=a==4
    block(1,1,w,3,14)
    bar(a,2,13,"> MINE TV",15,1)
    bar(a+14,2,17,mode and "PAIRING" or (edit and "EDIT LAYOUT" or "HOME"),0,14)
    bar(w-a-19,2,20,#names..(#names==1 and " DISPLAY" or " DISPLAYS").." ONLINE",9,14)
    local title=mode and ("Tap the "..labels[mode][#picks+1].." monitor")
      or (edit and "Which layout would you like to reassign?" or "Choose a screen layout")
    bar(1,full and 6 or 4,w,title,0)
    if full then
      bar(2,8,w-2,mode and ("Step "..(#picks+1).." of "..mode.."   /   Tap each panel once.")
        or (edit and "Saved layouts stay in place until you finish pairing." or
        "Choose a saved layout to open the library, or set up a new one."),8)
    end
    if mode then
      local cols=mode==6 and 3 or mode
      local nr=mode==6 and 2 or 1
      local bw=floor((w-2*a+3)/cols)-2
      local bh=floor((bottom-top+2)/nr)-1
      for i=1,mode do
        local x=a+floor((i-1)/nr)*(bw+2)
        local y=top+((i-1)%nr)*(bh+1)
        local active=#picks+1==i
        local bg=active and 9 or (picks[i] and 11 or 14)
        block(x,y,bw,bh,bg)
        local mid=y+floor((bh-1)/2)
        bar(x,mid,bw,labels[mode][i],active and 15 or 0,bg)
        if bh>=3 then bar(x,mid+1,bw,picks[i] or (active and "TAP THIS PANEL" or ""),active and 15 or 9,bg) end
      end
    else
      for j,k in ipairs(counts) do
        local x=left(j)
        local active=layouts.last==k
        local bg=active and 11 or 14
        local accent=({1,9,6})[j]
        local enough=#names>=k
        block(x,top,len,bottom-top+1,bg)
        bar(x,top+1,len,titles[j]..(active and "  /  LAST" or ""),0,bg)
        if full then art(x,top+3,j,bg) end
        local n=k==1 and "1 screen" or k.." screens"
        bar(x,full and 21 or top+3,len,n,0,bg)
        if full then bar(x,22,len,({"Up to 320 x 180","Up to 576 x 240","984 x 486"})[j],8,bg) end
        local action=edit and "Reassign" or (ready(k) and "Open  >" or "Set up  >")
        if not enough then action="Need "..(k-#names).." more" end
        block(x,bottom-2,len,3,enough and accent or 7)
        bar(x,bottom-1,len,action,enough and 15 or 0,enough and accent or 7)
      end
    end
    if warning then bar(2,bottom+1,w-2,tostring(warning):gsub("[^ -~]"," "),4) end
    local controls=mode and {#picks>0 and "Undo" or "",(#picks+1).." / "..mode,"Back"}
      or (edit and {"","","Back"} or {"Edit layout","Speakers","Exit"})
    for j,s in ipairs(controls) do
      if s~="" then
        local bg=j==3 and (mode or edit) and 1 or (j==3 and 2 or 11)
        if mode and j==2 then bg=15 end
        block(left(j),y1,len,y2-y1+1,bg)
        bar(left(j),floor((y1+y2)/2),len,s,j==3 and 15 or 0,bg)
      end
    end
    local footer=mode and "Use Back to keep your previous layout."
      or (edit and "Choose a card, then tap the displays in order." or "Tap another monitor to move this menu.")
    if not edit and not mode then
      local row=full and 38 or h-1
      bar(1,full and 37 or row,w-19,footer,8)
      if full then bar(1,39,w-19,"MineTV 1.3I   /   "..name,7) end
      block(w-18,row-1,17,3,9)
      bar(w-18,row,17,"Update",15,9)
    else
      bar(1,full and 37 or h-1,w,footer,8)
      if full then bar(1,39,w,"Home   /   "..name,7) end
    end
  end
  local function updateDialog()
    local a,len,top,bottom,y1,y2=fields()
    local mid=floor(h/2)
    block(1,1,w,h,15)
    block(1,1,w,3,14)
    bar(2,2,w-2,"MINE TV  /  UPDATE WALL",9,14)
    bar(2,mid-5,w-2,"Install the GitHub player on all three computers?",0)
    bar(2,mid-3,w-2,"Nick76e/MC-Video-Decoder   /   main",9)
    bar(2,mid-1,w-2,"Both renderers must be running MineTV and idle.",8)
    bar(2,mid+1,w-2,"Current players are saved as /tv.bak.",8)
    bar(2,mid+2,w-2,"Keep the computers loaded until they restart.",4)
    for j=2,3 do
      local bg=j==2 and 9 or 11
      block(left(j),y1,len,y2-y1+1,bg)
      bar(left(j),floor((y1+y2)/2),len,j==2 and "Update all 3" or "Cancel",j==2 and 15 or 0,bg)
    end
    while true do
      local e,n,x,y=os.pullEvent()
      if e=="monitor_touch" and n==name then
        x,y=x-ox,y-oy
        if y>=y1 and y<=y2 then
          if x>=left(3) and x<left(3)+len then return end
          if x>=left(2) and x<left(2)+len then break end
        end
      elseif e=="key" and (n==keys.q or n==keys.backspace) then return
      elseif e=="peripheral_detach" or e=="monitor_resize" then return end
    end
    local function report(text)
      print(text)
      block(1,4,w,h-3,15)
      bar(2,mid-2,w-2,text:sub(1,w-2),9)
      bar(2,mid-1,w-2,text:sub(w-1),9)
      bar(2,mid+2,w-2,"Keep all three computers loaded.",8)
    end
    local ok,info,restart=updateWall(report)
    print(info)
    if restart then report(info) return true end
    warning=(ok and "" or "Update / ")..info
  end
  local function run()
    if not choose() then return end
    local dirty=true
    while true do
      if dirty then show() dirty=false end
      local e,n,u,v=os.pullEvent()
      if discard(e,n,u,v) then
        -- Close a late response from a previous playback session.
      elseif e=="peripheral" or e=="peripheral_detach" then
        scan()
        if not avail[name] then
          if not choose() then return end
          mode,edit,picks=nil,false,{}
          warning="Home display disconnected. Choose your layout again."
        elseif mode then
          for _,selected in ipairs(picks) do
            if not avail[selected] then
              picks={} warning="Display disconnected. Start pairing again." break
            end
          end
        end
        dirty=true
      elseif e=="monitor_resize" and n==name then
        local w1,h1=m.getSize()
        if w1~=ww or h1~=hh then
          if not choose() then return end
          dirty=true
        end
      elseif e=="monitor_touch" then
        local x,y=u-ox,v-oy
        local a,len,top,bottom,y1,y2=fields()
        local j
        if n==name then
          for i=1,3 do if x>=left(i) and x<left(i)+len then j=i end end
        end
        local button=j and y>=y1 and y<=y2 and j
        warning=nil dirty=true
        local updateRow=a==4 and 38 or h-1
        if n==name and not mode and not edit and x>=w-18 and x<=w-2 and math.abs(y-updateRow)<=1 then
          if updateDialog() then return end
        elseif button==3 then
          if mode or edit then mode,edit,picks=nil,false,{} else return end
        elseif mode then
          if button==1 and #picks>0 then
            table.remove(picks)
          elseif button~=2 then
            for _,old in ipairs(picks) do if old==n then warning="Already assigned. Tap another display." end end
            warning=warning or check(n,mode)
            if not warning then
              picks[#picks+1]=n
              if #picks==mode then
                if mode==1 and n~=name and not focus(n) then
                  picks={} warning="Use a larger monitor for the home screen."
                else return finish(mode,picks) end
              end
            end
          end
        elseif n~=name then
          if not edit then
            if focus(n) then warning=store() else warning="Use a larger Advanced Monitor for this menu." end
          end
        elseif not edit and button==1 then edit=true
        elseif not edit and button==2 then
          if not mixer(m,name) then warning="Levels kept for this session only." end
          scan()
        elseif j and y>=top and y<=bottom then
          local k=counts[j]
          if #names<k then
            warning="Connect "..k.." Advanced Monitors and enable their wired modems."
          else
            if not edit and ready(k) then
              for _,selected in ipairs(layouts[k]) do
                warning=check(selected,k)
                if warning then break end
              end
              if not warning then return finish(k,layouts[k]) end
            end
            if not edit and layouts[k] and not warning then warning="A saved display is missing. Pair the layout again." end
            mode,picks=k,{}
          end
        end
      end
    end
  end
  local ok,k,list,msg=pcall(run)
  release()
  if not ok then error(k,0) end
  return k,list,msg
end

-- One controller per dedicated cable. This first-start election makes
-- plugging in extra renderers independent of peripheral numbering.
-- Each renderer opts in at its own keyboard. Startup only runs the local
-- player. A paired machine waits for its controller and never elects itself.
local boot={}
do
  local hook,wake="/startup/minetv.lua","/.minetv-wake"
  local function valid(n)
    return type(n)=="number" and n>=0 and n<2147483648 and n%1==0
  end
  local function readSmall(path)
    if not fs or not fs.exists(path) or fs.isDir(path) then return end
    local h=fs.open(path,"r")
    if not h then return end
    local ok,s=pcall(h.read,512)
    pcall(h.close)
    if ok and s and #s<512 then return s end
  end
  local function put(path,data,old)
    local tmp,bak="/.minetv-pair.part","/.minetv-pair.prev"
    assert(not fs.exists(tmp) and not fs.exists(bak),"Check /.minetv-pair files first")
    assert(not fs.isReadOnly("/"),"Disk is read-only")
    local h=assert(fs.open(tmp,"w"))
    local ok=pcall(h.write,data)
    local closed=pcall(h.close)
    if not ok or not closed or readSmall(tmp)~=data then
      if fs.exists(tmp) then fs.delete(tmp) end
      error("Cannot save pairing. Check free space.",0)
    end
    local saved=false
    local good,why=pcall(function()
      if old then
        assert(readSmall(path)==old,"Pairing changed")
        fs.move(path,bak)
        saved=true
      else assert(not fs.exists(path),"File already exists") end
      fs.move(tmp,path)
    end)
    if not good then
      if saved and not fs.exists(path) then fs.move(bak,path) end
      if fs.exists(tmp) then fs.delete(tmp) end
      error(why,0)
    end
    if saved then fs.delete(bak) end
  end
  local function runner(id)
    return ('-- MineTV paired renderer %d\nif fs.exists("/tv.lua") then\n  shell.run("/tv.lua","standby","%d")\nend\n'):format(id,id)
  end
  function boot.saved()
    local s=readSmall(hook)
    local id=s and tonumber(s:match("^%-%- MineTV paired renderer (%d+)"))
    if valid(id) and runner(id)==s then return id end
  end
  function boot.install(id)
    assert(valid(id) and id~=os.getComputerID(),"Invalid main computer ID")
    if boot.saved()==id then return end
    assert(not fs.exists(hook),"Keeping "..hook..". Check it before pairing.")
    assert(not fs.exists("/startup") or fs.isDir("/startup"),"Existing /startup file. Kept unchanged.")
    assert(not settings or not settings.get or settings.get("shell.allow_startup")~=false,
      "shell.allow_startup is off. Enable startup before pairing.")
    assert(fs.exists("/tv.lua"),"Install the player at /tv.lua first")
    if not fs.exists("/startup") then fs.makeDir("/startup") end
    put(hook,runner(id))
    if fs.exists("/startup.lua") then print("Your startup.lua must finish before standby.") end
  end
  local function packed(ids)
    return "MineTV wake 1\n"..table.concat(ids,",").."\n"
  end
  local function list()
    if not fs or not fs.exists(wake) then return {} end
    local s=readSmall(wake)
    local raw=s and s:match("^MineTV wake 1\n([%d,]+)\n$")
    if not raw then return end
    local ids={}
    for n in raw:gmatch("%d+") do
      n=tonumber(n)
      if not valid(n) or n==os.getComputerID() or #ids>1 or ids[1]==n then return end
      ids[#ids+1]=n
    end
    if #ids>0 and packed(ids)==s then return ids,s end
  end
  function boot.remove()
    if boot.saved() then
      fs.delete(hook)
      print("Renderer unpaired. Manual startup restored.")
    elseif fs.exists(wake) then
      assert(list(),"Keeping unrecognized "..wake)
      fs.delete(wake)
      print("Forgot wake IDs. Unpair the renderers too.")
    else print("No MineTV pairing on this computer.") end
  end
  function boot.remember(n)
    local ids,old=list()
    assert(ids,"Keeping unrecognized "..wake)
    for _,k in ipairs(ids) do if k==n then return end end
    assert(#ids<2,"Two wake IDs saved. Run tv unpair here to reset.")
    ids[#ids+1]=n
    table.sort(ids)
    put(wake,packed(ids),old)
    print("Remembered renderer #"..n.." for power-on.")
  end
  function boot.power(joined)
    local ids=list()
    if not ids or #ids==0 then return end
    local want={}
    for _,n in ipairs(ids) do
      if not joined or not joined[n] then want[n]=true end
    end
    if not next(want) then return end
    peripheral.find("computer",function(_,pc)
      pcall(function()
        local n=pc.getID()
        if want[n] then
          want[n]=nil
          if pc.isOn()==false then
            pc.turnOn()
            print("Starting renderer #"..n)
          end
        end
      end)
      return false
    end)
    for _,n in ipairs(ids) do
      if want[n] and not joined then print("PC #"..n.." hidden. Enable its wired modem for power-on.") end
    end
    return true
  end
  function boot.wait(repo,want,scan)
    local port=47159
    local m,side,opened
    local function release()
      if opened then pcall(m.close,port) end
      m,side,opened=nil,nil,nil
    end
    local function connect()
      m=peripheral.find("modem",function(_,p) return not p.isWireless() end)
      if m then
        side=peripheral.getName(m)
        opened=not m.isOpen(port)
        if opened then m.open(port) end
      else print("Waiting for a wired modem. Q exits.") end
    end
    local function listen()
      connect()
      local timer=scan and os.startTimer(2)
      local found
      while true do
        local e,a,b,c,p=os.pullEvent()
        if e=="key" and a==keys.q then return end
        if e=="peripheral_detach" and a==side then release() connect()
        elseif e=="peripheral" and not m then connect()
        elseif e=="timer" and timer and a==timer then
          assert(found,"No controller found. Start tv on the main PC first.")
          return found
        elseif m and e=="modem_message" and a==side and b==port and c==port and type(p)=="table"
            and p.v=="MT6H" and p.boot==1 and p.root==repo and not p.done and not p.paired
            and valid(p.uid) and p.uid~=os.getComputerID() and (not want or p.uid==want)
            and type(p.born)=="number" and p.born>=0 and p.born<=now()+1500
            and p.owner==p.me and p.me==tostring(p.uid).."-"..tostring(p.born) then
          if not scan then return p end
          assert(not found or found.uid==p.uid,"Several controllers. Use tv pair ID.")
          found=p
        end
      end
    end
    local ok,result=pcall(listen)
    release()
    if not ok then error(result,0) end
    return result
  end
  function boot.start(play,mode,arg)
    local saved=boot.saved()
    if mode=="standby" then
      assert(saved and tostring(saved)==arg,"Check /startup/minetv.lua. Run tv pair to set up.")
    elseif mode=="pair" then
      if arg then
        assert(arg:match("^%d+$") and valid(tonumber(arg)) and tonumber(arg)~=os.getComputerID(),
          "Use tv pair with the main computer's ID")
      end
      assert(not saved or not arg or saved==tonumber(arg),"Run tv unpair before changing controllers.")
    elseif not saved then
      local result=play()
      if result~="paired" then return result end
      saved=assert(boot.saved(),"Check the MineTV startup file")
    end
    local repo=source(preset~="" and preset or "Nick76e/MC-Video-Decoder/main")
    local leader
    if not saved then
      print("Looking for the main MineTV computer...")
      leader=boot.wait(repo,tonumber(arg),true)
      if not leader then return end
      saved=leader.uid
      boot.install(saved)
      print("Paired with controller #"..saved)
    end
    while true do
      if not leader then
        print("Standby / main #"..saved.." / Q for shell")
        leader=boot.wait(repo,saved,false)
      end
      if not leader then return end
      local result=play(leader)
      if type(result)=="number" then return result end
      if result=="quit" then return end
      leader=nil
    end
  end
end

local function touchTV(leaderPacket)
  local config=preset~="" and preset or "Nick76e/MC-Video-Decoder/main"
  local repo,folder=source(config)
  local direct=folder:match("^Clips/([%w_.%-]+)$")
  local port=47159
  local modem=peripheral.find("modem",function(_,m) return not m.isWireless() end)
  local side=modem and peripheral.getName(modem)
  local opened=modem and not modem.isOpen(port)
  local born,id=now(),os.getComputerID()
  local me=tostring(id).."-"..tostring(born)
  local bus={modem=modem,side=side}
  local members={}
  local updater=makeUpdater()
  local updateOpened=false
  local owner,live,stamp,seq=nil,nil,0,0
  local paired=leaderPacket and leaderPacket.uid
  local remembered={}
  local lastLeader=born
  local leaderID,leaderBorn,recheckAt
  local function stopSession(reason)
    bus.endAll=true
    if owner and owner~=me then bus.powerOff=reason end
  end
  local function tell(ending)
    if not modem then return end
    local p={v="MT6H",updates=1,boot=1,paired=paired,root=repo,uid=id,born=born,me=me,owner=owner,done=ending,ack=bus.finished,drawing=bus.drawing}
    if owner==me and live then
      p.run=live.run
      p.mid,p.right=live[2],live[3]
      p.mt,p.mb=live.names[3],live.names[4]
      p.rt,p.rb=live.names[5],live.names[6]
    end
    modem.transmit(port,port,p)
    stamp=now()
  end
  local function accept(a,b,c,p)
    if a~=side or b~=port or c~=port or type(p)~="table" or p.v~="MT6H" or p.root~=repo
      or type(p.uid)~="number" or p.uid==id or type(p.born)~="number" or p.born<0
      or p.born>now()+1500 or p.me~=tostring(p.uid).."-"..tostring(p.born) then return end
    if p.paired and p.paired~=id then return end
    -- A quick relaunch can precede the old heartbeat timeout. Only the same
    -- controller, actually leading a newer session, can take over in place.
    if owner and owner~=me and p.uid==leaderID and p.born>leaderBorn
        and p.owner==p.me and not p.done and not p.paired and p.boot==1 then
      members[owner]=nil
      owner,leaderBorn=p.me,p.born
      bus.job,bus.finished=nil,nil
    end
    if paired and (p.uid~=paired or p.me~=owner) then return end
    local t=now()
    if p.done then
      members[p.me]=nil
      if p.me==owner and p.owner==owner then stopSession("Controller exited") end
      return
    end
    p.at=t
    members[p.me]=p
    if owner==me and p.owner==me and p.paired==id and p.boot==1 and not remembered[p.uid]
       and p.uid%1==0 and p.uid<2147483648 then
      remembered[p.uid]=true
      local good,reason=pcall(boot.remember,p.uid)
      if not good then printError("Wake ID not saved / "..tostring(reason)) end
    end
    if p.me==owner and p.owner==owner then
      lastLeader=t
      local role=p.mid==me and 2 or p.right==me and 3
      if role and type(p.run)=="string" and #p.run<100 then
        local top=role==2 and p.mt or p.rt
        local bottom=role==2 and p.mb or p.rb
        if safeName(top) and safeName(bottom) and top~=bottom then
          bus.pair,bus.role,bus.job={top,bottom},role,p.run
        end
      else bus.job=nil end
    elseif owner==me and not p.owner then tell() end
  end
  local function assign()
    if not live then return end
    local free={}
    for k,p in pairs(members) do
      if p.owner==me and k~=live[2] and k~=live[3] then free[#free+1]=k end
    end
    table.sort(free,function(a,b) return members[a].uid<members[b].uid end)
    for i=2,3 do
      if not members[live[i]] then live[i]=table.remove(free,1) end
    end
  end
  local function elect()
    if not modem then owner=me return end
    if opened then modem.open(port) end
    if paired then
      owner=leaderPacket.me
      leaderID,leaderBorn=leaderPacket.uid,leaderPacket.born
      accept(side,port,port,leaderPacket)
      tell()
      return
    end
    tell()
    -- Computers starting within a few ticks may have missed the first packet.
    local repeatAt=os.startTimer(.25)
    local timeout=os.startTimer(0.7)
    while true do
      local e,a,b,c,d=os.pullEvent()
      if e=="modem_message" then accept(a,b,c,d)
      elseif e=="timer" and a==repeatAt then tell()
      elseif e=="timer" and a==timeout then break end
    end
    local best={born=born,uid=id,me=me}
    for _,p in pairs(members) do
      -- An old renderer may still be draining a lost session.
      if not p.paired and (not p.owner or p.owner==p.me)
          and (p.born<best.born or (p.born==best.born and p.uid<best.uid)) then best=p end
    end
    owner=best.me
    leaderID,leaderBorn=best.uid,best.born
    lastLeader=now()
    tell()
    if owner==me then
      local ok,why=pcall(boot.power)
      if not ok then printError("Check renderer power / "..tostring(why))
      elseif why then recheckAt=now()+1500 end
    end
  end
  local function network()
    local timer=os.startTimer(.25)
    while not bus.endAll do
      local e,a,b,c,d=os.pullEvent()
      if e=="modem_message" then accept(a,b,c,d)
      elseif e=="timer" and a==timer then
        timer=os.startTimer(.25)
        local t=now()
        for k,p in pairs(members) do if t-p.at>3000 then members[k]=nil end end
        if owner~=me and t-lastLeader>=4000 then stopSession("Controller timed out") end
        if owner==me then
          -- A renderer may have been just about to power off at the first
          -- check. Look once more for saved PCs still absent from this run.
          if recheckAt and t>=recheckAt then
            recheckAt=nil
            local joined={}
            for _,p in pairs(members) do
              if p.owner==me then joined[p.uid]=true end
            end
            pcall(boot.power,joined)
          end
          assign()
        end
        if not bus.endAll and t-stamp>=500 then tell() end
      elseif e=="peripheral_detach" and a==side then stopSession("Wired modem detached") end
    end
    os.cancelTimer(timer)
    -- Allow an active renderer to restore its displays in the UI coroutine.
    while true do os.pullEvent() end
  end
  local function worker()
    local previous,lastRequest=nil,-10000
    updateOpened=not modem.isOpen(updater.port)
    if updateOpened then modem.open(updater.port) end
    print("MineTV  /  Renderer ready")
    if paired then
      print("Auto-start paired with #"..paired)
    else
      print("Press P to pair for automatic startup.")
    end
    print("Powers off when controller exits.")
    print("Q here for shell while idle.")
    print("Choose 6 screens on the controller.")
    while not bus.endAll do
      if bus.job and bus.job~=previous then
        previous=bus.job
        bus.drawing=true
        local ok,err=pcall(wallPlayer,bus,bus.role,bus.pair,repo,nil,bus.job)
        bus.drawing=nil
        bus.finished=previous
        if not bus.endAll then pcall(tell) end
        if not ok then
          if tostring(err)=="Terminated" then error(err,0) end
          printError(err)
        end
        if not bus.endAll then print("Waiting for the next wall session.") end
      else
        local e,a,b,c,p=os.pullEvent()
        if bus.endAll then break end
        local leader=members[owner]
        if updater.packet(side,e,a,b,c,p) and p.kind=="hello" and not bus.job
            and leader and p.group==owner and p.host==leader.uid and p.from==leader.uid
            and (p.a==id or p.b==id) and now()-lastRequest>5000 then
          local ok,info,restart=updater.run("receive",{hello=p,group=owner,auto=true,modem=modem,wall=bus})
          lastRequest=now()
          if ok then print(info) else printError(info) end
          if restart then bus.restart=restart return end
        elseif discard(e,a,b,c) then
          -- Previous download finished during the hand-off.
        elseif e=="key" and a==keys.p and not bus.job then
          if paired then print("Already paired with #"..paired)
          elseif not leader or leader.boot~=1 or leader.owner~=owner or now()-leader.at>2500 then
            printError("Wait for the main PC to run MineTV 1.3G or newer.")
          else
            local target=leader.uid
            local ok,why=pcall(boot.install,target)
            if ok then
              paired=target
              print("Auto-start paired with #"..paired)
              tell()
            else printError(why) end
          end
        elseif e=="key" and a==keys.q then bus.leave=true return end
      end
    end
  end
  local function updateWall(report)
    local ids,used={},{}
    for _,p in pairs(members) do
      if p.owner==me and p.updates==1 and now()-p.at<2500 and not used[p.uid] then
        ids[#ids+1]=p.uid
        used[p.uid]=true
      end
    end
    if #ids~=2 then return false,"Need two idle renderers running tv 1.3F or newer." end
    table.sort(ids)
    local ok,info,restart=updater.run("send",{group=me,ids=ids,auto=true,modem=modem,report=report})
    bus.restart=restart
    return ok,info,restart
  end
  local function controller()
    -- A previous renderer can still own the saved Home panel after a fast
    -- restart. Wait for it to finish restoring the panel before drawing Home.
    local pending={}
    for name,p in pairs(members) do
      if p.owner and p.owner~=p.me and p.owner~=me then pending[name]=true end
    end
    if next(pending) then
      local timeout=os.startTimer(1)
      while next(pending) do
        local e,a=os.pullEvent()
        if e=="timer" and a==timeout then break end
        for name in pairs(pending) do
          local p=members[name]
          if not p or (p.owner==me and not p.drawing) then pending[name]=nil end
        end
      end
      os.cancelTimer(timeout)
    end
    print("MineTV 1.3I  /  Controller #"..id)
    print("Auto-start setup / press P on each renderer.")
    print("Choose your layout on the monitor.")
    local last,warning
    while true do
      local count,names,warn=homeMenu(last,warning,updateWall)
      if not count then return end
      last,warning=count,warn
      if warn then print(warn) end
      local function open()
        if count==6 then
          if not modem then error("Six screens need a wired modem. Connect one and restart tv.",0) end
          seq=seq+1
          live={run=me.."/"..seq,names=names}
          assign() tell()
          wallPlayer(bus,1,names,repo,exportLayout==6 and direct or nil,live.run)
        else
          local a=assert(peripheral.wrap(names[1]),"Check first monitor")
          local b=count==2 and assert(peripheral.wrap(names[2]),"Check second monitor") or nil
          library(a,b,host..repo.."/",exportLayout==count and direct or "")
        end
      end
      local ok,err=pcall(open)
      if live then
        -- A worker may own the physical Home screen. Do not draw over it
        -- until the old renderer has restored the monitor and acknowledged.
        local was=live
        live=nil pcall(tell)
        local deadline=now()+1500
        local function released(i)
          local p=members[was[i]]
          return not p or p.ack==was.run
        end
        while (not released(2) or not released(3)) and now()<deadline do
          local alarm=os.startTimer(0.05)
          local e,a=os.pullEvent()
          if e~="timer" or a~=alarm then os.cancelTimer(alarm) end
        end
      end
      if not ok then
        if tostring(err)=="Terminated" then error(err,0) end
        printError(err)
        warning=tostring(err):sub(-68)
      end
    end
  end
  local function run()
    if paired and not modem then return end
    elect()
    local task=owner==me and controller or worker
    if modem then parallel.waitForAny(network,task) else task() end
  end
  local ok,err=pcall(run)
  if owner==me then pcall(tell,true) end
  if updateOpened then pcall(modem.close,updater.port) end
  if opened then pcall(modem.close,port) end
  -- Release the panels and owned modem channels before cutting power. A
  -- coordinated update also ends the old session, but must relaunch instead.
  if bus.restart then return bus.restart end
  if bus.leave then return "quit" end
  if bus.powerOff and owner and owner~=me then
    print(bus.powerOff..". Powering off.")
    if os.shutdown then os.shutdown() end
    return "quit"
  end
  if not ok then error(err,0) end
  if paired then return "paired" end
end

local function main()
  if first=="unpair" then return boot.remove() end
  if not first or first=="pair" or first=="standby" then return boot.start(touchTV,first,second) end
  if first=="update" or first=="receive" or first=="restore" then
    local method=first=="update" and (second=="solo" and "solo" or "send") or first
    local ok,info=makeUpdater().run(method)
    if ok then print(info) else printError(info) end
    return
  end
  if first=="speakers" then
    local screen=term.current()
    local fg,bg=screen.getTextColor(),screen.getBackgroundColor()
    local blink=screen.getCursorBlink()
    local ok,saved=pcall(mixer,screen)
    screen.setTextColor(fg) screen.setBackgroundColor(bg)
    screen.clear() screen.setCursorPos(1,1) screen.setCursorBlink(blink)
    if not ok then error(saved,0) end
    if not saved then print("Could not save speaker settings.") end
    return
  end
  local wall=first=="wall"
  local arg=first
  if wall then arg=second end
  local path=arg or preset
  if not path or path=="" then
    print("Enter OWNER/REPO/BRANCH or a movie path")
    path=read()
    if not path or path=="" then return end
  end
  local repo,folder=source(path)
  if folder=="Clips" then folder="" end
  local m,other
  if wall then
    print("Tap the LEFT display, then the RIGHT one.")
    print("Both must be separate Advanced Monitors. Q exits.")
    while not other do
      local e,a=os.pullEvent()
      if e=="key" and a==keys.q then return end
      if e=="monitor_touch" then
        local p=peripheral.wrap(a)
        if p and p.isColor and p.isColor() then
          if not m then m=p print("Left set. Now tap right.")
          elseif a~=peripheral.getName(m) then other=p
          else print("Tap a different display on the right.") end
        end
      end
    end
  else m=peripheral.find("monitor",function(_,p) return p.isColor() end) end
  if not m then print("Connect an Advanced Monitor.") return end
  local root=host..repo.."/"
  if arg and folder~="" then
    local ok,msg,back=runMovie(root..folder.."/",m,other)
    if not ok then printError(msg)
    elseif back then library(m,other,root,(folder:gsub("^Clips/","")))
    else print(msg) end
  else library(m,other,root,(folder:gsub("^Clips/",""))) end
end
local ok,err=pcall(main)
if not ok then
  if tostring(err)~="Terminated" then printError(tostring(err)) end
elseif type(err)=="number" then
  -- All handlers and monitors have been released. The controller goes first.
  sleep(math.max(0,err-now())/1000)
  local nextPlayer,reason=loadfile("/tv.lua","t",_ENV)
  if not nextPlayer then printError(reason) return end
  return nextPlayer()
end
