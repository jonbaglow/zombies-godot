# Last Stand at Number 37 (Godot edition)

A Godot 4.3 port of the zombie game at jonbaglow.co.uk/zombies/. The original three.js version is untouched.

## Open it
1. Install Godot 4.3 (standard version, not .NET) from godotengine.org.
2. Open Godot, choose Import and pick `project.godot` in this folder.
3. Press F5 to play.

## What's in here
- `main.gd`: the whole game (player, guns, zombies, rounds, perks, crate, power-ups, sound, HUD, touch controls).
- `assets/house.glb`: the house, exported from the 3D model. Meshes named `C_...` get collision automatically.
- `export_presets.cfg`: a Web export preset (no threads, so it runs on any static host).

## Export for the web
Project > Export > Web > Export Project, into an empty folder. Upload the whole folder to any static host.
`index.wasm` is about 35MB (8MB gzipped), which is over Cloudflare's 25MB per-file limit for Workers and Pages,
so it needs R2, GitHub Pages or another host that allows bigger files.

## Controls
Desktop: WASD move, Shift run, mouse look, click fire, R reload, E use (hold to rebuild boards), Q swap, V knife.
Phone: left side moves, right side looks, on-screen buttons for the rest.

## Testing without a screen
- `godot --headless --fixed-fps 60 -- --scenario` runs 55 scripted checks: every room reachable on foot, the stairs, every wall buy, perk, upgrade, the crate, power-ups, all six guns, reloads and zombies finding you upstairs.
- `godot --headless --fixed-fps 60 --quit-after 108000 -- --autotest --soak` plays 30 minutes with an invulnerable bot to catch late-game errors.
- `godot --headless --fixed-fps 60 --quit-after 3600 -- --autotest` plays normally and prints the state every 5 seconds.
- In a browser, add `#autotest` to the URL, or `#show1`, `#show2`, `#show3` for staged views.
