print("Running CC:Tweaked vm bootstrap")
print("Virtualizing filesystem")

local oldfs = fs
local newfs = {}

local mounts = {
    ["/"] = {
        fs = "ram",
        root = "/"
    },

    ["/computer/"] = {
        fs = "oldfs",
        root = "/root/"
    },

    ["/computer_boot/"] = {
        fs = "oldfs",
        root = "/$/"
    },

    ["/$/"] = {
        fs = "oldfs",
        root = "/$/"
    },

    ["/rom/"] = {
        fs = "oldfs",
        root = "/rom/"
    },

    ["/startup.lua"] = {
        fs = "oldfs",
        root = "/startup.lua",
        file = true
    },

    ["/eeprom"] = {
        fs = "oldfs",
        root = "/startup.lua",
        file = true
    }
}

for _, mount in pairs(mounts) do
    if mount.fs == "oldfs" and not mount.file and mount.root ~= "/rom/" then
        if not oldfs.exists(mount.root) then
            oldfs.makeDir(mount.root)
        end
    end
end

local disks = {
    oldfs = oldfs,
    ram = {
        type = "dir",
        children = {}
    }
}

local function normalize(path)
    path = tostring(path or ""):gsub("\\", "/")

    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            if #parts > 0 then
                table.remove(parts)
            end
        elseif part ~= "." and part ~= "" then
            parts[#parts + 1] = part
        end
    end

    return "/" .. table.concat(parts, "/")
end

local function resolve(path)
    path = normalize(path)

    local selected, selectedMount
    local selectedLength = -1

    for mount, info in pairs(mounts) do
        local prefix = mount == "/" and "/" or mount:gsub("/+$", "")
        local matches

        if prefix == "/" then
            matches = true
        else
            matches = path == prefix or path:sub(1, #prefix + 1) == prefix .. "/"
        end

        if matches and #prefix > selectedLength then
            selected = info
            selectedMount = prefix
            selectedLength = #prefix
        end
    end

    if not selected then
        error("No filesystem mounted for " .. path, 2)
    end

    local relative
    if selectedMount == "/" then
        relative = path:sub(2)
    else
        relative = path:sub(#selectedMount + 1):gsub("^/", "")
    end

    local physical = selected.root
    if relative ~= "" then
        physical = physical:gsub("/+$", "") .. "/" .. relative
    end
    if physical == "" then
        physical = "/"
    end

    return disks[selected.fs], relative, selected.fs, physical, selected
end

local function getNode(root, path)
    local node = root
    if path == "" then
        return node
    end

    for part in path:gmatch("[^/]+") do
        if not node or node.type ~= "dir" then
            return nil
        end
        node = node.children[part]
    end

    return node
end

local function getParent(root, path)
    if path == "" then
        return nil
    end

    local parentPath, name = path:match("^(.*)/([^/]+)$")
    if not name then
        name, parentPath = path, ""
    end

    local parent = getNode(root, parentPath)
    if not parent or parent.type ~= "dir" then
        return nil
    end

    return parent, name
end

local function ensureDir(root, path)
    local node = root

    for part in path:gmatch("[^/]+") do
        if node.type ~= "dir" then
            return false
        end

        local child = node.children[part]
        if not child then
            child = {
                type = "dir",
                children = {}
            }
            node.children[part] = child
        elseif child.type ~= "dir" then
            return false
        end

        node = child
    end

    return true
end

local function makeHandle(node, mode)
    local append = mode == "a" or mode == "ab"
    local position = append and #node.data or 0
    local closed = false
    local handle = {}

    local function check()
        if closed then
            error("attempt to use a closed file", 3)
        end
    end

    local function canWrite()
        return mode ~= "r" and mode ~= "rb"
    end

    function handle.read(count)
        check()
        if position >= #node.data then
            return nil
        end

        count = count or 1
        if type(count) ~= "number" or count < 0 then
            error("invalid read count", 2)
        end
        if count == 0 then
            return ""
        end

        local result = node.data:sub(position + 1, position + count)
        position = position + #result
        return result
    end

    function handle.readAll()
        check()
        local result = node.data:sub(position + 1)
        position = #node.data
        return result
    end

    function handle.readLine()
        check()
        if position >= #node.data then
            return nil
        end

        local ending = node.data:find("\n", position + 1, true)
        local result

        if ending then
            result = node.data:sub(position + 1, ending - 1)
            position = ending
        else
            result = node.data:sub(position + 1)
            position = #node.data
        end

        if result:sub(-1) == "\r" then
            result = result:sub(1, -2)
        end
        return result
    end

    function handle.write(value)
        check()
        if not canWrite() then
            error("attempt to write to a read-only file", 2)
        end

        value = tostring(value)
        if append then
            node.data = node.data .. value
            position = #node.data
        else
            node.data = node.data:sub(1, position) ..
                value ..
                node.data:sub(position + #value + 1)
            position = position + #value
        end
    end

    function handle.writeLine(value)
        handle.write(tostring(value) .. "\n")
    end

    function handle.flush()
        check()
    end

    function handle.seek(whence, offset)
        check()
        whence = whence or "cur"
        offset = offset or 0

        if whence == "set" then
            position = offset
        elseif whence == "cur" then
            position = position + offset
        elseif whence == "end" then
            position = #node.data + offset
        else
            error("invalid whence", 2)
        end

        position = math.max(0, position)
        return position
    end

    function handle.close()
        closed = true
    end

    return handle
end

function newfs.combine(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        if value ~= nil then
            parts[#parts + 1] = tostring(value)
        end
    end
    return normalize(table.concat(parts, "/"))
end

function newfs.getName(path)
    path = normalize(path):gsub("/+$", "")
    return path:match("([^/]+)$") or ""
end

function newfs.getDir(path)
    path = normalize(path):gsub("/+$", "")
    if path == "" then
        return "/"
    end
    return path:match("^(.*)/[^/]+$") or "/"
end

function newfs.getDrive(path)
    local _, _, disk = resolve(path)
    return disk
end

function newfs.isDriveRoot(path)
    local _, relative = resolve(path)
    return relative == ""
end

function newfs.getMountPath(path)
    local _, _, _, _, mount = resolve(path)
    for name, info in pairs(mounts) do
        if info == mount then
            return name
        end
    end
    return "/"
end

function newfs.exists(path)
    local root, relative, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.exists(physical)
    end
    return getNode(root, relative) ~= nil
end

function newfs.isDir(path)
    local root, relative, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.exists(physical) and oldfs.isDir(physical)
    end

    local node = getNode(root, relative)
    return node ~= nil and node.type == "dir"
end

function newfs.isReadOnly(path)
    local _, _, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.isReadOnly(physical)
    end
    return false
end

function newfs.getSize(path)
    local root, relative, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.getSize(physical)
    end

    local node = getNode(root, relative)
    if not node then
        return 0
    end
    if node.type == "file" then
        return #node.data
    end

    local function calculate(dir)
        local size = 0
        for _, child in pairs(dir.children) do
            if child.type == "file" then
                size = size + #child.data
            else
                size = size + calculate(child)
            end
        end
        return size
    end

    return calculate(node)
end

function newfs.getFreeSpace(path)
    local _, _, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.getFreeSpace(physical)
    end
    return "unlimited"
end

function newfs.getCapacity(path)
    local _, _, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.getCapacity(physical)
    end
    return "unlimited"
end

function newfs.makeDir(path)
    local root, relative, disk, physical, mount = resolve(path)
    if mount.file then
        return false
    end
    if disk == "oldfs" then
        if oldfs.exists(physical) then
            return oldfs.isDir(physical)
        end
        oldfs.makeDir(physical)
        return true
    end

    local existing = getNode(root, relative)
    if existing then
        return existing.type == "dir"
    end
    return ensureDir(root, relative)
end

function newfs.list(path)
    local root, relative, disk, physical = resolve(path)
    if disk == "oldfs" then
        return oldfs.list(physical)
    end

    local node = getNode(root, relative)
    if not node or node.type ~= "dir" then
        error("Not a directory: " .. normalize(path), 2)
    end

    local result = {}
    for name in pairs(node.children) do
        result[#result + 1] = name
    end
    table.sort(result)
    return result
end

function newfs.delete(path)
    local root, relative, disk, physical, mount = resolve(path)
    if mount.file then
        error("Cannot delete a mounted file: " .. normalize(path), 2)
    end
    if disk == "oldfs" then
        if oldfs.exists(physical) then
            return oldfs.delete(physical)
        end
        return
    end

    if relative == "" then
        error("Cannot delete filesystem root", 2)
    end

    local parent, name = getParent(root, relative)
    if parent then
        parent.children[name] = nil
    end
end

function newfs.open(path, mode)
    mode = mode or "r"
    local root, relative, disk, physical, mount = resolve(path)

    if mount.file and relative ~= "" then
        return nil
    end

    if disk == "oldfs" then
        if mode ~= "r" and mode ~= "rb" and oldfs.isReadOnly(physical) then
            return nil
        end
        return oldfs.open(physical, mode)
    end

    local node = getNode(root, relative)
    local reading = mode == "r" or mode == "rb"

    if reading then
        if not node or node.type ~= "file" then
            return nil
        end
    else
        if relative == "" then
            return nil
        end

        local parent, name = getParent(root, relative)
        if not parent then
            return nil
        end

        if not node then
            node = {
                type = "file",
                data = ""
            }
            parent.children[name] = node
        elseif node.type ~= "file" then
            return nil
        end

        if mode == "w" or mode == "wb" then
            node.data = ""
        elseif mode ~= "a" and mode ~= "ab" then
            return nil
        end
    end

    return makeHandle(node, mode)
end

local function snapshot(path)
    if not newfs.exists(path) then
        return nil
    end

    if not newfs.isDir(path) then
        local handle = newfs.open(path, "r")
        if not handle then
            return nil
        end
        local data = handle.readAll()
        handle.close()
        return {
            type = "file",
            data = data
        }
    end

    local node = {
        type = "dir",
        children = {}
    }

    for _, name in ipairs(newfs.list(path)) do
        local childPath = newfs.combine(path, name)
        node.children[name] = snapshot(childPath)
    end

    return node
end

local function writeSnapshot(node, destination)
    if node.type == "file" then
        local handle = newfs.open(destination, "w")
        if not handle then
            error("Cannot create destination: " .. destination, 3)
        end
        handle.write(node.data)
        handle.close()
        return
    end

    if newfs.exists(destination) and not newfs.isDir(destination) then
        error("Destination is not a directory: " .. destination, 3)
    end
    if not newfs.makeDir(destination) then
        error("Cannot create directory: " .. destination, 3)
    end

    for name, child in pairs(node.children) do
        writeSnapshot(child, newfs.combine(destination, name))
    end
end

function newfs.copy(from, to)
    from, to = normalize(from), normalize(to)
    if from == to then
        return
    end

    local source = snapshot(from)
    if not source then
        error("Source does not exist: " .. from, 2)
    end

    writeSnapshot(source, to)
end

function newfs.move(from, to)
    from, to = normalize(from), normalize(to)
    if from == to then
        return
    end

    local sourceRoot, sourceRelative, sourceDisk, sourcePhysical = resolve(from)
    local _, _, destinationDisk, destinationPhysical = resolve(to)

    if sourceRelative == "" then
        error("Cannot move filesystem root", 2)
    end

    if sourceDisk == destinationDisk then
        if sourceDisk == "oldfs" then
            return oldfs.move(sourcePhysical, destinationPhysical)
        end

        if to:sub(1, #from + 1) == from .. "/" then
            error("Cannot move a directory into itself", 2)
        end

        local sourceParent, sourceName = getParent(sourceRoot, sourceRelative)
        local destinationParent, destinationName = getParent(sourceRoot, select(2, resolve(to)))
        if not sourceParent or not destinationParent then
            error("Invalid move destination", 2)
        end

        local node = sourceParent.children[sourceName]
        if not node then
            error("Source does not exist: " .. from, 2)
        end

        sourceParent.children[sourceName] = nil
        destinationParent.children[destinationName] = node
        return
    end

    newfs.copy(from, to)
    newfs.delete(from)
end

local function wildcardPattern(pattern)
    local out = {"^"}
    for i = 1, #pattern do
        local c = pattern:sub(i, i)
        if c == "*" then
            out[#out + 1] = ".*"
        elseif c == "?" then
            out[#out + 1] = "."
        elseif c:match("[%^%$%(%)%%%.%[%]%+%-]") then
            out[#out + 1] = "%" .. c
        else
            out[#out + 1] = c
        end
    end
    out[#out + 1] = "$"
    return table.concat(out)
end

function newfs.find(path)
    path = normalize(path)
    local results = {}
    local pattern = wildcardPattern(path)

    local function walk(current)
        if not newfs.exists(current) then
            return
        end
        if not newfs.isDir(current) then
            if current:match(pattern) then
                results[#results + 1] = current
            end
            return
        end

        for _, name in ipairs(newfs.list(current)) do
            local full = newfs.combine(current, name)
            if full:match(pattern) then
                results[#results + 1] = full
            end
            if newfs.isDir(full) then
                walk(full)
            end
        end
    end

    walk(newfs.getDir(path))
    table.sort(results)
    return results
end

function newfs.complete(path, location, includeFiles, includeDirs)
    local results = {}
    location = location or "/"
    path = path or ""

    local base = newfs.combine(location, newfs.getDir(path))
    local partial = newfs.getName(path)

    if not newfs.exists(base) or not newfs.isDir(base) then
        return results
    end

    for _, name in ipairs(newfs.list(base)) do
        if name:sub(1, #partial) == partial then
            local full = newfs.combine(base, name)
            if newfs.isDir(full) and includeDirs ~= false then
                results[#results + 1] = name .. "/"
            elseif not newfs.isDir(full) and includeFiles ~= false then
                results[#results + 1] = name
            end
        end
    end

    table.sort(results)
    return results
end

function newfs.attributes(path)
    local root, relative, disk, physical = resolve(path)
    if disk == "oldfs" then
        if oldfs.attributes then
            return oldfs.attributes(physical)
        end
        return nil
    end

    local node = getNode(root, relative)
    if not node then
        return nil
    end

    local now = os.epoch and os.epoch("utc") or 0
    return {
        size = node.type == "file" and #node.data or 0,
        isDir = node.type == "dir",
        isReadOnly = false,
        created = now,
        modified = now
    }
end

fs = newfs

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
local targets = {"HyperionOS-full","Hyperion-firmware-cct","lz4","wget"}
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

fs.makeDir("/$/")
fs.move("/root/boot/", "/$/")
fs.copy("/$/cct/eeprom","/startup.lua")

print("RAM filesystem initialized")
dofile("/startup.lua")