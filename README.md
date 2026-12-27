<div align="center">

<img src="docs/assets/sightline_logo_256.png" alt="Sightline emblem - cyan crosshair" width="104" height="104">

<h1>Sightline</h1>

<p><strong>A clean-room, MIT-licensed, open-source FPS aim and game-sense trainer</strong><br>
with a built-in hardware DPI calibrator, an ML sensitivity optimizer and a cross-game sensitivity converter.</p>

<p>
<a href="https://github.com/vasugupta-devx/Sightline/releases/latest"><img src="https://img.shields.io/github/v/release/vasugupta-devx/Sightline?include_prereleases&label=release&color=22d3ee" alt="Latest release"></a>
<a href="https://github.com/vasugupta-devx/Sightline/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/vasugupta-devx/Sightline/ci.yml?branch=main&label=CI" alt="CI status"></a>
<a href="LICENSE"><img src="https://img.shields.io/github/license/vasugupta-devx/Sightline?color=22d3ee&label=license" alt="MIT license"></a>
<img src="https://img.shields.io/badge/Godot-4.8-478cbf?logo=godotengine&logoColor=white" alt="Godot 4.8">
<img src="https://img.shields.io/badge/Rust-1.87%2B-dea584?logo=rust&logoColor=white" alt="Rust 1.87+">
<img src="https://img.shields.io/badge/platform-Windows%20%7C%20Linux-0078d4" alt="Platform: Windows | Linux">
</p>

<p>
<a href="https://vasugupta-devx.github.io/Sightline/"><img src="https://img.shields.io/badge/%E2%96%B6%20Playground-try%20it%20in%20your%20browser-22d3ee?style=for-the-badge" alt="Open the Sightline Playground"></a>
&nbsp;
<a href="https://github.com/vasugupta-devx/Sightline/releases/latest"><img src="https://img.shields.io/badge/%E2%AC%87%20Installer-download%20v1.0.0--rc1-3b82f6?style=for-the-badge" alt="Download the v1.0.0-rc1 installer"></a>
</p>

<p>
<a href="https://vasugupta-devx.github.io/Sightline/"><strong>Playground</strong></a> &nbsp;·&nbsp;
<a href="https://github.com/vasugupta-devx/Sightline/releases"><strong>Releases</strong></a> &nbsp;·&nbsp;
<a href="docs/RELEASE_NOTES_v1.0.0-rc1.md"><strong>Release notes</strong></a> &nbsp;·&nbsp;
<a href="docs/STATUS.md"><strong>Verification report</strong></a>
</p>

</div>

> **Clean-room notice.** Sightline is an independent project. It is **not affiliated with,
> endorsed by, or sponsored by Riot Games, Valve, or Epic Games**, or by the makers of any other
> game named in its sensitivity database. Game names appear only as factual references in the
> user-editable sensitivity database (`content/games.toml`) and are trademarks of their owners.
> No game assets, map geometry, weapon models, or audio are copied, ripped, or approximated from
> any commercial title. Every arena, sound, shader and 3D asset is original procedural or CC0/MIT
> content generated inside this repository.

**Status: v1.0.0-rc1** - "Sightline": the Open Tactical Lab project is rebranded to
**Sightline** with the uploaded cyan crosshair emblem, a tactile UI component library
(tactile buttons, segmented pill chips with a sliding indicator, squash toggles, precision
sliders with exact entry, animated toasts) and a Windows installer
(`dist/Sightline-Setup-v1.0.0.exe`). Settings -> Crosshair -> Import now also accepts
Valorant-style crosshair profile codes (`0;s;1;P;c;5;...`) in addition to Sightline's own
`OTL1-...` share codes. Details: [docs/RELEASE_NOTES_v1.0.0-rc1.md](docs/RELEASE_NOTES_v1.0.0-rc1.md).

---

## Playground (in your browser)

**▶ [Open the Sightline Playground →](https://vasugupta-devx.github.io/Sightline/)** — nothing to install, no account, no network calls. It is a static page served from [`docs/`](docs/) on GitHub Pages.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/playground-v1.0.0-rc1.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/playground-daylight-v1.0.0-rc1.png">
    <img src="docs/screenshots/playground-v1.0.0-rc1.png" alt="Sightline Playground: a pasted profile code decoded into length, gap, thickness, dot, outline and colour with a live cyan reticle preview, followed by the Builder and Sensitivity Converter sections." width="860">
  </picture>
</p>

<p align="center"><sub>The preview follows your GitHub colour theme: Midnight in dark mode, Daylight Frost in light mode.</sub></p>

| Lab | What you can do |
| --- | --- |
| **Decode** | Paste a Sightline `OTL1-…` share code or a pasted crosshair profile code (`0;s;1;P;c;5;…`). See the decoded length / gap / thickness / dot / outline / colour, a live zoomable reticle preview, which features were skipped, or a plain-language reason when a code is broken. Four presets: a profile code, an `OTL1` share code, a fully mapped code, and a deliberately broken one. |
| **Build** | Set length, gap and thickness, flip **Dot** and **Outline**, pick one of six colour swatches or a custom colour, click a value badge to type an exact number — and get a valid, checksummed `OTL1-…` share code. **Copy** it, or **Open in decoder** to see the reticle. |
| **Convert** | Convert a sensitivity between the 13 games in [`content/games.toml`](content/games.toml) or a custom `m_yaw` at any DPI: cm/360, eDPI, a confidence pill (`exact` / `approximate`) and notes. **Swap** flips the From/To games and carries the converted value across. |

The top bar switches the app's six colour themes live (Midnight Amber, Aurora Violet, Deep Ocean, Ember Dusk, Forest Glass, Daylight Frost) and remembers your choice.

The Playground is a faithful JavaScript port of the app's own code: [`godot/ui/crosshair_code.gd`](godot/ui/crosshair_code.gd) for the codec, [`crates/input_cal/src/sensitivity.rs`](crates/input_cal/src/sensitivity.rs) for the maths and [`godot/ui/theme/tokens.gd`](godot/ui/theme/tokens.gd) for the themes. It loads only its own files (Content-Security-Policy `default-src 'none'`), stores only the chosen theme in `localStorage`, and sends nothing anywhere.

<p align="center">
  <img src="docs/screenshots/hub-v1.0.0-rc1.png" alt="Sightline Play hub inside the app: the Sightline rail emblem and wordmark, tactile rail navigation, game-focus pills with a sliding indicator and the optimizer hero card." width="860">
</p>

---

<details open>
<summary><strong>Table of contents</strong></summary>

- [Playground (in your browser)](#playground-in-your-browser)
- [What it is](#what-it-is)
- [Install](#install)
- [What's new in v1.0.0-rc1](#whats-new-in-v100-rc1)
- [Controls cheat sheet](#controls-cheat-sheet)
- [Safety and fair-play](#safety-and-fair-play)
- [Repository layout](#repository-layout)
- [Build from source](#build-from-source)
- [Measured performance](#measured-performance)
- [Release budgets](#release-budgets)
- [Continuous integration](#continuous-integration)
- [Known gaps in v1.0.0-rc1](#known-gaps-in-v100-rc1)
- [FAQ](#faq)
- [License](#license)

</details>

## What it is

| Pillar | What ships in this repo |
| --- | --- |
| **Simulation core** (`crates/sim_core`) | Deterministic, engine-free Rust simulation: hit-scan & projectile ballistics, first-shot inaccuracy, bloom, counter-strafe velocity gate, multi-pellet shotguns (cone, centre bias, per-pellet headshot multiplier, distance falloff), a two-mode recoil library, 32 parameterised drills driven by TOML (21 original + 7 tactical-FPS archetypes #22-#28: site clear, eco spam, bolt-sniper re-zoom, smoked choke, multi-peek timing, jiggle-peek punish, live recoil burst transfer + 4 shotgun drills #29-#32). 66 clean-room weapons (19 `legacy`, 17 `fixed_pattern`, 30 `seeded_sway`; 7 pellet weapons, 5 with alt-fire, 2 with an RPM ramp) - selectable in the Play hub picker and with the in-drill searchable picker (**B**) or mouse wheel; recoil, fire mode, magazine and reset physics swap in place while the run keeps going. Bottomless magazines by default (`realistic_mag_cap = false`); realistic caps and reloads are an opt-in toggle. |
| **Input & calibration** (`crates/input_cal`) | 1000–8000 Hz raw mouse accumulator, hardware DPI/CPI deviation calibrator (3-pass ruler test, median + IQR outlier rejection, drift gate), universal cm/360 · eDPI · FOV · monitor-distance-matching engine for 13 games + custom `m_yaw`. |
| **Telemetry** (`crates/telemetry`) | Local SQLite (WAL) session/shot logger with a non-blocking writer thread, rolling 7-day baselines and the Diagnostic Recommender behind the Cold-Start Gauntlet. Schema v2 adds per-shot `overshoot_deg` / `flick_deg` and per-session `sens_cm360`; older databases migrate in place. |
| **Sensitivity optimizer** (`crates/sens_ml`) | Local, statistical ML sensitivity model (`ridge-ewma-v1`): EWMA feature buckets (micro / mid / wide overshoot), linear regression of aim score on sensitivity, and a blind A/B posterior. Recommends a ±12 % cm/360 step with a confidence score, predicted-score curve, overshoot histogram and reasoning; exports per-game sensitivity + copy-paste config text for VALORANT / CS2. Uses **only this trainer's own `telemetry.db`** - no game hooking, memory reading, DLL injection or process overlay of any kind (Vanguard / VAC / EAC safe by construction). |
| **Godot bridge** (`crates/gdext_bridge`) | Thin, versioned `godot-rust` (gdext) nodes that expose the four crates above to Godot 4 with flat, allocation-free per-frame boundaries. |
| **Godot 4 client** (`godot/`) | Forward+ project (Direct3D 12 on Windows, Vulkan elsewhere): AgX tonemapping, 4-light rig (key + fill + warm rim + sky) with 4-split cascaded shadows (2-split on Performance, 4096 atlas), full-res SSAO, SSR + eye-level reflection probe, volumetric fog lit by the key light, sky crepuscular rays, stronger multi-level bloom, procedural skies (clouds, stars, horizon afterglow), 4× MSAA + debanding, 16× anisotropic filtering, shader pre-warm scene, batched PBR arenas (generated seamless albedo tiles + procedural structure) with lane distance bands, 6-layer parallax occlusion mapping and clearcoat + flake lacquer on metal and trim, smooth single-sphere PBR targets (analytic impostor shader with continuous signed-distance edge coverage + alpha-to-coverage, Fresnel rim, clearcoat + flake sparkle and optional silhouette outline presets - outline is **off** by default; a headshot is the upper cap of the same ball), pooled zero-GC hit VFX, four arenas, lazy `grid_cover` mod, matte competitive UI with frosted-glass surfaces over an ambient accent-glow backdrop, six colour themes - Midnight Amber [default], Aurora Violet, Deep Ocean, Ember Dusk, Forest Glass and the light Daylight Frost - toggled with pill chips instead of dropdowns, bundled Inter / JetBrains Mono fonts, native-pixel text, OTL1 crosshair share codes, Play hub game-focus pills (VALORANT / CS2) with an ML optimizer hero card, an ML Sensitivity Optimizer screen (recommended sens per game, predicted-score curve, overshoot histogram, session history, Copy / Apply, blind A/B test), interactive shot-pattern scatter plot + sensitivity card on Analytics, HUD rhythm cues, animated drill previews, Aim & Sensitivity card that live-applies your game/sens/DPI aim model, Play hub weapon loadout with a real recoil-pattern preview, in-drill weapon bar + mouse-wheel live switching, Graphics presets (Performance / Balanced / Quality / Ultra / Vibrant - all presets share the PBR/lighting look and differ in cost: Performance = 85% render scale + 2x MSAA + FXAA, 2-split shadows, 4-layer parallax, no SSR/probe/volumetric fog; Balanced = native + 2x MSAA, 4-split shadows, 6-layer parallax, SSR + probe + volumetric fog; Quality = Balanced + 4x MSAA + TAA + SSIL + 8-layer parallax; Ultra = 125% supersampled + 4x MSAA + FXAA + SSIL + 8-layer parallax; Vibrant = Quality-level effects with a richer colour grade: saturation 1.42, contrast 1.22, glow intensity 0.58, stronger glow bloom, layered over any backdrop), a low-latency VSync-off mode and six selectable backdrops - Dusk / Dawn / Clear Day / Alpine / Night (stars + lit city skyline) / Overcast - with horizon mountains, hills and skyline drawn procedurally in the sky shader at zero extra draw calls). |

## Install

**Windows 10/11 (x64)** — download the installer from the [Releases page](https://github.com/vasugupta-devx/Sightline/releases/latest) and run it:

| File | Details |
| --- | --- |
| `Sightline-Setup-v1.0.0.exe` | Inno Setup 6 installer, **40,292,588 B** (≈ 38.43 MiB) |
| SHA-256 | `2837608EEB8886379EBE3D14D7643B9E7C0C934FFBE8B0C3A466838664F1DAB2` (also listed in `SHA256SUMS.txt` on the release page) |
| Install scope | Per-user by default (no UAC prompt); an all-users install can be chosen in the wizard. x64 only. |
| Shortcuts | Start Menu shortcut (on by default), optional Desktop shortcut, optional launch when setup finishes |

- **Pre-release + unsigned installer.** v1.0.0-rc1 is published as a GitHub **pre-release** (a release candidate), and the installer is **not code-signed** — Windows SmartScreen may show "Windows protected your PC". Check the SHA-256 above, then choose **More info → Run anyway**. Code signing is an open `[GAP]`.
- **Upgrade / uninstall.** Installing a newer version over an older one keeps your data. Uninstalling removes only the program files, shortcuts and logs. Your settings and telemetry in `%APPDATA%\Sightline` (`settings.cfg`, `telemetry.db`, logs) are never installed, overwritten or removed by setup, upgrades or the uninstaller.
- **Portable build.** `dist/windows/` (and the `Sightline-windows-x64` CI artifact) is a portable folder: run `Sightline.exe` with `Sightline.pck`, `gdext_bridge.dll` and the `content/` folder next to it.
- **Your data.** First launch creates `%APPDATA%\Sightline`. If an old `Open Tactical Lab` data folder exists (`%APPDATA%\Godot\app_userdata\Open Tactical Lab`), Sightline makes a one-time **copy-only** migration of `settings.cfg` and `telemetry.db` on first launch; the originals are left untouched.
- **Linux.** The Godot project and export preset exist (CI builds a `Sightline-linux-x86_64` artifact), but v1.0.0-rc1 has no Linux installer and the Linux export has not been run on a Linux desktop yet `[GAP]`.

## NVIDIA App and overlay

Sightline runs on Godot 4.8 Forward+ with **Direct3D 12** on Windows in a normal desktop window,
and `Sightline.exe` carries real version resources (ProductName `Sightline`, description
`Sightline - FPS Aim Trainer`, publisher `Sightline Open-Source`, its own icon, version
`1.0.0.0`). NVIDIA App has no pre-built profile for an open-source Godot trainer, so add the
executable once:

1. Open **NVIDIA App -> Graphics**, open the three-dot menu in the programs list and choose to
   add a program manually (or add the install folder for scanning).
2. Pick `Sightline.exe`: per-user installs live in
   `%LOCALAPPDATA%\Programs\Sightline\Sightline.exe`, all-users installs in
   `C:\Program Files\Sightline\Sightline.exe`, portable builds in `dist\windows\Sightline.exe`.
3. Useful per-game driver settings there: **Max Frame Rate** (e.g. match your panel, 240-360),
   **Low Latency Mode: Ultra**, **V-Sync** (keep it off while Sightline's own *Low latency*
   toggle is on) and **Background Application Max Frame Rate**.
4. **NVIDIA Overlay:** press **Alt+Z** while the Sightline window is focused; **Alt+R** toggles
   the statistics overlay and **Alt+F9** starts recording. Overlay features are switched in
   NVIDIA App settings.
5. Fallback if the app does not pick the exe up: NVIDIA Control Panel -> Manage 3D settings ->
   Program Settings -> Add -> `Sightline.exe`.

| Item | Status |
| --- | --- |
| Direct3D 12 Forward+, windowed by default, exe metadata + icon | [x] in the build |
| Listed in NVIDIA App after "add program" | `[GAP]` not verified against a running NVIDIA App |
| NVIDIA Overlay attach / Alt+Z while Sightline is focused | `[GAP]` not observed by the author on this machine |
| DLSS / DLAA / Reflex | not available in Godot 4.8; Godot-native equivalents are Ultra 125% supersampling, Quality TAA + SSIL and Low latency = VSync off |

## What's new in v1.0.0-rc1

- **Sightline identity.** Application name, window title, rail emblem + wordmark
  (`SIGHTLINE / AIM TRAINER / v1.0.0-rc1`), boot splash, `.ico`/PNG branding in
  `godot/assets/branding/`, executable version resources (`Sightline.exe`, product
  `Sightline 1.0.0.0`, `Sightline Open-Source`, MIT) and an Inno Setup installer.
- **Tactile component library** (`godot/ui/components/`): `OTLTactileButton`,
  `OTLSegmentedPillGroup`, `OTLSquashToggle`, `OTLPrecisionSlider` and
  `OTLAnimatedToast` replace the stock `CheckButton` / `HSlider` / toggle chips across the
  rail, Hub, Settings, Optimizer and Calibrator. Settings has no stock check boxes or sliders
  left.
- **Toast notifications** for crosshair import/copy, theme change, loadout change, applying an
  aim setting and a debounced "Settings saved" confirmation.
- **Crosshair profile-code import.** Pasted profile codes (e.g.
  `0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1`) decode into Sightline crosshair
  settings; unsupported profile features are reported as skipped and malformed codes are
  rejected with a readable reason. Plain-text parsing only - no game hooking of any kind.
- **User data folder** is `%APPDATA%\Sightline`; a one-time copy-only migration brings over
  `settings.cfg` and `telemetry.db` from the old `Open Tactical Lab` folder on first launch.
- `settings.cfg` keys, `telemetry.db` schema and gameplay are unchanged; the five graphics
  preset names stay the same and now also drive the new renderer features (no new settings keys).
- **This GitHub release** adds the browser [Playground](#playground-in-your-browser), this
  interactive README, refreshed CI artifact names (`Sightline-windows-x64` /
  `Sightline-linux-x86_64`) and the Windows installer as a release download.
- **Cinematic render pass** (Godot-side, see [Measured performance](#measured-performance)):
  - **PBR throughout** - surfaces and targets use metallic / roughness / specular / AO /
    clearcoat PBR shading on Forward+; brushed metal and dark trim add a **clearcoat lacquer
    with sparse flake sparkle**, and the target balls get a clearcoat + flake finish.
  - **Parallax occlusion mapping** - 6-layer steep parallax march on textured arena surfaces
    (4 on Performance, 8 on Quality / Ultra / Vibrant), fading out with distance to avoid shimmer.
  - **Cascaded shadow maps** - 4 PSSM splits (0.08 / 0.22 / 0.50) for crisp contact shadows near
    the player and full shadow reach down long lanes; Performance uses 2 splits.
  - **Dynamic reflections** - 24-step screen-space reflections plus an eye-level reflection probe
    fitted to each arena and captured once per arena / backdrop change. The reflection atlas pool
    is trimmed from 64 to 2 slots (probe memory +19 MB texture instead of +504 MB).
  - **Volumetric lighting + god rays** - 64³-froxel volumetric fog lit by the key light throws
    real shafts through gates and cover, and the sky shader adds drifting crepuscular ray
    streaks around the sun for every backdrop except Overcast.
  - **Bloom + better lighting** - stronger multi-level glow (lower HDR threshold, re-weighted
    levels), a warm rim / kicker directional light that separates silhouettes from walls, and a
    fog-tinted volumetric albedo per backdrop.
  - **Blue target outline removed from the default look** - the silhouette outline now defaults
    to `off`; cyan / magenta / yellow / red remain selectable in Settings -> Targets -> Outline.
    An existing `settings.cfg` that stored `outline="cyan"` keeps showing cyan until you pick
    **Off** (reset to defaults gives `off`).
  - **NVIDIA App / overlay guide** - see [NVIDIA App and overlay](#nvidia-app-and-overlay).

<details>
<summary><strong>Older releases — UI refresh, v0.4.0-beta and v0.3.0-beta</strong> (click to expand)</summary>

### What's new in this build - UI refresh

- **Toggle chips instead of dropdowns.** Every in-app choice that used to be a dropdown is now
  a row of pill toggle chips: the rail's active preset, Settings' theme / aim game / aspect /
  graphics preset / backdrop, the Play hub's preset filter and the Calibrator's ruler preset,
  aspect and aim mode. Only the Calibrator's from/to game and scope pickers stay dropdowns
  (13 games and their scope lists).
- **Glassmorphism.** Cards, fields, the rail and popups are translucent surfaces with a hairline
  light edge and a wide soft shadow, sitting on an ambient backdrop of large, soft accent
  glows (vector-drawn, no textures or blur pass). The in-drill HUD keeps its fixed dark palette
  so it stays readable in every theme.
- **Six themes.** Settings → Appearance picks Midnight Amber (default), Aurora Violet, Deep
  Ocean, Ember Dusk, Forest Glass or the light Daylight Frost, with swatch previews, a live
  card preview and a one-line description. The choice applies instantly, is saved as
  `[ui] theme` in `settings.cfg`, and survives restarts.

### What's new in v0.4.0-beta

- **No-reload flow by default.** Magazines are bottomless (`realistic_mag_cap = false`) in
  every drill: firing never spends ammo and reloads never start. The HUD swaps the ammo/reload
  readouts for a firing + reset rhythm indicator (`BOTTOMLESS · N RPM`, `RESET READY` /
  `RECOIL RESET n%`). Prefer reload discipline? **Settings → HUD & Firing → Realistic magazine
  caps & reloads** (`[hud] realistic_mag_cap`) restores `ammo / reserve`, the reload bar and
  `Reload` events live, even mid-drill.
- **Recoil & ballistics library - 66 weapons (was 19).** 19 `legacy` originals, 17
  `fixed_pattern` (hand-authored per-bullet spray tables) and 30 `seeded_sway` (deterministic
  seeded climb + sway). Every weapon has a clean-room `archetype` id and a data-only
  `game_ref` (`otl_original` 19, `cs2` 29, `valorant` 18), plus optional
  `[weapons.ads]`, `[weapons.falloff]`, `[weapons.pellets]`, `[weapons.alt_fire]` and
  `[weapons.rpm_ramp]`. Weapon schema v2 (`content/schemas/weapons.schema.md`).
- **Shotgun suite.** 7 multi-pellet weapons (6 shotguns + the shorty pistol) with pellet count,
  cone, centre bias, headshot multiplier and per-pellet damage; per-shot HUD readout
  "8/12 pellets — 148 dmg"; 5 weapons add an **alt-fire** on **F** (blast or rapid burst).
- **Drills #29-#32 - 32 in total.** Close-Quarters Pellet Snap (`cqb_duel_box`), Tight-Angle
  Ambush & Punish and Multi-Entry Choke Hold (`tac_site_a`), Vertical / Drop-Shot Shotgun
  Duel (`vertical_arena`).
- **Searchable weapon picker.** The Play hub loadout is a search box + list (name, class,
  archetype, fire mode; a "Drill default" row keeps each drill's own weapon). In a drill press
  **B** for the same picker: type to filter, Up/Down, Enter to equip, Esc to close; the wheel
  moves the highlight while it is open and cycles weapons when closed.
- **Recoil ghost trace (G).** Optional overlay that draws the recoil trace of the current
  burst against the weapon's pattern; toggle with **G** or **Settings → HUD & Firing → Recoil
  ghost trace** (`[hud] recoil_ghost`).

### What's new in v0.3.0-beta

- **28 drills, VALORANT / CS2 focus.** Seven new tactical-FPS archetypes (#22–#28) join the
  original 21: Multi-Angle Site Clear, Pistol-Round Eco Spam, Bolt-Sniper Flick & Re-Zoom,
  Smoked Choke Spam + Audio Confirm, Anti-Trade Multi-Peek Timing, Jiggle-Peek Info + One-Tap
  Punish and Live Dynamic Recoil Burst Transfer. Every drill carries `games = [...]`
  (`valorant` / `cs2` as data ids) and a `difficulty` (`warmup` / `competitive` / `pro`)
  shown as a card badge; the Play hub has **All / VALORANT / CS2** filter pills. Clean-room
  rule holds: game names live only in data rows and docs - titles, tags, summaries and file
  names are descriptive (drill #24 is `bolt_sniper_flick_rezoom`, "Bolt-Sniper Flick &
  Re-Zoom").
- **ML Sensitivity Optimizer** (`crates/sens_ml`, bridge `TelemetryNode.sens_report`).
  Learns only from your own trainer sessions: ≥ 3 sessions / ≥ 12 shots, then recommends a
  cm/360 change capped at ±12 % with a 0–100 confidence, predicted-gain %, a 25-point
  predicted-score curve, a 12-bin overshoot histogram, per-session history and plain-language
  reasons. Outputs per-game sensitivity for **VALORANT** and **CS2** with a copy-paste config
  text and a one-click **Apply to aim profile**. A **blind A/B test** runs the same drill
  twice at the current vs. recommended sensitivity in randomised order and feeds the
  win/tie/loss tally (used once ≥ 3 comparisons) back into the model as A/B pressure.
- **Play hub**: game-focus pills, an optimizer hero card (headline + confidence + "Open
  Optimizer"), difficulty badge and an animated drill preview on every card.
- **Analytics**: interactive shot-pattern scatter plot (reaction time vs. error, hover
  read-out) and a Sensitivity recommendation card (per-game sens, Copy, Apply).
- **HUD rhythm cues**: a peripheral pop/ring when the counter-strafe gate turns good, a ring
  around the crosshair on a clean recoil reset, and a combo-label pop on every combo increase -
  all on rising edges only, so a held state never re-triggers.
- **Performance without touching the look.** Balanced now runs native resolution + 2× MSAA
  only (no FXAA, TAA or SSIL): avg FPS on this laptop rose from ~177 to ~187–219 and 1 % low
  from ~137 to ~167–198 with zero frames over 8 ms. Ultra is untouched (125 % supersampling,
  4× MSAA + FXAA, SSIL); the fine-tuned PBR textures, lighting, SSAO, glow and sky stay on
  every preset.
- **Carried over from v0.2.0-beta**: standalone Windows x64 export, Settings → Reset to
  Defaults, keyboard-driven DPI calibrator checklist (Space / Esc), Quick Warm-Up (Drill #20),
  R restart / Esc abort on all drills.

</details>

## Controls cheat sheet

<details>
<summary><strong>Every control, shortcut and setting</strong> (click to expand)</summary>

| Action | Control |
| --- | --- |
| Start a drill | Click a drill card on the **Play** hub |
| Quick Warm-Up | **Quick Warm-Up** button on the Play hub (Drill #20) |
| Filter drills by game | **All / VALORANT / CS2** pills on the Play hub |
| Pick a weapon before a drill | Play hub loadout - search box + list with a real recoil-pattern preview ("Drill default" keeps each drill's own weapon) |
| Searchable weapon picker (in a drill) | **B** - type to filter, Up/Down to move, Enter to equip, Esc to close |
| Cycle weapons | **Mouse wheel** while the picker is closed (all 66 weapons; the hub loadout follows) |
| Alt-fire | **F** - fires the selected weapon's alt-fire when it has one (5 weapons) |
| Recoil ghost trace | **G** - fired dots + live ring, plus the exact opposite pull path for `fixed_pattern` weapons or the shaded horizontal sway window for `seeded_sway` weapons |
| Restart the drill | **R** |
| Exit the drill | **Esc** |
| DPI Calibrator ruler passes | **Space** records (locks) a pass · **Esc** cancels |
| Settings → HUD & Firing | Realistic magazine caps & reloads; recoil ghost trace |
| Settings → Graphics | Graphics preset (Performance / Balanced / Quality / Ultra / Vibrant), low-latency VSync-off mode, Background backdrop (Dusk / Dawn / Clear Day / Alpine / Night / Overcast) |
| Settings → Appearance | UI colour theme: Midnight Amber (default), Aurora Violet, Deep Ocean, Ember Dusk, Forest Glass, Daylight Frost |
| Settings → Aim & Sensitivity | Aim model (the first entry is the VALORANT profile) |
| Settings → Reset to Defaults | Bottom of Settings |
| ML Sensitivity Optimizer | **Copy** (copy-paste config text to clipboard) · **Apply to aim profile** · **Run blind A/B** (recommended vs. current sensitivity in randomised order; results feed back after 3 comparisons) |
| Analytics | Interactive shot-pattern scatter plot (reaction time vs. error, hover read-out) + sensitivity card (Copy, Apply) |

</details>

## Safety and fair-play

**Safety / fair-play rules (non-negotiable):** standalone application only. It never reads or writes
another process's memory, never hooks, injects, overlays or emulates input, and never ships an
auto-aim bot. Every drill is scored by the in-app simulation from raw input counts. The ML
sensitivity optimizer and the blind A/B test are no exception: they use only the trainer's own
`telemetry.db`, and the "export" is a value + config text placed on the clipboard for you to
paste into the game's own settings menu - the app never attaches to a game client, reads its
logs or memory, or draws over its window. That makes it safe to run alongside kernel anti-cheats
such as Vanguard, VAC or EAC, because the application does none of the things those systems act
on.

## Repository layout

<details>
<summary><strong>Repository layout</strong> (click to expand)</summary>

```
Cargo.toml                     Rust workspace (5 crates)
crates/
  input_cal/                   DPI calibrator + sensitivity/FOV/ADS engine
  sim_core/                    deterministic simulation + 32 drill archetypes
  telemetry/                   SQLite WAL logging + Diagnostic Recommender (schema v2)
  sens_ml/                     ML sensitivity optimizer (ridge-ewma-v1) + blind A/B posterior
  gdext_bridge/                gdext nodes (cdylib)
content/
  schemas/                     Locked TOML contract docs (games, weapons, drills)
  games.toml                   Sensitivity / FOV database (13 games + custom m_yaw)
  weapons.toml                 66 clean-room weapon models (legacy / fixed_pattern / seeded_sway; pellets, alt-fire, falloff, ADS, rpm ramp)
  drills/01_*.toml … 32_*.toml 32 parameterised drill definitions (games + difficulty metadata)
godot/
  project.godot                Godot 4.8 project (Forward+)
  export_presets.cfg           Release presets: "Windows Desktop" (x64) and "Linux" (x86_64)
  bin/                         Prebuilt gdext_bridge.dll (Windows) for no-Rust quick start
  assets/textures/             generated seamless albedo tiles (concrete, metal, floor, trim; the old target-shell tile is unused)
  assets/branding/             Sightline emblem (PNG 1024/512/256 + logo), sightline.ico (16-256 px), boot splash
  assets/fonts/                Inter + JetBrains Mono variable fonts (SIL OFL) with licence texts
  renderer/                    Environment, shaders, shader pre-warm scene
  maps/                        4 clean-room arenas (tac_site_a, long_lane_arena, cqb_duel_box, vertical_arena)
  mods/grid_cover/             Lazy-loaded build/cover mod for Drill #12
  ui/                          Design tokens, Control-based views, tactile component library (ui/components/),
                               OTL1-… share-code codec + crosshair profile-code decoder
  tests/                       In-engine runtime smoke harness and preview/probe scenes (excluded from exports)
installer/sightline.iss       Inno Setup 6 installer script (Sightline-Setup-v1.0.0.exe)
tests/                         Content-contract checks and helper scripts
tools/                         Contributor setup, content validator, size-gate and build_installer.ps1 scripts
.github/workflows/ci.yml       Rust+content tests, gdparse, per-OS bridge builds, Godot headless boot, release exports, size gate
docs/                          GitHub Pages site + project docs
  index.html, playground.css, playground.js   Interactive decoder / builder / sensitivity converter
  screenshots/                 Release screenshots embedded in this README
  assets/                      Playground emblem + bundled Inter / JetBrains Mono fonts (OFL)
  STATUS.md                    Verification reports (§16 = v1.0.0-rc1, §17 = GitHub publishing record)
  RELEASE_NOTES_*.md           Release notes per version
uploads/                       Original uploaded emblem art (source for godot/assets/branding/)
```

</details>

## Build from source

<details>
<summary><strong>Build from source — prerequisites, commands and release export</strong> (click to expand)</summary>

Prerequisites: **Rust 1.87+** (stable; the workspace builds on `x86_64-pc-windows-gnu`,
`x86_64-pc-windows-msvc` and `x86_64-unknown-linux-gnu`) and **Godot 4.8-stable (standard
build, .NET not required)** on `PATH`. You only need Rust if you touch `crates/` - content,
maps and UI work runs with the prebuilt bridge.

```powershell
# Windows (PowerShell)
./tools/setup.ps1            # installs godot/bin/gdext_bridge.dll (downloads CI artifact or builds it)
cargo +stable-x86_64-pc-windows-gnu test --workspace   # 146 tests, no engine required
godot --path godot           # run the client
```

```bash
# Linux
./tools/setup.sh
cargo test --workspace
godot --path godot
```

> **No Rust needed for content:** drills (`content/drills/NN_*.toml`), sensitivity presets
> (`content/games.toml`) and arenas (`godot/maps/`) are data-only changes. Grab the bridge
> library from a CI artifact (`gdext_bridge-windows-x64` / `gdext_bridge-linux-x64`) or
> `tools/setup.*`, then run `py -3 tools/validate_content.py content`. See
> `CONTRIBUTING.md`.

### Building a release export

Export templates for Godot 4.8 are required once:
`https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz`
(extract `templates/*` into `%APPDATA%\Godot\export_templates\4.8.stable\` on Windows, or
`~/.local/share/godot/export_templates/4.8.stable/` on Linux). Then:

```powershell
# from the repository root; godot/bin/gdext_bridge.dll (Windows) or libgdext_bridge.so (Linux) must exist
godot --headless --path godot --import
godot --headless --path godot --export-release "Windows Desktop" "$PWD/dist/windows/Sightline.exe"
robocopy content dist/windows/content /MIR
py -3 tools/size_gate.py --export dist/windows --base-limit-mb 350 --full-limit-mb 500
# Windows installer (needs Inno Setup 6: winget install JRSoftware.InnoSetup)
powershell -ExecutionPolicy Bypass -File tools/build_installer.ps1     # -> dist/Sightline-Setup-v1.0.0.exe
```

The bridge library is copied into the export root by Godot's export plugin; `content/` is
deployed beside the executable. `tests/`, `*.uid`, `*.log` and `*.md` are excluded from the
`.pck`. The Linux preset (`--export-release "Linux"`) needs `godot/bin/libgdext_bridge.so`
built on Linux - CI does this in the `release-export` job; exporting Linux from a Windows host
fails at the missing `.so`.

</details>

## Measured performance

<details>
<summary><strong>Measured results — v0.1.0-alpha → v1.0.0-rc1</strong> (tables, caveats and open gaps)</summary>

**v1.0.0-rc1 `[MEASURED]` (no clean-GPU benchmark this sprint `[GAP]`):** gdparse 16/16 touched
`.gd` files parse (headless `--check-only` also exit 0), `cargo test --workspace --release`
**146 passed / 0 failed**, content validation **42/42**, bridge guard **39 checks / 0 problems**,
`size_gate.py --export dist/windows` **PASS** (BASE 233.00 MB / 350 MB and FULL 233.00 MB / 500 MB
before the cleanup rebuild; the final cleaned export below is 123.34 MB). Windowed dev smoke
**140/142** and exported QA **138/142** (both on the pre-visual-pass build) - the only failures
were FPS gates (`fps_avg_ge_240` 153.8 dev / 110.3 exported, `fps_1pct_low_ge_144` 131.1 / 40.3,
`fps_window_sustained` 4011 ms) plus, on the cold exported launch, `boot_under_3s` (3463 ms), all
while a `python` process held ≈3.5–5.6 GB and the machine ran at 18–66 % CPU load. All 10 new
`v100_*` checks pass in both runs (tactile components, pill indicator alignment, squash toggle,
precision slider, toast host, motion, OTL1 round trip, profile-code decode and rejected code).
Earlier installer builds passed silent per-user install and uninstall; the final installer below
was re-tested the same way. Details in `docs/STATUS.md` §16.

**v1.0.0-rc1 visual pass `[MEASURED]` (this build):** gdtoolkit parse clean on every touched
`.gd` file; Godot headless `--import` and boot exit 0 with zero errors; rebuilt export boots
(window title `Sightline`, responding). Windowed dev smoke **137/142**: the 3 FPS gates
(`fps_avg_ge_240` 149.2, `fps_1pct_low_ge_144` 133.2, `fps_window_sustained`) plus 2 checks that
depend on the saved profile in `%APPDATA%\Sightline\settings.cfg` (the suite ran on the user's saved
`preset="vibrant"` and `game_id="valorant"`, so `v040_vibrant_preset_restores_baseline` and
`sens_report_outputs` compare against Balanced / CS2 defaults). That smoke ran on the Vibrant preset
(4x MSAA + FXAA + SSIL + the full cinematic stack). `arena_preview` (1920x1055, `tac_site_a`,
back-to-back, 1.5 s each): full stack 149.7 / 146.5 FPS avg (1 % low 134.6 / 130.0) vs reflections
and volumetric fog off, POM 6 + 4-split CSM + bloom + rim still on, 186.4 / 187.5 avg (1 % low
168.4 / 164.4) - the full stack costs about **21 %**. SSR 24 steps vs off: mean absolute pixel
difference 0.01-0.05 (nearly invisible on the rough floor); the probe with spherical projection
costs about 6 % (box projection about 12 %) and stayed clean on dark trim. That build's export:
`Sightline.pck` 10,470,184 B (SHA-256 `27F38B78C6132BAD131E01D2E20A18D6D599EE30E27A7220EE6B901B546AAB80`),
`Sightline.exe` byte-identical to the first export (`C0697B7F61DCB4C5F81E823A763D7AF847EF3C65F3276DDF29F54AF212AA3A9D`);
its installer (41,658,368 B, SHA-256 `4B1E7D64…BE3AC3F9`) is superseded by the cleaned rebuild
below. Details and A/B shots are in `docs/STATUS.md` 16.9. Clean-GPU FPS is still `[GAP]`.

**v1.0.0-rc1 cleaned rebuild `[MEASURED]` (final release assets):** the stale pre-rebrand
`dist/windows/OpenTacticalLab.exe` + `.pck` files were recycled and the unused
`godot/assets/textures/target_shell_albedo.jpg` (+ `.import`, no code references) was removed.
Re-import exit 0, export exit 0; `Sightline.pck` 9,181,432 B (SHA-256
`9C3AE6BF4414080F6D392FC5B14F377F0E2FB8392902DC6BBF5F52366B6A662F`), `Sightline.exe` unchanged
(`C0697B7F61DCB4C5F81E823A763D7AF847EF3C65F3276DDF29F54AF212AA3A9D`), `gdext_bridge.dll` 15,447,552 B
(`50246FBEC96CFB1CF367C4358B7D53F62486FCF56DFC5D4EFF05B40E53C6C29B`). `size_gate.py --export
dist/windows` **PASS**: BASE 123.34 MB / 350 MB, FULL 123.34 MB / 500 MB (was 233.01 MB with the
stale files). Installer `Sightline-Setup-v1.0.0.exe`: **40,292,588 B (≈ 38.43 MiB), SHA-256
`2837608EEB8886379EBE3D14D7643B9E7C0C934FFBE8B0C3A466838664F1DAB2`** (VersionInfo product
`Sightline`, version `1.0.0.0`, description `Sightline Setup`, company `Sightline Open-Source`);
silent per-user install exit 0 (installed exe/pck/dll hashes equal `dist/windows`, 37 content
files, Start Menu shortcut created, Desktop shortcut absent), installed build boots with window
title `Sightline` and responding, uninstall exit 0 (install dir, shortcut and uninstall key
removed, user data hashes unchanged). Exported QA re-run on the cleaned tree (throwaway smoke
export, configs restored byte-identical, isolated `OTL_DB_PATH`): **136 passed / 6 failed** -
`boot_under_3s` (5150 ms cold launch of the QA export), `v040_vibrant_preset_restores_baseline`
and `sens_report_outputs` (the saved profile is `vibrant` / `valorant`, the checks assume
Balanced / CS2), and the 3 FPS gates (`fps_avg_ge_240` 44.5, `fps_1pct_low_ge_144` 39.2,
`fps_window_sustained` 4003 ms) while a foreign process held the GPU at 97 %. User `settings.cfg`
and `telemetry.db` hashes unchanged. Details in `docs/STATUS.md` 18.

**v0.4.0-beta `[MEASURED]` (no clean-GPU benchmark this sprint `[GAP]`):** another program on
this machine (a non-Godot `python.exe`, ~5 GB VRAM, GPU 40-71 % before and after every run) kept
the GPU busy throughout, so the FPS numbers below are environment-limited and not comparable to
the clean v0.3.0 series above. Rust tests 146/146, content 42/42, bridge guard 39 checks / 0
problems, gdparse 48/48. Windowed dev smoke **122/125** and exported QA **121/125** - the only
failures were the three FPS gates (`fps_avg_ge_240`, `fps_1pct_low_ge_144`,
`fps_window_sustained`) plus, on the cold QA launch only, `boot_under_3s` (4.37 s). Recorded
under that load: dev avg 145.1 / 1 % low 135.5 FPS, QA avg 69.0 / 1 % low 27.6 FPS, while an
earlier run this sprint reached 424 FPS in the harness's half-window diagnostic (960×527) - the
shared GPU, not the renderer, was the limit. All functional v0.4.0 checks pass in dev and in
the exported binary (32/32 drill sweep, all 17 `v040_*` checks incl. the per-pellet impact
markers and the Vibrant preset grade + baseline restore, settings reset with the new `[hud]`
keys). The brief-completion pass added per-pellet shotgun impact markers
(`DrillRunnerNode.get_pellet_marks()`), the opposite-pull / sway-window recoil ghost, the
exclusion of shotgun drills #29-#32 from the sensitivity model, and the **Vibrant** graphics
preset (fifth option; Balanced/Ultra untouched). Repo size 27.47 MB base / 27.56 MB full;
exported Windows folder **123.32 MiB** (129,313,521 B, 40 files; `.pck` 9,152,704 B,
`gdext_bridge.dll` 15,447,552 B SHA-256 `50246FBE…`, `content/` 37 files). Details in
`docs/STATUS.md` §15.10.

### Measured: v0.1.0-alpha, v0.2.0-beta, v0.3.0-beta and v0.4.0-beta `[MEASURED]`

RTX 4050 Laptop GPU (hybrid), D3D12 `12_0` Forward+, 1920×1055 window, Godot 4.8-stable. FPS
numbers are in-engine 4 s windows from `runtime_smoke.tscn`; memory is Windows process counters
(private working set) sampled by a throwaway benchmark script kept outside the repo (raw data in
`docs/STATUS.md` §13, §14 and §15); sizes are byte counts on disk.

| Metric | v0.1.0-alpha | v0.2.0-beta | v0.3.0-beta | Notes |
| --- | --- | --- | --- | --- |
| Avg FPS (5 consecutive runs) | 280.9 | **155.2–184.7** (Balanced, default) / 186–193 (Ultra, user's saved preset) | **187.0–218.8** (Balanced, 5 clean runs, mean 201.7); exported QA at the saved preset: 257.7 | See `[GAP]` below |
| 1 % low FPS (min–max over 5 runs) | 109.1–197.9 | **44.9–153.1** (Balanced) | **166.9–198.3** (Balanced, mean 182.7); cold-shader 187.9; exported QA 230.8 | v0.3.0 gate `fps_1pct_low_ge_144` met |
| p50 FPS (5 runs) | - | 165.9–204.3 | 187.2–220.7 | |
| Worst frame / frames > 8 ms | - | - | 133.4–192.7 FPS worst; **0 frames > 8 ms** in every clean run (max frame 5.19–7.50 ms) | exported QA: worst 209.0, max 4.78 ms |
| Draw calls (peak, in drill) | 312 | **51** | **57** | Primitives peak 12,256–12,272 (dev); exported QA 51 / 11,680 |
| Private working set (MB) | 697.3 | **510.6–524.3** warm; 586.3 cold-shader run | 542.7 (one sampled run; see note) | `[GAP]` low confidence - only one run could be sampled |
| Total working set (MB) | - | 642.8–663.7 | 675.2 (same run) | `[GAP]` low confidence |
| GPU VRAM (dev run) | - | 515.8 MB peak (textures 319.1) | 489.1 MB peak on Balanced boot (textures 251.2) | Hub on the user's saved Ultra preset: 800.6 MB (textures 554.3); exported QA reports the same 800.6 |
| Boot to hub (ms) | - | warm 1.07–1.69 s; cold 1.86 s; total incl. shader pre-warm warm 2.04–2.97 s, cold 4.95 s | warm 1.01–1.21 s; cold-shader 1.60 s; total incl. pre-warm warm 1.83–2.76 s, cold 4.37 s | `boot_under_3s` passes in all v0.3.0 runs and in the exported QA (2.70 s) |
| Repo size (size gate) | 26.9 MB | **26.86 MB** base / 26.96 MB full | **27.19 MB** base / 27.29 MB full | limit 30 MB in v0.1–v0.2; 350 MB base in v0.3.0 |
| Exported Windows folder | not built `[GAP]` | **122.80 MiB** (128,764,345 B) | **123.08 MiB** (129,055,551 B, 36 files) | limit 350 MB base / 500 MB full |
| `.exe` (release template) | - | 104,544,768 B (99.70 MiB) | 104,544,768 B (99.70 MiB) | |
| `.pck` | - | 9,044,044 B (8.63 MiB) | 9,131,040 B (8.71 MiB) | tests excluded |
| `gdext_bridge.dll` | - | 15,094,784 B (14.40 MiB) | 15,283,200 B (14.58 MiB) | rebuilt 0.3.0 |
| `content/` | - | 0.08 MB (26 files) | 0.09 MB (33 files, 28 drills) | |

**Read this before comparing:** the v0.1.0-alpha baseline (280.9 avg / 109.1–197.9 1 % low /
312 draw calls / 697.3 MB) was measured on the older, lighter renderer with the pre-texture
graphics pass. v0.2.0-beta ships the user's fine-tuned visuals (procedural PBR surface textures,
16× anisotropy, 4× MSAA + FXAA/TAA, SSIL bounce light, 125 % supersampling on Ultra, six sky
backdrops). Those cost frame time: average FPS dropped roughly 35–45 % on Balanced and draw
calls fell 84 % (batched arenas). v0.3.0-beta keeps those visuals (Ultra is untouched) and leans
the **Balanced** preset to native resolution + 2× MSAA only (no FXAA, TAA or SSIL): across five
clean runs the average is 187–219 FPS and the 1 % low is 167–198, with zero frames over 8 ms -
the former 4× MSAA + FXAA config measured 177.3 avg / 137.2 1 % low in the same harness. The
1 %-low gate (≥ 144) is now met on Balanced; the 240 FPS average gate is **still not met** in
the dev binary on Balanced and stays an open `[GAP]` - it is reported by the harness, not
enforced in CI. The exported QA run reached 257.7 avg / 230.8 1 % low (108/108 checks) at the
saved Ultra preset.

**Read this before trusting the memory rows:** the only v0.3.0 process-memory sample
(542.7 MB private / 675.2 MB total) overlapped for about 6 s with the start of a second
instance, so treat it as indicative only; v0.2.0's 510.6–524.3 MB warm range was clean. FPS
runs taken while another project on this machine was driving the GPU at 100 % were discarded
and are listed in `docs/STATUS.md` §14.3. Dev and exported runs also differ by preset: the
exported QA harness runs the saved Ultra preset (125 % scale, 4× MSAA, SSIL), which is why it
reports 800.6 MB VRAM vs 489.1 MB for a Balanced dev boot - the "exported build reports ~250 MB
more" note from v0.2.0 is this preset difference `[INF]`.

> **NVIDIA features:** DLAA, Ray Reconstruction and Reflex are not available in Godot 4.8
> (`[GAP]`). The Godot-native equivalents are TAA + 125 % supersampling (Ultra preset), SSIL
> bounce light and a VSync-off low-latency mode.

</details>

## Release budgets

| Budget | Limit | How it is checked |
| --- | --- | --- |
| Install size, base | `< 350 MB` | **Enforced in CI**: `tools/size_gate.py --export dist/windows` and `--export dist/linux` on the real exports, plus `--dist dist` on the assembled `dist/base` |
| Install size, all maps | `< 500 MB` | same |
| Active RAM in a drill | `< 700 MB` | Measured by `runtime_smoke.tscn` and OS process counters; not a CI gate |
| Cold boot → first drill | `< 3 s` | Measured by `godot/tests/runtime_smoke.tscn` (`boot_under_3s`); not a CI gate. Passes warm (1.01–1.69 s; v0.4.0 exported warm 1.48 s); in v1.0.0-rc1 the dev smoke passed and the cold exported launch took 3.46 s while the machine was busy `[GAP]` |
| Frame rate | `240–360+ FPS` on mid-range GPUs | Measured by `godot/tests/runtime_smoke.tscn` (`fps_avg_ge_240`, `fps_1pct_low_ge_144`); not a CI gate. v0.3.0 Balanced on RTX 4050 Laptop: avg 187–219 FPS, 1 % low 167–198 (1 %-low gate met); the 240 avg gate is **still not met** (`[GAP]`). v0.4.0 and v1.0.0-rc1 could not be measured on an idle GPU (v1.0.0-rc1 dev 153.8 avg / 131.1 1 % low, exported QA 110.3 / 40.3 under foreign load) - open `[GAP]` |

Only the size budgets run in CI; RAM, boot time and frame rate are measured locally with the
runtime smoke harness on Godot 4.8 + a discrete GPU. `docs/STATUS.md` §13–§16 record the numbers.

## Continuous integration

`.github/workflows/ci.yml` runs on every push to `main`, every `v*` tag and every pull request — see the [Actions tab](https://github.com/vasugupta-devx/Sightline/actions/workflows/ci.yml) and the CI badge at the top of this page:

1. `rust-tests` - `cargo test --workspace`, clippy (core crates `-D warnings`), `validate_content.py`.
2. `gdparse` - gdtoolkit 4.8.0 parser over every `godot/**/*.gd`.
3. `build-gdext` - matrix: `gdext_bridge-windows-x64` (`.dll`) and `gdext_bridge-linux-x64` (`.so`).
4. `godot-headless` - `check_bridge_usage.py`, Godot 4.8-stable import, headless boot that must
   log the gdext bridge initialisation and the shader warm-up with zero `SCRIPT ERROR`.
5. `size-gate` - assembled `dist/base` (repo + content + both bridge libs).
6. `release-export` - Godot 4.8-stable + export templates, real "Windows Desktop" and "Linux"
   exports (`Sightline.exe` / `Sightline.x86_64` + `Sightline.pck`) with `content/` beside the
   binary, `size_gate.py --export` on both, uploaded as `Sightline-windows-x64` /
   `Sightline-linux-x86_64`.

## Known gaps in v1.0.0-rc1

<details>
<summary><strong>What is not done or not verified yet</strong> (click to expand)</summary>

- **Unsigned installer** - no code-signing certificate, so SmartScreen warns on first run `[GAP]`.
- **Pre-release** - v1.0.0-rc1 is marked as a pre-release on GitHub because it is a release candidate.
- **Clean-GPU FPS** - not measured on an idle GPU this sprint; the FPS gates failed only while another process held the GPU (at the last check a foreign process held the GPU at 97 % and the re-run exported QA averaged 44.5 FPS), and a human motion/a11y review of the tactile components has not been done `[GAP]`. Back-to-back `arena_preview` on the full cinematic stack measured ~150-170 FPS avg on `tac_site_a` (the stack costs ~21 % vs reflections + volumetric fog off); the Performance preset turns SSR, probe, volumetric fog, 8->4 POM layers and 4->2 shadow splits off to recover frame time.
- **NVIDIA App / overlay** - the exe metadata, DX12 renderer and in-app instructions ship, but an entry in NVIDIA App and the Alt+Z overlay inside Sightline were not observed on this machine `[GAP]`.
- **Existing settings keep the old outline** - a `settings.cfg` that already stored `outline="cyan"` still renders the cyan outline until you choose **Off** in Settings -> Targets -> Outline (the new default is `off` for fresh/reset settings).
- **Exported QA harness** - re-run on the cleaned v1.0.0-rc1 tree: **136/142**; the 6 failures are `boot_under_3s` (5150 ms cold launch of the QA export), 2 checks that assume Balanced / CS2 defaults while the saved profile is `vibrant` / `valorant`, and the 3 FPS gates under foreign GPU load (44.5 avg / 39.2 1 % low while another process held the GPU at 97 %). The shipped export itself boots with title `Sightline`, responding, user data untouched.
- **`tests/ui_preview.tscn` stills** were not re-run for v1.0.0 `[GAP]`.
- **Cosmetic legacy names** - `bridge_api.txt` and some source header comments still say "Open Tactical Lab"; internal `OTL*` symbols and `OTL_DB_PATH` are intentionally unchanged.
- **Linux** - the export preset exists and CI builds it, but it has not been run on a Linux desktop and there is no Linux installer; macOS is untested `[GAP]`.
- **Installer scope** - tested in per-user (HKCU) mode only; the all-users path was not exercised `[GAP]`.

</details>

## FAQ

<details>
<summary><strong>Is Sightline a cheat, aimbot or macro tool?</strong></summary>

No. Sightline is a standalone aim and game-sense trainer. Every drill is scored by the in-app
simulation from your raw mouse input. It never ships an auto-aim bot, never reads or writes
another process's memory, and never hooks, injects, overlays or emulates input.

</details>

<details>
<summary><strong>Does it touch my game or its files?</strong></summary>

No. It never attaches to a game client, reads its logs or memory, or draws over its window. The
ML sensitivity optimizer and the blind A/B test learn only from the trainer's own
`telemetry.db`, and the "export" is a sensitivity value plus config text on your clipboard for
you to paste into the game's own settings menu. Crosshair share-code and profile-code import
(and the browser Playground) are plain-text parsers only.

</details>

<details>
<summary><strong>Does it need an internet connection?</strong></summary>

No. The trainer runs fully offline; it has no accounts, no telemetry uploads and no ads. The
browser Playground is a static page that loads only its own files (CSP `default-src 'none'`),
bundles the Inter and JetBrains Mono fonts locally, and sends nothing anywhere.

</details>

<details>
<summary><strong>Where are my settings and stats stored?</strong></summary>

In `%APPDATA%\Sightline` (`settings.cfg`, `telemetry.db` and logs). The installer, upgrades and
the uninstaller never install, overwrite or remove this folder. On first launch a one-time
copy-only migration brings over `settings.cfg` and `telemetry.db` from the old
`Open Tactical Lab` folder; the originals are left untouched.

</details>

<details>
<summary><strong>Why do game names appear in the repository?</strong></summary>

They are factual references in the user-editable sensitivity database (`content/games.toml`) and
as data ids on drills, and they are trademarks of their owners. Sightline is **not affiliated
with, endorsed by, or sponsored by Riot Games, Valve, or Epic Games**. No game assets, map
geometry, weapon models, or audio are copied, ripped, or approximated from any commercial title -
every arena, sound, shader and 3D asset is original procedural or CC0/MIT content generated in
this repository.

</details>

<details>
<summary><strong>What are OTL, OTL1-… and OTL_DB_PATH?</strong></summary>

Historical internal names from when the project was called Open Tactical Lab. Crate names,
`OTL*` class names, `OTL_DB_PATH`, the `otl_original` weapon reference, the `OTL1-…` crosshair
share-code format and the internal `docs/`/`content/` identifiers keep their historical names
for compatibility; only user-facing strings, branding, metadata and export names were renamed
to Sightline.

</details>

<details>
<summary><strong>Where do the sensitivity numbers come from? Are they guaranteed?</strong></summary>

They come from the editable database `content/games.toml` (13 games plus a custom `m_yaw`), and
the conversion maths lives in `crates/input_cal/src/sensitivity.rs`; the Playground mirrors both.
Games change their settings and Yaw values over time, so treat any converted value as a starting
point and verify it in-game. The converter marks each target game with an `exact` or
`approximate` confidence pill.

</details>

<details>
<summary><strong>Are share codes and profile codes safe to paste?</strong></summary>

Yes. Both are plain text decoded locally in the app (or in the Playground page in your browser).
Sightline `OTL1-…` codes carry a SHA-256 checksum and are validated strictly (base64url, ranges,
clamps); profile codes are validated field by field, unsupported features are listed as skipped,
and malformed codes are rejected with a readable reason. Nothing is uploaded.

</details>

<details>
<summary><strong>Is the browser Playground the same as the app?</strong></summary>

It is a faithful JavaScript port of the app's own code: [`godot/ui/crosshair_code.gd`](godot/ui/crosshair_code.gd)
for the codec, [`crates/input_cal/src/sensitivity.rs`](crates/input_cal/src/sensitivity.rs) for
cm/360, eDPI and conversion, and [`godot/ui/theme/tokens.gd`](godot/ui/theme/tokens.gd) for the
six themes. The JS codec was checked against 48 test vectors (checksums, clamping, skipped-feature
order, every malformed-input message). The full trainer - 3D arenas, 32 drills, the optimizer -
needs the desktop app.

</details>

<details>
<summary><strong>Why does Windows SmartScreen warn when I run the installer?</strong></summary>

The installer is not signed with a code-signing certificate yet `[GAP]`. Compare the SHA-256 of
the downloaded `Sightline-Setup-v1.0.0.exe` with the value in [Install](#install) (or
`SHA256SUMS.txt` on the release page); if it matches, choose **More info → Run anyway**.
Alternatively use the portable folder from the `Sightline-windows-x64` CI artifact.

</details>

<details>
<summary><strong>Do I need Rust or Godot to play?</strong></summary>

No - install the Windows build and run it. To build from source you need Godot 4.8-stable;
Rust 1.87+ is only needed if you touch `crates/`, because a prebuilt `godot/bin/gdext_bridge.dll`
ships in the repository.

</details>

<details>
<summary><strong>Why is v1.0.0-rc1 marked as a pre-release?</strong></summary>

Because it is a release candidate: the installer is unsigned, clean-GPU FPS numbers are still
open and a few items in [Known gaps](#known-gaps-in-v100-rc1) are not verified yet. It is fully
usable - the gaps are listed honestly rather than hidden.

</details>

<details>
<summary><strong>Does it run on Linux or macOS?</strong></summary>

The Godot project and the Linux export preset exist, and CI builds a `Sightline-linux-x86_64`
artifact, but the Linux export has not been run on a Linux desktop yet and there is no Linux
installer `[GAP]`; macOS is untested. On Windows, both the installer and the portable folder
work.

</details>

## License

Code: **MIT** (see `LICENSE`). Sightline is not affiliated with Riot Games, Valve, or Epic Games. Procedural assets, shaders and generated textures: **CC0-1.0**.
The four surface albedo tiles in `godot/assets/textures/` were generated locally with
Z-Image Turbo (Apache-2.0) through ComfyUI and post-processed; the model weights (≈ 6.7 GB) are
not part of this repository.
All five crates inherit `license = "MIT"` from `[workspace.package]` in `Cargo.toml`. There is
no automated third-party licence report in CI yet.
The bundled Inter and JetBrains Mono fonts in `godot/assets/fonts/` and `docs/assets/fonts/` are
licensed under the SIL Open Font License 1.1 (licence texts alongside them).

---

*Status: v1.0.0-rc1. `docs/STATUS.md` §16 is the verification report for this release (`§17`
records publishing to GitHub; `§15` covers v0.4.0-beta, `§14` v0.3.0-beta, `§13` v0.2.0-beta):
what shipped, measurements, verification gates, export results and the remaining gaps.
`docs/RELEASE_NOTES_v1.0.0-rc1.md` is the release note.*