local once = ... == "--once"
local filename = "turtle-dashboard.json"
local temporary = filename .. ".tmp"

print("Read-only dashboard tracker")
print("Computer ID: " .. os.getComputerID())
print("Press Ctrl+T to stop. No movement commands are issued.")

repeat
    local x, y, z = gps.locate(2, false)
    local report = {
        schema_version = 1,
        computer_id = os.getComputerID(),
        label = os.getComputerLabel() or ("Computer " .. os.getComputerID()),
        role = turtle and "turtle" or "computer",
        timestamp_ms = os.epoch("utc"),
        gps_status = x and "available" or "unavailable",
        activity = "Standalone tracker (job status not connected)"
    }
    if x then report.position = {x = x, y = y, z = z} end
    if turtle then
        report.fuel = turtle.getFuelLevel()
        report.occupied_slots = 0
        for slot = 1, 16 do
            if turtle.getItemCount(slot) > 0 then
                report.occupied_slots = report.occupied_slots + 1
            end
        end
    end
    local handle, reason = fs.open(temporary, "w")
    if not handle then error("Cannot write telemetry: " .. tostring(reason), 0) end
    handle.write(textutils.serializeJSON(report))
    handle.close()
    if fs.exists(filename) then fs.delete(filename) end
    fs.move(temporary, filename)
    print(os.date("!%H:%M:%S") .. " GPS " .. report.gps_status)
    if not once then sleep(5) end
until once
