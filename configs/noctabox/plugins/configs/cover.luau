--!nonstrict
-- Black layer over every monitor while the screens are idle (noctabox screen-off in black mode).
layer.render(ui.box({ fill = "#000000", flexGrow = 1 }))
