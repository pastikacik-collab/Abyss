# Game modes and Team Deathmatch: plan

Branch: `feat/game-modes` (from `main` once `feat/firearm-mechanics` is merged).

Goal: a game mode system with one real mode for now, **Team Deathmatch**. It plays in rounds, like
CS but with no bomb: Red against Blue, each team starts in its own spawn zone, a freeze countdown
starts every round, and a round ends when one team is wiped out or the round timer runs out. The
first team to win a set number of rounds wins the match. The admin (`Vamex1`) sets this up on a
match settings screen.

Everything that changes the game runs on the server, as it does today. Clients only send requests
and draw what the server tells them.

## How it plays

1. **Warmup.** When the server starts, nobody is on a team yet and the game plays like today's
   playtest (free respawns, no rounds). The admin opens **Match settings** from the pause menu,
   picks Team Deathmatch, sets the options and presses **Start match**.
2. **Teams.** The server splits players into Red and Blue (balanced by count; the admin can move
   people before starting). Each player's body takes their team colour: red or blue, nothing else.
3. **Freeze time (default 10 s).** Everyone respawns at full health with a fresh loadout, at a
   marker in their team's spawn zone. Players can look around and switch weapons, but cannot move,
   fire or throw. A big countdown sits in the middle of the screen.
4. **Live round (default 1:55).** The round timer counts down at the top of the screen. A player
   who dies stays dead until the next round (CS style). After a 2 s death pause they **spectate a
   living teammate** (see Spectating below).
5. **Round end.** The round is over when:
   - one team has nobody alive: the other team wins the round;
   - the timer runs out: the team with more players alive wins; if both have the same number, the
     round is a draw and nobody scores;
   - both teams die at the same moment (for example one grenade): a draw.
   A banner shows "RED WINS THE ROUND" for 5 s, then the next freeze time starts.
6. **Match end.** The first team to reach the rounds-to-win number (default 8) wins. If the round
   limit (default 15) is reached first, the team with more round wins takes the match, or it is a
   draw. A "RED WINS THE MATCH" screen and the full scoreboard show. The admin can restart the
   match or return to warmup.

### Spectating

- Dead players watch **teammates only**, so a dead player can't call out enemy positions from the
  enemy's view.
- The view is a third-person camera behind and above the teammate, turning with their aim.
- **Left click** goes to the next living teammate and **right click** to the previous one. The
  name of the player being watched shows at the bottom of the screen.
- If the watched teammate dies, the camera moves to the next living one after a 1 s pause. If no
  teammate is alive, the camera stays where it is until the round ends.
- A player who joins mid-match spectates their team the same way until the next freeze time.
- Spectating ends when the next freeze time starts and the player respawns.

### Half time

- When half the round limit has been played (after round 7 of 15 by default), the teams swap spawn
  zones: Red starts where Blue did and the other way round.
- Teams keep their colour, players and round score. Only the spawn zone changes.
- The round end banner says "HALF TIME: SWITCHING SIDES" and the delay is 5 s longer.
- It's a setting ("Swap sides at half time", on by default). With an even round limit, the swap
  happens after round limit ÷ 2.

### Scoreboard (Tab)

- Header: `RED 5 : 3 BLUE`, `Round 9 / 15`, round time left.
- Two columns, Red and Blue. Each row shows name, kills, deaths, and a dead marker for players who
  are dead this round. Rows are sorted by kills.
- Kills and deaths already exist; they now carry over across rounds and reset when a match starts.

### HUD (always on during a match)

- Top centre: `RED 5   1:23   3 BLUE`.
- Centre: the freeze countdown (`3`, `2`, `1`, `GO`) and the round and match end banners.
- The existing `K / D` label stays.

### Match settings screen (admin only)

| Setting | Default | Range |
| --- | --- | --- |
| Mode | Team Deathmatch | Sandbox (today's playtest), Team Deathmatch |
| Rounds to win | 8 | 1–30 |
| Round limit | 15 | rounds to win × 2 − 1, at least |
| Round time | 115 s | 30–600 s |
| Freeze time | 10 s | 0–30 s |
| Round end delay | 5 s | 2–15 s |
| Friendly fire | On | On / Off |
| Team kill penalty | −1 kill | On / Off |
| Auto-balance teams on join | On | On / Off |
| Swap sides at half time | On | On / Off |

It also has a player list with **Red / Blue / Spectate** buttons per player, **Shuffle teams**,
**Start match**, **Restart match** and **End match (back to warmup)**.

Settings are applied when the admin presses Start or Restart, never in the middle of a round, so a
round never changes its rules halfway through.

## Building blocks

### Match core (`scripts/match/`)

| Piece | What it is |
| --- | --- |
| `game_mode.gd` (`class_name GameMode`, `extends Node`) | Base class for modes. The server calls its hooks: `on_match_started`, `on_player_joined(peer_id)`, `on_player_left(peer_id)`, `on_player_killed(victim_peer_id, killer_peer_id)`, `can_damage(attacker_peer_id, victim_peer_id) -> bool`, `can_move(peer_id) -> bool`, `can_use_items(peer_id) -> bool`, `get_spawn_position(peer_id) -> Vector3`, `get_team_color(team_id) -> Color`. Default behaviour is today's playtest. |
| `sandbox_mode.gd` | Today's behaviour wrapped as a mode: free respawns, the zone and the test extraction point. Used for warmup and as the "Sandbox" choice. |
| `team_deathmatch_mode.gd` | The round state machine (below), team lists, round scores and round-end checks. |
| `match_settings.gd` (`class_name MatchSettings`, `extends Resource`) | The table above as typed exports, plus `to_dict()`, `from_dict()` and `clamp_values()` so it can travel by RPC and be checked on the server. Replaces `MatchRules` (only `maximum_players` and `team_size` are used today; fold them in). |
| `team.gd` (`class_name Team`) | `enum Id { NONE = -1, RED = 0, BLUE = 1 }`, names and colours. |
| `MatchDirector` (existing) | Holds the active `GameMode` and forwards its current callers (`eliminate_player`, `remove_player`, `register_player`) to it, so `CombatService`, `ZoneController` and `BotController` keep working unchanged. `get_team_for_player` comes from the mode. |

### Team Deathmatch round state machine

```
WARMUP ─(admin Start)─▶ FREEZE ─(freeze time)─▶ LIVE ─(team wiped / timer)─▶ ROUND_END
                          ▲                                                    │
                          └──────────────(next round)──────────────────────────┤
                                                                               ▼
                                                   MATCH_END ◀─(rounds to win / round limit)
MATCH_END ─(admin Restart)─▶ FREEZE      MATCH_END / any phase ─(admin End)─▶ WARMUP
```

The server keeps one timer (`phase_ends_at_msec`) and checks it in `_physics_process`. On every
phase change it sends one reliable RPC, `receive_match_state(state: Dictionary)`, to all peers:
phase, round number, round limit, team scores, seconds left, and the last round's winner. Clients
count the seconds down locally; there is no per-frame time sync. A late joiner gets the current
state when the server accepts their name.

Round start (FREEZE):
1. Reset every player on a team with `PlayerRegistry.respawn_peers`, passing team spawn
   positions instead of random ones. This already resets health, body parts and loadout.
2. Lock movement and item use until LIVE (see Player).
3. Free all thrown grenades and smoke clouds left over from the last round.

During LIVE, after every kill and every disconnect, `check_round_end()` counts living players on
each team.

### Spawn zones (`scripts/world/spawn_zone.gd`, map nodes)

- `SpawnZone` (`extends Node3D`) with `@export var team: Team.Id` and `@export var size`. Its child
  `Marker3D`s are the spawn points; a flat strip in the colour of the team spawning there marks
  the zone on the ground while a team mode runs.
- In `game_root.tscn`: `World/SpawnZones/RedSpawn` and `World/SpawnZones/BlueSpawn` on opposite
  sides of the map, 5 markers each (enough for 5v5; extra players get spread out inside the zone's
  box). The existing `World/Players/Spawns` markers stay for Sandbox.
- `PlayerRegistry.get_team_spawn_positions(team, count) -> Array[Vector3]` picks distinct markers
  from that team's zone. `get_spawn_markers()` must stop picking up spawn-zone markers for Sandbox
  (it searches every `Marker3D` under `Players` today; the zones live outside `Players`, so this
  holds as long as they stay outside).

### Player (`scripts/player/`)

| Change | Why |
| --- | --- |
| `PlayerRegistry.spawn_player` / `respawn_peers` take `team_id` and `color` from the mode instead of `floori(slot / 4)` and `PLAYER_COLORS`. | Teams and team colours come from the mode. |
| New synced flag `movement_locked: bool` on `player_controller.gd`, set by an `@rpc("authority", "call_local", "reliable")` call. The server ignores movement and jump input while it is set; the client zeroes its own input too, so there is no rubber-banding. | Freeze time. |
| `EquipmentController` / `Firearm` / `GrenadeThrower` server handlers check `match_director.can_use_items(peer_id)` before firing or throwing. | No shooting during freeze. |
| In TDM the elimination screen shows only for the 2 s death pause, then hands over to the spectator camera. The admin self-respawn button is hidden in TDM. | Dead players stay dead until the round ends. |

### Spectator camera (`scripts/player/spectator_camera.gd`, client only)

- A `Camera3D` under `GameRoot` with a `SpringArm3D`, so it doesn't clip through walls. It
  follows the watched player's position and `server_aim_yaw`, both of which clients already get
  at 20 Hz. It needs no new network traffic.
- `get_spectate_targets() -> Array[CharacterBody3D]`: living players from `PlayerRegistry` with
  the local player's `team_id`, sorted by `peer_id`, so left and right click go through them in
  the same order every time.
- It only runs while the match state says TDM and the local player is dead. It turns itself off at
  FREEZE and gives `camera.current` back to the player's own camera.
- The server doesn't need to know who is watching whom. Clients already have every player's
  position, so the view gives away nothing they don't already have. The teammates-only rule is
  for fair play (no watching enemies), not security.

### Half-time swap

- `TeamDeathmatchMode` keeps `team_zone: Dictionary[Team.Id, SpawnZone]`. Half time swaps the two
  entries, and the next FREEZE spawns from the swapped zones.
- `receive_match_state` gets `sides_swapped: bool` and `half_time: bool`, so the HUD can show the
  banner.

### Combat (`scripts/combat/combat_service.gd`)

- `apply_hitbox_damage` asks `match_director.can_damage(attacker_peer_id, victim_peer_id)` first.
  With friendly fire off, teammates take no damage. Self-damage (your own grenade) still applies.
- `game_root.record_player_elimination(killer, victim)` already gets the killer. It also calls
  `match_director.on_player_killed(victim, killer)`, so the mode can apply the team kill penalty and
  check the round end. A team kill counts as −1 kill when the penalty is on.

### Things TDM turns off

- `ZoneController.start_zone` and the test extraction point: only started by Sandbox.
- Bots: no bot spawning in TDM (bots have no team and would kill both sides).
- Pause menu admin buttons "Respawn all", "Respawn self" and "Random spawns": hidden in TDM; the
  match settings screen replaces them.

### UI (`scenes/ui/`, `scripts/ui/`)

| Piece | What it is |
| --- | --- |
| `match_hud.tscn` + `match_hud.gd` | Top-centre score and timer, centre countdown and banners. Fed by `receive_match_state`. Hidden in Sandbox. |
| `scoreboard.gd` | `set_entries(entries)` gets `team` and `alive` per entry, and a new `set_match_state(state)` fills the header. Two team columns in TDM, the current single list in Sandbox. |
| `match_settings_screen.tscn` + `match_settings_screen.gd` | The settings form and the player team list. Opened from a new **Match settings** button in the pause menu that only the admin sees. |
| `pause_menu.gd` | New `match_settings_requested` signal and button. |

### Networking and admin checks

- New RPCs on `GameRoot` (or on `MatchDirector`, which is already in every peer's tree at the same
  path): `request_apply_match_settings(settings: Dictionary)`, `request_start_match()`,
  `request_restart_match()`, `request_end_match()`, `request_set_player_team(peer_id: int, team: int)`,
  `request_shuffle_teams()`. Each is `@rpc("any_peer", "call_remote", "reliable")` and starts with
  the same check as `request_respawn_all`: sender is a connected peer and `is_privileged_player`.
  Values go through `MatchSettings.clamp_values()` on the server.
- The server sends the current settings and player team list to the admin when the screen opens
  (`receive_match_settings(settings: Dictionary, roster: Array)`).

> **Security note.** "Admin" today means "a player whose name is `Vamex1`", and the name is
> whatever the client sends. Anyone can type that name and get admin. That is fine for closed
> playtests. Before the server is public, add a server-side admin key (for example
> `--admin-key=<secret>` on the server's command line, sent once by the client and compared on the
> server) and keep the name only as the label. This plan does not depend on which check is used:
> every admin RPC goes through `is_privileged_player(sender_id)`.

## Edge cases

- **Join during a match:** the player is put on the smaller team (when auto-balance is on) but
  stays dead/spectating until the next FREEZE.
- **Disconnect during LIVE:** removed from their team, then `check_round_end()`. If a whole team
  leaves, the other team wins the round; if a team is empty at FREEZE, the match waits in WARMUP
  with a "waiting for players" message instead of starting rounds.
- **Admin disconnects:** the match keeps running; whoever joins as admin can change it.
- **Kill after round end:** grenades and bullets in flight during ROUND_END still hit, but kills no
  longer change the round result (it was decided when the phase changed).
- **Elimination body timing:** bodies are freed 0.25 s after death; `respawn_peers` already waits
  for and frees despawning bodies, so FREEZE should start no sooner than 0.3 s after the last kill
  (the round end delay covers this).
- **Spectate target leaves:** a disconnect or freed body drops out of `get_spectate_targets()`
  on the next frame, and the camera moves on as if the teammate had died.
- **Round limit 1:** no half time.
- **Bots and zone kills** go through `MatchDirector.eliminate_player` as today, so they still end
  rounds correctly in Sandbox and never happen in TDM.

## Steps

Each step leaves the game playable and the tests passing.

1. **Mode skeleton.** `GameMode`, `SandboxMode`, `MatchSettings`, `Team`; `MatchDirector` forwards
   to the active mode; `start_server_game` starts Sandbox. No behaviour change. Move the existing
   `match_director_test.gd` cases onto Sandbox.
2. **Teams and colours.** `PlayerRegistry` gets team and colour from the mode; TDM assigns Red and
   Blue with auto-balance. `can_damage` and friendly fire in `CombatService`.
3. **Spawn zones.** `SpawnZone`, the two zones in `game_root.tscn` with visible ground markings,
   team spawn positions.
4. **Round state machine.** FREEZE / LIVE / ROUND_END / MATCH_END, round end checks, round scores,
   `receive_match_state`. Movement and item locks during freeze. Grenade cleanup between rounds.
   Half-time spawn zone swap.
5. **HUD and scoreboard.** `match_hud`, team scoreboard with round scores and dead markers,
   half-time banner.
6. **Spectating.** Spectator camera, teammate cycling, watched-player name, hand-back at FREEZE.
7. **Match settings screen.** Pause menu button, settings form, team list, admin RPCs with
   server-side checks.
8. **Playtest pass.** Two to four clients plus the server; tune default times.

## Tests (`tests/gameplay/`)

- `team_deathmatch_test.gd`: auto-balance; round won by wiping a team; timer run-out with more
  alive wins, equal alive is a draw; simultaneous wipe is a draw; match ends at rounds to win and at
  the round limit; team kill penalty; disconnect ends the round; late joiner waits for next round;
  half time swaps spawn zones after round limit ÷ 2 (rounded down) and not when the setting is off.
- `match_settings_test.gd`: `clamp_values()` and the `to_dict()` / `from_dict()` round trip; a
  non-admin sender's request is ignored.
- `combat_service_test.gd`: friendly fire off blocks teammate damage but not enemy or self damage.
- `player_registry_test.gd`: team spawn positions come from the right zone and do not repeat.
- `spectator_camera_test.gd`: targets are living teammates only, in `peer_id` order; cycling
  wraps around; a target that dies or disconnects is skipped; the camera hands back at FREEZE.
- `network_and_ui_test.gd`: scoreboard renders two team columns and the round score header.

## Decisions

1. **Timer run-out:** more players alive wins, equal is a draw. (Alternative: always a draw.)
2. **Dead players:** spectate living teammates in third person, cycled with left and right click.
3. **Defaults:** first to 8, 15-round limit, 1:55 rounds, 10 s freeze, friendly fire on.
4. **Half time:** teams swap spawn zones after half the round limit, keeping colour and score.
   On by default, with a setting to turn it off.
