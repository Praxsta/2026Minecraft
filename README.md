# 2026Minecraft

Reviewed ComputerCraft programs for CMS-managed turtles. This public repository
contains runtime code and publishing tools, not the private dashboard/backend,
credentials or world data.

## Install

First obtain a unique enrolled device configuration from your CMS administrator.
Save it privately as `relay-config.json` on that turtle, then run:

```text
wget run https://praxsta.github.io/2026Minecraft/install.lua
```

The installer verifies the complete published release, preserves private state
and installs a stable `relay.lua` launcher. It creates startup only when absent;
an existing startup must run `shell.run("relay.lua")`.
Keep the printed legacy backup/recovery command until installation succeeds.

The private configuration needs `endpoint` (exact HTTPS origin, no trailing slash
or `/api`), `device_id` and a **device** token. Never use a dashboard token.
The server administrator must permit the Pages hostname and exact relay hostname
in CC HTTP rules, retaining private-address and final wildcard denials.
HTTPS needs no modem; GPS normally needs one and loaded GPS hosts.

## Equipment at home

An idle turtle can change between a diamond pickaxe, crafting table and Geo
Scanner without removing its chunk controller. Approve the stationary exchange
before starting the destination job. The tool can be the only carried item,
in the single chest below, or in a registered, public, tool-only warehouse
chest directly ahead. The displaced tool goes back to the source chest.
Install a first controller only into an empty slot, while the area is loaded.
Crafting turtles report the personal chest independently of the front workbench.

When publishing, four-space indentation in navigation, survey and relay is converted to
tabs before hashing so the active, rollback and staged releases fit together.
Multiline Lua literals in those files require publisher review.

## Managed mining

The separately hosted CMS retains missions and coordinates the turtle through
authenticated HTTPS. The turtle reports progress while working and journals
each physical action locally. No arbitrary server-supplied Lua is executed.

Managed clients wait one real second between healthy exchanges while working.
If an idle exchange takes at least half a second, that client waits four
seconds between idle polls to leave upload bandwidth for active workers.
New work restores the normal interval. Location and inventory reporting
continue; only already acknowledged terminal mining and survey checkpoints
are omitted from subsequent reports. This does not extend execution leases.

- Equip a diamond pickaxe and AP chunk controller.
- Verify absolute coordinates, cardinal facing, world and dimension in the CMS.
- Put the destination inventory **directly below home**.
- Approve the site and depths. Existing nonreserved items unload before departure.
- Choose continuous single-resource mining or finite multi-resource targets.

The home chest stays fixed. CMS advances bounded sections within the approved
site (up to 600 x 600); capacity trips return/unload and preserve the frontier.
Full storage pauses with items retained. Continuous is not permission to travel
beyond the boundary or restart completed sections.

Optional capabilities include:

- **Coverage:** up to eight resources, shared same-depth passes and honest shortfalls.
- **Adjacent ores:** selected catalogue ores above/below the path, with explicit
  extra-layer approval; no vein following.
- **Geo:** radius 1..8 and one scanner in a dedicated swap slot. Stationary
  journalled swaps restore the pickaxe before travel; the controller stays equipped.
- **Junk disposal:** explicitly approved plain common blocks only. Requested items,
  supplies, tools and NBT-bearing variants remain protected. Protocol 2 adds tuff;
  existing missions retain their original approvals. Drops create entities,
  not guaranteed destruction.

Mining is Overworld-only. Resource recommendations are vanilla baselines, not a
comprehensive ATM10 map or ore guarantee. No portals, crafting or mob collection.
Managed excavation can remove natural and placed ordinary blocks in approved
bounds. Detected peripherals are protected, but undiscoverable modded machines
cannot be guaranteed protection. Modded fluids use observed passability, not an
ID whitelist; solid failed digs still pause with a reason.

## Managed Geo Scanner survey

Survey and demolition advertise `approach_protocol:1`. When CMS assigns an
approach band, the turtle changes height at its own home column, crosses the
depot at the assigned Y levels and works inside its own strip. Other home
columns are reserved. Direct moves, obstacle detours and returns all obey the
same immutable reservation; pausing does not release it.

The survey module is separate from mining. It requires an **already equipped**
AP Geo Scanner and chunk controller, verified home/world/facing and explicitly
approved survey/travel bounds. V1 never swaps equipment, digs, places, attacks,
crafts or unloads items. It visits deterministic overlapping radius-eight
viewpoints through inspected empty destinations only. New CMS surveys set
`smart_pathing:true` and require `smart_pathing_protocol:1`: clear travel uses
inspected direct steps. Survey and demolition request a shorter CMS route home
when the recorded trip exceeds straight grid distance. Every move is inspected
and journalled; the exact travelled path remains available if there is no
shorter plan, insufficient reserve for a shortcut, or an older CMS.
An inspected obstruction triggers a full-range navigation scan so CMS can plan
a shortest six-direction detour around observed solids, including up/down.
The turtle validates the entire route against the current destination and travel
bounds, then follows it with inspection before every move. Leaving the previous
scanner cube alone does not trigger another scan; a new obstruction does.
Navigation observations never count as coverage. Omissions never prove air. Both outward
and return travel retain these checks; no arbitrary travel margin is added. Unreachable required viewpoints
pause without skipped coverage; search/observation budgets pause with distinct errors.
Updated journals report `plan_revision:0` to negotiate adaptive scan viewpoints.
CMS may replace an unreachable viewpoint with reachable positions inside the
same travel bounds, adding/pruning unscanned viewpoints only after verifying
their combined radius-eight footprints cover the whole approved volume. Stored
scan indices/origins are immutable. The full versioned plan is acknowledged and
journalled before further actions, survives restart/pause and compatible home
updates, and is reflected on the CMS map. Missing/conflicting plans or uncovered
gaps stop explicitly. Legacy journals increment their logical checkpoint once
when negotiating this feature; no physical action or automatic resume occurs.
Old journals without the flag keep their original movement behavior.
Bounds are fixed for the mission (survey dimensions at most 128, volume 524288,
256 coverage viewpoints plus at most 256 navigation observations; travel dimensions
at most 160; Y -64..319). CMS search is bounded to 65536 expanded cells and 16384
route moves. Search-budget exhaustion is not proof of unreachability.
The current navigation contract has no shared prohibited-area registry: these
approved travel bounds are the permission boundary, not a global exclusion-zone
system. Approvals must not include areas that the turtle is forbidden to enter.

Scans record **observed non-air blocks**, not certified clearance. Unreported
cells remain unknown: a chunk controller does not prove that the entire scan cube
is loaded. The air palette entry is a compact omission marker, not verified air.
Actual movement is checked separately; scanner omissions never authorise travel.

Each move, turn and scan consumes the shared physical lease. Scan cooldown uses
two real seconds. The exact local journal retains origin, cursor, return route,
unfinished intent and scan bytes. Authenticated, SHA256-correlated uploads use
1024-byte fragments and require complete acknowledgement before advancing the
scan cursor. HTTP fragments include header-size headroom under the 4096-byte
limit. Interrupted uploads retry the same bytes rather than rescanning.
Accepted CMS route identity is retained and reported across restart so the CMS
console can log routing takeovers at Info and routine progress at Verbose.

Return restores home and facing, then pauses without depositing. Cancel confirms
only after that return. Resume is explicit, including after boot. An interrupted
read-only survey scan can be abandoned through fresh CMS calibration at its exact
saved origin and facing: the original intent and attempt remain journalled,
the cursor does not advance, and the turtle stays paused. Explicit Resume issues
a new lease before scanning that viewpoint again; Cancel can instead return home.
A retained valid payload retries its upload without rescanning. This exception
does not reconcile mining's digs, inventory changes, swaps or paid scans.
A compatible update can
retain a paused home survey only with no unresolved action, pending scan/upload
or cancellation. Ordinary reboot and conflicting physical missions remain blocked.

## Stationary crafting

An idle calibrated workbench turtle observes its front inventory; other idle
turtles observe the one below. Stock reports plain counts and, for warehouse
fitting, the fingerprint of a single tagged turtle. Crafting requires a workbench and chunk controller, starts
empty and returns materials to the same inventory. It never moves or digs.
The site-work journal stores the full slot transition before every leased
withdrawal, transfer, craft and deposit. Reserve that inventory exclusively
during work. Cancel returns remaining materials, not the original raw inputs
if a transformation has already succeeded.

`fitting_protocol:1` supports a one-batch upgrade of a plain new turtle with
a plain chunk controller on its right side. The workbench records the actual
output fingerprint only after a successful craft. An uncertain result needs
reconciliation. A surveyed home installation accepts that tagged item only
with its pinned receipt. Placement does not boot or enrol the new computer.

## Managed building

Building uses the survey/site-work journal, movement reservations, execution
leases and explicit recovery controls. The building flag is immutable.
With a CMS page supply hint, a builder can take up to 16 plain stacks
together if every item fits the remaining page bill and the current material
is present. Other inventories use single-material staging. This does not
change delivery missions or the number of authorized actions.
Builders place down, forward for wall mounts or up for hanging lanterns.
They check the resulting state and inventory decrement, allowing Minecraft
to compute pane/fence arms, stair corners and leaf distance. Existing
matches advance without placing. Conflicts pause without digging. A target
on the retained escape path forces a fresh approach before placement.
Vertical logs and chains use the vertical click axis. Straight bottom stairs
use the requested turtle heading. Bottom slabs, these stairs and standing
lanterns require a suitable support: enter the empty cell, inspect below,
then rise and recheck the target. Top halves instead require air below for
the fallback click on the turtle's underside.

`support_protocol:1` also permits pinned prior-course inspections before
placement. Checks consume leased actions but no supplies. A missing or
changed support pauses the mission instead of placing, digging or recording
a miss. Dependent placements recheck the expected floor. The same contract
allows four matching spruce or dark oak saplings on a surveyed 2x2 soil bed.
Growth and harvesting are separate from planting. A paused inspection job
requires a release supporting that contract.

`crop_protocol:1` extends surveyed collection to natural, mature Actually
Additions flax and rice. Only the exact `age=7,persistent=true` states
are eligible. A job removes at most eight plants of one kind, without
replanting. The turtle checks the live state, produce and seed deltas and
cleared cell, then unloads at home. Unexpected drops pause the job. A
paused crop journal requires a release with the same capability.

`workbench_freight_protocol:1` carries a single spare crafting table through
an empty ordinary chest. Collection requires exactly one table there.
Changing the working tool is a separate action; the controller stays equipped.

`depot_merge_protocol:1` permits reviewed `merge:true` pickups from a
single-material ordinary chest. The turtle can consolidate matching plain
64-stack items inside the chest, one leased action at a time, before one
withdrawal. Every slot and empty cargo are verified. Cancellation can leave
stacks combined but never authorises a second pickup.

`warehouse_protocol:1` adds named plain mining, forestry and farm materials
to measured single-chest freight only. `warehouse:true` requires an exact
initial count. It does not permit additional recipes, building blocks,
machine inputs, mixed inventories, tagged items or equipment.

`agriculture_protocol:1` adds surveyed short grass collection (up to eight
blocks, zero or one wheat seed per block), farm freight, and verified
workbench grids for Inferium seeds, gemstones, accelerators, Blaze Powder,
Eyes of Ender, quartz and glowstone dust. Short grass may substitute a
Sushi Go Crafting seed for wheat. Independently rolled hemp, datura,
Herbs & Harvest and MineColonies produce is returned to storage, not
counted as wheat. Unexpected, tagged or excess drops still pause.
The essence recipes consume real
specialist crop drops, not Inferium substitutes. Paused agricultural work
requires this capability on the target release.

`field_protocol:1` adds a stone hoe grid and separate one-cell field orders.
`peat_protocol:1` extends those orders to non-snowy Regions Unexplored peat
grass and moisture-7 peat farmland. Re-survey after tilling before planting.
For plain, crowded 27-slot homes, `stock.accessible` reports the first stack
of each material within the first 16 occupied slots when the upload fits.
It is a subset of stock, not additional supply.

`bed_protocol:1` supports crafting Inferium farmland from dirt, one essence
and a fresh stone hoe. Verify one damage on the returned tool even during
recovery. Install the farmland and accelerator individually from below,
then resurvey before planting. Dry Inferium farmland is stable in this pack.
Peat grass did not respond to a hoe through an air gap; use the crafted bed
instead of repeating the failed interaction.

`empty_depot_protocol:1` accepts an ordinary chest deposit with `initial:0`.
Verify the single chest is actually empty and the whole approved quantity
is in one stack before dropping anything. Never top up an unexpected balance.

`depot_topup_protocol:1` supports a separate exact positive `initial`
for plain single-material chests. `quantity` is the final balance (up to
1,728). Carry the difference in one stack of at most 64, verify the
entire starting balance and stackability before dropping, then check both
inventories. A changed balance, even one already at the goal, must pause.
Till only the inspected dirt or grass block from above a gap, measuring one
point of damage to a fresh hoe. Return the tool; resurvey to prove hydration.
Plant one plain Inferium seed from home above surveyed hydrated farmland.
Never occupy the planting cell over farmland. Verify the actual crop and
consumed seed. A separate harvest requires an exact mature Inferium, Enderman,
Blaze, Nether Quartz or Glowstone crop. Measure the drops before replanting in
a separate leased action. Cancellation can return the seed home instead.
An interrupted dig, hoe use or sow requires reconciliation, not automatic
replay. This does not establish growth, light or specialist seed availability.

`rice_protocol:1` adds plain rice, dough, rice slimeball, bucket and binding
freight and the `rice_dough`, `rice_slime` and `rice_binding` grids. The slime
grid must return its empty bucket in the centre slot before either output
is deposited. A water collection loads one plain bucket below home, inspects
one approved source, uses the bucket (never digs), and checks both the filled
bucket and source regeneration. Lost replies require reconciliation and an
explicit resume. Paused work needs a compatible release.

An ordinary failed placement with unchanged count and confirmed air records
a miss and stops the lease for acknowledgement. Three consecutive misses
pause work. The worker keeps missed targets in its journal, returns before
blocking access or finishing with misses, and waits for explicit CMS retry.
Protection errors and uncertain outcomes are never counted as ordinary misses.

Builders retain the chunk controller and diamond pickaxe, unload at the
verified home inventory, and load just the next material. Chest extraction
is ordered: up to 16 stacks can be staged, with extras returned before
departure. Where available, a verified internal slot transfer brings deeper
stacks forward. Supply shortages pause at home until explicit Resume. Cancellation
returns supplies but does not remove built blocks. Retained updates require
an unloaded, verified paused home and a building-compatible release.

For inventories that reject internal moves, the `stage_supply` workbench
operation holds up to 16 leading plain stacks and pauses. Only let a builder
collect after the hold is confirmed. Cancel the hold to restore the stacks.

Depot deliveries use the builder's checked route to one surveyed single
chest. The worker checks destination contents and cargo before and after
each deposit and returns for additional stacks up to the approved stock
target. Mixed stock or a changed chest stops the worker.
Deep Sophisticated Storage stock needs a separate supply hold: the builder
does not attempt same-inventory transfers on these chests.
For a CMS-approved staging repair, a separate service carrier can approach
from the east and replenish the first stack from existing stock. It verifies
the requested empty slot and the leading stack before and after the drop.
Pickup missions travel empty and withdraw an exact single stack from a
dedicated bay. Ordinary depot transfers accept the item for each supported
placement (including torches for wall torches), not a block-state string.
Builder pickups may pin the entire initial chest balance and request part
of its first stack. A changed balance, mixed bay or short leading stack
stops the transfer before withdrawal. Furnace pickups remain exact.
The workbench can craft eight furnaces per 64 cobblestone.
Resource workbenches can also craft wired modems and cable. A wired modem
above the workbench can expose up to 16 networked single vanilla chests.
With both chests exclusive, one approved transfer moves plain items from
an exact stack to an empty slot. The journal checks both endpoint slots
on recovery. Reconcile any partial transfer before resuming.
`factory_protocol:1` adds up to eight ordered transfers per approved mission.
Each leased action checks the exact material balance at both named endpoints
before and after the move. Use exclusive single chests with spare slots and
plain vanilla items. One endpoint may be a named Advanced Peripherals RS
Bridge on the same loaded network. The bridge must be online and its material
exclusive throughout the batch. No automatic retry of uncertain transfers.
Factory workbenches can also make storage components and fresh ordinary
computers and turtles. Crafting a turtle does not install software or enrol
it. A factory delivery may pin other workbench ingredients; this is not a
dedicated depot receipt. Paused factory work requires a compatible release.

`direct_protocol:1` also supports batches between `front` and `back` single
vanilla chests at a stationary workbench. Both must be attached directly;
no modem activation or turtle movement is required. Rear stock is reported
only with the front inventory when both fit the report budget. Never mix
direct sides and wired names in a batch. Reserve both inventories exclusively.

`central_protocol:1` adds gold, silicon and processor furnace handling.
A workbench with a single vanilla front chest and a directly attached `rs_bridge`
above it reports online energy, buffer, item capacity, usage and up to four
plain intake balances when available. Unknown is not zero. An approved site
test imports one item and exports it back; a separate approved deposit imports
up to 64. Both use the existing leased transfer journal. Verify this layout
on the installed pack before relying on it; a chest alone is not RS.

`storage_protocol:1` supports surveyed placement of the copper power generator,
controller, 1k block and bridge. Placement checks the unpowered block states;
it does not certify power or activate storage. An active bridge can prioritize
one requested plain item within its four measured balances and export up to
one stack to the front chest. Both endpoint counts must match the approval.
The same release adds `pane_set` (six glass) and `pack_iron` (nine nuggets).
Keep a compatible release for paused installations, exports and these recipes.

`bay_protocol:1` adds one guarded two-block installation: a single standard
chest, then a fresh north-facing ordinary turtle directly above it. The
installer checks the surrounding gap, support and both placement results.
Tagged turtle items are refused; this does not enable generic computer
freight. Placement does not provision, boot or enrol the new computer.

The shaped recipe extension also supports buckets, nuggets, copper blocks,
clay blocks, flower pots, blackwood planks, and selected stairs and slabs.
Mixed recipes collect two inputs separately, return staged extras and verify
the full grid before making generators, chains, torches, lanterns or fences.
Furnace jobs use a surveyed machine and a fixed port per mission. Load
above, fuel from the north and collect below. The worker checks the
furnace facing, inventory and cargo change rather than trusting a drop.
Input and fuel require one sufficient supply stack and an idle machine
with the requested port empty, so burning cannot cause a second top-up.

## Managed demolition

Demolition requires a separately approved survey-based plan, an equipped diamond
pickaxe and chunk controller, and an inventory peripheral below verified home.
There is no automatic equipment swap. Before leaving, the turtle deposits all
non-reserved contents. It returns via inspected shortcuts or the recorded route to unload and restores
home facing. Keep space in the destination inventory.

Travel uses inspected direct moves and overhead access, never transit digging.
When blocked, the worker requests a CMS detour using saved survey observations
and the live obstruction, without needing a scanner. It validates the destination
and every step against its travel zone. A new obstruction triggers replanning;
an unreachable destination or exhausted route budget pauses the worker.
Only the next listed log, branch or leaf can be removed from above. The runtime
checks its state (except leaf distance) and verifies removal. An inspection
confirming air clears a target without digging. "Nothing to dig here" requires
a fresh inspection confirming air. Unexpected blocks, inspection errors,
blocked access or storage failure pause work. Cancellation returns and
unloads; it cannot undo removals or natural leaf decay. During work, demolition
uses mining's stack planner to merge matching non-reserved drops before checking
the three-empty-slot buffer. Each transfer is leased and journalled separately,
and never counts as a deposit. Compatible updates require
a verified paused home, unloaded checkpoint, no unresolved action and a release
supporting `demolition_protocol:1`. Resume explicitly after verification.

## Pause, cancel and recovery

- **Return:** return using the retained route, deposit, then pause. Managed
  mining can cross to a face-adjacent earlier position on that route after
  inspecting air. A blocked shortcut falls back to normal retracing, never
  drilling to open a shortcut. The full outbound frontier remains for Resume.
- **Resume:** explicitly continue the same mission after recovery checks.
- **Cancel:** stop outward work, return/deposit and confirm cancellation.
  A queued request is not proof the turtle stopped or reached home.

Physical work uses short shared leases, initially four attempts / two real
seconds. Cancellation is checked between individual actions, not whole layers.
An in-flight API call may finish; no instant stop or fixed return-time guarantee
is made. Outages stop new starts when local authorisation expires.

Every runtime restart or relay gap over 35 seconds requires fresh position/facing
verification and calibration before physical work. GPS cannot establish heading.
Interrupted moves need verified before/after reconciliation; uncertain digs,
transfers, drops, paid scans or swaps also need inventory/equipment reconciliation.
Coordinate calibration alone cannot repair item accounting.

Keep `relay-navigation.json`, all other private journals/configuration and their
`.tmp`/`.bak` files intact. Never delete state to retry work, or copy another
turtle's journal/credentials. Corrupt/mismatched state fails explicitly.

Closing the browser/PC dashboard does not cancel work. Minecraft, loaded turtle
chunks and Azure must remain available; cloud hosting cannot keep Minecraft running.

## Runtime updates

CMS **Update** installs only verified, commit-pinned releases. Backend deployment,
runtime publication and device installation are separate operations.
**Up to date** compares against the latest published runtime, not local source.

Idle clients can update. Maintenance-capable clients may also retain a paused
mining mission safely at verified home: empty return route, no unresolved action
or cancellation, no owned output, and only unchanged reserved supplies/parked
scanner in inventory. Both coordinator and runtime check readiness.
Ordinary Reboot still blocks retained mining.

Updates preserve mission/frontier/accounting journals and require the target
version on a new startup for completion. Verify/calibrate afterward and explicitly
Resume; updates never automatically restart physical work.
Older clients without this maintenance capability need an operator-led one-time
installer run at safely returned/deposited/paused home, preserving all journals.
Do not bypass their dashboard update gate or install unpublished code by assumption.

Verified obsolete releases are pruned on updates, retaining active/rollback code,
private state and unverified directories. Routine updates do not replace the
stable launcher. Failed download/hash/syntax checks retain the previous release.
Survey releases add verified `survey.lua` and manifest `survey_protocol:1`.
New updaters retain five-file rollback compatibility and reject a survey-retaining
upgrade to a release without that protocol. Older five-file-only updaters reject
the new six-file manifest directly. Published releases include a commit-pinned
five-file compatibility bridge; CMS Update installs that first, confirms its new
startup at the exact verified bridge commit, then installs the approved full release.
Both steps verify the normal allowlist, hashes, sizes and syntax and preserve
private journals. This takes two restarts; it never resumes physical work.
Retained paused missions still require fresh CMS position/facing verification
between steps before the second update can pass normal maintenance checks.
The bridge manifest declares `update_manifest_protocol:2`; compatibility is
bound to that verified commit, independent of scanner equipment. This avoids
adding telemetry bytes to already tightly bounded mining reports.
Publishing alone never queues an update.

## Development and distribution

- [turtle/](turtle/) contains relay, navigation, survey, updater, launcher and standalone tracker.
- [operator/](operator/) is reserved; no operator application is included.
- [publish-runtime.cjs](tools/publish-runtime.cjs) builds the fixed-file Pages artifact.

New physical modules must reuse `navigation.execution(deps)`, one-action steps,
intent/outcome journals and shared cancellation boundaries. This is not an
automatic plugin framework: coordinator, relay dispatch, maintenance and tests
must be integrated explicitly. The historical builder is not migrated.

The optional [tracker](turtle/tracker.lua) writes local `turtle-dashboard.json`
every five seconds plus GPS time. It never moves or uploads telemetry; it is not
the managed relay. `relay --once` performs a diagnostic exchange and may execute
one authorised navigation action: it is **not a dry run**.

Pages uses the **Publish runtime programs** Actions workflow. Only explicitly
allowlisted files are published; runtime versions are source commits with
LF-normalised bytes and size/SHA256 manifests. Hashes detect corruption, not an
independently compromised publishing account.

Never commit endpoints, tokens, private journals, telemetry, world files or
personal configuration. Pages is static distribution, not a telemetry receiver.
CC host rules cannot restrict repository paths under `praxsta.github.io`.
