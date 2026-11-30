# Last Stand at Number 37 (Godot edition)

A Godot 4.3 port of the zombie game at jonbaglow.co.uk/zombies/. The original three.js version is untouched.

Play it at https://jonbaglow.co.uk/zombies-godot/ (the web build lives in `docs/` and is served by GitHub Pages).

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
`godot --headless --fixed-fps 60 --quit-after 3600 -- --autotest` runs a bot that aims and fires and prints the game state every 5 seconds. In a browser, add `#autotest` to the URL.
