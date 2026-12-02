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
