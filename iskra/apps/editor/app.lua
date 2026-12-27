-- Edytor tekstu (graficzny, jak TextEdit; bez trybu graficznego - edit z CraftOS)
return {
    name = "Edytor", order = 3,
    w = 44, h = 16, desktop = true, color = colors.lightGray, lockTitle = true,
    opens = { "txt", "md", "log", "cfg", "conf", "json", "csv", "*" },
}
