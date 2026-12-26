-- Zrzuty ekranu: robienie zrzutow (PNG) i przegladarka obrazow PNG w trybie graficznym
return {
    name = "Zrzuty ekranu", label = "Zrzuty", order = 12.5, requires = "graphics",
    w = 46, h = 16, desktop = true, color = colors.cyan, lockTitle = true,
    opens = { "png" },
}
