# 2026Minecraft

Reviewed CC:Tweaked programs for Minecraft turtles and operator computers.
This repository starts with fresh history and contains only programs intended
for public distribution. It does not contain a PC dashboard or legacy projects.

### Opt-in managed geo mining

Geo mining requires an updated coordinator and runtime advertising
`mining_geo_protocol:1`, search protocol1 and execution protocol1. Start with
the pickaxe/chunk controller equipped and exactly one geo scanner in a dedicated
inventory swap slot, excluded from reserved supplies. The controller is never
swapped. Scanner phases are stationary, journalled and cooldown-aware; travel
uses the restored pickaxe. Tracked XYZ/facing works without GPS.

Requests use `search_mode:"geo"` and `geo:{radius:1..8,swap_slot:1..16}` with
catalogue resources. Approve the rectangle and selected Y +/-radius within world
bounds. Each systematic waypoint scans, prioritises up to eight mapped ore
candidates and returns from bounded access detours before completion.
Geo cannot combine with roof/floor-only surveys and does not reuse old visited
coverage or guarantee all ores in every scan cube are extracted.

Optional explicit `discard_items` requires `mining_discard_protocol:1` or `2`.
Protocol2 adds tuff; deploy a compatible backend before installing this runtime.
Existing missions retain their original approved disposal list.
Only approved plain stacks of minecraft cobblestone, cobbled_deepslate, stone,
deepslate, dirt, gravel, granite, diorite, andesite and tuff can be dropped during
outward Work. Requested items, tools, swap/reserved slots and NBT-bearing items
are protected. Measured `discarded` telemetry is separate from delivered quotas.
No disposal occurs during Return/cancel. Drops create entities and may be
picked up again or cause lag; disposal does not imply destruction.

Interrupted tool swaps and uncertain physical actions pause for reconciliation,
not blind replay. Test small footprints, cancellation, chest capacity, cooldown
and restart recovery in a separate local world before unattended use.
Unpublished source changes are not available through managed runtime updates.

### Fixed-home regional mining

An optional `overall_area:{forward,width}` approves up to 600x600 blocks from
the established home facing, independently of bounded `area` work sections
(up to 32x16). Requires `mining_region_protocol:1` and updated CMS.
The server issues immutable `search.window` offsets/dimensions; the turtle
returns to the original chest and deposits before advancing sections.
Capacity returns preserve the pending section. Quotas, cancellation, full
storage and safety checks still stop/pause work; no-quota mining stops at
the overall boundary rather than restarting the same footprint.
Regional tasks alone support 4096 retained route moves and 131072 physical
actions per trip, retaining conservative return reserves and short shared
execution leases. Checkpoint upload limits are unchanged; paused full routes
use lossless bounded compression. Home and private state must never be copied
or relocated to fake section progression.

## Layout

- [turtle/](turtle/): turtle programs and, later, their modules.
- [operator/](operator/): reserved for operator programs and modules.

## Download the standalone tracker

On a test turtle with a wireless/Ender Modem and loaded GPS hosts:

```text
wget https://praxsta.github.io/2026Minecraft/turtle/tracker.lua tracker.lua
tracker
```

Back up and remove any existing `tracker.lua` before downloading again.
Review downloaded code before running it. Stop with Ctrl+T.
`tracker --once` writes one sample and exits.

The tracker does not move, dig, place blocks or refuel. Every five seconds plus
GPS lookup time, it writes `turtle-dashboard.json` in the computer filesystem.
It reports GPS availability, computer identity, fuel and occupied inventory slots.
It does NOT report job progress or upload telemetry to an internet service.

On a fresh test turtle with no startup program, optionally create `startup.lua`:

```lua
shell.run("tracker.lua")
```

Do not overwrite an existing startup program. This standalone tracker is not yet
integrated with other turtle/controller programs.

The same script can run on a normal computer; it reports the role as `computer`,
not as an operator. No operator application is included yet.

## Distribution and privacy

### Optional authenticated HTTPS relay client

The [turtle/relay.lua](turtle/relay.lua) client talks to a separately hosted Azure
relay. It is not a replacement for the relay backend or a public shared service.
By itself it supports text ping/pong and a harmless `wait_report` job lasting 1-300
work seconds, plus authenticated ComputerCraft label changes and reboot. With the
separately installed local `navigation.lua` module, turtles also support explicit
manual calibration and bounded mining commands (see below). Neither mode executes
downloaded commands or arbitrary server-provided code.

```text
wget https://praxsta.github.io/2026Minecraft/turtle/relay.lua relay.lua
relay
```

Before running, transfer the private `relay-config.json` provided by your relay
administrator into the computer root. Its required fields are `endpoint` (the
exact Azure HTTPS origin with no trailing slash), `token` (a DEVICE credential,
not the dashboard credential), and `device_id`. Never commit this file or share
its contents. The endpoint must be separately allowed by the server moderator;
do not remove private-address or block-all HTTP rules.

Stop other standalone tracker/controller programs first. For automatic restart
on a fresh test turtle, create `startup.lua` containing `shell.run("relay.lua")`.
Do not overwrite existing startup programs. Ctrl+T stops the client.

The client polls every second plus GPS/HTTPS time and backs off from ten seconds up to two minutes
on errors. Messages expire server-side after two minutes. An acknowledgement is
saved in local `relay-ack.json` so a reboot does not lose its ID. Neither config
nor acknowledgement belongs in Git. `relay --once` performs one exchange for
diagnosis; a newly received ping's saved pong is sent on the next exchange.
Keep the turtle and GPS chunks loaded. The dashboard/PC can be disconnected, but
the relay must be reachable for communication.

The private dashboard can request a ComputerCraft name of 1-32 printable ASCII
characters. The runtime changes the real `os.getComputerLabel()` value, reads it
back, and saves an acknowledgement in private `relay-name.json` so a reboot can
finish confirmation. This is a label, not a floating name tag above the turtle.
Pending requests wait for the updated client to connect; they do not expire.
Never commit the saved name/acknowledgement files or their `.tmp`/`.bak` variants.

An authenticated dashboard can also request reboot with explicit confirmation.
Each request targets one runtime startup and expires after two minutes if not
accepted. The client saves preparation, obtains server acceptance, and commits
private `relay-reboot.json` before `os.reboot()`. Duplicate delivery cannot replay
that committed ID. A later runtime startup confirms return; a manual restart
before acceptance supersedes the old request. This provides an at-most-once
attempt, not guaranteed exactly-once execution across power loss.
Keep the saved reboot file and its `.tmp`/`.bak` recovery files private and intact.
`relay --once` never reboots. Startup must run the relay for automatic return;
reboot does not download program updates.

The private dashboard can queue one wait/report job at a time, show progress, and
request cancellation. Queued jobs expire after two minutes if not accepted.
Progress is checkpointed every work second in `relay-job.json`. After reboot the
client verifies its saved job with the relay and automatically resumes remaining
work. Shutdown time does not count; network/GPS overhead extends wall-clock duration.
An accepted wait job can keep working through network outages and report later.
Polling, wait-job progress and retry backoff use UTC wall-clock seconds, not
Minecraft tick speed. Accelerated `/tick rate` therefore does not bypass Azure's
polling limit or shorten a requested wait.
Cancellation takes effect on the next successful exchange, not instantly. A job
may finish before cancellation arrives. Wait/report jobs never change the world.
Do not delete or edit progress files while a job is active. `.tmp`/`.bak` files
support checkpoint recovery and must also stay private. Corrupt/mismatched state
raises an explicit error rather than silently restarting a job.

#### Optional bounded navigation module

For managed installations, the installer below includes this module automatically.

Install both reviewed files in the turtle's root:

```text
wget https://praxsta.github.io/2026Minecraft/turtle/relay.lua relay.lua
wget https://praxsta.github.io/2026Minecraft/turtle/navigation.lua navigation.lua
```

Stop the existing client and back up/remove the old programs before downloading
over existing filenames. Preserve private configuration and state files.
Installing only `relay.lua` leaves navigation disabled with a startup warning.
Ordinary computers never advertise navigation.

No motion occurs without an explicit authenticated mining command. First manually
verify the turtle's exact integer coordinates, cardinal heading, world identifier
and namespaced dimension, then submit calibration through the relay. There are no
default worlds or inferred headings. Calibration is operator evidence, not proof
of a Minecraft world/dimension. GPS remains independent telemetry; disagreement
marks the tracked location uncertain instead of moving it to GPS coordinates.

The legacy pilot makes a horizontal 1x1 straight tunnel of length 1-16.
It deposits carried items before departing. Start with sufficient fuel for the
round trip, an equipped diamond pickaxe and chunk controller, and an inventory peripheral **directly below** the calibrated
start/home. A sword, scanner and modem are not required for navigation.
Only a small built-in vanilla stone/soil/ore allowlist may be dug; unknown blocks,
containers, protected blocks and unbreakable blocks stop the mission. Inspected
blocks which CC's matching `detect` API reports as non-solid, including modded
fluids, are passed to movement without digging; failed movement stops safely.
The executor starts returning at 128 outbound action attempts, with an absolute
mission cap of 256. Dig, forward, back and downward unloading attempts count,
including failed attempts and falling-block retries; this is not a distance limit.
Inventory handling counts occupied slots and unloads everything at home. It does
not evaluate item value, sort/discard items, map resources or mine downward.

Each successful HTTPS exchange authorizes at most one physical action. Outages
pause navigation without changing the existing polling/backoff interval.
The turtle returns with `back()` along its recorded straight route without
turning or digging obstacles. Cancellation returns and unloads before reporting
cancelled; an obstruction reports blocked, never a fictitious successful return.
Full inventory or the dig budget returns early; the final detail records the
actual tunnel length. Unloading is only downward at verified tracked home after
checking the inventory peripheral again. A missing/full chest blocks with items
retained; never remove the chest while the turtle is working.

Private `relay-navigation.json` journals calibration, mission progress and each
physical action's intent. Keep it and its `.tmp`/`.bak` files intact and private.
A normal reboot, or a relay communication gap exceeding 35 seconds, invalidates facing
and blocks movement even at a committed checkpoint. GPS can verify position,
not facing. Inspect the real turtle and issue a **new calibration** before a new
movement job. An interrupted/uncommitted action also marks position uncertain.
Do not delete state to retry a move. Corrupt state raises an explicit error.
Superseded task IDs remain recorded to prevent replay.
The narrowly journalled paused-home runtime-update exception is described below;
it never authorizes movement or replays an interrupted action.

#### Server-managed resource gathering

The same navigation module now advertises `report.mining_protocol = 1`.
An updated private CMS/relay coordinates preparation, work, return, deposit and
completion through the separate `mining` response/checkpoint contract. Deploy
the matching backend before using this capability; publishing runtime files does
not deploy the Azure Function App or update an enrolled turtle.

The CMS reuses established coordinates/facing and saves an immutable home.
Choose up to eight item IDs in coverage mode, explicit Y levels and delivered quantities, plus an
approved rectangle extending forward and to the right of the home heading.
The first release supports the Overworld only, with Y -64 through 319, forward
extent 1-32 blocks and width 1-16 blocks. The turtle first moves beside the home
inventory, travels vertically, and systematically searches the selected level
across both horizontal axes. It does not seek adjoining ore veins or travel
through portals. Custom item IDs do not authorize digging unknown modded blocks.
The private catalog's recommendations are installed vanilla worldgen baselines,
not guaranteed deposits or a comprehensive ATM10 resource map.

Optional managed `adjacent_ores:true` surveys the block above and below each
traversal waypoint, extracting only the selected catalogue ore IDs. It requires
`mining_survey_protocol:1`, matching coordinator support, and explicit approval
for Y +/-1 inside the unchanged rectangle (center Y -63..318). The turtle stays
on its path: no vertical detours, vein following or shaft/home surveys.
Gravel, bedrock, liquids and other non-ore blocks are not optional dig targets.
After removing an ore, the face is reinspected; falling non-ore filler ends that
face rather than causing an unbounded gravel-clearing loop.
The current catalogue recognises vanilla/deepslate variants, not every modded ore.
Adjacent actions retain peripheral checks, measured drops, journalled intent,
capacity/return reserves and cancellation between actions.
Both faces must finish before `survey_cursor` advances. Incomplete-face progress
survives capacity returns and recovery. Separate per-resource/ore-mapping survey
coverage means previously visited tunnels can still be surveyed; visiting a cell
alone never certifies its roof/floor. Normal mining without this opt-in is unchanged.
Adjacent wire reports omit zero accounting entries and compact long paused
full-route snapshots with bounded run-length encoding when shorter. Journalled
routes/counts remain unchanged; the matching coordinator canonicalizes and
validates the original route. This preserves the4KiB HTTP upload budget during
reconnect without increasing the server's limit or weakening recovery checks.

Both the diamond pickaxe and `advancedperipherals:chunk_controller` must remain
equipped. Nonreserved carried items are deposited during preparation, not counted
as newly gathered resources. Reserved supply slots are preserved and monitored;
changing one pauses work. No upgrade swapping or automatic junk disposal occurs.
Full/missing storage retains items and pauses. Partial transfers update delivered
totals by the actual inventory decrease, never by an assumed successful stack.
This version explicitly supports inventory stack counts up to 64.

The turtle reports item counts, gathered/carried/delivered quantities, phase,
action/checkpoint counters and compact route deltas. Azure decides when to return
and continue. Legacy clients permit at most one physical action per exchange.
Capability-negotiated managed Work/Return use the shared bounded executor below;
preparation/deposit remain single-action.
Work/Return consolidate compatible stacks before capacity decisions or further
drilling. Compatibility uses item name and CC:Tweaked's basic `nbt` fingerprint;
actual `getItemSpace` limits are respected. Reserved slots are never transfer
sources or destinations. Each transfer is one journalled, leased action with
measured source/destination changes and conserved item totals; it does not count
as gathering or delivery. Interrupted transfers require inventory reconciliation,
not coordinate-only calibration. Return action reserves include consolidation.
Inventory/budget limits stop outward work while awaiting the CMS return command.
The route is bounded to 1,024 moves and a work cycle to 16,384 action attempts,
including turns, digs and transfers; return capacity is reserved before excavation.
At home, new cycles replay the saved frontier rather than starting over.

Managed mining drills ordinary blocks without a terrain-name/tag allowlist.
The approved area authorises removal of natural **and placed** ordinary blocks,
including unfamiliar modded terrain. Return and frontier replay can re-drill
obstructions, but follow recorded cells rather than finding a new route.
Each destination is inspected; any detected peripheral (inventory or device)
is protected, and unavailable peripheral inspection stops drilling.
Home storage is outside the excavation bounds and is never a drilling target.
Minecraft protection/unbreakable blocks produce an explicit failed dig, including
the block ID, and pause without retrying the remaining batch. Replenishing
obstructions allow at most eight successful digs before recovery pauses.
Not all modded block entities expose peripherals: this cannot guarantee protection
of undiscoverable machines/storage or make arbitrary approved areas harmless.
No free inventory slot also pauses return drilling without discarding items.
The straight-tunnel legacy miner retains its original allowlist.
Vanilla and modded fluids use observable CC passability, not a registry-ID list:
successful inspection plus a boolean `false` from matching `detect`, `detectUp`
or `detectDown` skips digging. Missing, throwing or malformed detection fails
closed. Solid blocks still use normal protected, journalled digging and retain
all dig failures; a "Nothing to dig here" error is never treated as permission
to move. Travel succeeds only when the Minecraft movement API succeeds.
The simulator models this behaviour, not fluid physics,
chunk tickets or actual multiplayer protection.

The CMS wizard uses `search_mode:"coverage"` with `mining_search_protocol:1` and
up to eight selected resources. Targets at the same depth share a search pass;
the first quota does not stop the others. Exhausted resources record shortfalls
and do not block subsequent depths. Azure remembers confirmed visited cells by
world/dimension/absolute position across tasks and sends covered waypoints to skip.
New passes reuse the entrance shaft and change only after home/deposit confirmation.
Pass identity is journalled and echoed in checkpoints; changed same-ID plans are
rejected. Searches stay at selected depths inside the approved rectangle.
Only a single selected resource may use Unlimited. It repeats bounded work and
deposit cycles, but never expands beyond the approved rectangle. Coverage-mode
exhaustion returns/deposits and ends `partial`, with unmet quantities visible,
rather than falsely completing the shopping list. Partial is terminal and safe
for normal maintenance. Legacy requests without coverage mode still pause on
exhaustion and retain the four-resource limit.
Finite completion requires every requested quantity newly delivered to home.
Cancellation also returns and deposits before acknowledgement.
Return/cancellation takes precedence over unfinished preparation. A late
preparation report is acknowledged without restarting work, keeping telemetry
connected while the requested return/deposit completes.
Reconnect retains the acknowledged route revision even when offline detection
pauses the turtle before applying that response. Reporting can continue while
movement remains blocked until explicit position/facing verification.

The relay advertises `report.exchange_protocol = 2`. Valid authenticated
telemetry can be accepted while command progress is explicitly rejected.
`exchange_status = "rejected"` is a live connection, not action authorisation:
the runtime applies no bundled commands, freezes wait-job progress, marks
navigation uncertain, and submits a paused full-route snapshot. Conflicting
accounting is never silently repaired. A clean accepted exchange is still
required before processing commands. Legacy backends without this response
field remain compatible.

Mining checkpoints retain the `directive_revision` of the instruction that
produced their state/action. Acknowledgements are consumed before reconnect
invalidation; receiving a newer directive does not relabel an earlier event.

Startup or a relay gap over 35 seconds pauses the retained mission without
discarding its home/frontier. Use fresh CMS calibration, then Return or Resume.
Interrupted movement can be reconciled only against an explicitly confirmed
before/after position and heading. Interrupted digging/deposit has uncertain item
accounting and cannot be cleared by coordinate calibration alone: retain the
journal for manual reconciliation rather than replaying the transfer. Matching
server/turtle records are not independent GPS evidence. Minecraft and the relay
must be running; closing the PC dashboard is different from stopping either.

Automated Lua/relay tests cover these paths. Bounded actual ATM10 checks verified
one-stone measured delivery, cancellation/home recovery and tagged modded-leaf
clearance. General drilling additionally collected blackwood logs, crossed
modded peat dirt and completed an automatic capacity return/unload/frontier-resume
cycle. No diamonds were observed during those bounded checks.
Later stack-consolidation commissioning verified six cobbled deepslate in one
stack, growing to 58. A bounded diamond-1 request at Y -59 completed after returning
home SOUTH, unloading all four occupied slots, and confirming gathered 1,
delivered 1, owned 0 with matching completed checkpoints.
Bounded shared Work/Return additionally verified multiple physical
actions per accepted exchange, late Work acknowledgement after cancellation and
confirmed home SOUTH with an empty route/journal intent. That corridor was already
clear; later general-drilling/packing checks verified material collection under
leases and recovery from an observed expired grant. Long-run/multiplayer soak,
deliberate network-fault injection and batch crash recovery are not certified.

#### Shared execution contract for physical modules

The existing verified navigation bundle exports `execution({now, sleep})`.
All new managed physical modules must use this runner rather than execute a whole
layer, tunnel or blueprint segment inside a command handler. Module `step` performs
at most one physical API action; movement, turns, digs and placements each consume
budget. A batch is authorization, not a transaction or a delayed journal commit.

`report.execution_protocol:1` requires exchange protocol 2 and navigation protocol 1.
Matching CMS mining responses include `execution_protocol:1`, `ack_steps` and an
optional `execution_lease:{id,max_actions,duration_ms,expires_at_ms}`. Leases are
bound to job ID, directive and acknowledged checkpoint. Initial ceilings are four
physical attempts and 2,000 real milliseconds. Older peers retain one-action mode;
`--once` does not advertise batching. Preparation/deposit are not batched.

One cooperative worker runs alongside HTTP. `exclusive(callback)` serializes
report/GPS capture and control handling against a physical step and its journal.
Network waits do not hold that lock; GPS currently does, so missing GPS can still
limit throughput. `receive` revokes the old lease before accepting a correlated
response. Call `ready(remote,steps)`, persist intent, then `take(remote,steps)`
immediately before the API action and commit its measured outcome afterwards.
Stop the runner on pause/error; return false from a worker step if awaiting CMS
or unable to advance. Never catch an uncertain outcome and continue a batch.

UTC expiry is anchored to request start: response latency consumes authorization
time. Duplicate grants do not replenish actions; post-snapshot actions count
against renewal's `ack_steps`. An unused duplicate retains only its original
remaining actions/deadline; it cannot revive a stopped worker.
Expired grants receive a new directive identity, without changing the requested
command or clearing cancellation, so an unchanged checkpoint cannot stall forever.
Bounded issuance histories retain the accepted checkpoint's directive/lease.
Leases are never restored from disk. Report/status
reads must not replace an in-flight snapshot's acknowledgement identity.

Cancel/Return stops outward execution at the next physical boundary, not after a
layer. The current uninterruptible API call may finish. If the response acknowledges
an older snapshot, retain and report later work under its original directive before
adopting Return; never relabel gathered items as return activity. Return/deposit
completion remains distinct from outward stopping. Lost connectivity stops new
action starts at lease expiry, not necessarily completion of a blocked API call.
Reboot still requires position/accounting reconciliation before new physical work.

Private tests execute the real Lua worker with yielding actions, snapshot/control
races, per-action cancellation, 1x/10x/30x timers, duplicate/delayed grants,
renewal accounting, expiry after intent writes and interrupted batch actions.
The legacy builder is not migrated by this API; module-specific placement and
inventory verification remain required.

Protocol-capable turtles advertise `report.navigation_protocol = 1`, with optional
`report.location` containing world, dimension, integer position, heading and
confidence. Existing `report.position` and `gps_status` remain GPS-only.
The `automation` acknowledgement carries task ID, state, physical-action count
(`steps`, not tunnel distance), and detail. `relay --once` may execute one explicitly
authorized navigation action; it is not a dry run.

When updating an existing client, stop it with Ctrl+T, back up only the old
programs, install the new `relay.lua` and optional reviewed `navigation.lua`, then run
the relay again. Keep private config,
acknowledgement and job files intact. Existing startup programs that run the
relay do not need changing. No actual deployment URL or token is in this repo.

### Managed installation and dashboard updates

On an idle, already-enrolled turtle, stop the old relay with Ctrl+T and run:

```text
wget run https://praxsta.github.io/2026Minecraft/install.lua
```

The generated installer bundles the reviewed bootstrap/updater/hash code. It
downloads the fixed public `release.json` manifest and only its allowlisted,
commit-pinned runtime files, checking size, SHA256 and Lua syntax. Private
configuration, calibration, action intents and acknowledgements remain untouched.
It creates startup only when absent; existing startup must run `relay.lua`.
The installer prints a unique legacy backup and manual recovery command before
substitution. Keep that recovery command: the first conversion has a small
delete/move interruption window. Later updates never replace the stable launcher.

Root `relay.lua` becomes a stable launcher for the release selected by private
`relay-active.json`. Executables live under `relay-releases/<commit>/`; modules
load from that same directory.

Every update prunes verified obsolete release directories before staging and after
successful new-runtime confirmation. Active and rollback releases are retained;
private configuration, navigation/job/update journals and unmanaged/unverified
directories are never deleted. Unverified directories are explicitly reported as
retained. This prevents repeated deployment from filling the turtle's computer disk.

The runtime advertises its installed commit/date
and update capability. In the private dashboard, **Update runtime** requires
confirmation and an idle device, or a maintenance-capable runtime retaining a
paused managed mining mission safely at home. `maintenance_protocol:1` requires
managed updates, navigation/preflight and shared execution support. Ordinary
**Reboot** remains blocked for retained missions.

The retained-mission exception requires matching local/CMS paused control,
immutable verified home position and heading, an empty return route, no physical
intent or verification/cancellation pending, zero owned output, and actual
inventory containing only unchanged reserved supplies (plus one parked geo
scanner in its dedicated swap slot). A deposited `at_home` checkpoint is saved
as paused before updating. Search, frontier, accounting and other private
journals are preserved. No work is resumed automatically.

The updater verifies the complete release, switches the active pointer and
restarts. A one-use private checkpoint binds this accepted update to the mission
ID, exact revision and saved home. Only verified target-version startup with the
unchanged safe checkpoint and fresh matching GPS can retain home trust. Missing
proof, missing/mismatched GPS, ordinary reboot or interrupted actions still
require explicit position/facing verification and new calibration. Completion
requires the target commit reporting after restart; continuing a retained job
always requires an explicit **Resume**.

Older installed clients do not advertise this capability and refuse updates
while a mining job is retained, even if paused. They cannot bootstrap through
the dashboard's paused-job update path. Once a reviewed maintenance-capable
release is published, a one-time operator installation using the installer
above can preserve the job: first return, deposit, pause, verify the safe-home
conditions above, stop the relay with Ctrl+T, then install. Do not remove or edit
the navigation/job journals, activation files or pending update journals to hide
busy state. The installer preserves these files, but its manual restart has no
accepted-update proof: verify position/facing and calibrate afterward, then
explicitly Resume the same mission. Installing before publication only retrieves
the existing public release.

Download/hash/syntax failures retain the previous active release and report an
explicit error. Interrupted pointer changes recover using the saved activation
files. Never delete/edit activation or update journals while an update is active.
Old releases are retained; free disk space is checked, not recovered by deleting
unrelated files. `relay --once` never installs or restarts for updates.

Movement pre-checks run both before queueing and on the turtle before execution.
Mining requires trusted coordinates, freshly calibrated cardinal facing, an
equipped diamond pickaxe and chunk controller, a home inventory below and enough fuel.
The installed upgrades are read without swapping them (CC:Tweaked 1.116+).
A carried pickaxe is identified but is not treated as equipped; equip it manually
so the program cannot accidentally remove a chunk controller or passenger upgrade.
Missing inspection APIs/facilities fail explicitly. The tool is rechecked while
mining. Ping, naming, reporting and updates do not require a mining tool.

Publication uses `tools/publish-runtime.cjs` to build a fixed-file Pages artifact.
Version is the source Git commit, date is its commit time, and all Lua bytes use
LF line endings before hashing. SHA256 detects corrupt/mixed downloads; the
existing HTTPS GitHub Pages origin remains the trusted code-distribution source.
A queued release replaced by a later Pages deployment may no longer be available:
that fails safely; check the latest release and retry rather than changing URLs.

The Pages workflow publishes only explicitly selected runtime files, preserving
the `turtle/` and `operator/` layout. New programs must be reviewed and explicitly
added to the publishing workflow.

Never commit server addresses, account tokens, telemetry, world files or personal
configuration. Future settings must be entered and stored locally.
Allowing `praxsta.github.io:443` in CC HTTP rules permits downloads without allowing
the shared raw GitHub/Pastebin hosts. Host rules cannot restrict repository paths.
Do not embed GitHub credentials in downloaded programs.

GitHub Pages is static distribution, not a telemetry receiver. A local PC
dashboard can read the dedicated telemetry files when it has server-file access.
Remote multiplayer telemetry needs a separately approved authenticated service.

## Publishing

In Settings > Pages, use **GitHub Actions**. The **Publish runtime programs**
workflow runs when approved runtime files change on `main`, or manually in Actions.
Do not treat mutable Pages URLs as immutable releases.
