local args={...}
local bootstrap=""
if args[1]=="cct" then
    print("Installing cct")
    local function get(url)
        local resp=http.get(url)
        return resp.readAll()
    end
    bootstrap=get("https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main/bootstrap/cct-bootstrap.lua")
elseif args[1]=="cct-web" then
    print("Installing cct-web")
    local function get(url)
        local resp=http.get(url)
        return resp.readAll()
    end
    bootstrap=get("https://git.astronand.dev/Hyperion/HyperionOS/raw/branch/main/bootstrap/cct-web-bootstrap.lua")
else
    error("Unsupported architecture")
end

local func=load(bootstrap,"@Bootstrap", "t", _G)
func()