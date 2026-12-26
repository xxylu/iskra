mon = peripheral.find("monitor")

if not mon then
    term.setBackgroundColor(colors.gray)
    term.clear()
    print("no monitor found")
    return
end
print("monitor found")