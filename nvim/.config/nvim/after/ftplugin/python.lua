local set = vim.opt_local
set.tabstop = 4
set.shiftwidth = 4
set.softtabstop = 4
set.expandtab = true
set.formatoptions:append("r")

for lhs, desc in pairs({
    ["[["] = "Previous Python class or function start",
    ["[]"] = "Previous Python class or function end",
}) do
    local mapping = vim.fn.maparg(lhs, "n", false, true)
    if mapping.buffer == 1 then
        mapping.desc = desc
        vim.fn.mapset("n", false, mapping)
    end
end
