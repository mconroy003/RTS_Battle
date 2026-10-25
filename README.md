# RTS Battle

> **Mobile branch.** This copy (`mobile` branch) is the touch-screen version: Mobile renderer,
> landscape, finger-sized HUD and touch controls. Open it with the *standard* Godot editor
> (`Godot_v4.7.2-stable_win64.exe`, not the .NET one). On a PC the mouse acts as a finger,
> so you can try the controls without a phone.
>
> **Touch controls:** tap a unit to select (double-tap: all of that type on screen) ·
> press and hold, then drag: box-select · tap the map: move / attack · one-finger drag: pan ·
> pinch: zoom · right-edge buttons: Army, Next country, groups 1–5 (hold to save, tap to
> select, tap twice to jump).
>
> **Android:** install the Godot export templates (Editor → Manage Export Templates),
> OpenJDK 17 and the Android SDK, set their paths in Editor Settings → Export → Android,
> then Project → Export → Android (preset included) or one-click deploy to a phone over USB.

A lightweight real-time strategy game in Godot 4: Warcraft III-style control with
Risk-style territory. No base building or workers: capture countries by holding units
inside their borders, earn gold from the land you hold and from kills, and train
troops at any country you own. Coastal countries have ports for sloops and galleons.

- 2-8 players, teams or free-for-all, against people or computer players
- One player hosts (the host is the server); friends join by IP
- Map editor: paint land and sea, place countries, save, and play your maps

## Running it

1. Install **Godot 4.7** (the standard or .NET build both work; the game is GDScript).
2. Open this folder in Godot and press **F5**.

## Project layout

| Folder | What's in it |
|---|---|
| `scripts/sim/` | Game rules (`simulation.gd`), maps (`map_def.gd`), units, AI. No rendering, so the host can run it and clients mirror it. |
| `scripts/net/` | Lobby, networking, and the compact snapshot format sent to clients. |
| `scripts/game/` | The match scene: input, selection, control groups, effects. |
| `scripts/view/` | 3D visuals: terrain, units, buildings, camera, particle effects. |
| `scripts/ui/` | Menus, HUD, minimap, map editor. |
| `scripts/map/` | The editable built-in map scene (`maps/world.tscn`) and saved-map storage. |
| `assets/` | Third-party models, sounds, music and font (see [CREDITS.md](CREDITS.md)). |
| `tests/`, `tools/` | Rules tests, a multiplayer/screenshot harness, and an AI match simulator. |

## Tests

```
Godot_console --headless --path . -s res://tests/test_simulation.gd
```

## Credits

All art and audio are CC0; the title font is under the SIL Open Font License. See
[CREDITS.md](CREDITS.md).
