--:Minify:--!lz4
local EFI,inpArgs=...
--pf
EFI.beep(440, 500)
EFI.hipwr=true
local screen=EFI.screenCtl
local ifs=EFI.initfs
local disks=EFI.disks
local arch=EFI.architecture
local kernel = {}
kernel.LOG_Text=""
kernel.version="HyperionOS V1.2.5"
kernel.tag="1.2.5"
kernel.process = "Kernel"
kernel.users={[0]="root",[1000]="User"}
kernel.hostname = "hyperion"
kernel.groups = {}
kernel.uid = 0
kernel.gid = 0
kernel.status = "start"
kernel.key = {}
kernel.cache = {}
kernel.cache.preload = {}
kernel.unixSockets={}
kernel._G=_G
kernel.sleep=sleep

_G.sleep=nil
local windowsExp = false

function kernel.log(msg, tag, c, nopanic)
    local f=function()
        c=c or 0x6D6D6D
        kernel.LOG_Text = kernel.LOG_Text..tostring(EFI:date()).." "..kernel.users[kernel.uid].." "..kernel.process.."["..tostring(tag or "INFO").."]: "..msg.."\n"
        if kernel.status == "start" then
            screen:setTextColor(c)
            screen:print(tostring(EFI:date()).." "..kernel.users[kernel.uid].." "..kernel.process.."["..tostring(tag or "INFO").."]: "..msg)
        elseif kernel.status == "term" then
            kernel.standbyTask=kernel.currentTask
            kernel.currentTask=kernel.kernelTask
            local file=kernel.vfs.open("/dev/console", "w")
            kernel.vfs.devctl(file,"sfgc",c)
            kernel.vfs.write(file,tostring(EFI:date()).." "..kernel.users[kernel.uid].." "..kernel.process.."["..tostring(tag or "INFO").."]: "..msg.."\n")
            kernel.vfs.close(file)
            kernel.currentTask=kernel.standbyTask
        end
    end

    local ok,err = xpcall(f,debug.traceback)
    if not ok and not nopanic then
        kernel.panic(err)
    end
end

function kernel.PANIC(msg)
    if kernel.status~="Panic" then
        kernel.log("PANIC: "..msg, "PANIC", 0xFF0000)
        pcall(kernel["saveLog"])
        kernel.status="Panic"
        kernel.reason=msg
        screen:enable()
        screen:setTextColor(0xFF0000)
        screen:setBackgroundColor(0x000000)
        screen:clear()
        screen:resetCursor()
        screen:print(kernel.LOG_Text)
        screen:print("KERNEL PANIC!\n"..msg.."\nSystem halted.")
        screen:print("Press any key to continue...")
        kernel.exitMain = true
    end
    while true do
        EFI:yield()
        local event={EFI:getMachineEvent()}
        if event[1]=="keyPressed" then
            break
        end
    end
    EFI.status="reboot"
    error("KERNEL PANIC")
end
kernel.panic=kernel.PANIC

if windowsExp then
    screen:setTextColor(0xFFFFFF)
    screen:setBackgroundColor(0x0000FF)
    screen:clear()
    screen:resetCursor()
    screen:print("\n\n\n\n\n   :(")
    screen:print("\n   Your PC ran into a problem and needs to restart. We're just collecting some error")
    screen:print("   info, and then we'll restart for you.\n")
    screen:print("\n\n\n   Stop code: average windows experience")
    while true do end
end

kernel.log("Kernel loaded.")
kernel.log("Parsing arguments...")
local args = {}
local cloptions = {
    rootdrive=""
}

local longOptions = {
    rootdrive="rootdrive"
}

local i = 1

while i <= #inpArgs do
    local v = inpArgs[i]

    local function f()
        if type(v) ~= "string" then
            kernel.log("Invalid argument: "..tostring(i))
            return
        end

        if v:sub(1, 2) == "--" then
            local opt, value = v:match("^%-%-(.-)=(.*)$")

            if not opt then
                opt = v:sub(3)
            end

            local key = longOptions[opt]

            if not key then
                kernel.log("Unrecognized option '--" .. opt .. "'.")
                return
            end

            if type(cloptions[key]) == "boolean" then
                if value ~= nil then
                    kernel.log("Option '--" .. opt .. "' does not take an argument.")
                    return
                end

                cloptions[key] = true
            else
                if value == nil then
                    i = i + 1
                    value = inpArgs[i]
                end

                if value == nil then
                    kernel.log("Option '--" .. opt .. "' requires an argument.")
                    return
                end

                cloptions[key] = value
            end
        elseif v:sub(1, 1) == "-" then
            for j = 2, #v do
                local opt = v:sub(j, j)

                if cloptions[opt] == nil then
                    kernel.log("Invalid option '-" .. opt .. "'.")
                    return
                end

                if type(cloptions[opt]) ~= "boolean" then
                    kernel.log("Option '-" .. opt .. "' requires '--" .. opt .. "=value'.")
                    return
                end

                cloptions[opt] = true
            end
        else
            args[#args + 1] = v
        end
    end
    f()

    i = i + 1
end
kernel.cloptions=cloptions
kernel.args=args

kernel.log("Mounting init disks...")
disks.refresh()
ifs.update(disks)
kernel.disks={}
for _,v in disks.list() do
    kernel.disks[v.address] = v
end
ifs.mount("$", "/boot/")

local split = function(str, delim, maxResultCountOrNil)
    assert(#delim == 1, "only delim len 1 supported for now")
    maxResultCountOrNil = (maxResultCountOrNil or 0)-1
    local rv = {}
    local buf = ""
    for i = 1, #str do
        local c = string.sub(str,i,i)
        if #rv ~= maxResultCountOrNil and c == delim then
            table.insert(rv, buf)
            buf = ""
        else
            buf = buf..c
        end
    end
    table.insert(rv, buf)
    return rv
end

function kernel.parseINI(str)
    local conf = {}
    local section = nil

    local function convert(value)
        if value == "true" then
            return true
        elseif value == "false" then
            return false
        end

        local number = tonumber(value)
        if number ~= nil then
            return number
        end

        return value
    end

    for line in str:gmatch("[^\r\n]+") do
        -- trim whitespace
        line = line:match("^%s*(.-)%s*$")

        -- skip empty lines and comments
        if line ~= "" and not line:match("^[;#]") then
            -- section
            local sec = line:match("^%[(.-)%]$")

            if sec then
                section = sec
                conf[section] = conf[section] or {}
            else
                -- key=value
                local key, value = line:match("^(.-)=(.*)$")

                if key then
                    key = key:match("^%s*(.-)%s*$")
                    value = value:match("^%s*(.-)%s*$")

                    value = convert(value)

                    if section then
                        conf[section][key] = value
                    else
                        conf[key] = value
                    end
                end
            end
        end
    end

    return conf
end

if not ifs.isFile("/boot/boot.cfg") then
    kernel.log("First boot detected writing boot.cfg", "INFO", 0x00FF00)
    ifs.writeAllText("/boot/boot.cfg",ifs.readAllText("/boot/safeboot.cfg"))
    kernel.firstBoot=true
end

kernel.config = kernel.parseINI(ifs.readAllText("/boot/boot.cfg"))

local skip=false
local mounted={}
local root=false
if not ifs.isFile("/boot/fstab") then
    kernel.log("Generating fstab", "INFO", 0x00FF00)
    ifs.writeAllText("/boot/fstab",(kernel.cloptions.rootdrive~="" and "U "..kernel.cloptions.rootdrive..";/\n" or "").."U $;/boot/\nV devfs0000;/dev/\nV tmpfs0000;/tmp/\nV procfs0000;/proc/")
end

local fstab=ifs.readAllText("/boot/fstab")
for i,v in ipairs(split(fstab,"\n")) do
    if v:sub(1,1)=="U" or v:sub(1,1)=="F" then
        local id=""
        for i=3,#v do
            if v:sub(i,i)==";" then
                if i==3 then kernel.log("Invalid fstab line... Skipping.","WARN", 0xFF8800) skip = true break end
                id=v:sub(3,i-1)
            end
        end
        if not skip then
            local path=v:sub(#id+4)
            if path=="/" then root=true end
            mounted[id]=true
            ifs.mount(id,path)
        else
            skip=false
        end
    end
end
if not root then
    kernel.log("No rootdisk found, prompting user...", "WARN", 0xFF8800)
    screen:setTextColor(0xDDDDDD)
    screen:print("Disk to mount to /:")
    local idx=1
    local canadates={}
    for i,v in pairs(kernel.disks) do
        if not mounted[i] then
            screen:print("("..idx..") : "..i)
            canadates[idx]=i
            idx=idx+1
        end
    end
    while true do
        EFI:yield()
        local event={EFI:getMachineEvent()}
        if event[1]=="keyTyped" then
            if tonumber(event[3]) then
                if canadates[tonumber(event[3])] then
                    fstab="U "..canadates[tonumber(event[3])]..";/\n"..fstab
                    ifs.mount(canadates[tonumber(event[3])], "/")
                    break
                end
            end
            screen:print(event[1], event[3])
        end
    end
end
kernel.log("Disks initialized")

function kernel.saveLog()
    if kernel.status=="running" then
        local file = kernel.vfs.open("/var/log/syslog.log", "w")
        kernel.vfs.write(file, kernel.LOG_Text)
        kernel.vfs.close(file)
    else
        ifs.writeAllText("/var/log/syslog.log", kernel.LOG_Text)
    end
end

function kernel.newFifo()
    local fifo = {}
    fifo.push=function(data)
        table.insert(fifo, data)
    end
    fifo.pop=function()
        return table.remove(fifo,1)
    end
    return fifo
end

function kernel.newUUID()
    local template = "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
    local uuid = ""
    for i = 1, #template do
        local c = template:sub(i,i)
        if c == "x" then
            uuid = uuid .. string.format("%x", math.random(0, 15))
        elseif c == "y" then
            uuid = uuid .. string.format("%x", math.random(8, 11))
        else
            uuid = uuid .. c
        end
    end
    return uuid
end

function kernel.sfile(str, writeable)
    local buf = {str or ""}
    local pos = 1
    local closed = false

    local function content()
        return table.concat(buf)
    end

    local function set_content(s)
        buf = {s}
    end

    local function flush()
        str=content()
    end

    local file = {}

    function file.read(n)
        assert(not closed, "file is closed")

        local s = content()
        local len = #s

        if not n then
            local out = s:sub(pos)
            pos = len + 1
            return out
        end

        local out = s:sub(pos, pos + n - 1)
        pos = pos + #out
        return out
    end

    if writeable then
        function file.write(data)
            assert(not closed, "file is closed")

            local s = content()
            local before = s:sub(1, pos - 1)
            local after = s:sub(pos + #data)

            set_content(before .. data .. after)
            pos = pos + #data

            return true
        end
    end

    function file.seek(whence, offset)
        assert(not closed, "file is closed")

        local s = content()
        local len = #s

        whence = whence or "cur"
        offset = offset or 0

        if whence == "set" then
            pos = offset + 1
        elseif whence == "cur" then
            pos = pos + offset
        elseif whence == "end" then
            pos = len + offset + 1
        else
            error("invalid whence")
        end

        if pos < 1 then pos = 1 end
        if pos > len + 1 then pos = len + 1 end

        return pos - 1
    end

    function file.close()
        assert(not closed, "file is closed")
        flush()
        closed = true
    end

    function file.flush()
        assert(not closed, "file is closed")
        flush()
    end

    function file.content()
        return str
    end

    return file
end

kernel.syscalls={}
local modules={[0]={}}
for i=0, 100 do
    modules[i]={}
end

kernel.log("Gathering modules")
if not ifs.isDir("/lib/modules") then
    kernel.panic("No kernel modules available")
end
for _, i in ipairs(ifs.list("/lib/modules")) do
    local modlist = ifs.list("/lib/modules/"..i)
    if not modlist then
        kernel.log("WARNING: could not list /lib/modules/"..i.." (skipping)", "WARN", 0xFF8800)
    else
        for _,v in ipairs(modlist) do
            local prior=tonumber(v:sub(1,2))
            if prior then
                modules[prior+1][#modules[prior+1]+1]=i.."/"..v
            end
        end
    end
end

kernel.ifs=ifs
--pf
kernel.apis=EFI.firmware
--pf
kernel.EFI=EFI
kernel.arch=arch
kernel.initdisks=disks
kernel.screen=screen
kernel.processes={}
kernel.fstab=fstab
kernel.denied={}
kernel.loadingModule="kernel"
kernel.perTaskHooks={}
kernel.mainHooks={}
kernel.runhooks={}
local loadedmodules={}

function kernel.getLoadedModules()
    return table.deepcopy(loadedmodules)
end

-- args {taskobj, pid}
function kernel.execPerTask(func, prior)
    if not kernel.perTaskHooks[prior] then kernel.perTaskHooks[prior]={} end
    kernel.perTaskHooks[prior][#kernel.perTaskHooks[prior]+1] = func
    return #kernel.perTaskHooks[prior]
end

function kernel.execOnMain(func)
    kernel.mainHooks[#kernel.mainHooks+1] = func
    return #kernel.mainHooks
end

function kernel.runWhenLoaded(func)
    kernel.runhooks[#kernel.runhooks+1] = func
    return #kernel.runhooks
end

--[[
function kernel.loadModule(data)
    if kernel.vfs.exists(data) then
        local f=kernel.vfs.open(data,"r")
        data=kernel.vfs.read(1024*1024*4)
        kernel.vfs.close(f)
    end
    local func=load(data, "RuntimeModule")
end
]]

kernel.kernelTask = {
    name="kernel",
    status="R",
    pid=0,
    tgid=0,
    uid=0,
    fd={},
    exit="",
    sleep=0,
    ivs=0,
    vs=0,
    children={},
    syscallReturn={},
    cwd="/",
    timeSlice=0,
    lastTime=0,
    totalTime=0,
    numRuns=0
}
kernel.currentTask = kernel.kernelTask

function kernel.ctxsw(task)
    local t=kernel.currentTask
    kernel.currentTask=task
    kernel.uid=kernel.currentTask.euid or kernel.currentTask.uid
    kernel.process=kernel.currentTask.name
    return t
end

function kernel.shutdown()
    kernel.exitMain=true
    kernel.status="shutdown"
end

function kernel.reboot()
    kernel.exitMain=true
    kernel.status="reboot"
end

function kernel.halt()
    kernel.exitMain=true
    kernel.status="halt"
end

function kernel.asyncReturn(...)
    kernel.currentTask.syscallReturn = {...}
end

function kernel.deny(moduleid)
    kernel.denied[moduleid]=true
    if kernel.config.showModLoad then kernel.log("Module "..kernel.loadingModule.." denied "..moduleid, "DBUG", 0xFF0000) end
end

kernel.syscalls["time"]=function() return kernel.EFI:getEpochMs() end
kernel.syscalls["date"]=function() return kernel.EFI:date() end
kernel.syscalls["log"]=kernel.log
kernel.syscalls["tag"]=function() return kernel.tag end
kernel.syscalls["getUptime"]=function() return kernel.EFI:getUptime() end
kernel.syscalls["getUsername"]=function(uid) return kernel.users[uid or kernel.uid] end
kernel.syscalls["getHostname"]=function() return kernel.hostname end
kernel.syscalls["getHost"]=function() return kernel.apis._HOST end
kernel.syscalls["version"]=function() return kernel.version end
kernel.syscalls["setHostname"]=function(name) if kernel.uid~=0 then error("Permission denied") end kernel.hostname=name end
kernel.syscalls["arch"]=function() return kernel.arch end
kernel.syscalls["sysdump"]=function()
    local rv={}
    for i,v in pairs(kernel.syscalls) do
        rv[#rv+1] = i
    end
    return rv
end
kernel.syscalls["reboot"]=function()
    if kernel.uid==0 or kernel.groups.wheel then
        kernel.reboot()
    end
end
kernel.syscalls["shutdown"]=function()
    if kernel.uid==0 or kernel.groups.wheel then
        kernel.shutdown()
    end
end
kernel.syscalls["halt"]=function()
    if kernel.uid==0 or kernel.groups.wheel then
        kernel.halt()
    end
end
kernel.syscalls["saveLog"]=function()
    if kernel.uid==0 or kernel.groups.wheel then
        kernel.saveLog()
    end
end

local nativeLoad = load
kernel.nativeLoad = load

local function lz4FrameDecompress(frame)
    if type(frame) ~= "string" then
        error("LZ4 input must be a string", 0)
    end

    local frameMagic = string.char(4, 34, 77, 24)
    local framePos = 1
    local frames = {}

    local function readU32(data, pos)
        if pos + 3 > #data then
            error("truncated LZ4 frame", 0)
        end
        local a, b, c, d = data:byte(pos, pos + 3)
        return a + b * 256 + c * 65536 + d * 16777216, pos + 4
    end

    local function appendString(out, data)
        for i = 1, #data do
            out[#out + 1] = data:byte(i)
        end
    end

    local function bytesToString(bytes)
        local chunks = {}
        local unpackValues = table.unpack or unpack
        local chunkSize = 4096
        for first = 1, #bytes, chunkSize do
            local last = math.min(first + chunkSize - 1, #bytes)
            chunks[#chunks + 1] = string.char(unpackValues(bytes, first, last))
        end
        return table.concat(chunks)
    end

    while framePos <= #frame do
        if frame:sub(framePos, framePos + 3) ~= frameMagic then
            error("invalid LZ4 frame magic", 0)
        end
        framePos = framePos + 4

        if framePos + 1 > #frame then
            error("truncated LZ4 frame header", 0)
        end

        local flg = frame:byte(framePos)
        local bd = frame:byte(framePos + 1)
        framePos = framePos + 2

        if math.floor(flg / 64) ~= 1 then
            error("unsupported LZ4 frame version", 0)
        end
        if math.floor((flg % 4) / 2) ~= 0 then
            error("reserved LZ4 frame flag is set", 0)
        end

        local hasBlockChecksum = math.floor(flg / 16) % 2 == 1
        local hasContentSize = math.floor(flg / 8) % 2 == 1
        local hasContentChecksum = math.floor(flg / 4) % 2 == 1
        local hasDictionaryId = flg % 2 == 1
        local blockMaxCode = math.floor(bd / 16) % 8
        if blockMaxCode < 4 or blockMaxCode > 7 then
            error("invalid LZ4 maximum block size", 0)
        end

        if hasContentSize then
            if framePos + 7 > #frame then
                error("truncated LZ4 content-size field", 0)
            end
            framePos = framePos + 8
        end
        if hasDictionaryId then
            if framePos + 3 > #frame then
                error("truncated LZ4 dictionary-id field", 0)
            end
            framePos = framePos + 4
        end

        if framePos > #frame then
            error("truncated LZ4 header checksum", 0)
        end
        framePos = framePos + 1

        local output = {}

        while true do
            local blockSize
            blockSize, framePos = readU32(frame, framePos)
            if blockSize == 0 then
                break
            end

            local uncompressed = blockSize >= 2147483648
            local compressedSize = blockSize % 2147483648
            if compressedSize == 0 or framePos + compressedSize - 1 > #frame then
                error("invalid or truncated LZ4 block", 0)
            end

            local block = frame:sub(framePos, framePos + compressedSize - 1)
            framePos = framePos + compressedSize

            if uncompressed then
                appendString(output, block)
            else
                local p = 1
                while p <= #block do
                    local token = block:byte(p)
                    p = p + 1

                    local literalLength = math.floor(token / 16)
                    if literalLength == 15 then
                        local extension
                        repeat
                            if p > #block then
                                error("truncated LZ4 literal length", 0)
                            end
                            extension = block:byte(p)
                            p = p + 1
                            literalLength = literalLength + extension
                        until extension ~= 255
                    end

                    if p + literalLength - 1 > #block then
                        error("truncated LZ4 literals", 0)
                    end
                    for i = 0, literalLength - 1 do
                        output[#output + 1] = block:byte(p + i)
                    end
                    p = p + literalLength

                    if p > #block then
                        break
                    end
                    if p + 1 > #block then
                        error("truncated LZ4 match offset", 0)
                    end

                    local offset = block:byte(p) + block:byte(p + 1) * 256
                    p = p + 2
                    if offset == 0 or offset > #output then
                        error("invalid LZ4 match offset", 0)
                    end

                    local matchLength = token % 16
                    if matchLength == 15 then
                        local extension
                        repeat
                            if p > #block then
                                error("truncated LZ4 match length", 0)
                            end
                            extension = block:byte(p)
                            p = p + 1
                            matchLength = matchLength + extension
                        until extension ~= 255
                    end
                    matchLength = matchLength + 4

                    for _ = 1, matchLength do
                        output[#output + 1] = output[#output - offset + 1]
                    end
                end
            end

            if hasBlockChecksum then
                if framePos + 3 > #frame then
                    error("truncated LZ4 block checksum", 0)
                end
                framePos = framePos + 4
            end
        end

        if hasContentChecksum then
            if framePos + 3 > #frame then
                error("truncated LZ4 content checksum", 0)
            end
            framePos = framePos + 4
        end

        frames[#frames + 1] = bytesToString(output)
    end

    return table.concat(frames)
end

_G.load = function(chunk, chunkname, mode, env)
    if type(chunk) == "string"
        and chunk:sub(1, 4) == string.char(4, 34, 77, 24) then
        local ok, decoded = pcall(lz4FrameDecompress, chunk)
        if not ok then
            return nil, decoded
        end
        chunk = decoded
    end

    return nativeLoad(chunk, chunkname, mode, env)
end

kernel.decompressLZ4Frame = lz4FrameDecompress
kernel.syscalls["decompressLZ4"]=lz4FrameDecompress

local function lz4FrameCompress(data)
    if type(data) ~= "string" then
        error("LZ4 input must be a string", 0)
    end

    local function u32(n)
        return n % 4294967296
    end

    local function bitXor(a, b)
        local result = 0
        local power = 1

        a = u32(a)
        b = u32(b)

        for _ = 1, 32 do
            if a % 2 ~= b % 2 then
                result = result + power
            end

            a = math.floor(a / 2)
            b = math.floor(b / 2)
            power = power * 2
        end

        return result
    end

    local function bitLShift(a, n)
        return u32(u32(a) * 2 ^ n)
    end

    local function bitRShift(a, n)
        return math.floor(u32(a) / 2 ^ n)
    end

    local function rotl(a, n)
        return u32(
            bitLShift(a, n) +
            bitRShift(a, 32 - n)
        )
    end

    local function readU32(s, p)
        local a, b, c, d = s:byte(p, p + 3)

        return a + b * 256 + c * 65536 + d * 16777216
    end

    local function writeU32(n)
        n = u32(n)

        return string.char(
            n % 256,
            math.floor(n / 256) % 256,
            math.floor(n / 65536) % 256,
            math.floor(n / 16777216) % 256
        )
    end

    local P1 = 2654435761
    local P2 = 2246822519
    local P3 = 3266489917
    local P4 = 668265263
    local P5 = 374761393

    local function xxh32(s)
        local len = #s
        local p = 1
        local h

        local function round(acc, input)
            acc = u32(acc + u32(input * P2))
            acc = rotl(acc, 13)
            return u32(acc * P1)
        end

        if len >= 16 then
            local v1 = u32(P1 + P2)
            local v2 = P2
            local v3 = 0
            local v4 = u32(-P1)

            while p <= len - 15 do
                v1 = round(v1, readU32(s, p))
                v2 = round(v2, readU32(s, p + 4))
                v3 = round(v3, readU32(s, p + 8))
                v4 = round(v4, readU32(s, p + 12))

                p = p + 16
            end

            h = u32(
                rotl(v1, 1) +
                rotl(v2, 7) +
                rotl(v3, 12) +
                rotl(v4, 18)
            )
        else
            h = P5
        end

        h = u32(h + len)

        while p <= len - 3 do
            h = u32(h + u32(readU32(s, p) * P3))
            h = u32(rotl(h, 17) * P4)

            p = p + 4
        end

        while p <= len do
            h = u32(h + u32(s:byte(p) * P5))
            h = u32(rotl(h, 11) * P1)

            p = p + 1
        end

        h = bitXor(h, bitRShift(h, 16))
        h = u32(h * P2)
        h = bitXor(h, bitRShift(h, 13))
        h = u32(h * P3)
        h = bitXor(h, bitRShift(h, 16))

        return u32(h)
    end

    local function compressBlock(src)
        local n = #src

        if n < 13 then
            return src
        end

        local output = {}
        local hashTable = {}

        local anchor = 1
        local i = 1

        local function emitLength(length)
            local result = {}

            while length >= 255 do
                result[#result + 1] = string.char(255)
                length = length - 255
            end

            result[#result + 1] = string.char(length)

            return table.concat(result)
        end

        local function emitSequence(
            literalStart,
            literalLength,
            offset,
            matchLength
        )
            local matchCode = matchLength and matchLength - 4 or 0

            local token =
                math.min(literalLength, 15) * 16 +
                math.min(matchCode, 15)

            output[#output + 1] = string.char(token)

            if literalLength >= 15 then
                output[#output + 1] =
                    emitLength(literalLength - 15)
            end

            if literalLength > 0 then
                output[#output + 1] = src:sub(
                    literalStart,
                    literalStart + literalLength - 1
                )
            end

            if offset then
                output[#output + 1] = string.char(
                    offset % 256,
                    math.floor(offset / 256)
                )

                if matchCode >= 15 then
                    output[#output + 1] =
                        emitLength(matchCode - 15)
                end
            end
        end

        while i <= n - 12 do
            local sequence = readU32(src, i)
            local hash = u32(sequence * 2654435761) % 65536

            local previous = hashTable[hash]
            hashTable[hash] = i

            local matchLength = 0
            local matchOffset = 0

            if previous and i - previous <= 65535 then
                if src:sub(previous, previous + 3) ==
                    src:sub(i, i + 3) then

                    matchOffset = i - previous
                    matchLength = 4

                    local maxLength = n - 5 - i + 1

                    while matchLength < maxLength do
                        if src:byte(previous + matchLength) ~=
                            src:byte(i + matchLength) then
                            break
                        end

                        matchLength = matchLength + 1
                    end
                end
            end

            if matchLength >= 4 then
                local literalLength = i - anchor

                emitSequence(
                    anchor,
                    literalLength,
                    matchOffset,
                    matchLength
                )

                local oldI = i

                i = i + matchLength
                anchor = i

                for p = oldI + 1, math.min(i - 1, n - 12) do
                    local h =
                        u32(readU32(src, p) * 2654435761) % 65536

                    hashTable[h] = p
                end
            else
                i = i + 1
            end
        end

        local literalLength = n - anchor + 1

        emitSequence(
            anchor,
            literalLength,
            nil,
            nil
        )

        return table.concat(output)
    end

    local BLOCK_SIZE = 65536
    local MAGIC = string.char(4, 34, 77, 24)

    local descriptor = string.char(
        0x60,
        0x40
    )

    local headerChecksum =
        math.floor(xxh32(descriptor) / 256) % 256

    local output = {
        MAGIC,
        descriptor,
        string.char(headerChecksum)
    }

    for position = 1, #data, BLOCK_SIZE do
        local block = data:sub(
            position,
            math.min(position + BLOCK_SIZE - 1, #data)
        )

        local compressed = compressBlock(block)

        if #compressed >= #block then
            output[#output + 1] =
                writeU32(#block + 2147483648)

            output[#output + 1] = block
        else
            output[#output + 1] =
                writeU32(#compressed)

            output[#output + 1] = compressed
        end
    end

    output[#output + 1] = writeU32(0)

    return table.concat(output)
end

kernel.compressLZ4Frame = lz4FrameCompress
kernel.syscalls["compressLZ4"] = lz4FrameCompress

ifs.writeAllText("/boot/fstab", fstab)
kernel.saveLog()
kernel.log("Running modules")
for _,p in ipairs(modules) do
    for _,v in ipairs(p) do
        kernel.loadingModule=v
        kernel.process=v
        EFI:yield()
        if not kernel.denied[v] then
            if kernel.config.showModLoad then kernel.log("Loading module "..v, "DBUG", 0x00FFFF) end
            local code=ifs.readAllText("/lib/modules/"..v)
            if not code then
                kernel.panic("Failed to read module "..v)
            end
            local func,err=load(code,"@"..v,"t",_G)
            if not func then kernel.panic("ModuLoadErr: "..tostring(err)) end
            local status, err = xpcall(func,debug.traceback, kernel)
            if not status then kernel.panic("ModuRunErr: "..tostring(err)) end
            if kernel.config.showModLoad then kernel.log("Loaded module "..v, "DBUG", 0x00FFFF) end
            loadedmodules[#loadedmodules+1]=v
            if kernel.config.moreLogsaves then kernel.saveLog() end
        else
            if kernel.config.showModLoad then kernel.log("Denied module "..v, "DBUG", 0xFF0000) end
        end
    end
end
kernel.process="kernel"

for i=1, #kernel.runhooks do
    local ok,err = xpcall(kernel.runhooks[i], debug.traceback)
    if not ok then kernel.panic(err) end
end

kernel.log("Kernel initialized successfully.")
kernel.saveLog()
kernel.status="running"
kernel.loadingModule=nil
screen:disable()
if not kernel.main then kernel.panic("No scheduler implemented from firmware") end
local ok,err = xpcall(kernel.main, debug.traceback)
if not ok then
    kernel.panic(err)
end
if kernel.status=="panic" then
    kernel.panic(kernel.reason)
end
if kernel.status=="reboot" then
    EFI.status="reboot"
    return true
elseif kernel.status=="halt" then
    kernel.log("System halted.")
    kernel.saveLog()
    while true do EFI:yield() end
else
    EFI.status="shutdown"
    return true
end