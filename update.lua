-- MineTV 1.3F / wired installer for Nick76e/MC-Video-Decoder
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
    tx.meta=manifest()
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
    local tx={id=os.getComputerID(),report=opt.report or print,group=opt.group or "setup",auto=opt.auto}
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

local mode=...
if mode and mode~="receive" and mode~="solo" and mode~="restore" then
  print("Run update, update receive, update solo or update restore.")
  return
end
local ok,info=makeUpdater().run(mode or "send")
if ok then print(info) else printError(info) end
