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
It supports ONLY text ping/pong and a harmless `wait_report` job lasting 1-300
work seconds, plus authenticated ComputerCraft label changes and reboot. It never moves,
digs, places blocks or executes downloaded commands.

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
may finish before cancellation arrives. This is not a builder or mining executor.
Do not delete or edit progress files while a job is active. `.tmp`/`.bak` files
support checkpoint recovery and must also stay private. Corrupt/mismatched state
raises an explicit error rather than silently restarting a job.

When updating an existing client, stop it with Ctrl+T, back up only the old
program, download the new `relay.lua`, then run it again. Keep private config,
acknowledgement and job files intact. Existing startup programs that run the
relay do not need changing. No actual deployment URL or token is in this repo.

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
