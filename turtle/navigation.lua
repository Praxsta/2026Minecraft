-- Physical work requires a fresh response or a bounded, unexpired execution lease.
local M = {}
local headings = {north = {0, -1}, east = {1, 0}, south = {0, 1}, west = {-1, 0}}
local active = {running = true, returning = true}
local terminal = {completed = true, cancelled = true, blocked = true, failed = true}
local remote_states = {queued = true, running = true, returning = true, cancelling = true,
    completed = true, cancelled = true, blocked = true, failed = true, expired = true}
local safe = {}
for name in string.gmatch("stone deepslate dirt gravel sand tuff granite diorite andesite netherrack " ..
    "coal_ore iron_ore copper_ore gold_ore redstone_ore emerald_ore lapis_ore diamond_ore " ..
    "deepslate_coal_ore deepslate_iron_ore deepslate_copper_ore deepslate_gold_ore " ..
    "deepslate_redstone_ore deepslate_emerald_ore deepslate_lapis_ore deepslate_diamond_ore " ..
    "nether_gold_ore nether_quartz_ore", "%S+") do safe["minecraft:" .. name] = true end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return result
end
local function integer(value, low, high)
    return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end
local function finite(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end
local function uuid(value)
    if type(value) ~= "string" then return false end
    local a, b, c, d, e = value:match("^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$")
    return a and #a == 8 and #b == 4 and #c == 4 and #d == 4 and #e == 12
end
-- Shared by physical modules. Leases are deliberately memory-only: reboot never resumes a grant.
function M.execution(deps)
    local self, lease, control = {}, nil, nil
    local locked, working = false, false
    local last_id, last_revision, last_directive
    function self.stop() lease, control = nil, nil end
    function self.exclusive(callback)
        locked = true
        while working do deps.sleep(0) end
        local values = table.pack(callback())
        locked = false
        return table.unpack(values, 1, values.n)
    end
    function self.receive(remote, started, server_time)
        local previous_lease = lease
        self.stop()
        control = nil
        if type(remote) ~= "table" or remote.execution_protocol == nil then return end
        if remote.execution_protocol ~= 1 or not uuid(remote.id) or
            not integer(remote.directive_revision, 1, 2000000000) or
            not integer(remote.ack_revision, 0, 2000000000) or
            not integer(remote.ack_steps, 0, 2000000000) or not finite(started) or not finite(server_time) then
            error("Invalid execution control; refusing work", 0)
        end
        if remote.id == last_id and (remote.directive_revision < last_directive or
            remote.ack_revision < last_revision) then error("Stale execution control; refusing work", 0) end
        control = copy(remote)
        local repeated = remote.id == last_id and remote.ack_revision == last_revision and
            remote.directive_revision == last_directive
        last_id, last_revision, last_directive = remote.id, remote.ack_revision, remote.directive_revision
        local grant = remote.execution_lease
        if grant == nil then return end
        if type(grant) ~= "table" or type(grant.id) ~= "string" or
            grant.id ~= string.format("%s:%.0f:%.0f", remote.id, remote.directive_revision, remote.ack_revision) or
            not integer(grant.max_actions, 1, 4) or not integer(grant.duration_ms, 1, 2000) or
            not finite(grant.expires_at_ms) then error("Invalid execution lease; refusing work", 0) end
        if repeated then
            if previous_lease then
                local previous = previous_lease.remote.execution_lease
                if remote.ack_steps ~= previous_lease.base_steps or grant.max_actions ~= previous.max_actions or
                    grant.duration_ms ~= previous.duration_ms or grant.expires_at_ms ~= previous.expires_at_ms then
                    error("Conflicting execution lease replay; refusing work", 0)
                end
                previous_lease.remote, lease = control, previous_lease
            end
            return
        end
        lease = {remote = control, id = grant.id, base_steps = remote.ack_steps,
            max_actions = grant.max_actions, used = 0,
            deadline = started + math.min(grant.duration_ms, math.max(0, grant.expires_at_ms - server_time))}
    end
    function self.accepts(remote, current)
        return control and current and control.id == remote.id and current.id == remote.id and
            control.command == remote.command and control.directive_revision == remote.directive_revision and
            control.ack_revision == remote.ack_revision and
            remote.directive_revision >= (current.directive_revision or 0) and
            remote.ack_revision <= current.revision and remote.ack_steps <= current.steps and
            current.steps - remote.ack_steps <= 4
    end
    function self.ready(remote, steps)
        if not lease or lease.remote.id ~= remote.id or
            lease.remote.directive_revision ~= remote.directive_revision or
            lease.remote.ack_revision ~= remote.ack_revision then return end
        local used = math.max(lease.used, steps - lease.base_steps)
        return steps >= lease.base_steps and used < lease.max_actions and deps.now() < lease.deadline
    end
    function self.take(remote, steps)
        if not self.ready(remote, steps) then return end
        lease.used = math.max(lease.used, steps - lease.base_steps)
        lease.used = lease.used + 1
        return lease.id
    end
    function self.worker(step)
        while true do
            if not locked and lease and lease.used < lease.max_actions and deps.now() < lease.deadline then
                working = true
                local keep = step(lease.remote)
                working = false
                if not keep then self.stop() end
            end
            deps.sleep(0)
        end
    end
    return self
end
local function location(value)
    if type(value) ~= "table" or type(value.world_id) ~= "string" or
        #value.world_id < 1 or #value.world_id > 64 or not value.world_id:match("^[%w_%-]+$") or
        type(value.dimension) ~= "string" or #value.dimension > 128 or
        not value.dimension:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$") or
        not headings[value.heading] or type(value.position) ~= "table" then return false end
    local p = value.position
    return integer(p.x, -30000000, 30000000) and integer(p.z, -30000000, 30000000) and
        integer(p.y, -2048, 2048)
end
local function parameters(kind, value)
    return type(value) == "table" and ((kind == "calibrate" and location(value)) or
        (kind == "mine" and integer(value.length, 1, 16)))
end
local function trusted(value)
    return location(value) and ({manual = true, tracked = true, gps = true})[value.confidence]
end
local function same(a, b)
    return a and b and a.world_id == b.world_id and a.dimension == b.dimension and
        a.heading == b.heading and a.position.x == b.position.x and
        a.position.y == b.position.y and a.position.z == b.position.z
end

local directions = {N = {0, 0, -1}, E = {1, 0, 0}, S = {0, 0, 1},
    W = {-1, 0, 0}, U = {0, 1, 0}, D = {0, -1, 0}}
local opposite = {N = "S", S = "N", E = "W", W = "E", U = "D", D = "U"}
local direction_heading = {N = "north", E = "east", S = "south", W = "west"}
local heading_order = {north = 0, east = 1, south = 2, west = 3}
local function solid_destination(turtle, suffix, found, block)
    if type(found) ~= "boolean" or
        (found and (type(block) ~= "table" or type(block.name) ~= "string")) or
        (not found and block ~= "No block to inspect") then
        return nil, "Cannot verify destination block"
    end
    if not found then return false end
    local detect = turtle["detect" .. suffix]
    if type(detect) ~= "function" then return nil, "Destination detection API unavailable" end
    local ok, solid = pcall(detect)
    if not ok or type(solid) ~= "boolean" then return nil, "Cannot verify destination passability" end
    -- CC inspection includes fluids, while detection reports collision-bearing blocks.
    return solid
end
local mining_terminal = {completed = true, partial = true, cancelled = true, failed = true}
local mining_states = {preparing = true, working = true, returning = true, unloading = true,
    at_home = true, paused = true, completed = true, partial = true, cancelled = true, failed = true}
local mining_events = {[""] = true, prepared = true, capacity = true, target_reached = true,
    cycle_budget = true, arrived = true, deposited = true, search_exhausted = true,
    blocked = true, verification_required = true}
local function registry(value)
    return type(value) == "string" and #value <= 128 and
        value:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$") ~= nil
end
local function array(value, maximum)
    if type(value) ~= "table" or #value > maximum then return false end
    local count = 0
    for key in pairs(value) do
        if not integer(key, 1, #value) then return false end
        count = count + 1
    end
    return count == #value
end
local catalogue_ores = {}
local discard_whitelist = {}
for name in string.gmatch("cobblestone cobbled_deepslate stone deepslate dirt gravel granite diorite andesite tuff", "%S+") do
    discard_whitelist["minecraft:" .. name] = true
end
for item, ore in pairs({raw_iron = "iron", raw_gold = "gold", raw_copper = "copper",
    lapis_lazuli = "lapis", coal = "coal", diamond = "diamond", redstone = "redstone",
    emerald = "emerald"}) do
    catalogue_ores["minecraft:" .. item] = {"minecraft:" .. ore .. "_ore", "minecraft:deepslate_" .. ore .. "_ore"}
end
local nether_drops = {["mysticalagriculture:soulium_dust"]=true, ["mysticalagriculture:soulstone_cobble"]=true,
    ["minecraft:quartz"]=true, ["minecraft:glowstone_dust"]=true, ["minecraft:blackstone"]=true}
local function mining_home(home, p)
    if not location(home) then return false end
    if p.nether then return home.dimension == "minecraft:the_nether" and integer(home.position.y, 6, 122) end
    return home.dimension == "minecraft:overworld" and integer(home.position.y, -64, 319)
end
local function mining_parameters(value)
    if type(value) ~= "table" or (value.search_mode ~= nil and value.search_mode ~= "coverage" and value.search_mode ~= "geo") or
        (value.adjacent_ores ~= nil and type(value.adjacent_ores) ~= "boolean") or
        (value.adjacent_ores and value.search_mode ~= "coverage") or
        not array(value.targets, value.search_mode and 8 or 4) or #value.targets == 0 or
        type(value.area) ~= "table" or not integer(value.area.forward, 1, 32) or
        not integer(value.area.width, 1, 16) or not array(value.reserved_slots, 8) then return false end
    if value.overall_area ~= nil and (not value.search_mode or type(value.overall_area) ~= "table" or
        not integer(value.overall_area.forward, value.area.forward, 600) or
        not integer(value.overall_area.width, value.area.width, 600)) then return false end
    if value.nether ~= nil and (value.nether ~= true or value.search_mode ~= "coverage" or
        value.adjacent_ores or value.discard_items or not value.overall_area or
        value.overall_area.forward ~= value.area.forward or value.overall_area.width ~= value.area.width) then return false end
    local seen = {}
    for _, target in ipairs(value.targets) do
        if type(target) ~= "table" or not registry(target.item) or seen[target.item] or
            not integer(target.y, -64, 319) or not (integer(target.quantity, 1, 1000000) or
            (target.quantity == "unlimited" and #value.targets == 1)) then return false end
        if value.nether and (not nether_drops[target.item] or not integer(target.y, 5, 122) or
            target.quantity == "unlimited") then return false end
        seen[target.item] = true
        if value.adjacent_ores or value.search_mode == "geo" then
            local ores = catalogue_ores[target.item]
            if not ores or (value.adjacent_ores and not integer(target.y, -63, 318)) or not array(target.ores, 2) or
                #target.ores ~= 2 or target.ores[1] ~= ores[1] or target.ores[2] ~= ores[2] then return false end
        end
    end
    seen = {}
    for _, slot in ipairs(value.reserved_slots) do
        if not integer(slot, 1, 16) or seen[slot] then return false end
        seen[slot] = true
    end
    if value.search_mode == "geo" then
        if type(value.geo) ~= "table" or not integer(value.geo.radius, 1, 8) or
            not integer(value.geo.swap_slot, 1, 16) or seen[value.geo.swap_slot] then return false end
    elseif value.geo ~= nil then return false end
    if value.discard_items ~= nil then
        if not array(value.discard_items, 10) then return false end
        local items = {}
        for _, item in ipairs(value.discard_items) do
            if not discard_whitelist[item] or items[item] then return false end
            for _, target in ipairs(value.targets) do if target.item == item then return false end end
            items[item] = true
        end
    end
    return true
end
local function same_parameters(a, b)
    if not mining_parameters(a) or not mining_parameters(b) or a.search_mode ~= b.search_mode or
        a.nether ~= b.nether or a.adjacent_ores ~= b.adjacent_ores or #a.targets ~= #b.targets or
        a.area.forward ~= b.area.forward or a.area.width ~= b.area.width or
        #a.reserved_slots ~= #b.reserved_slots then return false end
    if (a.overall_area == nil) ~= (b.overall_area == nil) or
        (a.overall_area and (a.overall_area.forward ~= b.overall_area.forward or
            a.overall_area.width ~= b.overall_area.width)) then return false end
    for index, target in ipairs(a.targets) do
        local other = b.targets[index]
        if target.item ~= other.item or target.y ~= other.y or target.quantity ~= other.quantity then return false end
        if a.adjacent_ores or a.search_mode == "geo" then
            for ore, name in ipairs(target.ores) do if name ~= other.ores[ore] then return false end end
        end
    end
    for index, slot in ipairs(a.reserved_slots) do if slot ~= b.reserved_slots[index] then return false end end
    if a.geo and (a.geo.radius ~= b.geo.radius or a.geo.swap_slot ~= b.geo.swap_slot) then return false end
    if (a.discard_items == nil) ~= (b.discard_items == nil) then return false end
    if a.discard_items then
        if #a.discard_items ~= #b.discard_items then return false end
        for index, item in ipairs(a.discard_items) do if item ~= b.discard_items[index] then return false end end
    end
    return true
end
local function work_area(parameters, search)
    return parameters.overall_area and search.window or parameters.area
end
local function route_limit(parameters) return parameters.overall_area and 4096 or 1024 end
local function cycle_limit(parameters) return parameters.overall_area and 131072 or 16384 end
local function search_valid(parameters, value)
    if not parameters.search_mode then return value == nil end
    if type(value) ~= "table" then return false end
    if parameters.overall_area then
        local w = value.window
        if type(w) ~= "table" or not integer(w.forward_offset, 0, 599) or not integer(w.right_offset, 0, 599) or
            not integer(w.forward, 1, parameters.area.forward) or not integer(w.width, 1, parameters.area.width) or
            w.forward_offset + w.forward > parameters.overall_area.forward or
            w.right_offset + w.width > parameters.overall_area.width then return false end
    elseif value.window ~= nil then return false end
    local area = work_area(parameters, value)
    if not integer(value.revision, 1, parameters.overall_area and 2000000 or 8) or
        not integer(value.y, -64, 319) or not array(value.targets, 8) or #value.targets == 0 or
        not array(value.covered, area.forward * area.width) then return false end
    local seen = {}
    for _, index in ipairs(value.targets) do
        if not integer(index, 1, #parameters.targets) or seen[index] or
            parameters.targets[index].y ~= value.y then return false end
        seen[index] = true
    end
    for index, target in ipairs(parameters.targets) do
        if (target.y == value.y) ~= (seen[index] == true) then return false end
    end
    seen = {}
    if parameters.search_mode == "geo" and #value.covered ~= 0 then return false end
    for _, index in ipairs(value.covered) do
        if not integer(index, 0, area.forward * area.width - 1) or seen[index] then return false end
        seen[index] = true
    end
    return true
end
local function same_search(a, b)
    if a.revision ~= b.revision or a.y ~= b.y or #a.targets ~= #b.targets or #a.covered ~= #b.covered then return false end
    if (a.window == nil) ~= (b.window == nil) then return false end
    if a.window then
        for _, key in ipairs({"forward_offset", "right_offset", "forward", "width"}) do
            if a.window[key] ~= b.window[key] then return false end
        end
    end
    for index, value in ipairs(a.targets) do if value ~= b.targets[index] then return false end end
    for index, value in ipairs(a.covered) do if value ~= b.covered[index] then return false end end
    return true
end
local function same_position(a, b)
    return a and b and a.world_id == b.world_id and a.dimension == b.dimension and
        a.position.x == b.position.x and a.position.y == b.position.y and a.position.z == b.position.z
end
local function route_end(home, route)
    local result = copy(home)
    for index = 1, #route do
        local vector = directions[route:sub(index, index)]
        for axis, offset in pairs({x = vector[1], y = vector[2], z = vector[3]}) do
            result.position[axis] = result.position[axis] + offset
        end
    end
    return result
end

local function inventory_snapshot(turtle, parameters)
    local items, counts, occupied, empty = {}, {}, 0, nil
    local reserved, fingerprints, first, free = {}, {}, nil, 0
    for _, slot in ipairs(parameters.reserved_slots) do reserved[slot] = true end
    if parameters.geo then reserved[parameters.geo.swap_slot] = true end
    for slot = 1, 16 do
        local item = turtle.getItemDetail(slot)
        if item then
            if not registry(item.name) or not integer(item.count, 1, 64) or
                (item.nbt ~= nil and type(item.nbt) ~= "string") then
                error("Unsupported inventory item/count in slot " .. slot, 0)
            end
            items[#items + 1] = {slot = slot, item = item.name, count = item.count}
            fingerprints[slot] = item.nbt
            occupied = occupied + 1
            if not reserved[slot] then
                counts[item.name] = (counts[item.name] or 0) + item.count
                first = first or slot
            end
        elseif not reserved[slot] then empty, free = empty or slot, free + 1 end
    end
    return items, counts, occupied, empty, reserved, fingerprints, first, free
end

local function next_stack(turtle, items, reserved, fingerprints)
    for _, destination in ipairs(items) do
        if not reserved[destination.slot] then
            for _, source in ipairs(items) do
                if source.slot > destination.slot and not reserved[source.slot] and
                    source.item == destination.item and fingerprints[source.slot] == fingerprints[destination.slot] then
                    local space = turtle.getItemSpace(destination.slot)
                    if not integer(space, 0, 64) then error("Unsupported inventory stack space", 0) end
                    if space == 0 then break end
                    return source, destination, math.min(space, source.count)
                end
            end
        end
    end
end

-- Every edge goes to an earlier journal prefix. A shortcut is one physical
-- step, never a teleport, and the original outward frontier stays intact.
local function mining_return(route)
    local costs, shortcuts, best = {[0] = 0}, {}, {[0] = 0}
    -- Separate all offsets from -4096 to 4096, including on 32-bit Lua.
    local stride = 8193.0
    local order = {"N", "E", "S", "W", "U", "D"}
    local offsets = {E = 1, W = -1, U = stride, D = -stride, S = stride * stride, N = -stride * stride}
    local position = 0
    for i = 1, #route do
        position = position + offsets[route:sub(i, i)]
        costs[i] = costs[i - 1] + 1
        for _, direction in ipairs(order) do
            local earlier = best[position + offsets[direction]]
            if earlier and costs[earlier] + 1 < costs[i] then
                costs[i] = costs[earlier] + 1
                shortcuts[i] = {direction = direction, keep = earlier}
            end
        end
        if not best[position] or costs[i] < costs[best[position]] then best[position] = i end
    end
    return {route = route, costs = costs, shortcuts = shortcuts}
end

local function managed_mining(s, deps, save)
    local turtle, peripheral = deps.turtle, deps.peripheral
    local self, sent, acknowledged_route, acknowledged_revision = {}, nil, "", nil
    local active_directive_revision, active_remote
    local function invalid() error("Invalid managed mining checkpoint; inspect relay-navigation.json", 0) end
    local function counts_valid(value, targets)
        if type(value) ~= "table" then return false end
        local allowed = {}
        for _, target in ipairs(targets) do allowed[target.item] = true end
        for item, count in pairs(value) do
            if not allowed[item] or not integer(count, 0, 2000000000) then return false end
        end
        return true
    end
    local m = s.managed
    local home_path
    local function return_path()
        if not home_path or home_path.route:sub(1, #m.route) ~= m.route then home_path = mining_return(m.route) end
        return home_path
    end
    if m then
        if type(m) ~= "table" or not uuid(m.id) or not mining_parameters(m.parameters) or
            not search_valid(m.parameters, m.search) or
            not mining_home(m.home, m.parameters) or
            not mining_states[m.state] or not mining_events[m.event] or
            not integer(m.revision, 0, 2000000000) or not integer(m.steps, 0, 2000000000) or
            not integer(m.cycle_actions, 0, cycle_limit(m.parameters)) or not integer(m.target_index, 1, #m.parameters.targets) or
            (m.directive_revision ~= nil and not integer(m.directive_revision, 1, 2000000000)) or
            (m.execution_lease_id ~= nil and (type(m.execution_lease_id) ~= "string" or
                #m.execution_lease_id > 128 or not m.execution_lease_id:match("^[%w_:%-]+$"))) or
            not integer(m.cursor, 0, work_area(m.parameters, m.search).forward * work_area(m.parameters, m.search).width) or
            (m.parameters.adjacent_ores and (not integer(m.survey_cursor, 0,
                work_area(m.parameters, m.search).forward * work_area(m.parameters, m.search).width) or m.survey_cursor ~= m.cursor or
                not ({top = true, bottom = true})[m.survey_phase] or not integer(m.survey_repeated, 0, 8))) or
            (not m.parameters.adjacent_ores and (m.survey_cursor ~= nil or m.survey_phase ~= nil or
                m.survey_repeated ~= nil)) or
            type(m.route) ~= "string" or #m.route > route_limit(m.parameters) or m.route:find("[^NESWUD]") or
            type(m.frontier) ~= "string" or #m.frontier > route_limit(m.parameters) or m.frontier:find("[^NESWUD]") or
            type(m.detail) ~= "string" or #m.detail > 256 or type(m.prepared) ~= "boolean" or
            not integer(m.repeated, 0, 8) or type(m.reserved) ~= "table" or
            not counts_valid(m.gathered, m.parameters.targets) or
            not counts_valid(m.delivered, m.parameters.targets) or
            not counts_valid(m.owned, m.parameters.targets) then invalid() end
        if m.parameters.search_mode == "geo" then
            if not integer(m.geo_cursor, 0, work_area(m.parameters, m.search).forward * work_area(m.parameters, m.search).width) or
                m.geo_cursor ~= m.cursor or not integer(m.scan_revision, 0, 2000000000) or
                not array(m.scan_candidates, 8) or not array(m.geo_pending, 8) or not integer(m.geo_attempts, 0, 8) or
                not ({scan = true, extract = true, back = true})[m.geo_phase] or
                type(m.geo_detour) ~= "string" or #m.geo_detour > route_limit(m.parameters) or m.geo_detour:find("[^NESWUD]") then invalid() end
            if m.scan_origin and (not integer(m.scan_origin.x, -30000000, 30000000) or
                not integer(m.scan_origin.y, -64, 319) or not integer(m.scan_origin.z, -30000000, 30000000)) then invalid() end
            if (m.scan_revision == 0) ~= (m.scan_origin == nil) or
                (m.scan_revision == 0 and (#m.scan_candidates ~= 0 or #m.geo_pending ~= 0)) or
                (m.scan_origin and m.scan_origin.y ~= m.search.y) then invalid() end
            local allowed = {}
            for _, index in ipairs(m.search.targets) do allowed[m.parameters.targets[index].item] = true end
            local function inside(p)
                local f = headings[m.home.heading]
                local dx, dz = p.x - m.home.position.x, p.z - m.home.position.z
                local u, v = dx * f[1] + dz * f[2], dx * -f[2] + dz * f[1]
                local area = m.parameters.overall_area or m.parameters.area
                return u >= 1 and u <= area.forward and v >= 0 and v < area.width
            end
            if m.scan_origin and not inside(m.scan_origin) then invalid() end
            for _, candidate in ipairs(m.scan_candidates) do
                if type(candidate) ~= "table" or not allowed[candidate.item] or not m.scan_origin or
                    not integer(candidate.x, m.scan_origin.x - m.parameters.geo.radius, m.scan_origin.x + m.parameters.geo.radius) or
                    not integer(candidate.z, m.scan_origin.z - m.parameters.geo.radius, m.scan_origin.z + m.parameters.geo.radius) or
                    not integer(candidate.y, math.max(-64, m.scan_origin.y - m.parameters.geo.radius),
                        math.min(319, m.scan_origin.y + m.parameters.geo.radius)) or not inside(candidate) then invalid() end
            end
            for _, candidate in ipairs(m.geo_pending) do
                local found = false
                for _, scanned in ipairs(m.scan_candidates) do
                    if type(candidate) == "table" and candidate.item == scanned.item and candidate.x == scanned.x and
                        candidate.y == scanned.y and candidate.z == scanned.z then found = true end
                end
                if not found then invalid() end
            end
        elseif m.geo_cursor ~= nil or m.scan_revision ~= nil or m.scan_candidates ~= nil or m.scan_origin ~= nil then invalid() end
        if m.parameters.discard_items then
            if type(m.discarded) ~= "table" then invalid() end
            local allowed = {}
            for _, item in ipairs(m.parameters.discard_items) do allowed[item] = true end
            for item, count in pairs(m.discarded) do
                if not allowed[item] or not integer(count, 1, 2000000000) then invalid() end
            end
        elseif m.discarded ~= nil then invalid() end
        for _, target in ipairs(m.parameters.targets) do
            if (m.delivered[target.item] or 0) + (m.owned[target.item] or 0) >
                (m.gathered[target.item] or 0) then invalid() end
        end
        local allowed_slots = {}
        for _, slot in ipairs(m.parameters.reserved_slots) do allowed_slots[string.format("%.0f", slot)] = true end
        for slot, item in pairs(m.reserved) do
            if not allowed_slots[slot] or type(item) ~= "table" or item.slot ~= tonumber(slot) or
                not registry(item.item) or not integer(item.count, 1, 64) then invalid() end
        end
        if not s.location or (not (mining_terminal[m.state] and s.survey) and s.location.confidence ~= "uncertain" and
            not same_position(route_end(m.home, m.route), s.location)) then invalid() end
    end
    s.managed_history = s.managed_history or {}
    if not array(s.managed_history, 32) then invalid() end
    for _, id in ipairs(s.managed_history) do if not uuid(id) then invalid() end end
    local function flush()
        if active_directive_revision then m.directive_revision = active_directive_revision end
        m.revision = m.revision + 1
        if m.revision > 2000000000 then error("Managed mining checkpoint counter exhausted", 0) end
        save()
    end
    local function event(name, detail)
        m.event, m.detail = name, string.sub(detail, 1, 256)
        flush()
    end
    function self.unfinished() return m and not mining_terminal[m.state] end
    function self.pause(reason, uncertain)
        if not self.unfinished() then return end
        if deps.execution then deps.execution.stop() end
        local name = uncertain and "verification_required" or "blocked"
        if m.state == "paused" and m.event == name and m.detail == reason then return end
        m.state = "paused"
        event(name, reason)
    end
    local function inventory()
        return inventory_snapshot(turtle, m.parameters)
    end
    function self.update_ready(remote)
        if not m or not ({paused = true, at_home = true})[m.state] or m.event == "verification_required" or m.cancel_requested or
            s.intent or m.route ~= "" or not trusted(s.location) or not same(s.location, m.home) then return false end
        if remote ~= nil and (type(remote) ~= "table" or remote.id ~= m.id or
            remote.state ~= "paused" or remote.command ~= "pause" or remote.cancel_requested or
            not location(remote.home) or not same(remote.home, m.home) or
            not same_parameters(remote.parameters, m.parameters) or not search_valid(m.parameters, remote.search) or
            (m.search and not same_search(remote.search, m.search)) or
            remote.ack_revision ~= m.revision) then return false end
        for _, count in pairs(m.owned) do if count ~= 0 then return false end end
        local items = inventory()
        local current = {}
        for _, item in ipairs(items) do
            local key = string.format("%.0f", item.slot)
            local reserved = m.reserved[key]
            local swap = m.parameters.geo and item.slot == m.parameters.geo.swap_slot and
                item.item == "advancedperipherals:geo_scanner" and item.count == 1
            if not swap and (not reserved or reserved.item ~= item.item or reserved.count ~= item.count) then return false end
            current[key] = item
        end
        for key in pairs(m.reserved) do if not current[key] then return false end end
        return true
    end
    function self.update_checkpoint(remote)
        if not self.update_ready(remote) then return end
        if m.state == "at_home" then
            m.state, m.event, m.detail = "paused", "", "Paused for runtime update; choose Return or Resume"
            flush()
        end
        return {id = m.id, revision = m.revision, location = copy(s.location), nether = m.parameters.nether}
    end
    local function reported_counts(value)
        local result = copy(value)
        if m.parameters.overall_area or m.parameters.adjacent_ores or m.parameters.search_mode == "geo" or m.parameters.discard_items then
            for item, count in pairs(result) do if count == 0 then result[item] = nil end end
        end
        return result
    end
    function self.progress()
        if not m then return nil end
        local items = inventory()
        local keep = 0
        while keep < math.min(#acknowledged_route, #m.route) and
            acknowledged_route:sub(keep + 1, keep + 1) == m.route:sub(keep + 1, keep + 1) do keep = keep + 1 end
        local route_update = {base_revision = acknowledged_revision or deps.null,
            keep = keep, append = m.route:sub(keep + 1)}
        if (m.parameters.overall_area or m.parameters.adjacent_ores or m.parameters.search_mode == "geo" or m.parameters.discard_items) and
            m.state == "paused" and acknowledged_revision == nil then
            local chunks, index = {}, 1
            while index <= #route_update.append do
                local direction, last = route_update.append:sub(index, index), index
                while last < #route_update.append and route_update.append:sub(last + 1, last + 1) == direction do
                    last = last + 1
                end
                chunks[#chunks + 1] = direction .. tostring(last - index + 1)
                index = last + 1
            end
            local encoded = table.concat(chunks)
            if #encoded < #route_update.append then
                route_update.append, route_update.encoding = encoded, "rle"
            end
        end
        sent = {revision = m.revision, route = m.route}
        return {id = m.id, state = m.state, revision = m.revision, steps = m.steps,
            return_remaining = m.state == "returning" and return_path().costs[#m.route] or nil,
            detail = m.detail, event = m.event, target_index = m.target_index,
            directive_revision = m.directive_revision,
            execution_lease_id = m.execution_lease_id,
            search_revision = m.search and m.search.revision,
            survey_cursor = m.survey_cursor,
            geo_cursor = m.geo_cursor, scan_revision = m.scan_revision,
            scan_origin = copy(m.scan_origin), scan_candidates = copy(m.scan_candidates),
            discarded = copy(m.discarded),
            cycle_actions = m.cycle_actions, inventory = items,
            gathered = reported_counts(m.gathered), delivered = reported_counts(m.delivered), owned = reported_counts(m.owned),
            route_update = route_update}
    end
    function self.status()
        return m and {id = m.id, state = m.state, revision = m.revision, steps = m.steps}
    end
    function self.acknowledge(remote)
        if not m or type(remote) ~= "table" or remote.id ~= m.id or
            not integer(remote.ack_revision, 0, m.revision) then return end
        if sent and sent.revision == remote.ack_revision then
            acknowledged_route, acknowledged_revision = sent.route, sent.revision
        end
        if mining_terminal[m.state] and remote.state == m.state and remote.ack_revision == m.revision and
            m.terminal_ack_revision ~= m.revision then
            m.terminal_ack_revision = m.revision
            save()
        end
    end
    function self.terminal_acknowledged()
        return m and mining_terminal[m.state] and m.terminal_ack_revision == m.revision
    end
    function self.reject_checkpoint(reason)
        acknowledged_route, acknowledged_revision = "", nil
        self.pause(reason, true)
    end
    function self.intent_valid(intent)
        if not m or intent.id ~= m.id or type(intent.action) ~= "string" or not
            ({forward = true, up = true, down = true, turnLeft = true, turnRight = true,
                dig = true, digUp = true, digDown = true, dropDown = true, transferTo = true,
                equipLeft = true, equipRight = true, scanBlocks = true})[intent.action] then return false end
        if intent.action == "equipLeft" or intent.action == "equipRight" then
            if not m.parameters.geo or intent.source_slot ~= m.parameters.geo.swap_slot or
                not ((intent.equip_before == "minecraft:diamond_pickaxe" and
                    intent.equip_after == "advancedperipherals:geo_scanner") or
                    (intent.equip_before == "advancedperipherals:geo_scanner" and
                    intent.equip_after == "minecraft:diamond_pickaxe")) or
                not same(intent.from, intent.to) or intent.route_after ~= m.route then return false end
        end
        if intent.action == "scanBlocks" and (not m.parameters.geo or not array(intent.arguments, 1) or
            #intent.arguments ~= 1 or intent.arguments[1] ~= m.parameters.geo.radius or
            not same(intent.from, intent.to) or intent.route_after ~= m.route) then return false end
        if intent.action == "transferTo" then
            if not integer(intent.source_slot, 1, 16) or not array(intent.arguments, 2) or
                #intent.arguments ~= 2 or not integer(intent.arguments[1], 1, 16) or
                not integer(intent.arguments[2], 1, 64) or intent.source_slot == intent.arguments[1] then return false end
            for _, slot in ipairs(m.parameters.reserved_slots) do
                if slot == intent.source_slot or slot == intent.arguments[1] then return false end
            end
            if m.parameters.geo and (m.parameters.geo.swap_slot == intent.source_slot or
                m.parameters.geo.swap_slot == intent.arguments[1]) then return false end
        end
        return location(intent.from) and location(intent.to) and
            type(intent.route_after) == "string" and #intent.route_after <= route_limit(m.parameters) and
            not intent.route_after:find("[^NESWUD]")
    end
    function self.recalibrate(value)
        if not self.unfinished() then return true end
        local intent = s.intent
        if intent and intent.id == m.id then
            if intent.action == "equipLeft" or intent.action == "equipRight" then
                local equipped = turtle[intent.action == "equipLeft" and "getEquippedLeft" or "getEquippedRight"]()
                local item = turtle.getItemDetail(intent.source_slot)
                if not same(value, intent.from) or not equipped or not item or item.count ~= 1 or
                    not ((equipped.name == intent.equip_before and item.name == intent.equip_after) or
                        (equipped.name == intent.equip_after and item.name == intent.equip_before)) then
                    return false, "Interrupted equipment swap needs equipment/slot reconciliation"
                end
                if equipped.name == intent.equip_after then
                    m.steps, m.cycle_actions = m.steps + 1, m.cycle_actions + 1
                end
                s.intent = nil
            elseif intent.action:find("^dig") or intent.action == "dropDown" or intent.action == "transferTo" or
                intent.action == "scanBlocks" then
                return false, "Interrupted inventory action; item accounting needs reconciliation, not just coordinates"
            elseif same(value, intent.to) then m.route = intent.route_after
            elseif not same(value, intent.from) then
                return false, "Confirmed location does not match either interrupted-action outcome"
            end
            if s.intent then
                m.steps, m.cycle_actions = m.steps + 1, m.cycle_actions + 1
                s.intent = nil
            end
        elseif not same_position(route_end(m.home, m.route), value) then
            return false, "Confirmed coordinates disagree with retained return route; refusing to redefine home"
        end
        m.state, m.event, m.detail = "paused", "blocked", "Location verified; choose Return or Resume"
        m.revision = m.revision + 1
        return true
    end
    local function equipment()
        local left = turtle.getEquippedLeft and turtle.getEquippedLeft()
        local right = turtle.getEquippedRight and turtle.getEquippedRight()
        return left and left.name, right and right.name
    end
    local function prerequisites()
        local left, right = equipment()
        local geo = m.parameters.geo
        local item = geo and turtle.getItemDetail(geo.swap_slot)
        if geo and (not item or item.count ~= 1 or
            not ((left == "minecraft:diamond_pickaxe" or right == "minecraft:diamond_pickaxe") and
                item.name == "advancedperipherals:geo_scanner" or
                (left == "advancedperipherals:geo_scanner" or right == "advancedperipherals:geo_scanner") and
                item.name == "minecraft:diamond_pickaxe")) then
            self.pause("Geo swap slot must contain exactly one complementary scanner/pickaxe"); return false
        end
        if left ~= "minecraft:diamond_pickaxe" and right ~= "minecraft:diamond_pickaxe" and
            not (geo and (left == "advancedperipherals:geo_scanner" or right == "advancedperipherals:geo_scanner")) then
            self.pause("Equipped diamond pickaxe required"); return false
        end
        if left ~= "advancedperipherals:chunk_controller" and right ~= "advancedperipherals:chunk_controller" then
            self.pause("Equipped chunk controller required"); return false
        end
        if not trusted(s.location) or s.intent then
            self.pause("Verify coordinates and facing before managed mining", true); return false
        end
        local fuel = turtle.getFuelLevel()
        if fuel ~= "unlimited" and (not finite(fuel) or fuel < #m.route + 2) then
            self.pause("Insufficient fuel for verified return route"); return false
        end
        return true
    end
    local function chest()
        if not same(s.location, m.home) then self.pause("Not at verified home; refusing deposit"); return false end
        local value = peripheral and peripheral.wrap and peripheral.wrap("bottom")
        local exists = peripheral and peripheral.hasType and peripheral.hasType("bottom", "inventory")
        if not exists and not (type(value) == "table" and type(value.list) == "function" and
            type(value.size) == "function" and (type(value.pushItems) == "function" or
                type(value.pullItems) == "function")) then
            self.pause("Home inventory below missing; items retained"); return false
        end
        if m.parameters.nether then
            if not value or not value.size or not value.list or value.size() ~= 27 then
                self.pause("Verify the single Nether home chest below"); return false
            end
            for _, item in pairs(value.list()) do
                if item.name:match("^computercraft:turtle_") or item.name:match("^computercraft:computer_") then
                    self.pause("Protected computer stock in Nether home chest"); return false
                end
            end
        end
        return true, value
    end
    local function action(name, next_location, next_route, success, obstruction, arguments, execute)
        if m.cycle_actions >= cycle_limit(m.parameters) or m.steps >= 1999999999 then
            self.pause("Action budget exhausted; operator recovery required"); return
        end
        local leased = active_remote.execution_protocol == 1 and
            (active_remote.command == "work" or active_remote.command == "return")
        if leased and not deps.execution.ready(active_remote, m.steps) then return end
        s.intent = {id = m.id, action = name, from = copy(s.location),
            to = copy(next_location or s.location), route_after = next_route or m.route}
        if arguments then
            s.intent.source_slot, s.intent.arguments = turtle.getSelectedSlot(), copy(arguments)
        end
        if name == "equipLeft" or name == "equipRight" then
            s.intent.source_slot = turtle.getSelectedSlot()
            local left, right = equipment()
            s.intent.equip_before = name == "equipLeft" and left or right
            s.intent.equip_after = turtle.getItemDetail(s.intent.source_slot).name
        end
        if name == "dropDown" and m.state == "working" and m.parameters.discard_items then
            local item = turtle.getItemDetail(turtle.getSelectedSlot())
            s.intent.source_slot, s.intent.discard_item, s.intent.discard_before =
                turtle.getSelectedSlot(), item.name, item.count
        end
        save()
        local lease_id = leased and deps.execution.take(active_remote, m.steps) or nil
        if leased and not lease_id then
            s.intent = nil
            save()
            return
        end
        m.execution_lease_id = lease_id
        local ok, result, reason = pcall(execute or turtle[name], table.unpack(arguments or {}))
        if not ok then
            s.location.confidence = "uncertain"
            self.pause("Interrupted physical action; verify outcome before recovery", true)
            error("Managed mining action outcome uncertain: " .. tostring(result), 0)
        end
        m.steps, m.cycle_actions = m.steps + 1, m.cycle_actions + 1
        if result then
            if next_location then
                s.location = next_location
                s.location.confidence = "tracked"
            end
            if next_route then m.route = next_route end
            success()
        else
            m.state, m.event = "paused", "blocked"
            m.detail = string.sub(name .. " failed" ..
                (obstruction and " (" .. obstruction .. ")" or "") .. ": " .. tostring(reason), 1, 256)
        end
        s.intent = nil
        flush()
        if m.state == "paused" and deps.execution then deps.execution.stop() end
    end
    local function equip(wanted)
        if not m.parameters.geo then return false end
        local left, right = equipment()
        if left == wanted or right == wanted then return false end
        local side = left == "advancedperipherals:chunk_controller" and "Right" or "Left"
        local item = turtle.getItemDetail(m.parameters.geo.swap_slot)
        if not item or item.count ~= 1 or item.name ~= wanted then
            self.pause("Cannot verify complementary geo tool"); return true
        end
        turtle.select(m.parameters.geo.swap_slot)
        action("equip" .. side, nil, nil, function()
            local a, b = equipment()
            local stored = turtle.getItemDetail(m.parameters.geo.swap_slot)
            local old = wanted == "minecraft:diamond_pickaxe" and "advancedperipherals:geo_scanner" or "minecraft:diamond_pickaxe"
            if (side == "Left" and a or b) ~= wanted or not stored or stored.count ~= 1 or stored.name ~= old then
                m.state, m.event, m.detail = "paused", "verification_required", "Equipment swap outcome inconsistent"
            end
        end)
        return true
    end
    local function discard()
        if not m.parameters.discard_items or #m.route == 0 then return false end
        local items, _, _, _, reserved, fingerprints = inventory()
        local allowed = {}
        for _, item in ipairs(m.parameters.discard_items) do allowed[item] = true end
        for _, target in ipairs(m.parameters.targets) do allowed[target.item] = nil end
        for _, item in ipairs(items) do
            if allowed[item.item] and not reserved[item.slot] and not fingerprints[item.slot] then
                if not peripheral or type(peripheral.getType) ~= "function" then
                    self.pause("Cannot verify discard face"); return true
                end
                local ok, device = pcall(peripheral.getType, "bottom")
                if not ok then self.pause("Cannot verify discard face", true); return true end
                if device then return false end
                turtle.select(item.slot)
                action("dropDown", nil, nil, function()
                    local moved = item.count - turtle.getItemCount(item.slot)
                    if moved <= 0 or moved > item.count or (m.discarded[item.item] or 0) + moved > 2000000000 then
                        m.state, m.event, m.detail = "paused", "verification_required", "Discard outcome requires accounting reconciliation"
                    else m.discarded[item.item] = (m.discarded[item.item] or 0) + moved end
                end, item.item, {item.count})
                return true
            end
        end
        return false
    end
    local function compact_inventory()
        local items, before, _, _, reserved, fingerprints = inventory()
        local source, destination, count = next_stack(turtle, items, reserved, fingerprints)
        if not source then return false end
        if not turtle.select(source.slot) then self.pause("Cannot select inventory source"); return true end
        action("transferTo", nil, nil, function()
            local _, after = inventory()
            local moved = source.count - turtle.getItemCount(source.slot)
            local received = turtle.getItemCount(destination.slot) - destination.count
            local valid = moved > 0 and moved == received and moved <= count
            for item, value in pairs(before) do
                if (after[item] or 0) ~= value then valid = false end
            end
            for item, value in pairs(after) do
                if (before[item] or 0) ~= value then valid = false end
            end
            if not valid then
                m.state, m.event, m.detail = "paused", "verification_required",
                    "Inventory transfer outcome inconsistent; reconcile items before recovery"
            end
        end, "slots " .. source.slot .. " to " .. destination.slot, {destination.slot, count})
        return true
    end
    local function turn_to(heading)
        if s.location.heading == heading then return false end
        local delta = (heading_order[heading] - heading_order[s.location.heading]) % 4
        local name = delta == 3 and "turnLeft" or "turnRight"
        local next_location = copy(s.location)
        local number = (heading_order[next_location.heading] + (name == "turnLeft" and -1 or 1)) % 4
        for candidate, value in pairs(heading_order) do if value == number then next_location.heading = candidate end end
        action(name, next_location, nil, function() end)
        return true
    end
    local function in_area(p)
        local f = headings[m.home.heading]
        local dx, dz = p.x - m.home.position.x, p.z - m.home.position.z
        local u, v = dx * f[1] + dz * f[2], dx * -f[2] + dz * f[1]
        if u == 0 and v == 0 then return p.y == m.home.position.y end
        local low, high = m.home.position.y, m.home.position.y
        for _, target in ipairs(m.parameters.targets) do low, high = math.min(low, target.y), math.max(high, target.y) end
        if m.parameters.geo then low, high = math.max(-64, low - m.parameters.geo.radius), math.min(319, high + m.parameters.geo.radius) end
        local area = m.parameters.overall_area or m.parameters.area
        return u >= 1 and u <= area.forward and v >= 0 and v < area.width and
            p.y >= low and p.y <= high
    end
    local function drill(suffix, side, block, mode, surveying)
        if not peripheral or type(peripheral.getType) ~= "function" then
            self.pause("Cannot verify destination peripherals"); return
        end
        local verified, device = pcall(peripheral.getType, side)
        if not verified then self.pause("Cannot verify destination peripherals", true); return end
        if device then
            self.pause("Protected inventory/device obstruction: " .. block.name); return
        end
        local repeated = surveying and m.survey_repeated or m.repeated
        if repeated >= 8 then self.pause("Repeated obstruction replenishment; recovery required"); return end
        local _, before, _, empty = inventory()
        if not empty then
            if mode == "excavate" then event("capacity", "Inventory capacity reached; awaiting CMS return")
            else self.pause("No capacity to clear return obstruction; items retained") end
            return
        end
        turtle.select(empty)
        action("dig" .. suffix, nil, nil, function()
            local _, after = inventory()
            for _, target in ipairs(m.parameters.targets) do
                local gained = (after[target.item] or 0) - (before[target.item] or 0)
                if gained > 0 then
                    m.gathered[target.item] = (m.gathered[target.item] or 0) + gained
                    m.owned[target.item] = (m.owned[target.item] or 0) + gained
                elseif gained < 0 then
                    m.state, m.event, m.detail = "paused", "verification_required", "Inventory changed unexpectedly while digging"
                end
            end
            if surveying then m.survey_repeated = m.survey_repeated + 1
            else m.repeated = m.repeated + 1 end
        end, block.name)
    end
    local function move(direction, mode, shortcut)
        if equip("minecraft:diamond_pickaxe") then return end
        if direction_heading[direction] and turn_to(direction_heading[direction]) then return end
        local vector = directions[direction]
        local destination = copy(s.location)
        destination.position.x = destination.position.x + vector[1]
        destination.position.y = destination.position.y + vector[2]
        destination.position.z = destination.position.z + vector[3]
        if not location(destination) or not in_area(destination.position) or
            destination.position.y < -64 or destination.position.y > 319 then
            self.pause("Approved excavation or dimension boundary reached"); return
        end
        local suffix = direction == "U" and "Up" or direction == "D" and "Down" or ""
        local name = direction == "U" and "up" or direction == "D" and "down" or "forward"
        local found, block = turtle["inspect" .. suffix]()
        if found and (type(block) ~= "table" or not registry(block.name)) then
            self.pause("Cannot verify destination block"); return
        end
        if not found and block ~= "No block to inspect" then self.pause("Cannot verify destination"); return end
        if m.parameters.nether and found and block.name == "minecraft:nether_portal" then
            self.pause("Nether portal in mining route; no crossing or digging"); return
        end
        local solid, reason = solid_destination(turtle, suffix, found, block)
        if solid == nil then self.pause(reason); return end
        if shortcut and found then
            home_path.shortcuts[#m.route] = nil
            home_path.costs[#m.route] = home_path.costs[#m.route - 1] + 1
            m.detail = "Shortcut obstructed; following recorded return"
            flush()
            return
        end
        if solid then
            local side = direction == "U" and "top" or direction == "D" and "bottom" or "front"
            drill(suffix, side, block, mode, false)
            return
        end
        local next_route = shortcut and m.route:sub(1, shortcut.keep) or
            (mode == "return" and m.route:sub(1, -2) or m.route .. direction)
        if #next_route > route_limit(m.parameters) then event("cycle_budget", "Route budget reached; awaiting CMS return"); return end
        action(name, destination, next_route, function()
            m.repeated = 0
            if m.parameters.geo and mode == "excavate" and m.geo_phase == "extract" then
                m.geo_detour = m.geo_detour .. direction
            elseif m.parameters.geo and mode == "geo_back" then
                m.geo_detour = m.geo_detour:sub(1, -2)
            end
            if mode == "excavate" then m.frontier = m.route end
        end)
    end
    local function waypoint(index)
        local area = work_area(m.parameters, m.search)
        local row, column = math.floor(index / area.forward), index % area.forward
        local u = (area.forward_offset or 0) + (row % 2 == 0 and column + 1 or area.forward - column)
        row = row + (area.right_offset or 0)
        local f = headings[m.home.heading]
        return {x = m.home.position.x + f[1] * u - f[2] * row,
            y = m.search and m.search.y or m.parameters.targets[m.target_index].y,
            z = m.home.position.z + f[2] * u + f[1] * row}
    end
    local function geo_survey()
        local radius, p = m.parameters.geo.radius, s.location.position
        if m.geo_phase == "scan" then
            if equip("advancedperipherals:geo_scanner") then return end
            if not deps.execution.ready(active_remote, m.steps) then return end
            local left = equipment()
            local side = left == "advancedperipherals:geo_scanner" and "left" or "right"
            local ok, scanner = pcall(peripheral.wrap, side)
            if not ok or type(scanner) ~= "table" or type(scanner.scanBlocks) ~= "function" then
                self.pause("Cannot verify geo scanner API"); return
            end
            if m.geo_attempts >= 8 then self.pause("Geo scan retry budget exhausted; resume requires recovery"); return end
            local records, reason
            action("scanBlocks", nil, nil, function()
                m.geo_attempts = m.geo_attempts + 1
                if type(records) ~= "table" then
                    if type(reason) == "string" and reason:lower():find("cooldown", 1, true) then
                        return
                    end
                    m.state, m.event, m.detail = "paused", "blocked", "Geo scan failed: " .. tostring(reason)
                    return
                end
                local mapped, candidates, seen = {}, {}, {}
                for _, index in ipairs(m.search.targets) do
                    local target = m.parameters.targets[index]
                    if target.quantity == "unlimited" or (m.delivered[target.item] or 0) +
                        (m.owned[target.item] or 0) < target.quantity then
                        for _, name in ipairs(target.ores) do mapped[name] = target.item end
                    end
                end
                for _, record in pairs(records) do
                    if type(record) == "table" and mapped[record.name] and integer(record.x, -radius, radius) and
                        integer(record.y, -radius, radius) and integer(record.z, -radius, radius) then
                        local candidate = {item = mapped[record.name], x = p.x + record.x,
                            y = p.y + record.y, z = p.z + record.z}
                        local key = candidate.x .. ":" .. candidate.y .. ":" .. candidate.z
                        if not seen[key] and in_area(candidate) and integer(candidate.y, -64, 319) and
                            math.abs(candidate.y - m.search.y) <= radius and
                            not (candidate.x == m.home.position.x and candidate.z == m.home.position.z) then
                            seen[key] = true
                            candidates[#candidates + 1] = candidate
                        end
                    end
                end
                table.sort(candidates, function(a, b)
                    local da = math.abs(a.x-p.x)+math.abs(a.y-p.y)+math.abs(a.z-p.z)
                    local db = math.abs(b.x-p.x)+math.abs(b.y-p.y)+math.abs(b.z-p.z)
                    if da ~= db then return da < db end
                    if a.item ~= b.item then return a.item < b.item end
                    if a.x ~= b.x then return a.x < b.x end
                    if a.y ~= b.y then return a.y < b.y end
                    return a.z < b.z
                end)
                while #candidates > 8 do table.remove(candidates) end
                m.scan_revision, m.scan_origin = m.scan_revision + 1, copy(p)
                m.scan_candidates, m.geo_pending = candidates, copy(candidates)
                m.geo_phase, m.geo_attempts = "extract", 0
            end, nil, {radius}, function()
                records, reason = scanner.scanBlocks(radius)
                if records == nil and type(reason) == "string" and reason:lower():find("cooldown", 1, true) and deps.sleep then
                    deps.sleep(1)
                end
                return true
            end)
            deps.execution.stop()
            return
        end
        if equip("minecraft:diamond_pickaxe") then return end
        if m.geo_phase == "back" then
            if #m.geo_detour > 0 then move(opposite[m.geo_detour:sub(-1)], "geo_back"); return end
            local point = waypoint(m.cursor)
            if p.x ~= point.x or p.y ~= point.y or p.z ~= point.z then
                self.pause("Geo detour did not return to survey waypoint", true); return
            end
            m.cursor, m.geo_cursor, m.geo_phase = m.cursor + 1, m.geo_cursor + 1, "scan"
            flush()
            deps.execution.stop()
            return
        end
        local candidate = m.geo_pending[1]
        if not candidate then m.geo_phase = "back"; flush(); return end
        if p.x == candidate.x and p.y == candidate.y and p.z == candidate.z then
            table.remove(m.geo_pending, 1)
            flush()
            return
        end
        local direction
        if p.x ~= candidate.x then direction = p.x < candidate.x and "E" or "W"
        elseif p.z ~= candidate.z then direction = p.z < candidate.z and "S" or "N"
        else direction = p.y < candidate.y and "U" or "D" end
        local distance = math.abs(p.x-candidate.x) + math.abs(p.y-candidate.y) + math.abs(p.z-candidate.z)
        if distance == 1 then
            if direction_heading[direction] and turn_to(direction_heading[direction]) then return end
            local suffix = direction == "U" and "Up" or direction == "D" and "Down" or ""
            local found, block = turtle["inspect" .. suffix]()
            local selected = false
            if found and type(block) == "table" then
                for _, target in ipairs(m.parameters.targets) do
                    if target.item == candidate.item then
                        for _, name in ipairs(target.ores) do if block.name == name then selected = true end end
                    end
                end
            end
            if not selected then table.remove(m.geo_pending, 1); flush(); return end
        end
        if #m.route + distance + #m.geo_detour + 16 >= route_limit(m.parameters) then
            event("cycle_budget", "Geo detour return route budget reserved"); return
        end
        move(direction, "excavate")
    end
    local function survey()
        if active_remote.execution_protocol == 1 and not deps.execution.ready(active_remote, m.steps) then return end
        local point, p = waypoint(m.survey_cursor), s.location.position
        if p.x ~= point.x or p.y ~= point.y or p.z ~= point.z then
            self.pause("Adjacent survey requires current approved waypoint"); return
        end
        local suffix = m.survey_phase == "top" and "Up" or "Down"
        local y = p.y + (m.survey_phase == "top" and 1 or -1)
        if not integer(y, -64, 319) then self.pause("Adjacent survey dimension boundary reached"); return end
        local ok, found, block = pcall(turtle["inspect" .. suffix])
        if not ok or type(found) ~= "boolean" or (found and (type(block) ~= "table" or not registry(block.name))) or
            (not found and block ~= "No block to inspect") then
            self.pause("Cannot verify adjacent survey block", true); return
        end
        if not peripheral or type(peripheral.getType) ~= "function" then
            self.pause("Cannot verify adjacent survey peripherals"); return
        end
        local verified, device = pcall(peripheral.getType, m.survey_phase)
        if not verified then self.pause("Cannot verify adjacent survey peripherals", true); return end
        if device then self.pause("Protected inventory/device in adjacent survey"); return end
        if active_remote.execution_protocol == 1 and not deps.execution.ready(active_remote, m.steps) then return end
        local selected = false
        if found then
            for _, target in ipairs(m.parameters.targets) do
                for _, name in ipairs(target.ores) do if name == block.name then selected = true end end
            end
        end
        if selected then
            drill(suffix, m.survey_phase, block, "excavate", true)
            return
        end
        m.survey_repeated = 0
        if m.survey_phase == "top" then m.survey_phase = "bottom"
        else
            m.survey_phase = "top"
            m.cursor, m.survey_cursor = m.cursor + 1, m.survey_cursor + 1
        end
        flush()
        -- Report the completed stationary endpoint before any leased movement can leave it.
        if m.survey_phase == "top" and deps.execution then deps.execution.stop() end
    end
    local function deposit(preparing)
        if turn_to(m.home.heading) then return end
        if not chest() then return end
        local items, counts, _, _, reserved = inventory()
        for item, count in pairs(m.owned) do
            if count > (counts[item] or 0) then self.pause("Gathered items missing; accounting reconciliation required", true); return end
        end
        for _, item in ipairs(items) do
            if not reserved[item.slot] then
                turtle.select(item.slot)
                if not chest() then return end
                local before = turtle.getItemCount(item.slot)
                action("dropDown", nil, nil, function()
                    local moved = before - turtle.getItemCount(item.slot)
                    if moved <= 0 then
                        m.state, m.event, m.detail = "paused", "blocked", "Home inventory full; items retained"
                    elseif not preparing then
                        local delivered = math.min(m.owned[item.item] or 0, moved)
                        if delivered > 0 then
                            m.owned[item.item] = m.owned[item.item] - delivered
                            m.delivered[item.item] = (m.delivered[item.item] or 0) + delivered
                        end
                    end
                end)
                return
            end
        end
        if preparing then
            local _, storage = chest()
            if storage and storage.list and storage.size then
                local stored, free = storage.list(), false
                for slot = 1, storage.size() do
                    local item = stored[slot]
                    if not item then free = true; break end
                    for _, target in ipairs(m.parameters.targets) do
                        if item.name == target.item and item.count < 64 then free = true end
                    end
                end
                if not free then self.pause("Home inventory full; make storage space before departure"); return end
            end
            m.prepared = true
            event("prepared", "Prepared at home; awaiting CMS work")
        else
            m.state = "at_home"
            event("deposited", "Home, deposited; awaiting CMS decision")
        end
    end
    function self.apply(remote, server_time)
        if remote == nil or remote == deps.null then
            if self.unfinished() then self.pause("CMS mission missing; retained checkpoint requires recovery") end
            return
        end
        if type(remote) ~= "table" or not uuid(remote.id) or not mining_parameters(remote.parameters) or
            not search_valid(remote.parameters, remote.search) or
            not mining_home(remote.home, remote.parameters) or
            not integer(remote.target_index, 1, #remote.parameters.targets) or
            not integer(remote.ack_revision, 0, 2000000000) or not finite(remote.expires_at_ms) or
            (remote.directive_revision ~= nil and not integer(remote.directive_revision, 1, 2000000000)) or
            not finite(server_time) or not
            ({queued = true, running = true, returning = true, cancelling = true, paused = true,
                completed = true, partial = true, cancelled = true, failed = true, expired = true})[remote.state] or
            not ({prepare = true, work = true, ["return"] = true, deposit = true, pause = true,
                complete = true, partial = true, cancelled = true})[remote.command] then
            error("Invalid managed mining response; refusing movement", 0)
        end
        if remote.execution_protocol ~= nil and (remote.execution_protocol ~= 1 or not deps.execution) then
            error("Unsupported managed execution protocol; refusing movement", 0)
        end
        if (remote.parameters.overall_area or remote.parameters.geo or remote.parameters.discard_items) and remote.execution_protocol ~= 1 then
            error("Region/geo/discard mining requires execution protocol 1", 0)
        end
        active_remote = remote
        if not m or m.id ~= remote.id then
            for _, id in ipairs(s.managed_history) do if id == remote.id then return end end
            if remote.state ~= "queued" or remote.expires_at_ms <= server_time then return end
            if self.unfinished() then self.pause("CMS replaced unfinished mission; refusing movement"); return end
            if not trusted(s.location) or s.intent or not same(s.location, remote.home) then
                error("Managed mining requires current trusted home coordinates/facing", 0)
            end
            if m then
                s.managed_history[#s.managed_history + 1] = m.id
                if #s.managed_history > 32 then table.remove(s.managed_history, 1) end
            end
            m = {id = remote.id, parameters = copy(remote.parameters), home = copy(remote.home),
                state = "preparing", event = "", detail = "Preparing at home", revision = 0,
                steps = 0, cycle_actions = 0, target_index = 1, cursor = 0, route = "", frontier = "",
                gathered = {}, delivered = {}, owned = {}, reserved = {}, prepared = false, repeated = 0,
                search = copy(remote.search)}
            m.directive_revision = remote.directive_revision
            if m.parameters.adjacent_ores then
                m.survey_cursor, m.survey_phase, m.survey_repeated = 0, "top", 0
            end
            if m.parameters.geo then
                m.geo_cursor, m.scan_revision, m.scan_candidates, m.geo_pending = 0, 0, {}, {}
                m.geo_phase, m.geo_detour, m.geo_attempts = "scan", "", 0
            end
            if m.parameters.discard_items then m.discarded = {} end
            active_directive_revision = remote.directive_revision
            s.managed = m
            for _, target in ipairs(m.parameters.targets) do
                m.gathered[target.item], m.delivered[target.item], m.owned[target.item] = 0, 0, 0
            end
            local items, _, _, _, reserved = inventory()
            for _, item in ipairs(items) do
                if reserved[item.slot] and not (m.parameters.geo and item.slot == m.parameters.geo.swap_slot) then
                    m.reserved[string.format("%.0f", item.slot)] = copy(item)
                end
            end
            acknowledged_route, acknowledged_revision = "", nil
            flush()
            return
        end
        if mining_terminal[m.state] then return end
        if not same_parameters(m.parameters, remote.parameters) or not same(m.home, remote.home) then
            self.pause("CMS mission parameters/home changed; refusing movement"); return
        end
        self.acknowledge(remote)
        if remote.ack_revision < m.revision and not
            (deps.execution and deps.execution.accepts(remote, m)) then return end
        if remote.ack_revision < m.revision and remote.execution_protocol == 1 and
            remote.directive_revision ~= m.directive_revision and remote.ack_steps < m.steps then
            -- Stop now, but report the old action/accounting before adopting a different directive.
            deps.execution.stop()
            return
        end
        if remote.ack_revision > m.revision then self.pause("CMS checkpoint ahead of turtle; reconciliation required", true); return end
        local permitted = (remote.command == "pause") or
            ((remote.command == "prepare" or remote.command == "work") and
                (remote.state == "queued" or remote.state == "running")) or
            ((remote.command == "return" or remote.command == "deposit") and
                (remote.state == "returning" or remote.state == "cancelling")) or
            (remote.command == "complete" and remote.state == "completed") or
            (remote.command == "partial" and remote.state == "partial") or
            (remote.command == "cancelled" and remote.state == "cancelled")
        if not permitted then self.pause("CMS state does not authorize the requested mining action"); return end
        active_directive_revision = remote.directive_revision
        if remote.command == "pause" then
            if m.state ~= "paused" then
                m.state, m.event = "paused", ""
                m.detail = "CMS paused mission; choose Return or Resume"
                flush()
            end
            return
        end
        local home_control = #m.route == 0 and same(s.location, m.home) and trusted(s.location) and not s.intent and
            (remote.command == "return" or remote.command == "cancelled") and
            (remote.command ~= "cancelled" or m.event == "deposited")
        if not home_control and not prerequisites() then return end
        local left, right = equipment()
        if remote.command ~= "work" and
            (not home_control or left == "advancedperipherals:geo_scanner" or right == "advancedperipherals:geo_scanner") and
            equip("minecraft:diamond_pickaxe") then return end
        local items, _, _, _, reserved = inventory()
        local current_reserved = {}
        for _, item in ipairs(items) do if reserved[item.slot] then current_reserved[string.format("%.0f", item.slot)] = item end end
        for _, slot in ipairs(m.parameters.reserved_slots) do
            local key = string.format("%.0f", slot)
            local before, now = m.reserved[key], current_reserved[key]
            if (before == nil) ~= (now == nil) or (before and (before.item ~= now.item or before.count ~= now.count)) then
                self.pause("Reserved supply slot changed; verify inventory before continuing", true); return
            end
        end
        if remote.command == "complete" or remote.command == "partial" or remote.command == "cancelled" then
            if #m.route ~= 0 or not same(s.location, m.home) or m.event ~= "deposited" then
                self.pause("CMS completion requires verified home and completed deposit"); return
            end
            if remote.command == "complete" then
                for _, target in ipairs(m.parameters.targets) do
                    if target.quantity == "unlimited" or (m.delivered[target.item] or 0) < target.quantity then
                        self.pause("Requested delivered quantities not satisfied"); return
                    end
                end
            end
            if remote.command == "partial" then
                local missing = false
                for _, target in ipairs(m.parameters.targets) do
                    if target.quantity == "unlimited" or (m.delivered[target.item] or 0) < target.quantity then missing = true end
                end
                if not m.search or not missing then self.pause("Partial result requires unmet search quantities"); return end
            end
            m.state = remote.command == "complete" and "completed" or remote.command == "partial" and "partial" or "cancelled"
            m.event, m.detail = "", "Home, deposited"
            flush()
            return
        end
        if remote.command == "prepare" or (remote.command == "work" and not m.prepared) then
            if #m.route ~= 0 then self.pause("Preparation requires verified home"); return end
            if m.state ~= "preparing" then m.state, m.event = "preparing", ""; flush(); return end
            if m.event ~= "prepared" then deposit(true) end
            return
        end
        if m.event == "" and remote.command == "work" and m.state == "working" and discard() then return end
        if m.event == "" and ((remote.command == "work" and m.state == "working") or
            (remote.command == "return" and m.state == "returning")) and compact_inventory() then return end
        if remote.command == "return" then
            if m.state ~= "returning" then
                if m.state == "working" then m.frontier = m.route end
                home_path = nil
                m.state, m.event = "returning", ""
                flush()
                return
            end
            if #m.route > 0 then
                local shortcut = return_path().shortcuts[#m.route]
                move(shortcut and shortcut.direction or opposite[m.route:sub(-1)], "return", shortcut)
            elseif turn_to(m.home.heading) then return
            elseif m.event ~= "arrived" then event("arrived", "At home; awaiting CMS deposit") end
            return
        end
        if remote.command == "deposit" then
            if #m.route ~= 0 then self.pause("Deposit requested away from home"); return end
            if m.state ~= "unloading" then m.state, m.event = "unloading", ""; flush(); return end
            deposit(false)
            return
        end
        if m.search and remote.search.revision == m.search.revision and
            not same_search(remote.search, m.search) then
            self.pause("CMS changed an existing search pass; refusing movement"); return
        end
        if (m.parameters.overall_area or m.parameters.adjacent_ores) and (remote.search.revision < m.search.revision or
            (remote.search.revision == m.search.revision and remote.target_index ~= m.target_index)) then
            self.pause("CMS changed or replayed an existing survey pass; refusing movement"); return
        end
        if remote.target_index ~= m.target_index or (m.search and remote.search.revision ~= m.search.revision) then
            if #m.route ~= 0 or not same(s.location, m.home) then self.pause("Resource change requires home"); return end
            if m.parameters.overall_area and (m.state ~= "at_home" or m.event ~= "deposited") then
                self.pause("Window change requires completed home deposit"); return
            end
            m.target_index, m.cursor, m.frontier = remote.target_index, 0, ""
            m.search = copy(remote.search)
            if m.parameters.adjacent_ores then
                m.survey_cursor, m.survey_phase, m.survey_repeated = 0, "top", 0
            end
            if m.parameters.geo then
                m.geo_cursor, m.scan_revision, m.scan_candidates, m.scan_origin, m.geo_pending = 0, 0, {}, nil, {}
                m.geo_phase, m.geo_detour, m.geo_attempts = "scan", "", 0
            end
        end
        if m.state ~= "working" then
            if m.parameters.overall_area and #m.route == 0 and #m.frontier > 0 then
                local required_route = #m.frontier + 1
                if m.parameters.geo and m.geo_phase == "extract" and m.geo_pending[1] then
                    local p, candidate = route_end(m.home, m.frontier).position, m.geo_pending[1]
                    required_route = #m.frontier + math.abs(p.x - candidate.x) + math.abs(p.y - candidate.y) +
                        math.abs(p.z - candidate.z) + #m.geo_detour + 17
                end
                local used = m.state == "at_home" and 0 or m.cycle_actions
                if required_route > route_limit(m.parameters) or
                    used + #m.frontier * 34 + 128 >= cycle_limit(m.parameters) then
                    self.pause("Safety limitation: retained frontier exceeds safe route/cycle budget"); return
                end
            end
            if m.state == "at_home" then m.cycle_actions = 0 end
            m.state, m.event, m.repeated = "working", "", 0
            flush()
            return
        end
        if m.event ~= "" then return end
        local _, counts, occupied, empty = inventory()
        local target = m.parameters.targets[m.target_index]
        local reached = target.quantity ~= "unlimited" and
            (m.delivered[target.item] or 0) + (m.owned[target.item] or 0) >= target.quantity
        if m.search then
            reached = true
            for _, index in ipairs(m.search.targets) do
                local item = m.parameters.targets[index]
                if item.quantity == "unlimited" or (m.delivered[item.item] or 0) + (m.owned[item.item] or 0) < item.quantity then
                    reached = false
                end
            end
        end
        if reached then
            event("target_reached", "Requested items carried; awaiting CMS return"); return
        end
        if not empty or occupied >= 14 then event("capacity", "Inventory capacity reached; awaiting CMS return"); return end
        if m.cycle_actions + (#m.route + 1) * 17 + 64 >= cycle_limit(m.parameters) then
            event("cycle_budget", "Return budget reserved; awaiting CMS return"); return
        end
        if #m.route < #m.frontier then
            if m.frontier:sub(1, #m.route) ~= m.route then self.pause("Frontier route disagrees with current route"); return end
            move(m.frontier:sub(#m.route + 1, #m.route + 1), "resume")
            return
        end
        if m.parameters.geo and m.geo_phase ~= "scan" then geo_survey(); return end
        if m.search then
            local covered, before = {}, m.cursor
            for _, index in ipairs(m.search.covered) do covered[index] = true end
            while covered[m.cursor] do m.cursor = m.cursor + 1 end
            if m.cursor ~= before then
                if m.parameters.adjacent_ores then
                    m.survey_cursor, m.survey_phase, m.survey_repeated = m.cursor, "top", 0
                end
                flush()
                if m.parameters.adjacent_ores and deps.execution then deps.execution.stop() end
                return
            end
        end
        local area = work_area(m.parameters, m.search)
        if m.cursor >= area.forward * area.width then
            event("search_exhausted", "Approved search area exhausted; awaiting CMS return"); return
        end
        local destination, p = waypoint(m.cursor), s.location.position
        if m.search and p.y ~= m.search.y then
            local f = headings[m.home.heading]
            destination = {x = m.home.position.x + f[1], y = m.search.y, z = m.home.position.z + f[2]}
        end
        if p.x == destination.x and p.y == destination.y and p.z == destination.z then
            if m.parameters.adjacent_ores then survey(); return end
            if m.parameters.geo then geo_survey(); return end
            m.cursor = m.cursor + 1
            flush()
            return
        end
        local direction
        if p.x ~= destination.x then direction = p.x < destination.x and "E" or "W"
        elseif p.z ~= destination.z then direction = p.z < destination.z and "S" or "N"
        else direction = p.y < destination.y and "U" or "D" end
        move(direction, "excavate")
    end
    function self.can_continue()
        return m and (m.state == "working" or m.state == "returning") and m.event == "" and
            trusted(s.location) and not s.intent
    end
    return self
end

-- Keep the bounded factory catalogue and peripheral checks outside the survey
-- executor. The executor owns the lease, action intent and recovery cursor.
local factory = {cargo = {}, warehouse = {}, recipes = {}, water = "minecraft:water[level=0]"}
for mod, names in pairs({
    minecraft = "apple birch_sapling charcoal dark_oak_sapling dripstone_block flint gravel iron_bars iron_nugget lapis_lazuli smooth_basalt spruce_sapling",
    actuallyadditions = "black_quartz flax_seeds rice_seeds",
    advancedperipherals = "peripheral_casing",
    alltheores = "cinnabar fluorite peridot raw_aluminum raw_iridium raw_lead raw_nickel raw_osmium raw_silver raw_tin raw_uranium raw_zinc ruby salt sulfur",
    astralsorcery = "marble_raw",
    biomeswevegone = "yellow_birch_sapling",
    create = "ochrum veridium",
    evilcraft = "dark_gem",
    forbidden_arcanus = "arcane_crystal darkstone rune",
    immersiveengineering = "seed",
    modern_industrialization = "monazite_dust raw_antimony raw_tungsten",
    pamhc2trees = "pampinenut",
    powah = "uraninite_raw",
    regions_unexplored = "argillite blackwood_log blackwood_sapling blue_bioshroom corpse_flower peat_dirt",
    rootsclassic = "blackcurrant elderberry nightshade old_root redcurrant whitecurrant",
    silentgear = "bort",
    silentgems = "alexandrite aquamarine chaos_essence garnet topaz",
    sushigocrafting = "soy_seeds wasabi_seeds",
    theurgy = "sal_ammoniac_crystal",
    xycraft_world = "xychorium_gem_blue xychorium_gem_dark xychorium_gem_green xychorium_gem_red"
}) do
    for name in names:gmatch("%S+") do factory.warehouse[mod .. ":" .. name] = true end
end
local controller = "advancedperipherals:chunk_controller"
local child = "computercraft:turtle_normal"
function factory.fitting(d)
    return d and (d.recipe == "fit_controller" or d.fitted ~= nil)
end
function factory.valid_fit(d)
    return (d.recipe ~= "fit_controller" or d.count == 1 and not d.below) and
        (d.fitted == nil or d.bay and type(d.fitted) == "string" and #d.fitted == 32 and d.fitted:match("^%x+$"))
end
function factory.matches_item(d, name, tag)
    if name == child then return tag == d.fitted end
    return not tag
end
function factory.workbench_slots(turtle)
    local slots = {}
    for i = 1, 16 do
        local item = turtle.getItemDetail(i)
        slots[i] = item and {item.name, item.count, item.nbt or ""} or false
    end
    return slots
end
local upgrades = {equip_pickaxe = "minecraft:diamond_pickaxe", equip_scanner = "advancedperipherals:geo_scanner",
    equip_workbench = "minecraft:crafting_table", equip_controller = controller}
local tools = {empty = true}
function factory.below(turtle)
    return setmetatable({suck = turtle.suckDown, drop = turtle.dropDown}, {__index = turtle})
end
factory.recipes.portal_send = {portal = "minecraft:the_nether"}
factory.recipes.portal_collect = {portal = "minecraft:overworld"}
factory.recipes.portal_ignite = {portal = "minecraft:overworld"}
factory.recipes.portal_bootstrap = {portal = "minecraft:overworld"}
local steel = "minecraft:flint_and_steel"
function factory.ignition(d)
    return d and (d.recipe == "portal_ignite" or d.recipe == "portal_bootstrap" or d.recipe == "firesteel" or
        d.delivery and d.delivery.item == steel)
end
function factory.ignition_state(t, peripheral)
    if not peripheral.hasType("top", "minecraft:chest") or not peripheral.hasType("bottom", "minecraft:chest") then return end
    local chest, home = peripheral.wrap("top"), peripheral.wrap("bottom")
    if not chest or chest.size() ~= 27 or not home or home.size() ~= 27 or next(home.list()) then return end
    local stacks, held = chest.list(), t.getItemDetail(1, true)
    local slot = next(stacks)
    if slot and (held or next(stacks, slot)) then return end
    for i = 2, 16 do if t.getItemCount(i) > 0 then return end end
    local tool = held or slot and chest.getItemDetail(slot)
    if not tool or tool.name ~= steel or tool.count ~= 1 or
        not (tool.damage == 0 and not tool.nbt or tool.damage == 1) then return end
    local found, block = t.inspect()
    return {held = not not held, damage = tool.damage, lit = found and block.name == "minecraft:nether_portal" or false}
end

-- Verify both possible lateral offsets from the receiver, never a free-form ignition point.
local function frame(blocks, home)
    local direction = ({north={0,-1},south={0,1},east={1,0},west={-1,0}})[home.heading]
    local dx, dz = direction[1], direction[2]
    local cells = {}
    local function key(x,y,z) return x + 17*z + 289*y end
    local function coordinate(c) return type(c) == "number" and c%1 == 0 and math.abs(c) <= 8 end
    local count = 0
    for index, b in pairs(blocks) do
        count = count + 1
        if type(index) ~= "number" or index%1 ~= 0 or index < 1 or index > #blocks or type(b) ~= "table" or
            type(b.name) ~= "string" or not coordinate(b.x) or not coordinate(b.y) or not coordinate(b.z) then return false end
        local id = key(b.x,b.y,b.z)
        if cells[id] then return false end
        cells[id] = b.name
    end
    if count ~= #blocks then return false end
    for _, side in ipairs({1,-1}) do
        local function at(i,y,depth)
            return cells[key(dx*depth-dz*i*side,y,dz*depth+dx*i*side)]
        end
        local ok = true
        for i = 0,1 do
            local x,z = home.position.x, home.position.z
            if math.floor(x/16) ~= math.floor((x+dx-dz*i*side)/16) or
                math.floor(z/16) ~= math.floor((z+dz+dx*i*side)/16) or
                at(i,0,2) ~= "minecraft:cobblestone" or at(i,-1,1) ~= "minecraft:obsidian" or
                at(i,3,1) ~= "minecraft:obsidian" then ok = false end
        end
        for y = 0,2 do
            if at(-1,y,1) ~= "minecraft:obsidian" or at(2,y,1) ~= "minecraft:obsidian" or
                at(0,y,1) or at(1,y,1) then ok = false end
        end
        if ok then return true end
    end
    return false
end

local checked_frame
function factory.ignite(t, peripheral, m, control, action, pause, phase, runner, now)
    local stopping = m.cancel_requested or control.command == "return"
    if m.cancel_requested and m.steps == 0 then
        for i = 1,16 do if t.getItemCount(i) > 0 then pause("Check ignition cargo"); return end end
        m.unloaded = true
        phase("cancelled", "arrived", "Ignition stopped"); runner.stop(); return
    end
    local state = factory.ignition_state(t, peripheral)
    if not state or state.held ~= (m.stage == 1) then pause("Check flint and steel above and empty home below"); return end
    if not state.held and (stopping or m.cursor == 1) then
        if m.cursor == 1 and (not state.lit or state.damage ~= 1) then pause("Verify portal and returned tool"); return end
        m.unloaded = true
        phase(m.cancel_requested and "cancelled" or (m.cursor == 1 and "completed" or "paused"), "arrived",
            state.lit and "Portal observed in front; verify all six cells" or "Ignition stopped")
        runner.stop(); return
    end
    if not t.select(1) then pause("Cannot select ignition slot"); return end
    local function step(fn, expected, description, finished)
        action("station", m.home, "", fn, {initial=state, expected=expected, next_stage=expected.held and 1 or 0,
            description=description, finished=finished})
        runner.stop()
    end
    if state.held and (stopping or state.damage == 1 and state.lit) then
        step(function() return t.dropUp(1) end, {held=false,damage=state.damage,lit=state.lit},
            "Returned ignition tool", not stopping)
        return
    end
    local found, reason = t.inspect()
    if state.damage ~= 0 or found ~= false or reason ~= "No block to inspect" or peripheral.isPresent("front") then
        pause("Require a clear ignition cell and fresh tool"); return
    end
    if not state.held then
        checked_frame = nil
        step(function() return t.suckUp(1) end, {held=true,damage=0,lit=false}, "Loaded ignition tool")
    elseif checked_frame and checked_frame.id == m.id and checked_frame.revision == control.directive_revision and
        checked_frame.step == m.steps and now() >= checked_frame.time and now() - checked_frame.time <= 5000 then
        checked_frame = nil
        step(t.place, {held=true,damage=1,lit=true}, "Verified portal in front")
    else
        local scanner = peripheral.find("geo_scanner")
        if not scanner or not scanner.scanBlocks then pause("Geo Scanner required for ignition"); return end
        if m.steps >= 4 then pause("Ignition scan expired; cancel and review"); return end
        step(function()
            local blocks, reason = scanner.scanBlocks(8)
            if not blocks then return false, reason end
            if not frame(blocks,m.home) then return false, "Verify frame, aperture and cobblestone stops" end
            checked_frame = {id=m.id,revision=control.directive_revision,step=m.steps+1,time=now()}
            return true
        end, state, "Verified frame and backstops")
    end
end

-- Only the local chest and cargo are observable. A send never certifies delivery.
function factory.portal_state(t, peripheral, recipe)
    if not peripheral.hasType("bottom", "minecraft:chest") then return end
    local chest = peripheral.wrap("bottom")
    if not chest or chest.size() ~= 27 then return end
    local material = recipe == "portal_bootstrap" and "minecraft:cobblestone" or "minecraft:netherrack"
    local function probe(item)
        return item.name == material and item.count == 1 and not item.nbt
    end
    local home = false
    for _, item in pairs(chest.list()) do
        if home or not probe(item) then return end
        home = true
    end
    for i = 2, 16 do if t.getItemCount(i) > 0 then return end end
    local held = t.getItemDetail(1)
    if held and not probe(held) then return end
    return {home = home, held = not not held}
end

function factory.portal(t, peripheral, m, control, action, pause, phase, runner)
    local recipe = m.parameters.demolition.recipe
    local send = recipe == "portal_send" or recipe == "portal_bootstrap"
    local stopping = m.cancel_requested or control.command == "return"
    if m.cancel_requested and m.steps == 0 then
        for i = 1, 16 do if t.getItemCount(i) > 0 then pause("Check probe cargo"); return end end
        m.unloaded = true
        phase("cancelled", "arrived", "Probe stopped")
        runner.stop(); return
    end
    local state = factory.portal_state(t, peripheral, recipe)
    local stored = not send and m.steps == 2
    local expected = send and m.cursor == 0 or stored
    if not state or state.held ~= (m.stage == 1) or state.home ~= (not state.held and expected) then
        pause("Check probe cargo and single home chest"); return
    end
    if not state.held and (stopping or stored or m.cursor == 1) then
        m.unloaded = true
        phase(m.cancel_requested and "cancelled" or (m.cursor == 1 and "completed" or "paused"),
            "arrived", m.cursor == 0 and not stored and "Probe stopped" or
                (recipe == "portal_bootstrap" and "Released cobblestone; Nether exit unconfirmed" or
                 send and "Released probe; delivery unconfirmed" or "Collected one netherrack below"))
        runner.stop(); return
    end
    local store = state.held and (not send or stopping)
    if not store then
        local found, block = t.inspect()
        if not found or block.name ~= "minecraft:nether_portal" or peripheral.hasType("front", "inventory") then
            pause("Face a lit Nether portal"); return
        end
    end
    if not t.select(1) then pause("Cannot select probe slot"); return end
    local move = store and t.dropDown or state.held and t.drop or send and t.suckDown or t.suck
    action("station", m.home, "", function() return move(1) end,
        {initial = state, expected = {home = store, held = not state.held},
         next_stage = state.held and 0 or 1, finished = state.held and not stopping,
         description = store and "Stored probe" or state.held and "Released probe" or "Loaded probe"})
end
function factory.needs_equipment(d)
    if d and d.delivery then
        local v = d.delivery
        return v.item == "minecraft:ender_eye" or v.item == "minecraft:stick" or
            v.bench and (v.bench["minecraft:ender_eye"] ~= nil or v.bench["minecraft:stick"] ~= nil)
    end
    return d and (d.below or upgrades[d.recipe] ~= nil or d.recipe == "diamond_pickaxe" or
        d.recipe == "chunk_controller" or d.recipe == "crafting_table" or d.recipe == "dark_oak_workbench")
end
for name, item in pairs(upgrades) do
    factory.recipes[name] = {tool = item}
    tools[item] = true
end
function factory.gear(turtle, peripheral, slots, d)
    local side = d.gear.pool and "front" or "bottom"
    if peripheral.hasType and not peripheral.hasType(side, "minecraft:chest") then return nil, "Ordinary chest required " .. side end
    local chest = peripheral.wrap(side)
    if not chest or not chest.list or not chest.size or chest.size() ~= 27 then return nil, "Single chest required " .. side end
    local left, right = turtle.getEquippedLeft(), turtle.getEquippedRight()
    if left and left.nbt and left.name ~= controller or right and right.nbt and right.name ~= controller then
        return nil, "Protected tool equipped"
    end
    -- AP assigns a component ID on first equip. Pin it for every subsequent tool exchange.
    local fingerprint
    if upgrades[d.recipe] ~= controller then
        fingerprint = left and left.name == controller and left.nbt or right and right.name == controller and right.nbt or nil
    end
    local stock = {}
    for _, v in pairs(chest.list()) do
        if d.gear.pool and (not tools[v.name] or v.name == controller) then return nil, "Only plain tools in shared chest" end
        if v.nbt or v.name:match("^computercraft:turtle_") or v.name:match("^computercraft:computer_") then
            return nil, "Protected stock: " .. v.name
        end
        stock[v.name] = (stock[v.name] or 0) + v.count
    end
    return {left = left and left.name or "empty", right = right and right.name or "empty",
        controller = fingerprint, stock = stock, slots = slots}
end
function factory.side(a, b, target)
    if not tools[a] or not tools[b] then return end
    if target == controller then
        if a == controller and b ~= controller then return "left" end
        if b == controller and a ~= controller then return "right" end
        if b == "empty" then return "right" end
        if a == "empty" then return "left" end
    elseif a == controller and b ~= controller then return "right"
    elseif b == controller and a ~= controller then return "left" end
end
function factory.valid_gear(d, int)
    local target, pin = upgrades[d.recipe], d.gear
    if not target then return pin == nil end
    return d.count == 1 and type(pin) == "table" and not d.delivery and not d.below and
        (pin.pool == nil or pin.pool == true and target ~= controller and pin.slot == 0 and
            pin.left ~= "empty" and pin.right ~= "empty") and
        pin.left ~= target and pin.right ~= target and int(pin.slot, 0, 16) and
        int(pin.count, pin.slot == 0 and 1 or 0, 1728) and factory.side(pin.left, pin.right, target)
end
function factory.prepare(turtle, peripheral, slots, m, control, action, pause, phase, runner, equal)
    local target, pin = upgrades[m.parameters.demolition.recipe], m.parameters.demolition.gear
    if m.cancel_requested and m.steps == 0 and pin.slot == 0 then
        for _, item in ipairs(slots) do if item then pause("Check carried equipment before cancellation"); return end end
        m.unloaded = true
        phase("cancelled", "arrived", "No equipment changes made")
        runner.stop()
        return
    end
    local initial, problem = factory.gear(turtle, peripheral, slots, m.parameters.demolition)
    if not initial then pause(problem); return end
    if m.steps > 0 and not equal(initial, m.gear) then pause("Equipment or home stock changed; reconcile"); return end
    local side = factory.side(initial.left, initial.right, target)
    if not side then pause("Check controller and tool slots"); return end
    local done = initial.left == target or initial.right == target
    local returning = m.cancel_requested or control.command == "return"
    local held, free, first, occupied = nil, nil, nil, 0
    for i, stack in ipairs(slots) do
        if stack then
            occupied = occupied + 1
            if stack[3] ~= "" or stack[1]:match("^computercraft:") then pause("Protected cargo"); return end
            first = first or i
            if stack[1] == target and stack[2] == 1 then held = i end
        else free = free or i end
    end
    if m.steps == 0 and (pin.left ~= initial.left or pin.right ~= initial.right or
        pin.count ~= (initial.stock[target] or 0) or pin.slot ~= (held or 0) or occupied ~= (held and 1 or 0)) then
        pause("Equipment, cargo or supply changed before preparation"); return
    end
    local expected = copy(initial)
    local function perform(slot, desc, run, finished)
        if not turtle.select(slot) then pause("Cannot select tool slot"); return end
        action("station", copy(m.home), "", run, {initial = initial, expected = expected,
            description = desc, next_stage = 0, finished = finished})
    end
    if done or returning then
        if first then
            local item, count = slots[first][1], slots[first][2]
            expected.stock[item] = (initial.stock[item] or 0) + count
            expected.slots[first] = false
            local drop = pin.pool and turtle.drop or turtle.dropDown
            perform(first, "Return " .. item, function() return drop(count) end)
        elseif done and m.cursor ~= 1 then pause("Tool changed outside the approved swap")
        else
            m.unloaded = true
            if done or m.cancel_requested then m.gear = nil end
            phase(m.cancel_requested and "cancelled" or (done and "completed" or "paused"), "arrived",
                done and "Equipment verified" or "Tool returned")
            runner.stop()
        end
        return
    end
    if m.cursor ~= 0 then pause("Equipped tool changed"); return end
    if held then
        expected[side] = target
        expected.slots[held] = initial[side] ~= "empty" and {initial[side], 1, ""} or false
        perform(held, "Equip " .. target, side == "left" and turtle.equipLeft or turtle.equipRight, true)
        return
    end
    if not free or not initial.stock[target] then pause("Tool missing or beyond 16 stacks; return supplies"); return end
    local items = peripheral.wrap(pin.pool and "front" or "bottom").list()
    for i = 1, 27 do
        local stack = items[i]
        if stack then
            if stack.nbt or stack.name:match("^computercraft:") then pause("Protected home stack"); return end
            local count = stack.name == target and 1 or stack.count
            expected.slots[free] = {stack.name, count, ""}
            local left = (initial.stock[stack.name] or 0) - count
            expected.stock[stack.name] = left > 0 and left or nil
            local suck = pin.pool and turtle.suck or turtle.suckDown
            perform(free, "Stage " .. stack.name, function() return suck(count) end)
            return
        end
    end
    pause("Home inventory changed")
end
function factory.bay_method(cursor, target, bounds)
    if cursor == 0 and target.state == "minecraft:chest[facing=north,type=single,waterlogged=false]" and
        target.x == bounds.min.x and target.y == bounds.min.y and target.z == bounds.min.z then
        return {item = "minecraft:chest", heading = "south", floor = true, gap = true}
    end
    if cursor == 1 and target.state == "computercraft:turtle_normal[facing=north,waterlogged=false]" and
        target.x == bounds.min.x and target.y == bounds.min.y + 1 and target.z == bounds.min.z then
        return {item = "computercraft:turtle_normal", heading = "north", floor = true, home = true}
    end
end
function factory.check_gap(turtle, turn, pause, index)
    local heading = ({"north","east","south","west"})[index]
    if turn(heading) then return index end
    local found, block = turtle.inspect()
    if found and type(block) == "table" and block.name and block.name ~= "minecraft:chest" or
        found == false and block == "No block to inspect" then return index + 1 end
    pause("Leave a gap between single chests")
    return 1
end
local rice_items = {["minecraft:bucket"]=true, ["minecraft:water_bucket"]=true,
    ["actuallyadditions:rice"]=true, ["actuallyadditions:rice_dough"]=true,
    ["actuallyadditions:rice_slimeball"]=true, ["refinedstorage:processor_binding"]=true}
for item in pairs(rice_items) do factory.cargo[item] = true end
function factory.needs_rice(d)
    if not d then return false end
    if d.harvest == factory.water or d.recipe and d.recipe:match("^rice_") then return true end
    if not d.delivery then return false end
    if rice_items[d.delivery.item] then return true end
    for item in pairs(d.delivery.bench or {}) do if rice_items[item] then return true end end
    return false
end
function factory.bucket(turtle, slot, name)
    local item = turtle.getItemDetail(slot)
    if not item or item.name ~= name or item.nbt or item.count ~= 1 then return false end
    for i = 1, 16 do if i ~= slot and turtle.getItemCount(i) ~= 0 then return false end end
    return true
end
function factory.assemble(turtle, recipe, slots, stage, chest, perform, deposit, pause)
    local anchors, grid, needed = {}, {}, {}
    for _, part in ipairs(recipe.components) do
        local anchor = part.slots[1]
        anchors[anchor] = true
        for _, i in ipairs(part.slots) do grid[i] = part.item end
        local stack = slots[anchor]
        if stack and (stack[1] ~= part.item or stack[3] ~= "" or stack[2] > #part.slots) then
            pause("Unexpected workbench component"); return
        end
        if not stack or stack[2] < #part.slots then
            needed[part.item] = {slot = anchor, count = #part.slots - (stack and stack[2] or 0)}
        end
    end
    if stage == 0 and next(needed) then
        local items, first = chest.list(), nil
        for i = 1, chest.size() do if items[i] then first = items[i]; break end end
        if not first or first.nbt or first.count > 64 then pause("Missing or protected component stack"); return end
        local need = needed[first.name]
        local slot, amount = need and need.slot or 16, math.min(first.count, need and need.count or 64)
        if not need then
            while slot > 0 and (slots[slot] or anchors[slot]) do slot = slot - 1 end
            if slot == 0 then pause("Components beyond staging capacity; return supplies"); return end
        end
        local expected = copy(slots)
        expected[slot] = {first.name, amount + (slots[slot] and slots[slot][2] or 0), ""}
        perform(slot, "Retrieved " .. first.name, 0, expected, function() return turtle.suck(amount) end)
        return
    end
    for i, stack in ipairs(slots) do
        if stack and not anchors[i] then
            if stage == 0 then deposit(i, false); return end
            if stack[1] ~= grid[i] or stack[2] ~= 1 or stack[3] ~= "" then
                pause("Unexpected mixed recipe grid"); return
            end
        end
    end
    for _, part in ipairs(recipe.components) do
        local anchor, empty, missing = part.slots[1], nil, 0
        for _, i in ipairs(part.slots) do
            if not slots[i] then empty, missing = i, missing + 1 end
        end
        if not slots[anchor] or slots[anchor][2] ~= missing + 1 then
            pause("Component count mismatch"); return
        end
        if empty then
            local expected = copy(slots)
            expected[anchor][2], expected[empty] = missing, {part.item, 1, ""}
            perform(anchor, "Arranging " .. part.item, 1, expected, function() return turtle.transferTo(empty, 1) end)
            return
        end
    end
    local expected = {}
    for i = 1, 16 do expected[i] = false end
    expected[1] = {recipe[1].output, recipe[1].count, ""}
    if recipe == factory.recipes.fit_controller then expected[1][3] = false end
    local remainder = recipe.remainder
    if remainder then expected[remainder.slot] = {remainder.item, 1, remainder.damage or ""} end
    perform(1, "Crafted " .. recipe[1].output, 2, expected, function()
        local ok, reason = turtle.craft(1)
        -- Only a successful craft of the exact plain grid can establish a new component fingerprint.
        if ok and recipe == factory.recipes.fit_controller then
            local result = turtle.getItemDetail(1)
            local tag = result and result.nbt
            if type(tag) ~= "string" or #tag ~= 32 or not tag:match("^%x+$") then
                return false, "Missing turtle upgrade fingerprint"
            end
            expected[1][3] = tag
        end
        return ok, reason
    end)
end
local function factory_recipe(name, output, count, pattern, keys)
    local parts = {}
    for i = 1, #pattern do
        local code = pattern:sub(i, i)
        if code ~= " " then
            local item = assert(keys[code])
            local part = parts[item]
            if not part then
                part = {item = item, slots = {}}
                parts[item] = part
                parts[#parts + 1] = part
            end
            part.slots[#part.slots + 1] = i + math.floor((i - 1) / 3)
        end
    end
    factory.recipes[name] = {components = parts, {output = output, count = count}}
end
do
    local mc, cc, rs = "minecraft:", "computercraft:", "refinedstorage:"
    for _, item in ipairs({"redstone","iron_ingot","copper_ingot","gold_ingot","diamond","quartz",
        "slime_ball","string","glowstone_dust","raw_gold","stick","ender_eye"}) do factory.cargo[mc .. item] = true end
    factory.firing = {input = {[mc.."raw_gold"]=true, [mc.."quartz"]=true}, output = {[mc.."gold_ingot"]=true, [rs.."silicon"]=true}}
    for _, tier in ipairs({"basic","improved","advanced"}) do
        factory.firing.input[rs.."raw_"..tier.."_processor"] = true
        factory.firing.output[rs..tier.."_processor"] = true
    end
    for _, items in pairs(factory.firing) do for item in pairs(items) do factory.cargo[item] = true end end
    for _, item in ipairs({"wired_modem","wired_modem_full","cable"}) do factory.cargo[cc .. item] = true end
    local k = {S=mc.."stone", R=mc.."redstone", G=mc.."glass", P=mc.."glass_pane", C=cc.."computer_normal",
        I=mc.."iron_ingot", H=mc.."chest", B=mc.."redstone_block", F=mc.."furnace", U=mc.."copper_ingot",
        Q=mc.."quartz", T=mc.."string", L=mc.."slime_ball", D=mc.."diamond", A=mc.."gold_ingot",
        W=mc.."glowstone_dust", J=mc.."iron_bars", E=rs.."quartz_enriched_iron", O=rs.."quartz_enriched_copper",
        s=rs.."silicon", b=rs.."processor_binding", m=rs.."machine_casing", p=rs.."1k_storage_part",
        a=rs.."advanced_processor", i=rs.."improved_processor", t=rs.."basic_processor", c=rs.."cable",
        x=rs.."construction_core", y=rs.."destruction_core", r=rs.."importer", e=rs.."exporter",
        h=rs.."external_storage", f=rs.."interface", v="advancedperipherals:peripheral_casing", M=cc.."wired_modem"}
    local function grid(id, output, pattern, count) factory_recipe(id, output, count or 1, pattern, k) end
    grid("full_modem", cc.."wired_modem_full", "M")
    grid("computer_normal", cc.."computer_normal", "SSS" .. "SRS" .. "SPS")
    grid("turtle_normal", cc.."turtle_normal", "III" .. "ICI" .. "IHI")
    k.X, k.Y = controller, child
    grid("fit_controller", child, "XY")
    k.Y, k.K, k.V = mc.."ender_eye", mc.."stick", mc.."spruce_planks"
    grid("chunk_controller", controller, "IRIRYRIRI")
    grid("diamond_pickaxe", mc.."diamond_pickaxe", "DDD K  K ")
    k.j = mc.."flint"
    grid("firesteel", steel, "Ij")
    k.N = mc.."cobblestone"
    grid("farm_hoe", mc.."stone_hoe", "NN  K  K ")
    grid("crafting_table", mc.."crafting_table", "VV VV")
    k.Z = mc.."dark_oak_planks"
    grid("dark_oak_workbench", mc.."crafting_table", "ZZ ZZ")
    grid("pane_set", mc.."glass_pane", "GGGGGG", 16)
    k.N = mc.."iron_nugget"
    grid("pack_iron", mc.."iron_ingot", "NNNNNNNNN")
    grid("redstone_block", mc.."redstone_block", "RRRRRRRRR")
    grid("iron_bars", mc.."iron_bars", "IIIIII", 16)
    grid("power_generator", "generatorgalore:copper_generator", "UUU" .. "UFU" .. "UBU")
    grid("quartz_iron", rs.."quartz_enriched_iron", "II IQ", 4)
    grid("quartz_copper", rs.."quartz_enriched_copper", "UU UQ", 4)
    grid("processor_binding", rs.."processor_binding", "TLT", 8)
    k.u, k.d, k.l, k.w = "actuallyadditions:rice", "actuallyadditions:rice_dough",
        "actuallyadditions:rice_slimeball", mc.."water_bucket"
    grid("rice_dough", k.d, "uuu", 2)
    grid("rice_slime", k.l, " d " .. "dwd" .. " d ")
    factory.recipes.rice_slime.remainder = {slot = 6, item = mc.."bucket"}
    grid("rice_binding", rs.."processor_binding", "TlT", 8)
    k.j = mc.."slime_block"
    grid("rice_block", k.j, "lllllllll")
    grid("rice_unpack", k.L, "j", 9)
    grid("raw_basic_processor", rs.."raw_basic_processor", "bIsR")
    grid("raw_improved_processor", rs.."raw_improved_processor", "bAsR")
    grid("raw_advanced_processor", rs.."raw_advanced_processor", "bDsR")
    grid("machine_casing", rs.."machine_casing", "EEEESEEEE")
    grid("rs_controller", rs.."controller", "EaE" .. "sms" .. "EsE")
    grid("rs_1k_part", rs.."1k_storage_part", "sEs" .. "GRG" .. "sGs")
    grid("rs_1k_block", rs.."1k_storage_block", "EpE" .. "EmE" .. "ERE")
    grid("rs_cable", rs.."cable", "OOO" .. "GRG" .. "OOO", 12)
    grid("construction_core", rs.."construction_core", "tW")
    grid("destruction_core", rs.."destruction_core", "tQ")
    grid("rs_importer", rs.."importer", "cyi")
    grid("rs_exporter", rs.."exporter", "cxi")
    grid("rs_interface", rs.."interface", "ErE" .. "RmR" .. "EeE")
    grid("external_storage", rs.."external_storage", "xEy" .. "HcH" .. "EiE")
    grid("peripheral_casing", k.v, "IJI" .. "JBJ" .. "IJI")
    grid("rs_bridge", "advancedperipherals:rs_bridge", "aha" .. "evr" .. "afa")
    local ma = "mysticalagriculture:"
    local farm = {E=ma.."inferium_essence", W=mc.."wheat_seeds", P=ma.."prosperity_shard", D=k.D,
        G=ma.."prosperity_gemstone", I=ma.."inferium_gemstone", S=k.S, R=mc.."blaze_rod",
        B=mc.."blaze_powder", A=mc.."ender_pearl", M=ma.."enderman_essence", F=ma.."blaze_essence",
        Q=ma.."nether_quartz_essence", L=ma.."glowstone_essence"}
    local cargo = {}
    for code, item in pairs(farm) do
        if code ~= "D" and code ~= "S" then cargo[item] = true end
    end
    cargo[ma.."inferium_seeds"], cargo[ma.."inferium_growth_accelerator"] = true, true
    for item in pairs(cargo) do factory.cargo[item] = true end
    local function agriculture(name, item, pattern, count)
        factory_recipe("farm_"..name, item, count or 1, pattern, farm)
    end
    agriculture("seed", ma.."inferium_seeds", "EEEEWEEEE")
    agriculture("gem", farm.G, " P PDP P ")
    agriculture("infuse", farm.I, "GEE")
    agriculture("growth", ma.."inferium_growth_accelerator", "ESESISESE", 3)
    farm.H, farm.T = mc.."stone_hoe", mc.."dirt"
    agriculture("bed", ma.."inferium_farmland", "TEH")
    factory.recipes.farm_bed.remainder = {slot = 3, item = farm.H, damage = 1}
    agriculture("powder", farm.B, "R", 2)
    agriculture("eye", mc.."ender_eye", "AB")
    agriculture("eyes", mc.."ender_eye", "MMMMFMMMM", 3)
    agriculture("quartz", k.Q, "QQQQ QQQQ", 12)
    agriculture("glowstone", k.W, "LLLL LLLL", 12)
    function factory.agriculture(d)
        if not d then return false end
        if d.recipe and d.recipe:match("^farm_") or d.harvest == mc.."short_grass" then return true end
        local v = d.delivery
        if not v then return false end
        for item in pairs(v.bench or {}) do if cargo[item] then return true end end
        return cargo[v.item]
    end
end
local function endpoint(name, kind)
    return type(name) == "string" and #name <= #kind + 10 and name:match("^" .. kind .. "%d+$")
end
local function bridge(name) return name == "top" or endpoint(name, "rs_bridge_") end
local function side(name) return name == "front" or name == "back" end
function factory.valid_wire(v, count, int)
    if type(v) == "table" and v.moves then return factory.valid(v.moves, count, int, v.direct, v.central) end
    if type(v) == "table" and (v.direct ~= nil or v.central ~= nil) then return false end
    if count ~= 1 then return false end
    local function chest(name)
        return type(name) == "string" and #name <= 26 and name:match("^minecraft:chest_%d+$")
    end
    return type(v) == "table" and chest(v.from) and chest(v.to) and v.from ~= v.to and
        int(v.sourceSlot, 1, 27) and int(v.destinationSlot, 1, 27) and int(v.initial, 1, 64) and
        int(v.quantity, 1, v.initial) and type(v.item) == "string" and #v.item <= 128 and
        v.item:match("^[a-z0-9_.%-]+:[a-z0-9_./%-]+$")
end
function factory.wire_matches(peripheral, v, cursor, moved)
    local modem = factory.network(peripheral, v)
    if v.moves then return factory.matches(modem, v.moves[cursor + 1], moved) end
    if not modem or not modem.callRemote or not modem.isPresentRemote or
        not modem.isPresentRemote(v.from) or not modem.isPresentRemote(v.to) then return false end
    local function matches(name, slot, count)
        if modem.callRemote(name, "size") ~= 27 then return false end
        local item = modem.callRemote(name, "list")[slot]
        if count == 0 then return not item end
        return item and not item.nbt and item.name == v.item and item.count == count
    end
    return matches(v.from, v.sourceSlot, v.initial - moved) and matches(v.to, v.destinationSlot, moved)
end
function factory.network(peripheral, wire)
    if not wire.direct then return peripheral.wrap("top") end
    return {
        isPresentRemote = function(name)
            if name == "top" then return wire.central and peripheral.hasType(name, "rs_bridge") end
            return side(name) and peripheral.hasType(name, "minecraft:chest") and peripheral.hasType(name, "inventory")
        end,
        callRemote = function(name, method, ...) return peripheral.call(name, method, ...) end
    }
end
function factory.valid(moves, count, int, direct, central)
    if type(moves) ~= "table" or #moves ~= count or not int(count, 1, 8) then return false end
    if central ~= nil and (not uuid(central) or count > 2 or direct ~= true) then return false end
    for i, v in ipairs(moves) do
        if type(v) ~= "table" or v.from == v.to or not int(v.quantity, 1, 64) or
            not int(v.initial, v.quantity, bridge(v.from) and 2147483647 or 1728) or
            not int(v.before, 0, (bridge(v.to) and 2147483647 or 1728) - v.quantity) or
            not (central and (i == 1 and v.from == "front" and v.to == "top" or
                count == 1 and v.from == "top" and v.to == "front" or
                i == 2 and v.from == "top" and v.to == "front" and v.quantity == 1 and moves[1].quantity == 1 and
                v.item == moves[1].item and v.initial == moves[1].before + 1 and v.before == moves[1].initial - 1) or
                not central and direct == true and side(v.from) and side(v.to) or direct == nil and
                (endpoint(v.from, "minecraft:chest_") and (endpoint(v.to, "rs_bridge_") or endpoint(v.to, "minecraft:chest_")) or
                endpoint(v.from, "rs_bridge_") and endpoint(v.to, "minecraft:chest_"))) or
            type(v.item) ~= "string" or #v.item > 90 or not v.item:match("^minecraft:[a-z0-9_]+$") then return false end
    end
    return true
end
local function powered(modem)
    if not modem.isPresentRemote("top") or not modem.callRemote("top", "isOnline") then return end
    local energy = modem.callRemote("top", "getStoredEnergy")
    local buffer = modem.callRemote("top", "getEnergyCapacity")
    local capacity = modem.callRemote("top", "getMaxItemStorage")
    local used = modem.callRemote("top", "getUsedItemStorage")
    if type(energy) == "number" and energy > 0 and type(buffer) == "number" and buffer >= energy and
        type(capacity) == "number" and capacity > 0 and capacity <= 9007199254740991 and capacity % 1 == 0 and
        type(used) == "number" and used >= 0 and used <= capacity and used % 1 == 0 then
        return {energy = energy, buffer = buffer, capacity = capacity, used = used, balances = {}}
    end
end
local function balance(modem, name, item)
    if not modem or not modem.isPresentRemote or not modem.isPresentRemote(name) then return nil end
    if bridge(name) then
        if not modem.callRemote(name, "isOnline") then return nil end
        local stack, err = modem.callRemote(name, "getItem", {name = item})
        if not stack and err == "NOT_FOUND" then return 0 end
        if stack and stack.name == item and not stack.nbt and
            (stack.components == nil or type(stack.components) == "table" and not next(stack.components)) then return stack.count end
        return nil
    end
    if modem.callRemote(name, "size") ~= 27 then return nil end
    local sum, source, empty = 0
    local stacks = modem.callRemote(name, "list")
    for slot = 1, 27 do
        local stack = stacks[slot]
        if not stack then empty = empty or slot
        elseif stack.name == item then
            if stack.nbt then return nil end
            sum = sum + stack.count
            if not source or stack.count > stacks[source].count then source = slot end
        end
    end
    return sum, source, empty, source and stacks[source].count
end
function factory.matches(modem, v, moved)
    return v and (v.to ~= "top" and v.from ~= "top" or powered(modem) ~= nil) and
        balance(modem, v.from, v.item) == v.initial - moved and
        balance(modem, v.to, v.item) == v.before + moved
end
function factory.move(modem, v)
    local initial, slot, _, available = balance(modem, v.from, v.item)
    local before, _, empty = balance(modem, v.to, v.item)
    if initial ~= v.initial or before ~= v.before or not bridge(v.to) and not empty then return false end
    if v.to == "top" or v.from == "top" then
        local status = powered(modem)
        if not status or v.to == "top" and status.capacity - status.used < v.quantity then return false end
    end
    local filter = {name = v.item, count = v.quantity}
    local moved
    if bridge(v.from) then moved = modem.callRemote(v.from, "exportItem", v.to, filter)
    elseif bridge(v.to) then moved = modem.callRemote(v.to, "importItem", v.from, filter)
    elseif available and available >= v.quantity then
        moved = modem.callRemote(v.from, "pushItems", v.to, slot, v.quantity, empty)
    end
    return moved == v.quantity
end

function M.new(deps)
    local turtle, peripheral = deps.turtle, deps.peripheral
    local filename = "relay-navigation.json"
    local s = deps.read(filename)
    local function invalid() error("Invalid relay-navigation.json; inspect durable navigation state", 0) end
    if s == nil then s = {version = 1, history = {}} end
    if type(s) ~= "table" or s.version ~= 1 or type(s.history) ~= "table" then invalid() end
    if s.location ~= nil and (not location(s.location) or not
        ({manual = true, tracked = true, gps = true, uncertain = true})[s.location.confidence]) then invalid() end
    for id, state in pairs(s.history) do
        if not uuid(id) or not terminal[state] then invalid() end
    end
    local m = s.mission
    if m ~= nil then
        if type(m) ~= "table" or not uuid(m.id) or not parameters(m.kind, m.parameters) or
            not (active[m.state] or terminal[m.state]) or not integer(m.steps, 0, 2048) or
            type(m.detail) ~= "string" or #m.detail > 256 then invalid() end
        if m.kind == "mine" and (m.home or active[m.state]) then
            if not location(m.home) or not integer(m.distance, 0, m.parameters.length) or
                not integer(m.outbound, m.distance, m.parameters.length) or
                not integer(m.actions, 0, 256) or
                m.actions ~= m.steps or m.steps < 2 * m.outbound - m.distance or
                not ({preparing = true, outbound = true, returning = true, unloading = true})[m.phase] or
                (m.cancel ~= nil and type(m.cancel) ~= "boolean") then invalid() end
            if not s.location then invalid() end
            -- The straight route is stored as distance from home; heading never changes.
            local expected = copy(m.home)
            local vector = headings[expected.heading]
            expected.position.x = expected.position.x + vector[1] * m.distance
            expected.position.z = expected.position.z + vector[2] * m.distance
            if ((not s.managed and not s.survey) or active[m.state]) and s.location.confidence ~= "uncertain" and
                not same(expected, s.location) then invalid() end
        elseif m.kind == "mine" and m.state ~= "blocked" and m.state ~= "failed" then
            invalid()
        elseif m.kind == "calibrate" and (active[m.state] or not s.location or
            (not s.managed and not s.survey and not same(m.parameters, s.location))) then
            invalid()
        end
    end
    local function save() deps.save(filename, s) end
    local managed = managed_mining(s, deps, save)
    if s.survey and not deps.survey_factory then
        error("Retained survey requires the verified survey runtime; refusing startup", 0)
    end
    local survey = deps.survey_factory and deps.survey_factory.new(s, deps, save, inventory_snapshot, next_stack, factory)
    local function stop(detail)
        if s.mission then
            s.mission.state, s.mission.detail = "blocked", string.sub(detail, 1, 256)
        end
        save()
    end
    if s.intent ~= nil then
        local managed_intent = type(s.intent) == "table" and managed.intent_valid(s.intent)
        local survey_intent = survey and survey.intent_valid(s.intent)
        if not managed_intent and not survey_intent and (type(s.intent) ~= "table" or not m or not uuid(s.intent.id) or
            not ({forward = true, back = true, dig = true, dropDown = true})[s.intent.action]) then invalid() end
        if s.location then s.location.confidence = "uncertain" end
        if survey_intent then survey.pause("Interrupted survey action; verify outcome before recovery", true)
        elseif managed_intent then managed.pause("Interrupted action; verify position/inventory before recovery", true)
        else stop("Interrupted action; position/inventory uncertain. Operator calibration required") end
    end
    local self = {}
    function self.central_snapshot(stock, query)
        local modem = factory.network(deps.peripheral, {direct = true, central = true})
        local status = powered(modem)
        if not status then return end
        local checked = 0
        local function measure(item)
            if type(item) == "string" and item:match("^minecraft:[a-z0-9_]+$") and #item <= 90 then
                local amount = balance(modem, "top", item)
                if type(amount) == "number" and amount >= 0 and amount <= 2147483647 and amount % 1 == 0 then
                    status.balances[item] = amount
                end
                checked = checked + 1
            end
        end
        measure(query)
        for item in pairs(stock.items) do
            if item ~= query then measure(item) end
            if checked == 4 then break end
        end
        return status
    end
    local recovery_confidence
    function self.invalidate(reason)
        recovery_confidence = nil
        if s.location then
            local changed = s.location.confidence ~= "uncertain" or s.safety_reason ~= reason
            s.location.confidence, s.safety_reason = "uncertain", reason
            managed.pause(reason, true)
            if survey then survey.pause(reason, true) end
            if s.mission and active[s.mission.state] then stop(reason)
            elseif changed then save() end
        end
    end
    local recovery = deps.update_recovery
    local survey_recovering = type(recovery) == "table" and recovery.module == "survey" and survey and
        s.survey and recovery.id == s.survey.id and recovery.revision == s.survey.revision and
        location(recovery.location) and same(recovery.location, s.location) and survey.update_ready()
    local recovering = survey_recovering or (type(recovery) == "table" and s.managed and s.managed.state == "paused" and
        not (s.mission and active[s.mission.state]) and
        recovery.id == s.managed.id and recovery.revision == s.managed.revision and
        location(recovery.location) and same(recovery.location, s.location) and managed.update_ready())
    if recovering then
        recovery_confidence = s.location.confidence
        s.location.confidence = "uncertain"
    elseif not s.intent then self.invalidate("Startup/reconnect: verify coordinates and recalibrate facing") end
    function self.report()
        return copy(s.location)
    end
    function self.progress()
        local task = s.mission
        if task then return {id = task.id, state = task.state, steps = task.steps, detail = task.detail} end
    end
    self.mining_progress = managed.progress
    self.mining_status = managed.status
    function self.apply_mining(remote, server_time)
        if survey and survey.unfinished() and type(remote) == "table" and remote ~= deps.null and
            not mining_terminal[remote.state] then
            error("Managed survey unfinished; refusing conflicting mining", 0)
        end
        return managed.apply(remote, server_time)
    end
    self.acknowledge_mining = managed.acknowledge
    self.reject_mining_checkpoint = managed.reject_checkpoint
    self.mining_unfinished = managed.unfinished
    self.mining_can_continue = managed.can_continue
    self.mining_terminal_acknowledged = managed.terminal_acknowledged
    if survey then
        self.survey_progress, self.survey_status = survey.progress, survey.status
        self.apply_survey, self.survey_unfinished = survey.apply, survey.unfinished
        self.survey_can_continue = survey.can_continue
        self.survey_upload_request, self.survey_upload_ack = survey.upload_request, survey.upload_ack
        self.survey_pause = survey.pause
        self.acknowledge_survey, self.survey_terminal_acknowledged = survey.acknowledge, survey.terminal_acknowledged
    end
    function self.update_ready(remote)
        if s.intent or (s.mission and active[s.mission.state]) then return false end
        if survey and survey.unfinished() then
            return not managed.unfinished() and survey.update_ready(remote)
        end
        return managed.update_ready(remote)
    end
    function self.update_checkpoint(remote)
        if self.update_ready(remote) then
            if survey and survey.unfinished() then return survey.update_checkpoint(remote) end
            return managed.update_checkpoint(remote)
        end
    end
    function self.observe_gps(x, y, z)
        if recovery_confidence then
            local confidence = recovery_confidence
            recovery_confidence = nil
            local p = s.location.position
            if x == p.x and y == p.y and z == p.z then
                s.location.confidence = confidence
                return
            end
            self.invalidate("Updated runtime cannot verify saved home with GPS; recalibration required")
            return
        end
        if x ~= nil and trusted(s.location) then
            local p = s.location.position
            if x ~= p.x or y ~= p.y or z ~= p.z then
                self.invalidate("GPS mismatch; operator must verify position, world and heading then calibrate")
            end
        end
    end
    local function chest()
        if not peripheral then return false end
        if peripheral.hasType and peripheral.hasType("bottom", "inventory") then return true end
        local value = peripheral.wrap and peripheral.wrap("bottom")
        return type(value) == "table" and type(value.list) == "function" and
            type(value.size) == "function" and
            (type(value.pushItems) == "function" or type(value.pullItems) == "function")
    end
    local function inventory()
        local occupied, first = 0, nil
        for slot = 1, 16 do
            if turtle.getItemCount(slot) > 0 then
                occupied = occupied + 1
                first = first or slot
            end
        end
        return occupied, first
    end
    local function equipment()
        if type(turtle.getEquippedLeft) ~= "function" or type(turtle.getEquippedRight) ~= "function" then
            return {left = "unknown", right = "unknown"}
        end
        local left, right = turtle.getEquippedLeft(), turtle.getEquippedRight()
        return {left = left and left.name or "empty", right = right and right.name or "empty"}
    end
    function self.preflight(length)
        local reasons, equipped = {}, equipment()
        if not trusted(s.location) or s.intent then
            reasons[#reasons + 1] = s.safety_reason or "Verified coordinates and facing calibration required"
        end
        if equipped.left ~= "minecraft:diamond_pickaxe" and equipped.right ~= "minecraft:diamond_pickaxe" then
            local detail = "Equipped diamond pickaxe required; upgrades: " .. equipped.left .. ", " .. equipped.right
            for slot = 1, 16 do
                local item = turtle.getItemDetail(slot)
                if item and item.name == "minecraft:diamond_pickaxe" then
                    detail = "Diamond pickaxe in inventory slot " .. slot .. "; equip it before mining (no automatic swapping)"
                    break
                end
            end
            reasons[#reasons + 1] = detail
        end
        if equipped.left ~= "advancedperipherals:chunk_controller" and
            equipped.right ~= "advancedperipherals:chunk_controller" then
            reasons[#reasons + 1] = "Equipped chunk controller required"
        end
        if not chest() then reasons[#reasons + 1] = "Inventory peripheral required directly below home" end
        local fuel = turtle.getFuelLevel()
        if fuel ~= "unlimited" and (not finite(fuel) or fuel < 2 * (length or 1)) then
            reasons[#reasons + 1] = "Insufficient fuel for outbound and return"
        end
        return {mine = {ready = #reasons == 0, detail = string.sub(table.concat(reasons, "; "), 1, 512)},
            equipment = equipped}
    end
    local function action(name, on_success)
        local task = s.mission
        if task.actions >= 256 then stop("Total action budget exhausted; operator assistance required"); return end
        s.intent = {id = task.id, action = name}
        save() -- Failure here must escape, before touching the world.
        local ok, success, reason = pcall(turtle[name])
        if not ok then
            s.location.confidence = "uncertain"
            stop("Action raised an error; outcome uncertain; calibration required")
            error("Navigation action outcome uncertain: " .. tostring(success), 0)
        end
        task.actions = task.actions + 1
        task.steps = task.steps + 1
        if success then on_success()
        else task.state, task.detail = "blocked", string.sub(name .. " failed: " .. tostring(reason), 1, 256) end
        s.intent = nil
        save() -- A crash before this commit leaves the durable intent, never a replay.
    end
    local function returning(reason, cancel)
        local task = s.mission
        task.state, task.phase, task.detail = "returning", "returning", reason
        task.cancel = cancel or task.cancel
        save()
    end
    local function advance()
        local task = s.mission
        if not active[task.state] then return end
        if not trusted(s.location) or s.intent then stop("Location uncertain; calibration required"); return end
        local equipped = equipment()
        if equipped.left ~= "advancedperipherals:chunk_controller" and
            equipped.right ~= "advancedperipherals:chunk_controller" then
            stop("Required chunk controller is no longer equipped"); return
        end
        if task.phase == "preparing" then
            if not same(s.location, task.home) or not chest() then stop("Home inventory below missing; items retained"); return end
            local _, slot = inventory()
            if slot then
                turtle.select(slot)
                local before = turtle.getItemCount(slot)
                action("dropDown", function()
                    if turtle.getItemCount(slot) >= before then stop("Home inventory full; items retained") end
                end)
                return
            end
            task.phase = "outbound"
            save()
        end
        if task.phase == "outbound" then
            local equipped = equipment()
            if equipped.left ~= "minecraft:diamond_pickaxe" and equipped.right ~= "minecraft:diamond_pickaxe" then
                stop("Required diamond pickaxe is no longer equipped"); return
            end
            if inventory() == 16 then returning("Inventory capacity reached; returning early")
            elseif task.actions >= 128 then returning("Dig/action budget reached; returning early")
            elseif task.distance == task.parameters.length then returning("Requested tunnel length reached")
            else
                local found, block = turtle.inspect()
                local solid, reason = solid_destination(turtle, "", found, block)
                if solid == nil then stop(reason); return end
                if solid then
                    if type(block) ~= "table" or not safe[block.name] then
                        stop("Unsafe/unknown block: " .. tostring(type(block) == "table" and block.name or block))
                        return
                    end
                    action("dig", function() end)
                else
                    -- Refuse inspection errors rather than interpreting them as air.
                    if not found and block ~= "No block to inspect" then stop("Cannot verify block ahead"); return end
                    local next_location = copy(s.location)
                    local v = headings[next_location.heading]
                    next_location.position.x = next_location.position.x + v[1]
                    next_location.position.z = next_location.position.z + v[2]
                    if not location(next_location) then stop("Coordinate boundary reached"); return end
                    action("forward", function()
                        s.location = next_location
                        s.location.confidence = "tracked"
                        task.distance = task.distance + 1
                        task.outbound = task.outbound + 1
                        task.detail = "Mining tunnel " .. task.outbound .. "/" .. task.parameters.length
                    end)
                end
                return
            end
        end
        if task.phase == "returning" then
            if task.distance > 0 then
                action("back", function()
                    local v = headings[s.location.heading]
                    s.location.position.x = s.location.position.x - v[1]
                    s.location.position.z = s.location.position.z - v[2]
                    s.location.confidence = "tracked"
                    task.distance = task.distance - 1
                end)
                return
            end
            task.phase = "unloading"
            save()
        end
        if not same(s.location, task.home) then stop("Not at verified home; refusing unload"); return end
        if not chest() then stop("Home inventory below missing; items retained"); return end
        local _, slot = inventory()
        if slot then
            turtle.select(slot)
            if not chest() then stop("Home inventory below missing; items retained"); return end
            local before = turtle.getItemCount(slot)
            action("dropDown", function()
                if turtle.getItemCount(slot) >= before then
                    task.state, task.detail = "blocked", "Home inventory full; items retained"
                end
            end)
            if task.state == "blocked" then
                task.detail = "Home inventory full or unload failed; items retained"
                save()
            end
            return
        end
        task.state = task.cancel and "cancelled" or "completed"
        task.detail = string.sub(task.detail .. "; home, unloaded; tunnel " ..
            task.outbound .. "/" .. task.parameters.length, 1, 256)
        save()
    end
    function self.apply(remote, server_time, status)
        if remote == nil or remote == deps.null then return end
        if type(remote) ~= "table" or not uuid(remote.id) or not parameters(remote.kind, remote.parameters) or
            not remote_states[remote.state] or not integer(remote.steps, 0, 2048) or
            type(remote.detail) ~= "string" or #remote.detail > 256 or
            not finite(remote.expires_at_ms) or not finite(server_time) then
            error("Invalid automation response; refusing it", 0)
        end
        local task = s.mission
        if not task or task.id ~= remote.id then
            if s.history[remote.id] then return end
            if remote.state ~= "queued" or remote.expires_at_ms <= server_time then return end
            if task and active[task.state] then
                stop("Relay replaced active automation; refusing movement"); return
            end
            if task then
                if not terminal[task.state] then task.state = "blocked" end
                s.history[task.id] = task.state
            end
            task = {id = remote.id, kind = remote.kind, parameters = copy(remote.parameters),
                state = "running", steps = 0, detail = ""}
            s.mission = task
            if task.kind == "calibrate" then
                if survey then
                    local ok, reason = survey.recalibrate(task.parameters)
                    if not ok then stop(reason); return end
                end
                local ok, reason = managed.recalibrate(task.parameters)
                if not ok then stop(reason); return end
                s.location = copy(task.parameters)
                s.location.confidence = "manual"
                s.safety_reason = nil
                s.intent = nil
                task.state, task.detail = "completed", "Manual calibration saved"
                save()
                return
            end
            if managed.unfinished() then stop("Managed mining mission unfinished; use its Return or Resume controls"); return end
            if survey and survey.unfinished() then stop("Managed survey unfinished; use its Return or Resume controls"); return end
            if not trusted(s.location) or s.intent then stop("Manual calibration required"); return end
            task.home, task.distance, task.outbound, task.actions = copy(s.location), 0, 0, 0
            task.phase = inventory() > 0 and "preparing" or "outbound"
            task.detail = "Mining tunnel 0/" .. task.parameters.length
            local checks = self.preflight(task.parameters.length)
            if not checks.mine.ready then stop(checks.mine.detail); return end
            save()
        else
            -- Never replace durable local progress with a stale running response.
            if not active[task.state] then return end
            if task.kind ~= remote.kind or task.parameters.length ~= remote.parameters.length or
                remote.steps > task.steps then stop("Automation progress disagrees with relay"); return end
        end
        if remote.state == "cancelling" then returning("Cancellation requested", true)
        elseif remote.state ~= "queued" and remote.state ~= "running" and remote.state ~= "returning" then
            stop("Relay no longer authorizes active automation"); return
        end
        advance()
    end
    return self
end
return M
