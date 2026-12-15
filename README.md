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

## Managed mining

The separately hosted CMS retains missions and coordinates the turtle through
authenticated HTTPS. The turtle reports progress while working and journals
each physical action locally. No arbitrary server-supplied Lua is executed.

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

## Pause, cancel and recovery

- **Return:** return along the retained route, deposit, then pause.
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
transfers, drops, scans or swaps also need inventory/equipment reconciliation.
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

## Development and distribution

- [turtle/](turtle/) contains relay, navigation, updater, launcher and standalone tracker.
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
