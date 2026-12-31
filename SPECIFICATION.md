# Prehistoric Community Sandbox (100,000 BCE) — Simulation Specification

## 1. Overview & Theme
A deterministic, hex-based prehistoric civilization sandbox set circa **100,000 BCE**, where autonomous hunter-gatherer communities (representing roughly 30–150 people each) forage resources, claim open land, conquer weaker neighbors, and launch hit-and-run raids in discrete **turns**.

Given the same `SimConfig` and integer `world_seed`, the pure `RefCounted` simulation core (`src/sim/`) produces bit-identical results on every run.

---

## 2. World & Hex Grid
- **Topology:** Pointy-top odd-r hexagonal grid with 6-way adjacency and bounded non-wrapping edges.
- **Hex Cap:** Configurable total hex count from `1` up to **`864`** (`36 x 24` at `864`).
- **Tile Types (`HexTileData`):**
  - `GROUND`: Passable and claimable; carries an integer `resource` richness from `1` to `5` (displayed on the hex and colored `1=White, 2=Yellow, 3=Orange, 4=Pink, 5=Red`).
  - `WATER`: Impassable lakes/coasts (`resource = 0`).
  - `MOUNTAIN`: Impassable ridges forming valleys and choke points (`resource = 0`).
- **Community Spawning & Custom Communities:** Communities spawn exclusively on passable `GROUND` tiles using seeded farthest-point spacing. If the requested community count exceeds passable hexes, spawned communities are capped at the passable hex count and surplus communities are discarded. Predetermined **Custom Communities** queued in the **New Epoch** settings (with **+ Add Community**, **Dup**, **Del**, and **Clear All** controls) randomly replace generated communities starting from the top (oldest added) custom community first (`min(custom_count, spawned_community_count)`).

---

## 3. Community Attributes & Starting Distributions

Each community starts with `1` owned hex and configurable `initial_wealth` (default `10.0`). Every trait uses a **Normal distribution** floored at `0.0` on the left; probability/chance-like traits are capped at `1.0` on the right, while non-chance traits are uncapped on the right. Ticking **Uniform** on any trait in **New Epoch** enforces all non-customized communities to receive the exact `Mean` value for that trait. All trait controls across the UI use a uniform **`0.05`** step.

| Trait | Bounds | Default Mean | Default $\sigma$ | Role |
|---|---|---:|---:|---|
| `productivity` | `min 0, uncapped` | `1.00` | `0.35` | Resource extraction efficiency (`wealthGrowth = sum(resources) * productivity`) |
| `militarism` | `min 0, uncapped` | `1.00` | `0.35` | Wealth-to-strength conversion (`strength = wealth * (militarism / 100)`) |
| `aggressiveness` | `min 0, max 1` | `0.50` | `0.25` | Multiplier on `grabbiness` to attack vs. stay peaceful (`0` = Pacifist, `1` = Berserker) |
| `devastation` | `min 0, uncapped` | `1.20` | `0.35` | Damage multiplier inflicted on defender's homeland during conquest & raids |
| `raid_bias` | `min 0, max 1` | `0.30` | `0.20` | Baseline preference for raiding vs. conquest when both are viable |
| `raiding_mobility` | `min 0, max 1` | `0.20` | `0.15` | Raider elusiveness reducing retaliation damage taken during raids (`1 - raiding_mobility`) |
| `pillage_effectiveness` | `min 0, max 1` | `0.20` | `0.15` | Loot extraction multiplier (`strength * pillage_effectiveness`) in both raids and conquests |
| `grabbiness` | `min 0, max 1` | `0.70` | `0.20` | Per-turn probability of attempting territorial/offensive action |
| `payoff_horizon` | `min 0, uncapped` | `10.00` | `3.50` | Future turns of tile yield weighed when scoring conquest net economic gain |

---

## 4. Single-Action Decision Rules (Per Turn)

All decisions are self-centered (evaluating own winnability and net economic gain, ignoring rival harm) using pre-resolution `snapshot_wealth` and `snapshot_strength`:

1. **Grabbiness Gate:** Roll `rand() < grabbiness`. On failure, take no action (`NONE`).
2. **Neighborhood Scan:** Identify adjacent unowned `GROUND` tiles (`freeTiles`) and adjacent rival communities (`rivalCommunities`).
   - If neither exists $\rightarrow$ `NONE`.
   - If only `freeTiles` exist $\rightarrow$ `CLAIM` highest-resource free tile.
3. **Aggressiveness Gate:**
   - If `aggressiveness == 0.0` (Pacifist) or `rand() >= aggressiveness` $\rightarrow$ `CLAIM` best free tile if available, else `NONE`.
4. **Conquest & Raid Evaluation (`rand() < aggressiveness`):**
   - **Winnable Conquest:** Requires `attacker.strength > defender.strength` and `attacker.wealth - defender.strength > 0`.
     $$\text{conquestNetGain}(T) = (\text{payoff\_horizon} \times T.\text{resource} \times \text{productivity}) + \min(D.\text{wealth}, A.\text{strength} \cdot A.\text{pillage\_effectiveness}) - D.\text{strength}$$
   - **Raid Evaluation:** Ranked by $\text{raidNetGain}(D) = \min(D.\text{wealth}, A.\text{strength} \cdot A.\text{pillage\_effectiveness}) - D.\text{strength} \cdot (1 - A.\text{raiding\_mobility})$.
     - Viable if $\text{raidNetGain} \ge 0$.
     - If $\text{raidNetGain} < 0$: always viable at `aggressiveness >= 1.0` (Berserker), probabilistically viable for small losses when `aggressiveness > 0.7`, rejected otherwise.
   - **Competition:**
     - Both viable $\rightarrow$ raid with probability $\text{clamp}(\text{raid\_bias} + k_{\text{econ}} \cdot \frac{\text{raidGain} - \text{conqGain}}{A.\text{wealth}}, 0, 1)$, otherwise conquer.
     - Only one viable $\rightarrow$ execute the viable action (if conquest cannot be won, always raid when raid is viable).
     - Neither viable $\rightarrow$ fall back to `CLAIM` best free tile if available (since `grabbiness` passed), else `NONE`.

---

## 5. Simultaneous Combat, Raid & Elimination Resolution

- **Conquest Combat (Grouped by Tile):**
  - Attacker $\rightarrow$ Defender: `attacker.strength * attacker.devastation`.
  - Defender $\rightarrow$ Attacker: `defender.strength` *(no devastation bonus when defending home soil)*.
  - Competing Attacker $\leftrightarrow$ Competing Attacker: `otherAttacker.strength` *(no devastation bonus in the field)*.
  - Highest pre-combat strength among battle survivors wins; ties favor the original defender.
  - Winning conqueror of an owned tile loots `min(defender.wealth, winner.strength * winner.pillage_effectiveness)` transferred from the defender (`0` on unowned tiles).
- **Raids:**
  - Raider suffers `defender.strength * (1 - raider.raiding_mobility)`.
  - Defender suffers `raider.strength * raider.devastation`.
  - Raider loots `min(defender.wealth, raider.strength * raider.pillage_effectiveness)` transferred from the defender.
- **Wealth Conservation:** If multiple conquerors/raiders loot the same defender on the same turn, demands exceeding `defender.snapshot_wealth` are scaled proportionally so wealth is strictly conserved and order-independent.
- **Elimination:** Processed after all actions resolve; any community with `wealth <= 0` **or `0` owned tiles** is eliminated and any tiles it held revert to unowned.

---

## 6. Iterations, `peaceful_end_turns` & Epochs
- **Iterations:** Play begins in **Iteration 1** (displayed in the top-center banner and inside the circular turn timer).
  - **Sole Survivor Victory:** When only `1` alive community remains, it is declared the winner, the iteration ends, and the next iteration starts automatically using the same initial generation settings (with a deterministic per-iteration seed derived from `(world_seed, iteration_number)`).
  - **Peaceful Stalemate (`peaceful_end_turns`):** If no expansion (`CLAIM`) or aggression (`CONQUER` / `RAID`) occurs for `peaceful_end_turns` consecutive turns (default `25`, configurable live), the iteration ends and **all remaining alive communities** are declared co-winners.
- **Right Column Tabs (`New Epoch` | `Log` | `Epoch Log`):**
  - **`New Epoch`** (default, left-most tab): Stacks collapsible **Map Seed & World Details**, collapsible **Trait Distributions** (with `Uniform` checkboxes and `Mean` spinboxes), collapsible **Custom Communities**, and the **Generate New Epoch** button section.
  - **`Log`** (middle tab): Collapsible live event stream, rebuilt per turn.
    - Each turn is a header (`Iter 1 • Turn 12`) that expands or collapses every event of that turn.
    - The header carries that turn's action counts, counted **per acting community**: `2x peaceful expansion, 4x Skirmish, 1x rest, 4x Conquest, 2x Raid`. Four communities attacking one hex read as `4x Conquest` (and four raiding the same neighbour as `4x Raid`); a defending community is never counted. Zero categories are omitted, and `Nx elimination` is appended when a community dies.
    - A claim on an uncontested free hex counts as `peaceful expansion`; two or more communities racing for the same free hex is a `Skirmish`, since no community was attacked but the hex was contested.
    - Peaceful expansion is also logged per claim as a single line: `• Dawn Walkers claims free hex(5,2)`.
    - Each combat/raid is its own collapsible row: collapsed it is a one-line summary, expanded it shows the full calculation with `x` and `=` terms on indented lines and blank lines between sections.
    - `Expand All` / `Collapse All` act on every turn and entry; `Copy Log` writes the whole plain-text log (all turns, every calculation) to the clipboard.
    - Expansion state is remembered per iteration and turn, the newest turn starts expanded, and the last `40` turns are kept (`Simulation.MAX_STORED_LOG_TURNS`). Bodies are rebuilt only when the turn set changes, so `MAX` stays smooth.
  - Value display: every money-shaped value is stored **cent-precise (two decimals)** — wealth, growth, strength, and all nine traits — so the number shown is exactly the number used in the maths. Wealth gains, damage, and loot are rounded to two decimals as they are applied, which makes wealth conservation exact to the cent. Logs print each term with thousand separators (e.g. `dealt 15.05 strength x 1.82 devastation = 27.39 damage`), and trailing float noise is trimmed (`0.5` prints as `0.5`, never `0.5000000000000001`).
  - **`Epoch Log`** (right-most tab): Displays each trait's pooled winner mean alongside the epoch's distribution mean and color-coded percentage difference (`green` for `+`, `red` for `-`), plus the log of completed iterations in the current epoch.

---

## 7. Controls & Real-Time Speed Settings
- **Camera & UI Inputs:** Middle/Right-mouse drag or `WASD` to pan; Scroll wheel zooms the map (over UI panels, `SafeSpinBox` disables accidental wheel-editing and forwards wheel scrolling to the enclosing `ScrollContainer`). Press **Right Arrow** to advance 1 turn (hold to fast-forward at a capped rate with the map visible). Press **Left Arrow** to step back 1 turn (hold to rewind at the same capped rate). Both arrows are ignored while typing in a field or while `MAX` is running.
- **Full-Height Left Communities Panel & Live Trait Editing:** Displays a compact Hovered Hex strip, an expanded compact Communities leaderboard, and a compressed 3-column live trait editor underneath. Selecting any alive community lets you edit all 9 traits in real time while paused or during the circular turn countdown; controls lock automatically during turn execution and active `MAX` batching.
  - Leaderboard rows show wealth and strength as whole numbers below `1000` and in thousands with 3 decimals above it (`W:942 S:120 [3]`, `W:2.543K S:1.235K [34]`). The value is abbreviated only once the rounded value reaches `1000`, so `999.6` reads `1.000K`, never a bare `1000`.
  - Hovering a row gives one compact line: `<Name>, W:<wealth> (+<growth>/t), S: <strength>, [Owns <n> tiles]` — e.g. `Frost Circle, W:2,543,000.45 (+123.45/t), S: 1,643.12, [Owns 2 tiles]`. Wealth, growth and strength use thousand separators and the two decimals they are stored with; the abbreviated row form is never repeated in the tooltip.
  - **Growth** appears as a tenth, read-only card beside the 9 editable traits. It shows the wealth the community will gain next turn (owned tile resources × productivity) at full precision, is greyed out, and updates live when Productivity or territory changes; it is never editable.
  - The 9 editable trait fields display exactly two decimals (step `0.01`, so custom `0.05` values still apply) and the stored trait is the same cent-precise value, so what the editor shows is exactly what the simulation uses.
- **Bottom-Right Circular Turn Timer:**
  - `Space` or `Pause` button toggles Pause (selecting a speed **never** unpauses).
  - `Next Turn >|` advances 1 turn immediately.
  - `|< Prev Turn` restores the state from before the latest turn and pauses the timer. It is disabled when no history remains or while `MAX` is running.
    - Up to `200` steps are kept (`Simulation.MAX_TURN_HISTORY`); generating a new epoch clears them.
    - The PRNG state is restored too, so stepping back and then forward without edits reproduces the identical turn. Live trait edits made since the restored turn are discarded.
    - Stepping back crosses iteration boundaries, including `End Iteration (All Win)` and `Abandon Iteration`, and reverses any wins recorded there. `peaceful_end_turns` is a live setting and is not rewound.
  - Speed `1`: `10.0s` / turn | Speed `2`: `5.0s` / turn | Speed `3`: `2.0s` / turn | Speed `4`: `0.1s` / turn | `MAX`: frame-budgeted turbo mode (hides map until paused).
  - `End Iteration (All Win)`: ends the current iteration immediately, counting every surviving community as a winner, and starts the next iteration.
  - `Abandon Iteration`: discards the current iteration from logs & epoch statistics and starts the next iteration fresh.
