-- khome built-in app: Buttons. The screens live in khomeui; this only opens them.
return {
    available = function() return require("khomeui_buttons").available() end,
    open = function(ctx) ctx.Kit.push(require("khomeui_buttons").page()) end,
}
