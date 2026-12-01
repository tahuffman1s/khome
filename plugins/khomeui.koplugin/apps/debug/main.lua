-- khome built-in app: Debug mode. The screens live in khomeui; this only opens them.
return {
    available = function() return require("khomeui_apps").debugAvailable() end,
    open = function(ctx) ctx.Kit.push(require("khomeui_apps").debugPage()) end,
}
