-- khome built-in app: Terminal. The screens live in khomeui; this only opens them.
return {
    available = function() return require("khomeui_apps").terminalAvailable() end,
    open = function(ctx) require("khomeui_apps").openTerminal(ctx.shell) end,
}
