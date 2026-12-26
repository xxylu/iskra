-- Edytor tekstu (wbudowany edit CraftOS w oknie)
return {
    name = "Edytor", order = 3,
    w = 40, h = 15, desktop = true, color = colors.lightGray, lockTitle = true,
    opens = { "txt", "md", "log", "cfg", "conf", "json", "csv", "*" },
}
