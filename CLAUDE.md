# Night Thief (working title)

A Roblox game with two modes that share cars, parts and currency.
Full plan: https://claude.ai/artifact/6ymAvNxVKMxUTFTupd9ZVy

## Modes
- **Loot & Run** ("Tow & Strip", redesigned 2026-11-27; the old truck/shelf loop was too close
  to another game): up to 8 players, each with a garage on its own pad scattered around a toy valley
  between two mountain ranges (owner's choice 2026-11-27, replacing the terraced hill): the truck road
  runs down the valley floor from the depot at the high end, side roads switch back up both mountains
  to lookouts. Everyone drives their own car. Loot is found around the valley (part crates, scrap
  heaps to smash, a junk-balloon drop every few minutes, rarer up the mountains), a delivery truck with crate carts winds down one of four routes (ram a cart to
  tip its crate, ram its hitch to unhook it and it rolls downhill), and loot rides on the car's roof
  rack; big prizes are wrecks towed home on a rope (winch posts help up steep roads). Ramming
  another car knocks its loose cargo off for anyone to grab, and can snap a tow rope. At the garage,
  wrecks are stripped for parts, parts are bolted on (the car changes and gets faster), spares are
  sold. Full cars are signed onto the Lot; signed cars move the garage through Garage Decades.
- **Night Run**: a comedy co-op road trip; a crew of 1-4 drives the leader's car for 10 nights.
  At night a danger meter fills while the car is slow; mornings are for looting stops and
  landmarks. The plan adds bandits, weather and camping.

## Rules that must always hold
- All Cash, Chrome, purchases, bolting and stealing are decided on the server.
  Never trust values sent from the client; check distance and timing server-side.
- Two currencies: Cash (everyday) and Chrome (premium). Neither can be stolen or traded.
- Only loose cargo riding on a car (and a towed wreck) can be taken, by ramming. Bolted parts,
  anything inside a garage, Lot cars, Pit parts, currency and the car itself never can.
- Every gameplay perk sold for Robux must also be earnable with Chrome.
- Content must stay at a Mild rating: no weapons, blood, shown deaths or betting.
- Paid random items need odds shown and a PolicyService check
  (ArePaidRandomItemsRestricted). Restricted players get fixed-price items instead.
- Nothing may depend on chat. Must run at 30 fps on a mid-range phone.
- Original car designs and names only. No real brands or logos.
- Never copy another game's mechanics, structure or words (the owner's number 1 rule): no
  "rebirth", "fuse", "secret" etc. Our words: sign a car, Garage Decades, Rebuild, Midnight.

## Code layout (synced into Studio by Rojo)
- `src/shared`  -> ReplicatedStorage.Shared   (config and shared modules)
- `src/server`  -> ServerScriptService.Server (game logic)
- `src/client`  -> StarterPlayerScripts.Client (HUD and input)
Maps and models are built in Studio with Team Create, not stored in this folder.

## Current state
Tow & Strip plays in Studio (2026-11-27: 175/176 models, cars face -Z, terrain built). The valley map,
the UI restyle (`src/client/Ui.luau`, `Config.Ui`) and the station effects (2026-11-27) only pass the
type checker, `rojo build` and the runnable checks. The plan's "Build order from here" (Launch
readiness) is the to-do list; take the next unfinished step. Studio-only `PhotoTour.client.luau`:
press P in Play for the plan's fixed screenshot angles (`Config.PhotoTour`). About 45 s after start
the server prints `[NightThief] Stand-ins` = every model asked for that never loaded.

Parts: `src/shared/Parts.luau`. Every part is `{Id, Slot, Rarity, Roll, Road?}`; Roll (0-1) is its
place in `Config.RollRanges`, shown as a grade C/B/A/S. Rarity 6 is Midnight (road chests only).

Loot & Run (server scripts in `src/server`):
- `Main.server.luau` builds the world: `HillMap.luau` lays out the valley (Terrain mountains along both
  long edges, valley floor stepping down from the north depot, main/east/river roads, a spur tunnel,
  the river and bridge, EastClimb/WestClimb switchbacks to Summit lookouts, no Grass near roads or
  pads) and every marker in the contract in `src/shared/HillLayout.luau` (routes, depot, river,
  winches, cable car, `Town.Spawns` with a Height attribute; `FloorAt`/`Natural`/`GarageBox`). Main
  then places the 8 garages on `HillLayout.GARAGE_SPOTS` (fixed scattered pads, shuffled per server;
  garages stay axis-aligned, Side = +-1 along X: drive-in bay, `Apron`, `GarageSpawn`, work light,
  markers `CarSpawn`, `LotArea`, `PitArea`) and the Scrapyard (`HillLayout.SCRAPYARD`). The old flat street/town is a Studio-only test track (`Config.Hill.Map = "TestTrack"`).
  Main also removes the place's own SpawnLocation, recolours the Baseplate and tidies every prompt
  (6 studs, line of sight; `LootPrompt`-tagged drive-time prompts keep their range) and billboard.
- `Truck.server.luau` + `src/client/Truck.client.luau` + `src/shared/TruckPath.luau`: the delivery
  truck. Server and clients sample the same deterministic path from the server clock (no per-frame
  replication); rams on carts are judged on the server; loose crates go to Loot through
  `src/server/LootEvents.luau`. `src/client/Markers.client.luau` draws edge pointers for anything
  tagged `TrackedTarget`. Self-check: `luau tests/truckpath_check.luau` (standalone Luau interpreter).
- `HillRides.server.luau`: the cable car (one car at a time, `Cars.SetHeld`).
- `Cars.luau` (+ `src/client/Cars.client.luau`): every player's drivable car, ramming detection
  (`Cars.Bumped`), wheels, body lean, lights, hill climbing (`Config.CarHill`: slower uphill and
  with a towed wreck's `TowMass`, auto-brake, gravel), falling (`Cars.Fell`), `Cars.SetHeld`, and
  the home arrow. `Driving.server.luau` spawns each owner's car at
  their garage with stats from bolted parts.
- `Loot.server.luau` (+ `src/client/Loot.client.luau`): crates, roof rack cargo, ramming cargo
  loose (fair-play rules: no rams on an Apron, a 5-minute shield in a player's first session, at
  most 3 parts lost per 10 minutes), unloading at home, scrap heaps, the junk balloon drop (its
  crate rolls downhill), towing (sets `TowMass`), winch posts, stripping wrecks, rarity beams,
  selling at the Scrapyard. Everything is in `workspace.NightThiefLoot`.
- `PlayerData.luau` is the only writer of Cash, Chrome, Scraps and perks and saves everything
  (DataStore `Config.Data.StoreName`); `leaderstats` only mirror it. Garages writes the part
  lists (Slots via SetSlot; Shelf, Lot, Pit, Decade directly).
- `Garages.luau`: ownership, carrying, timed bolting (swaps send the old part to the shelf). No Cash
  ticks in at home: Cash comes from selling, signing bonuses and Night Run.
  shelf, Pit, signing cars, the Lot, Garage Decades and income.
- `Shelf.server.luau`: safe shelf (put, grab, sell), swing tags, the upgrade arrow.
- `Scraps.server.luau`: workbench Build and Rebuild (3 same-slot parts into the next rarity).
- `Lot.server.luau`: Sign car, the Lot display and crusher, the Pit display, decade advance and looks.
- `Roadside.server.luau` (`Config.Roadside`, `src/shared/RoadsideRules.luau`, `tests/roadside_check.luau`): the
  four valley shops' drive-up jobs at `Town.Shops` markers: Nuts N Bolts buys one rotating slot's rack cargo at 2x
  (sold by Loot via `LootEvents.SellCargo`), Pie Hill speed pie and Hubcap Hut grippy tyres (`Cars.SetBoost`),
  Paint Pot repaint (`Cars.SetColor`, saved as PlayerData `Paint`). Houses have yard CrateSpot/HeapSpots.
- `Shop.server.luau` + `src/client/Shop.client.luau`: perks for Chrome. Robux ids in
  `Config.Shop` are 0 (not for sale) until the passes and products exist.
Not yet built: player-typed car names, taking parts out of the Pit, choosing which parts a
Rebuild uses, chassis tiers, drag strip, daily rewards, tutorial, Vietnam profile switch.

Night Run (same place for now, in a zone at `Config.NightRun.ZoneOrigin`), a comedy road trip:
`NightRun.server.luau` runs crew lobbies (1-4), the car (stats from the leader's part rolls),
fuel, damage and failures, morning stops (fuel, kits, Cash, Scraps; no parts), 1-2 landmarks per
run with per-player road chests (road parts kept only at the summit), the ramp, the "bandits"
danger meter and payouts; `src/client/NightRun.client.luau` is its HUD and audio. Remote contract
at the top of the server file. Not yet built: bandits, weather, camp or push on, checkpoints,
roof rack, its own place, revive, idle rule.

`src/client/ModeSelect.client.luau` shows the two modes and the crew lobby.
`src/shared/Look.luau` applies and blends lighting from `Config.Looks`. `src/shared/Assets.luau`
looks up real models, skies and sounds by name in `ReplicatedStorage.Assets`; every use falls
back to the block-built version. `src/server/AssetLoader.luau` fills that folder at startup from
the artist's uploads (`AssetIds.json`, `FinishAssets.luau`: copies of the artist's files,
re-copy after each delivery, never edit; the game copy sets FLIP_FRONT = true). Round 3 art
(2026-11-27) is wired: PlayerCar + Part<Slot> tiers in Cars.luau (`Cars.SetParts`), GarageDecade1-6 and
Crusher in Main/Lot/Shelf, loot models in Loot.server, RoadChest/landmarks/props in NightRun; art tunables
in `Config.CarArt`, `GarageArt`, `LootArt`, `NightRunArt`. Lighting.Technology is Future (`default.project.json`).
Round 4 art (2026-11-27, the artist's `HANDOFF-round4.md`) is wired: HillMap places road tiles only where
the rise matches the tile (one collider set per cell; invisible walls back the low tile barriers; route
points follow the tiles' eased profile and arcs), shops/houses, windmill, radio mast, route signs,
DepotGate in `Hill.Depot`; `Garages.luau` has the station art helpers (PlaceArt,
Light, Pose, Drive, HideCovered) used by Main/Lot/Scraps/Shelf for StationShelf/Bench/Lift/Pit/ScrapChute,
DecadeSign/GarageDress (swapped with the decade), LotBay(Locked) and TagSwing; the lift is visual only
(PlatformCollider destroyed); the Scrapyard model replaces the block building. Truck.client draws the
three trucks (+_LOD past `Config.Truck.LodDistance`), CrateCart paint schemes and lamps; Truck.server runs
the depot door. HillRides: cabin sways about Grip, only the gates swing, stations' barrier/lamps, towers
scaled to the cable. Parked: Hauler/Tank (no chassis tiers), DragStrip, RoofRackM/L, TowWreckTiered,
GoldenWreck, TagSticker/Plaque, junction/river/gravel/jump/wash tiles, terrace-wall dressing, windmill spin.
Map art is ~152k triangles (budget ~175k): add nothing more without StreamingEnabled or LODs.
Garage stations also have code-built accents (`Config.GarageArt.Accents`): bench sparks, SELL sign and
coin burst, next-decade poster, pit stand light. Terrain.Decoration cannot be set by scripts (untick it
in Studio).

## Checking code
No Studio here. Type-check with (Git Bash):
`rojo sourcemap -o "$TEMP/nt-lsp/sourcemap.json" && luau-lsp analyze --sourcemap="$TEMP/nt-lsp/sourcemap.json" --definitions="$TEMP/nt-lsp/globalTypes.d.luau" src`
(`globalTypes.d.luau` comes from the luau-lsp repo's `scripts/` folder.)
Runnable checks (standalone Luau interpreter, Python 3):
- `luau tests/truckpath_check.luau` (truck path maths)
- `python tests/savecheck.py <path to luau>` (PlayerData save/load self-test)
- `python tests/hillcheck.py src/server/HillMap.luau src/shared/HillLayout.luau [luau]` (map layout: grades,
  overlaps, road and pad heights against the terrain, garage gaps, loot spots; prints what it checked)
- `powershell -File tools/grab-tour.ps1 -OutDir <folder>` (saves a Studio window shot at each PhotoTour stop; run it, then press P in Play)
- `python tests/uicheck.py src/client/Ui.luau <luau> <scratch .luau>` (HUD/menu layout on 4 screen sizes)

## Conventions
- Luau, tabs, PascalCase for modules and functions, camelCase for locals.
- Tunable numbers live in `src/shared/Config.luau`, not in scripts.
