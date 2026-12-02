local once = ... == "--once"

local function read_json(filename)
    local handle, reason = fs.open(filename, "r")
    if not handle then error("Cannot open " .. filename .. ": " .. tostring(reason), 0) end
    local content = handle.readAll()
    handle.close()
    local value = textutils.unserializeJSON(content)
    if type(value) ~= "table" then error("Invalid JSON in " .. filename, 0) end
    return value
end

local function write_json(filename, value)
    local handle, reason = fs.open(filename .. ".tmp", "w")
    if not handle then error("Cannot save relay state: " .. tostring(reason), 0) end
    handle.write(textutils.serializeJSON(value))
    handle.close()
    if fs.exists(filename) then fs.delete(filename) end
    fs.move(filename .. ".tmp", filename)
end

local config = read_json("relay-config.json")
if type(config.endpoint) ~= "string" or
    not config.endpoint:match("^https://[%w%-%.]+%.azurewebsites%.net$") or
    type(config.token) ~= "string" or #config.token < 32 or #config.token > 512 or
    type(config.device_id) ~= "string" or #config.device_id > 64 or
    not config.device_id:match("^[%w_%-]+$") then
    error("Invalid relay-config.json: expected Azure HTTPS origin, device token and device_id", 0)
end
if not http then error("HTTP is disabled; ask the server owner to enable the approved relay host", 0) end

local saved = fs.exists("relay-ack.json") and read_json("relay-ack.json") or nil
if saved and (type(saved.id) ~= "string" or #saved.id > 128 or saved.reply ~= "pong") then
    error("Invalid relay-ack.json; inspect the saved acknowledgement", 0)
end
local delay = 10
print("Ping-only relay: " .. config.device_id)
print("No movement or arbitrary code execution. Ctrl+T to stop.")

local function exchange()
    local x, y, z = gps.locate(2, false)
    local report = {
        schema_version = 1, computer_id = os.getComputerID(),
        label = os.getComputerLabel() or ("Computer " .. os.getComputerID()),
        role = turtle and "turtle" or "computer", timestamp_ms = os.epoch("utc"),
        gps_status = x and "available" or "unavailable",
        activity = "Ping-only HTTPS relay"
    }
    if x then report.position = {x = x, y = y, z = z} end
    if turtle then
        report.fuel = turtle.getFuelLevel()
        report.occupied_slots = 0
        for slot = 1, 16 do
            if turtle.getItemCount(slot) > 0 then report.occupied_slots = report.occupied_slots + 1 end
        end
    end
    local response, reason, failure = http.post({
        url = config.endpoint .. "/api/exchange", redirect = false, timeout = 15,
        headers = {["Authorization"] = "Bearer " .. config.token, ["Content-Type"] = "application/json"},
        body = textutils.serializeJSON({device_id = config.device_id, report = report, ack = saved})
    })
    if not response then
        local status = failure and failure.getResponseCode()
        if failure then failure.close() end
        return nil, status and ("HTTP " .. status) or tostring(reason)
    end
    local content = response.readAll()
    response.close()
    local ok, result = pcall(textutils.unserializeJSON, content)
    if not ok or type(result) ~= "table" or type(result.server_time_ms) ~= "number" then
        return nil, "Invalid relay response"
    end
    return result
end

repeat
    local result, reason = exchange()
    local acknowledge_now = false
    local wait = delay
    if result then
        delay = 10
        wait = delay
        print(os.date("!%H:%M:%S") .. " relay connected")
        local command = result.command
        if command ~= nil and command ~= textutils.json_null then
            if type(command) ~= "table" or command.kind ~= "ping" or
                type(command.id) ~= "string" or #command.id > 128 or
                type(command.message) ~= "string" or #command.message > 160 or
                type(command.expires_at_ms) ~= "number" then
                error("Relay returned an unsupported/invalid command; refusing it", 0)
            end
            if command.expires_at_ms > result.server_time_ms then
                if not saved or saved.id ~= command.id then
                    saved = {id = command.id, reply = "pong"}
                    write_json("relay-ack.json", saved)
                    print("PING: " .. command.message)
                    print("PONG queued")
                    acknowledge_now = true
                end
            else
                print("Expired ping ignored")
            end
        end
    else
        print("Relay unavailable: " .. tostring(reason))
        print("Retry in " .. delay .. " seconds")
        delay = math.min(delay * 2, 120)
    end
    if not once and not acknowledge_now then sleep(wait) end
until once
