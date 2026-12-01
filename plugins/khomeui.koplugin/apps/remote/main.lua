-- khome built-in app: Remote access. The screens live in khomeui; this only opens them.
return {
    available = function() return require("khomeui_apps").remoteAccessAvailable() end,
    open = function(ctx) ctx.Kit.push(require("khomeui_apps").remoteAccessPage()) end,
}
