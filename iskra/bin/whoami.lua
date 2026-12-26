-- Iskra OS - whoami: nazwa biezacego uzytkownika
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w Iskra OS.")
    return
end
print(iskra.kernel.whoami())
