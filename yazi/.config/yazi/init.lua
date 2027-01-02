require("zoxide"):setup {
    update_db = true,
}

local function has_cli_entries()
    local file = io.open("/proc/self/cmdline", "rb")
    if not file then
        return false
    end

    local raw = file:read("*a") or ""
    file:close()

    local args = {}
    for arg in raw:gmatch("[^%z]+") do
        args[#args + 1] = arg
    end

    local i = 2
    while i <= #args do
        local arg = args[i]
        if arg == "--" then
            return i < #args
        elseif
            arg == "--cwd-file"
            or arg == "--chooser-file"
            or arg == "--client-id"
            or arg == "--local-events"
            or arg == "--remote-events"
        then
            i = i + 2
        elseif arg:sub(1, 1) == "-" and arg ~= "-" then
            i = i + 1
        else
            return true
        end
    end

    return false
end

local autosession = require("autosession-position")
autosession.event = "@autosession-event"

if not has_cli_entries() then
    autosession:setup()
end
