# 2026Minecraft

Reviewed CC:Tweaked programs for Minecraft turtles and operator computers.
This repository starts with fresh history and contains only programs intended
for public distribution. It does not contain a PC dashboard or legacy projects.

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

The first mining executor makes a horizontal 1x1 straight tunnel of length 1-16.
Start with **empty inventory**, sufficient fuel for the round trip, an equipped
pickaxe upgrade, and an inventory peripheral **directly below** the calibrated
start/home. A sword, scanner and modem are not required for navigation.
Only a small built-in vanilla stone/soil/ore allowlist may be dug; unknown blocks,
containers, fluids, protected blocks and unbreakable blocks stop the mission.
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
A reboot, or a relay communication gap exceeding 35 seconds, invalidates facing
and blocks movement even at a committed checkpoint. GPS can verify position,
not facing. Inspect the real turtle and issue a **new calibration** before a new
movement job. An interrupted/uncommitted action also marks position uncertain.
Do not delete state to retry a move. Corrupt state raises an explicit error.
Superseded task IDs remain recorded to prevent replay.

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
load from that same directory. The runtime advertises its installed commit/date
and update capability. In the private dashboard, **Update runtime** requires
confirmation and an idle device, verifies the complete new release, switches the
active pointer and restarts. Completion requires the target commit reporting
after restart. No movement/calibration is commanded.

Download/hash/syntax failures retain the previous active release and report an
explicit error. Interrupted pointer changes recover using the saved activation
files. Never delete/edit activation or update journals while an update is active.
Old releases are retained; free disk space is checked, not recovered by deleting
unrelated files. `relay --once` never installs or restarts for updates.

Movement pre-checks run both before queueing and on the turtle before execution.
Mining requires trusted coordinates, freshly calibrated cardinal facing, an
equipped diamond pickaxe, empty inventory, a home inventory below and enough fuel.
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
