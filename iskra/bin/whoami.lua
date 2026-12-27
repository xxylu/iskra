-- NexiOS - whoami: nazwa biezacego uzytkownika
if not (iskra and iskra.kernel) then
    printError("Ten program dziala tylko w NexiOS.")
    return
end
print(iskra.kernel.whoami())
