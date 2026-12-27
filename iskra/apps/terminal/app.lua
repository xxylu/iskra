-- Terminal: shell CraftOS w oknie graficznym (aplikacja systemowa)
return {
    name = "Terminal", order = 1, required = true,
    w = 36, h = 13, desktop = true, color = colors.black, baseTitle = true,
    opens = { "lua", "", "cpp", "cc", "c" }, -- programy Lua i C/C++ (polecenie cpp) uruchamia
}
