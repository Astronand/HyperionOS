print("Running CC:Tweaked bootstrap")
print("Installing HyperionOS")

local function webRequire(url)
    local handle=http.get(url)
    local data=handle.readAll()
    handle.close()
    local func,err=load(data,"WebRequire:"..url)
    if not func then error(err) end
    local ok,ret=xpcall(func,debug.traceback)
    if not ok then error(ret) end
    return ret
end

local function get(url)
    local handle=http.get(url)
    if not handle or handle.getResponseCode()~=200 then return end
    local data=handle.readAll()
    handle.close()
    return data
end

print("Installing packages")
local tar = webRequire("https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main/bootstrap/lib/tar.lua")
local json = webRequire("https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main/bootstrap/lib/json.lua")
local targets = {"HyperionOS-full","Hyperion-firmware-cct","lz4"}
if term.setGraphicsMode then
    targets[#targets+1]="Hyperion-addon-ccpc-gfx"
end
local queue={"https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main/spm.json"}
local visited={}
local repos={}
local head=1

while head<=#queue do
    visited[queue[head]]=true
    local repo=get(queue[head])
    if repo then
        local parsed=json.decode(repo)
        if parsed then repos[#repos+1]=parsed print("added repo "..queue[head]) end
        if parsed and parsed.refs then
            for i,v in ipairs(parsed.refs) do
                if not visited[v] then
                    queue[#queue+1]=v
                end
            end
        end
    end
    head=head+1
end
queue=nil

local function findPackage(package)
    for _,repo in ipairs(repos) do
        if repo.packages and repo.packages[package] then
            return json.decode(get(repo.packages[package]))
        end
    end
end

local packages={}
for _,package in ipairs(targets) do
    packages[#packages+1]=findPackage(package)
end

head=1
visited={}
while head<=#packages do
    local package=packages[head]
    if package and package.dependencies then
        for i,v in ipairs(package.dependencies) do
            if v:sub(1,1)~="~" then
                packages[#packages+1]=findPackage(v)
            end
        end
    end
    head=head+1
end

local function flatten(t)
    local ret = {}

    for _, v in ipairs(t.content or {}) do
        if v.type == "dir" then
            local f = flatten(v)

            for i, c in pairs(f) do
                ret[i] = c
            end
        elseif v.type == "file" then
            ret[v.name] = v.content
        end
    end

    return ret
end

local function ptar(t, pkg)
    t = t.content[1]

    if not t or t.name ~= pkg.id then
        error("Tar contains " .. tostring(t and t.name) .. " not " .. pkg.id)
        return false
    end

    local ret = {}

    for j = 1, #t.content do
        local entry = t.content[j]

        if entry.name == "data" then
            local data = flatten(entry)
            local new = {}

            for p, v in pairs(data) do
                new[p:sub(#pkg.id + 7)] = v
            end

            ret.data = new
        elseif entry.name == "control" then
            local data = flatten(entry)
            local new = {}

            for p, v in pairs(data) do
                new[p:sub(#pkg.id + 10)] = v
            end

            ret.control = new
        end
    end

    return ret
end

local files={}
for _,package in ipairs(packages) do
    if package and package.tarball then
        local tarballurl=package.tarball
        print("Installing package "..package.id)
        local tarball=get(tarballurl)
        local parsed=ptar(tar.unpack(tarball,"raw"),package)
        for f,c in pairs(parsed.data) do
            files[f]=c
        end
    end
end

local exclude={["/startup.lua"]=true,["/rom"]=true}

local function rmdir(dir)
    local list=fs.list(dir)
    for i,v in ipairs(list) do
        if not exclude[dir..v] then
            print("[RM] "..dir..v)
            if fs.isDir(dir..v) then
                rmdir(dir..v.."/")
                pcall(fs.delete,dir..v)
            else
                pcall(fs.delete,dir..v)
            end
        end
    end
end
rmdir("/")

for p,c in pairs(files) do
    local path = fs.combine("/root/", p)
    local parent = fs.getDir(path)
    if parent and parent ~= "/" then
        fs.makeDir(parent)
    end
    local f=fs.open(path, "w")
    if not f then error("failed to open "..path) end
    f.write(c)
    f.close()
end

print("Moving boot partition")
fs.copy("/root/boot/", "/$/")
fs.delete("/root/boot/")
print("Setting system startup stuff")
fs.delete("/root/etc/sysinit/autorun/")
fs.makeDir("/root/etc/sysinit/autorun/")
local f=fs.open("/root/etc/sysinit/autorun/shell","w")
f.write("syscall.exec(\"/bin/hysh\")")
f.close()
fs.copy("/$/cct/eeprom","/eeprom")
os.reboot()