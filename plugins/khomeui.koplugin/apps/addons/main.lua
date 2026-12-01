-- khome built-in app: Add-ons. The screens live in khomeui; this only opens them.
return {
    open = function(ctx) ctx.Kit.push(require("khomeui_apps").addonsPage()) end,
}
