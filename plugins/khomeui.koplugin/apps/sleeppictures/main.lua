-- khome built-in app: Sleep pictures. The screens live in khomeui; this only opens them.
return {
    available = function() return require("khomeui_sleeppics").appAvailable() end,
    open = function(ctx) ctx.Kit.push(require("khomeui_sleeppics").appPage()) end,
}
