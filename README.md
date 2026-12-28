# Race League

**A complete racing championship system for Garry's Mod.** Build a track in minutes, then run practice, qualifying and races with live timing, pit stops, tire wear, flags, penalties and Push to Pass, all from an in-game menu.

Interface in **English** and **Brazilian Portuguese**, chosen by each player.

<!-- Add a screenshot or GIF here: ![Race League](docs/screenshot.png) -->

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Default keys](#default-keys)
- [Sessions and standings](#sessions-and-standings)
- [Building a track](#building-a-track)
- [Pit stops and tires](#pit-stops-and-tires)
- [Push to Pass](#push-to-pass)
- [Flags and penalties](#flags-and-penalties)
- [HUD](#hud)
- [Commands](#commands)
- [Settings (ConVars)](#settings-convars)
- [Saved data](#saved-data)
- [Adding a language](#adding-a-language)
- [Reporting bugs](#reporting-bugs)

## Features

- **Three session types:** practice, qualifying and race, for up to 32 drivers.
- **Races by laps or by time.** Timed sessions finish with a last lap that has no time limit.
- **Track builder:** place up to 4 checkpoints per map by clicking both edges of the road.
- **Live timing:** current, last and best lap, gaps and a track record for each map.
- **Three standings styles:** a basic list, a modern timing tower and a classic TV-style strip.
- **Pit lane** with a speed limiter and an automatic pit slot for every driver.
- **Pit stops:** change individual tires, refuel, repair the car or serve a time penalty.
- **Tire wear** that affects the real grip of each wheel.
- **Push to Pass** with limited uses, duration, cooldown and extra power.
- **Yellow flag** that tells each driver exactly who to stay behind.
- **Penalties:** time, positions, drive-through and disqualification.
- **Driver numbers, three-letter tags and a custom logo** for the timing tower.
- **Open or invite-only sessions.**

## Requirements

- Garry's Mod, on a dedicated or listen server
- [simfphys](https://steamcommunity.com/sharedfiles/filedetails/?id=771487490) for everything that changes the car: tire grip, pit stops, the pit lane limiter and Push to Pass

Race League doesn't modify any simfphys files.

## Installation

1. Download this repository.
2. Copy the `race_league` folder to `garrysmod/addons/`. The result should look like this:

   ```
   garrysmod/addons/race_league/
   ├── lua/
   └── materials/
   ```

3. Restart the server or reload the map.

Players don't need to install anything. The server sends them the Lua files.

If you are upgrading from version 1, delete the old folder first.

## Quick start

You need to be an admin to set up a session.

1. Type `!race` in chat to open the menu.
2. In the **Track** tab, get the checkpoint tool and create your checkpoints. The first one is the start/finish line.
3. In the **Setup** tab, choose the session type and its length.
4. Drivers join from the **Race** tab or by typing `!join`.
5. Start the session from the **Race** tab.

A pit lane is optional. See [Pit stops and tires](#pit-stops-and-tires).

## Default keys

| Key | Action |
|---|---|
| `M` | Open or close the pit menu |
| Arrow keys | Up/down select an item in the pit menu, right turns it on, left turns it off |
| `P` | Turn Push to Pass on or off |
| Not set | Open the race menu (choose a key in the **Options** tab) |

You can change the `M` and `P` keys in the **Options** tab.

## Sessions and standings

| | Practice | Qualifying | Race |
|---|---|---|---|
| Length | 1 to 180 min | 1 to 180 min | 1 to 99 laps, or 1 to 180 min |
| Sorted by | Best lap | Best lap | Checkpoint passing order |
| Winner | Fastest lap | Fastest lap takes **pole position** | First in the final classification |

**Race order.** The driver who has passed more checkpoints is ahead. If two drivers have passed the same number, the one who crossed the last one first is ahead. Positions only change when someone crosses a checkpoint. Before the first checkpoint, the order is the starting grid.

**Last lap.** When the clock reaches zero, the last lap begins and each driver finishes on crossing the line. There is no time limit to complete it. Admins can choose to stop the session as soon as time runs out instead.

**Leaving a session.** A driver who retires or disconnects from a race is marked `DNF`. In practice and qualifying, they keep their best time.

Qualifying announces the starting grid in chat. Drivers line up on the track themselves.

## Building a track

1. Open the **Track** tab and get the checkpoint tool, or run `rl_tool`.
2. Stand behind the line, **facing the direction of the race**.
3. Left-click one edge of the road, then the other. An arrow previews the direction.
4. Repeat for the next checkpoints.

Right-click or `R` cancels the first point. In the **Track** tab you can delete a checkpoint or invert its direction.

A lap runs through the checkpoints in order and ends back at checkpoint 1. Checkpoints are saved per map and are hidden while a session is running.

## Pit stops and tires

### Setting up the pit lane (admin)

In the **Pit** tab, create:

1. **The entry and exit lines.** The speed limit applies between them.
2. **The pit row.** Click where slot 1 begins, then click to set the direction.

The row grows automatically, with one slot per registered driver. By default each slot is 200 × 200 units with a gap of 50, so five drivers need a row of 1250 × 200. You can change the slot order before the session starts.

### Making a pit stop (driver)

1. Press `M` and choose what to do. The menu shows the estimated time.
2. Enter the pit lane and stop inside **your own** slot.
3. The work starts automatically and the car is held in place until it is done.

| Item | Default time |
|---|---|
| Each tire | 3 s |
| Fuel | Up to 8 s, depending on how much is missing |
| Repair | Up to 10 s, depending on the damage |
| Time penalty | The length of the penalty, served before any other work |

Refueling requires simfphys fuel to be enabled (`sv_simfphys_fuel 1`).

### Tire wear

Each tire wears separately. Speed wears tires, and sliding, locking the brakes or spinning the wheels wears them much faster. A set lasts about 8 minutes at normal race pace. Grip drops slowly at first and faster near the end, down to 55% on a fully worn tire.

## Push to Pass

Push to Pass gives the engine extra power for a short time.

- By default each driver has **5 uses** of **15 seconds**, with a **120-second** cooldown and **10 extra horsepower**.
- Pressing the key again ends it early. It still counts as a use.
- It doesn't work in the pit lane or during a pit stop.

10 hp is a small boost for a powerful car. Try 30 to 60 hp if you want a stronger effect.

<details>
<summary>Showing Push to Pass on a custom HUD</summary>

Race League doesn't draw its own Push to Pass indicator. It sets three networked variables on the player that your HUD can read:

| Variable | Meaning |
|---|---|
| `SimHUD_PushActive` | Push to Pass is on |
| `SimHUD_PushValue` | Uses left |
| `SimHUD_PushLocked` | It can't be used right now |

</details>

## Flags and penalties

### Yellow flag

An admin can call a yellow flag from the menu or with `!yellow`, with an optional reason. During a race, each driver on track sees a notification such as:

> **STAY BEHIND**
> **Luiz Pedro**
> **#21**

- If the driver ahead enters the pits or is out of the race, the notification moves to the next driver on track.
- The leader only sees **SLOW DOWN**.
- `!green` clears the track.

### Penalties

Admins apply penalties in the **Flag & Penalties** tab, during a race or after it unless noted.

| Penalty | Effect |
|---|---|
| Time | Adds 1 to 600 seconds to the final time. The driver can serve it in the pits instead |
| Position | Drops the driver 1 to 20 places |
| Drive-through | The driver must go through the pit lane without stopping. During a race only |
| Disqualification | Removes the driver from the session, marked `DSQ` |

A drive-through must be served within 3 laps, or it becomes a 20-second penalty. Pit stops are blocked until it is served. Time and drive-through penalties only exist in races.

## HUD

Each player chooses a standings style in the **Options** tab:

| Style | Description |
|---|---|
| Basic | A compact list with up to 8 lines |
| Stock Car | A timing tower with logo, flag status, tag, car number and gap |
| Old Stock | A strip across the top of the screen, with animated position changes |

Drivers also see their lap times, tire condition, fuel, car health and the next checkpoint. Players who aren't racing can turn on the spectator HUD.

Admins set car numbers (0 to 999), tags and the tower logo in the **Scoreboard** tab. The logo can be an `https://` link to a PNG or JPG of up to 2 MB. Each player's game downloads the image from that address, so use a host you trust.

## Commands

### Chat

| Command | Portuguese | Who | Action |
|---|---|---|---|
| `!race` | `!corrida` | Everyone | Open the menu |
| `!join`, `!accept` | `!entrar`, `!aceitar` | Everyone | Join the session or accept an invite |
| `!leave` | `!sair` | Everyone | Leave the session |
| `!pit` | `!pit` | Drivers | Open or close the pit menu |
| `!yellow [reason]` | `!amarela [motivo]` | Admin | Call a yellow flag |
| `!green` | `!verde` | Admin | Clear the yellow flag |

### Console: players

| Command | Action |
|---|---|
| `rl_menu` | Open or close the menu |
| `rl_join` / `rl_leave` | Join or leave the session |
| `rl_pit_menu` | Open or close the pit menu |
| `rl_p2p` | Turn Push to Pass on or off, for example `bind x rl_p2p` |
| `rl_language [en\|pt]` | Change the language. Without a value, opens the language picker |

### Console: admins

Everything here can also be done from the menu.

| Command | Action |
|---|---|
| `rl_session <practice\|qualifying\|race>` | Set the session type |
| `rl_laps <1-99>` | Set the number of laps |
| `rl_tool` | Get the checkpoint tool |
| `rl_cp <1-4> [width] [height]` | Create a checkpoint where you are standing |
| `rl_cp_remove <1-4>` | Delete a checkpoint |
| `rl_clear` | Delete all checkpoints |
| `rl_pit_clear` | Delete the pit entry, exit and row |
| `rl_save` | Save the track |
| `rl_record_reset` | Delete the track record |

## Settings (ConVars)

### Server

The menu covers these settings too.

| ConVar | Default | Range | Description |
|---|---|---|---|
| `rl_countdown` | 5 | 3–15 | Countdown before the start (s) |
| `rl_gate_height` | 400 | 100–2000 | Minimum height of new checkpoints (units) |
| `rl_logo` | empty | | Tower logo: `https://` link or material path |
| `rl_pit_speed` | 60 | 20–200 | Pit lane speed limit (km/h) |
| `rl_pit_tire_time` | 3 | 0.5–30 | Time to change each tire (s) |
| `rl_pit_fuel_time` | 8 | 0–60 | Time to fill an empty tank (s) |
| `rl_pit_repair_time` | 10 | 0–60 | Time to repair a fully damaged car (s) |
| `rl_pit_slot_length` | 200 | 100–600 | Pit slot length (units) |
| `rl_pit_slot_width` | 200 | 100–600 | Pit slot width (units) |
| `rl_pit_slot_gap` | 50 | 0–200 | Gap between pit slots (units) |
| `rl_tire_wear` | 1 | 0–1 | Turn tire wear on or off |
| `rl_tire_life` | 8 | 1–60 | How long a set of tires lasts (min) |
| `rl_tire_mingrip` | 55 | 20–95 | Grip left on a fully worn tire (%) |
| `rl_dt_laps` | 3 | 0–10 | Laps to serve a drive-through (0 = no deadline) |
| `rl_dt_time` | 20 | 0–120 | Seconds added if a drive-through isn't served |
| `rl_p2p_enabled` | 1 | 0–1 | Turn Push to Pass on or off |
| `rl_p2p_count` | 5 | 1–99 | Push to Pass uses per driver |
| `rl_p2p_duration` | 15 | 1–120 | Duration of each use (s) |
| `rl_p2p_cooldown` | 120 | 0–600 | Wait after each use (s) |
| `rl_p2p_hp` | 10 | 1–300 | Extra horsepower |

### Client

| ConVar | Default | Description |
|---|---|---|
| `rl_lang` | `en` | Language: `en` or `pt` |
| `rl_lang_set` | 0 | 1 = language already chosen, so the picker doesn't open again |
| `rl_hud_style` | 0 | Standings style: 0 = Basic, 1 = Stock Car, 2 = Old Stock |
| `rl_hud_standings` | 1 | Show the standings |
| `rl_hud_strip_time` | 6 | Old Stock style: seconds before scrolling to the next group of drivers |
| `rl_hud_all` | 0 | Show the race HUD while spectating |
| `rl_flag_pos` | 0 | Yellow flag banner: 0 = top left, 1 = bottom of the screen |
| `rl_invite_automenu` | 1 | Open the menu when you receive an invite |
| `rl_menu_key` | 0 | Key code for the race menu (0 = none) |
| `rl_pit_key` | `M` | Key code for the pit menu |
| `rl_p2p_key` | `P` | Key code for Push to Pass |

The console help text for these ConVars is in Portuguese.

## Saved data

Checkpoints, the pit lane and the track record are saved for each map. Car numbers and tags are saved by SteamID in `garrysmod/data/race_league/drivers.json`.

## Adding a language

The Portuguese text in the code is the translation key.

1. Copy `lua/rl_race/sh_lang_en.lua` and translate the values into a new `RL.Tr.<id>` table.
2. Register the language in `RL.Languages`, in `sh_lang.lua`.
3. Draw its flag in `RL.DrawFlag`, in `cl_lang.lua`.
4. Include the new file in `lua/autorun/rl_race_league.lua`, next to `sh_lang_en.lua`.

Text without a translation is shown in Portuguese.

## Reporting bugs

Open an issue with:

- what you did and what happened
- any red errors from the console
- the map, the vehicle and whether the server is dedicated or listen
