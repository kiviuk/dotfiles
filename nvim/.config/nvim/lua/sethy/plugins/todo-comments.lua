return function()
    require("todo-comments").setup({
        keywords = {
            FORGETNOT = { icon = " ", color = "hint" },
        },
        search = {
            pattern = [[\b(KEYWORDS)\b]],
        },
    })
end
