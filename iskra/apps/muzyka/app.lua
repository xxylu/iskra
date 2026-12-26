-- Muzyka: odtwarzacz (.dfpwm, .mel) i pianino na glosniku (speaker)
return {
    name = "Muzyka", order = 7, single = true, desktop = true,
    w = 48, h = 17, color = colors.red,
    opens = { "dfpwm", "mel" },
}
