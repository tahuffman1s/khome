-- khome built-in app: Jobman. The screens live in khomeui; this only opens them.
return {
    available = function(ctx) return ctx.Kit.deviceHas("jobman") end,
    open = function(ctx) require("khomeui_apps").openJobman(ctx.shell) end,
}
