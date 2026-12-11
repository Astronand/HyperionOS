--:Minify:--!lz4*

local BOOT_DRIVE_PATH = ({...})[1] or "/$"

local components = components
local uefi = __UEFI
local computer = components:getFirst("computer")
local gpu = components:getFirst("gpu")

local bootDrive = uefi.bootDrive

local function makeBuffer()
    gpu:freeAllBuffers()

    local buffer = gpu:newBuffer(64, 48)

    for componentType, component in components:list() do
        if componentType == "screen" then
            gpu:assignBuffer(buffer, component)
        end
    end

    return buffer
end

local screenBuffer

local function renderScreen(lines)
    if not screenBuffer or not screenBuffer.isAlive then
        screenBuffer = makeBuffer()
    end

    screenBuffer:pasteText(
        0,
        0,
        "FILL_SPILL_CLEAR",
        table.concat(lines, "\n")
    )
end

local function displaySuperBadError(err)
    local lines = {
        "CRITICAL SYSTEM ERROR",
        "",
        "An error occurred while loading the system:",
        "",
        tostring(err),
        "",
        "The system cannot continue."
    }

    pcall(renderScreen, lines)

    while true do
        computer:getMachineEvent()
    end
end

local function readFile(path)
    local file, err = bootDrive:open(path, "r")

    if not file then
        error("Could not open file: " .. path .. ": " .. tostring(err), 2)
    end

    local ok, content = pcall(function()
        return file:read(-1)
    end)

    pcall(function()
        file:close()
    end)

    if not ok then
        error("Could not read file: " .. path .. ": " .. tostring(content), 2)
    end

    if content == nil then
        error("File is empty or could not be read: " .. path, 2)
    end

    return content
end

local function writeFile(path, content)
    local file, err = bootDrive:open(path, "w")

    if not file then
        error("Could not open file for writing: " .. path .. ": " .. tostring(err), 2)
    end

    local ok, writeError = pcall(function()
        file:write(content)
        file:flush()
    end)

    pcall(function()
        file:close()
    end)

    if not ok then
        error("Could not write file: " .. path .. ": " .. tostring(writeError), 2)
    end
end

local function loadFile(path, name)
    local chunk, err = load(readFile(path), name)

    if not chunk then
        error("Could not compile " .. path .. ": " .. tostring(err), 2)
    end

    return chunk
end

local function getBootFile(path)
    return BOOT_DRIVE_PATH .. "/" .. path
end

local function boot()
    if not computer then
        error("Computer component is unavailable.")
    end

    if not gpu then
        error("GPU component is unavailable.")
    end

    screenBuffer = makeBuffer()

    local apis = {
        BOOT_DRIVE_PATH = BOOT_DRIVE_PATH,
        components = components,
        computer = computer,
        gpu = gpu,
        bootDrive = bootDrive
    }

    -- Preserve Lua's standard library while moving platform APIs
    -- into the firmware API table.
    local luaGlobals = {
        _VERSION = true,
        assert = true,
        collectgarbage = true,
        coroutine = true,
        debug = true,
        error = true,
        getmetatable = true,
        ipairs = true,
        load = true,
        math = true,
        next = true,
        pairs = true,
        pcall = true,
        rawequal = true,
        rawget = true,
        rawlen = true,
        rawset = true,
        select = true,
        setmetatable = true,
        string = true,
        table = true,
        tonumber = true,
        tostring = true,
        type = true,
        xpcall = true,
        _G = true
    }

    for name, value in pairs(_G) do
        if not luaGlobals[name] then
            apis[name] = value
            _G[name] = nil
        end
    end

    local function getTime()
        if computer.getEpochMs then
            return computer:getEpochMs()
        end

        return 0
    end

    local function getUptime()
        if computer.getUptime then
            return computer:getUptime()
        end

        return 0
    end

    local function getEEPROM()
        local path

        if bootDrive:fileExists("/startup.lua") then
            path = "/startup.lua"
        elseif bootDrive:fileExists("/eeprom") then
            path = "/eeprom"
        else
            return nil
        end

        return readFile(path)
    end

    local function setEEPROM(_, content)
        local path

        if bootDrive:fileExists("/startup.lua") then
            path = "/startup.lua"
        elseif bootDrive:fileExists("/eeprom") then
            path = "/eeprom"
        else
            path = "/startup.lua"
        end

        writeFile(path, content)
    end

    local function getNvram()
        if not bootDrive:fileExists("/nvram.dat") then
            return ""
        end

        return readFile("/nvram.dat")
    end

    local function setNvram(_, content)
        writeFile("/nvram.dat", content)
    end

    if not bootDrive:fileExists("/nvram.dat") then
        writeFile("/nvram.dat", "")
    end

    -- Load the architecture-specific disk initializer.
    local initDisksPath = getBootFile("ac/initdisks")
    local initDisks = loadFile(initDisksPath, "@InitDisks")(apis)

    if not initDisks then
        error("Could not initialize disks.")
    end

    -- Initialize the virtual filesystem.
    local initFs = loadFile(getBootFile("initfs"), "@InitFs")()

    if not initFs then
        error("Could not initialize the filesystem.")
    end

    -- Load the kernel.
    local Kernel = loadFile(getBootFile("kernel.lua"), "@Kernel")

    local screenLines = {}
    local screenWidth = screenBuffer.width
    local screenHeight = screenBuffer.height
    local cursorX = 1
    local cursorY = 1

    local function redraw()
        renderScreen(screenLines)
    end

    local function clearScreen()
        screenLines = {}
        cursorX = 1
        cursorY = 1
        redraw()
    end

    local function scrollScreen()
        while #screenLines > screenHeight do
            table.remove(screenLines, 1)
        end

        cursorY = #screenLines + 1
    end

    local function ensureLine()
        while #screenLines < cursorY do
            screenLines[#screenLines + 1] = ""
        end

        screenLines[cursorY] = screenLines[cursorY] or ""
    end

    local function writeScreen(value)
        value = tostring(value)

        for i = 1, #value do
            local char = value:sub(i, i)

            if char == "\n" then
                cursorX = 1
                cursorY = cursorY + 1
                ensureLine()

            elseif char == "\r" then
                cursorX = 1

            elseif char == "\t" then
                local spaces = 4 - ((cursorX - 1) % 4)

                for _ = 1, spaces do
                    writeScreen(" ")
                end

            elseif char == "\b" then
                if cursorX > 1 then
                    cursorX = cursorX - 1
                    ensureLine()

                    local line = screenLines[cursorY]
                    screenLines[cursorY] =
                        line:sub(1, cursorX - 1)
                        .. " "
                        .. line:sub(cursorX + 1)
                end

            else
                ensureLine()

                local line = screenLines[cursorY]
                local before = line:sub(1, cursorX - 1)
                local after = line:sub(cursorX + 1)

                screenLines[cursorY] =
                    before .. char .. after

                cursorX = cursorX + 1

                if cursorX > screenWidth then
                    cursorX = 1
                    cursorY = cursorY + 1
                    ensureLine()
                end
            end

            if cursorY > screenHeight then
                scrollScreen()
            end
        end

        redraw()
    end

    local screenCtl = {
        print = function(_, value)
            writeScreen(tostring(value) .. "\n")
        end,

        printInline = function(_, value)
            writeScreen(value)
        end,

        clear = clearScreen,

        resetCursor = function()
            cursorX = 1
            cursorY = 1
        end,

        enable = clearScreen,

        disable = function()
        end,

        getTextColor = function()
            return nil
        end,

        getBackgroundColor = function()
            return nil
        end,

        setTextColor = function()
        end,

        setBackgroundColor = function()
        end
    }

    local callAsyncQueue = {}
    local callAsyncReturn = {}
    local callIndex = 0

    apis.callAsyncReturn = callAsyncReturn

    function apis.callAsync(func, ...)
        callIndex = callIndex + 1

        callAsyncQueue[#callAsyncQueue + 1] = {
            callIndex,
            func,
            ...
        }

        return callIndex
    end

    local eventQueue = {}

    local function queueEvent(...)
        eventQueue[#eventQueue + 1] = {...}
    end

    local EFI = {
        yield = function()
        end,

        getEpochMs = getTime,
        getUptime = getUptime,

        date = function()
            return nil
        end,

        getMachineEvent = function()
            if #eventQueue > 0 then
                return table.unpack(table.remove(eventQueue, 1))
            end

            return computer:getMachineEvent()
        end,

        getEEPROM = getEEPROM,
        setEEPROM = setEEPROM,

        getNvram = getNvram,
        setNvram = setNvram,

        initfs = initFs,
        disks = initDisks,

        screenCtl = screenCtl,

        architecture = "ac",
        firmware = apis,
        status = "running",

        beep = function()
        end,

        hipwr = false
    }

    local kernelCoroutine = coroutine.create(function()
        local ok, err = xpcall(Kernel, debug.traceback, EFI)

        if not ok then
            error(err)
        end
    end)

    local function processAsync()
        while #callAsyncQueue > 0 do
            local bundle = table.remove(callAsyncQueue, 1)

            local result = {
                xpcall(
                    bundle[2],
                    debug.traceback,
                    table.unpack(bundle, 3)
                )
            }

            if not result[1] then
                callAsyncReturn[bundle[1]] = {
                    false,
                    result[2]
                }
            else
                callAsyncReturn[bundle[1]] = {
                    true,
                    table.unpack(result, 2)
                }
            end
        end
    end

    local function resumeKernel(...)
        local result = {
            coroutine.resume(kernelCoroutine, ...)
        }

        if not result[1] then
            error(result[2])
        end

        return table.unpack(result, 2)
    end

    screenCtl:print("Starting system...")
    screenCtl:print("Architecture: AC")
    screenCtl:print("Loaded in " .. tostring(getUptime()) .. " ms")
    screenCtl:print("")

    while coroutine.status(kernelCoroutine) ~= "dead" do
        local result = {
            resumeKernel()
        }

        processAsync()

        if EFI.status == "reboot" then
            computer:reboot()
            return
        elseif EFI.status == "shutdown" then
            computer:shutdown()
            return
        end

        if result[1] == "EFI" then
            if result[2] == "sleep" then
                local duration = result[3] or 0
                local start = getTime()

                while getTime() - start < duration do
                    local event = {computer:getMachineEvent()}

                    if event[1] ~= nil then
                        queueEvent(table.unpack(event))
                    end
                end
            end
        elseif result[1] ~= nil then
            queueEvent(table.unpack(result))
        end

        if initFs.refresh then
            initFs:refresh()
        end
    end

    if EFI.status == "reboot" then
        computer:reboot()
    elseif EFI.status == "shutdown" then
        computer:shutdown()
    end
end

local ok, err = xpcall(boot, debug.traceback)

if not ok then
    displaySuperBadError("Fatal error during boot:\n\n" .. tostring(err))
end

while true do
    computer:getMachineEvent()
end
