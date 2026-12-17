# AGENTS.md

Guidance for AI agents working in this dotfiles repo.

## Layout

XDG-style tree managed with GNU stow (or manual symlinks): each top-level
directory mirrors `$HOME`, e.g. `quickshell/.config/quickshell/shell.qml`
lands at `~/.config/quickshell/shell.qml`.

- `quickshell/` — quickshell shell config (bar + hypr settings panel +
  Super+Space launcher + Super+Alt+Space clipboard history)
- `hypr/` — Hyprland + awww/hyprlock/hypridle configs (Hyprland itself is
  configured in Lua via `hyprland.lua`, which drives Hyprland through the `hl` API)
- `waybar/`, `swaync/`, `swayosd/`, `kitty/`, `fish/`, `tmux/`, `nvim/` — their respective app configs
  (there is no `wofi/` any more: quickshell serves all four binds it used to)
- `gtk/` — `Quickshell-Dark` GTK 3/4 theme mirroring the quickshell palette
  (installed via symlink at `~/.local/share/themes/`, plus the libadwaita
  override symlinked at `~/.config/gtk-4.0/gtk.css`)
- `sddm/` — greeter config: SilentSDDM preset (`toast.conf`), deploy/apply
  scripts and avatar source at `~/.local/share/sddm-toast/`, greeter wallpaper
  picks at `~/.config/sddm-toast/wallpapers.conf`. The files that live under
  `/etc`, `/usr/local/bin` and `/usr/share` are root-owned and are copied by
  `setup.sh`, never stowed — see the SDDM section below.
- `backgrounds/` — **not in this repo any more.** The wallpaper library is
  local-only at `~/.config/backgrounds/` (untracked and gitignored: it is
  several GB and GitHub rejects the push). `wallpaper.conf`, the quickshell
  gallery and `hyprlock.conf` all point there directly, so nothing else needs
  to change; do not `git add` wallpapers back into the tree.

## Neovim (`nvim/.config/nvim/`)

- Plugins are installed with `vim.pack.add` from `lua/plugins/*.lua` (each file
  is auto-required by `init.lua`); LSP servers are enabled in
  `lua/plugins/lsp-snippets.lua`.
- Filetypes with no upstream support get hand-written files instead of a
  plugin: `.bru` (Bruno, plus `bruno_ls`) and `.fga` (OpenFGA authorization
  model DSL) are registered in `init.lua`'s `vim.filetype.add` and backed by
  `syntax/<ft>.vim`, `ftplugin/<ft>.vim` and `indent/<ft>.vim`.
  Nothing in nvim-treesitter nor any LSP covers `fga`, so `syntax/fga.vim` is
  the only highlighter — keep it complete (keywords, type/relation names,
  `[user:*]` / `[group#member]` restrictions, CEL condition bodies).
  Syntax patterns have no `\zs`: use a `\%(...\)\@<=` look-behind instead.

## Quickshell (`quickshell/.config/quickshell/`)

- `shell.qml` is the entry point; `bar/` holds the bar and its pill widgets;
  `hyprconf/` holds the unified Arch Control Center dropdown (`HyprConfig.qml`,
  combining Audio mixer + Wi-Fi + Bluetooth + VPN + Appearance: `wallpaper.conf`
  / `hyprlock.conf` / `hypridle.conf` / SDDM greeter via `Conf.js`; the
  compositor itself is hand-edited in `hyprland.lua`).
  The panel is a `PopupWindow` triggered from the Arch Linux logo (`\uf303`) at
  the top-right corner of `topBar` (one per monitor; left-click toggles,
  right-click toggles master mute, scroll steps volume). Click-outside close
  uses the fullscreen `bar/Catcher.qml` shield — do not turn it back into a
  standalone window. The selected tab is remembered on `topBar`
  (`setSettingsTab`), and an IPC `open <tab>` overrides it for that open.
  Popup anchors are in `topBar`'s local coordinates (dropping below `topBar`,
  flush-right clear of `sideBar` with an 8px gap).
- The Control Center has a pinned master audio quick strip at the top and a
  left navigation rail with five tabs, in `HyprConfig.tabs` order: **Audio**
  (`AudioTab.qml` + `VolSlider.qml`, backed by the shared `Audio.qml` PipeWire
  singleton), **Wi-Fi** (`WifiTab.qml`), **Bluetooth** (`BluetoothTab.qml`),
  **VPN** (`VpnTab.qml`), **Appearance** (`HyprlandTab.qml`, with `Ctrl+1..5`
  shortcuts).
  `HyprlandTab.qml` stacks the configs the panel owns in one scrollable tab
  (`WallpaperSection`, `GreeterSection`, `IdleSection`) with a single footer
  Save that writes and applies only dirty sections. The **wallpaper** card owns
  both the per-monitor `wallpaper.conf` blocks and the single hyprlock
  background (`hyprlock.conf` `background.path`) — the lock row has its own
  gallery target (-2) and **set all** also sets the lock wallpaper. The
  **greeter** card (`GreeterSection.qml`) owns the SDDM wallpaper: it edits
  only `~/.config/sddm-toast/wallpapers.conf` (one `wallpaper` key, gallery
  target -3) because `/usr/share/sddm` is root-owned; the drop-in
  `/etc/systemd/system/sddm.service.d/10-toast-wallpapers.conf` runs
  `/usr/local/bin/sddm-toast-apply` as `ExecStartPre` to copy the pick into
  the theme, so Save never prompts for a password and the greeter opens with
  the last saved value. The same image is used before and after the key press
  (lock + login), so the transition never swaps wallpapers. The compositor settings
  editors (monitors, look & feel, input, animations, autostart) were removed
  from the panel entirely: they live in `hyprland.lua` and are edited by hand.
  The bar's `openSettings(name)` resolves a tab by name and the IPC
  `qs ipc call settings open audio|wifi|bluetooth|vpn|appearance` (plus aliases
  `sound|volume|hyprland|wallpaper|lock|lockscreen|greeter|sddm|idle`) opens
  straight on one; clicking a tab button still owns `root.tab`.
  `HyprConfig.tabIndex()` normalises names (`wifi` == `Wi-Fi`).
- `BluetoothTab.qml` drives BlueZ through `Quickshell.Bluetooth` (no bzmenu):
  bonded devices connect/disconnect/forget natively. Device *icons* are mapped
  from BlueZ icon names to Nerd Font glyphs — `Quickshell.iconPath()` does not
  reliably resolve names like `audio-headset` here. BlueZ refuses the HID
  profile to a non-bonded device and Quickshell 0.3.2 registers no pairing
  agent, so a fresh device is paired by shelling out to `bluetoothctl`
  (pairable → pair → trust → connect → verify via `Process`), which brings its
  own Just Works agent; devices demanding host PIN/passkey entry still can't be
  paired here. `pairable on` is not optional: with Pairable=false bluetoothd
  answers with "No Bonding", prints "Pairing successful" and deletes the
  throwaway key on the first disconnect (device stays Trusted but un-bonded,
  every later connect fails). The sequence restores the previous pairable flag,
  retries once after `remove` when a stale transient `paired` makes `pair`
  answer AlreadyExists, and only reports success when `info` shows
  `Bonded: yes`.
- `WifiTab.qml` drives **NetworkManager** through `nmcli` (`Process`) — NM +
  wpa_supplicant is the only network stack on this machine (`iwd`,
  `systemd-networkd` and the package's `iwgtk-indicator` tray autostart are
  disabled; a user-level `~/.config/autostart/iwgtk-indicator.desktop` with
  `Hidden=true` masks the system one). `Quickshell.Networking` would work too,
  but the CLI matches `VpnTab` and fetches device + AP table + profiles in one
  call. `nmcli -t` escapes `:`/`\` inside fields (SSIDs can contain both) and
  prints errors on **stderr** prefixed with `Error: `, so each line goes
  through `splitT()`. The AP list is deduped by SSID keeping the strongest
  signal, and the active SSID comes from the `IN-USE` column. Known networks
  are the `802-11-wireless` profile names (NM names them after the SSID) and
  are activated with `connection up id`; new ones with
  `device wifi connect … password …`. Never shell-interpolate user text:
  commands are argv arrays (`Process.command`) and the passphrase is its own
  argv element. A rescan right after another one is refused by NM ("Scanning
  not allowed…"), which the error handler reports as a retry hint.
- `VpnTab.qml` drives Proton VPN CLI (`protonvpn`) through `Process` with argv
  arrays (no shell). Parses `status` (Connected + Server/Load/Protocol),
  `info` (account), `countries list` and `cities list <code>` (tabulate
  tables, header/separator skipped). Actions: fastest, random, per-country,
  per-city, manual server ID, disconnect; P2P / Secure Core / Tor flags append
  to the next connect. Like Wi-Fi it loads lazily (`loadVpnIfVisible`, tab 5).
- `bar/Launcher.qml` is the Super+Space app launcher. It is a fullscreen
  `Overlay` layer-shell `PanelWindow` with `Exclusive` keyboard focus, so it is
  typed into directly — no hidden-TextInput workaround like the bar popups.
  Opened via `qs ipc call launcher toggle`. Launcher, clipboard history and the
  two settings tabs cover all four binds wofi used to serve, and wofi/bzmenu/
  iwmenu are gone from the system.
- Launcher ordering is **frecency** (launch count + recency), persisted at
  `Quickshell.stateDir/launcher-usage.json` (i.e.
  `~/.local/state/quickshell/by-shell/<hash>/launcher-usage.json`) through
  `Quickshell.Io.FileView` — quickshell creates that directory itself. Usage
  only breaks ties among matches (capped bonus); it fully drives the
  empty-query list. Reset with `qs ipc call launcher clearUsage`. Note desktop
  entry ids have **no** `.desktop` suffix (`mpv`, not `mpv.desktop`).
- `bar/ClipHistory.qml` is the Super+Alt+Space clipboard history. It only
  replaces wofi's role as the picker — `cliphist` stays as the store (sqlite,
  images included, fed by the `wl-paste --watch cliphist store` autostart).
  It runs `cliphist list` through a `Quickshell.Io.Process` +
  `StdioCollector` (parsing `<id>\t<preview>`, first tab only) and copies with
  `cliphist decode <id> | wl-copy` (the pipe is what keeps images working).
  Opened via `qs ipc call clipboard toggle`; same fullscreen `Overlay` +
  `Exclusive` keyboard approach as the launcher. `Component.onCompleted` warms
  the listing once at shell start and `refresh()` then re-runs `cliphist list`
  in the background on every open **without clearing it**, so the panel never
  opens empty and pops in a moment later; the rows are swapped in when the
  process answers.
- Per-component QML files are registered in `hyprconf/qmldir`; shared state
  lives in singletons (`HyprSettings`, `Theme`) and is referenced directly by
  name from files in the same directory — no import needed.
- `WallpaperImage.qml` renders wallpaper paths for the gallery grid
  (`WallpaperGrid.qml`) and the `PreviewBox` used by the wallpaper card. GIFs
  are **not** animated in the panel: quickshell 0.3.2 + Qt 6.12 crashes in
  `AnimatedImage`/the gif plugin, so the first frame is extracted once with
  `ffmpeg` into `$XDG_RUNTIME_DIR/qs-gifframes` and shown as a still (the
  desktop still animates via awww). The extraction is re-kicked whenever the
  source changes — `frameUrl` must be cleared first, otherwise a row that
  switches GIF → GIF keeps rendering the previous GIF's frame. Late stdout
  from a stale run is discarded by comparing its piggybacked source path, and
  `animate` is only API compatibility now. Needs `qt6-imageformats` (libqgif).
- **Style:** everything must follow the dropdown palette, defined once in
  `hyprconf/Theme.qml` (bg `#161719`, border `#282a2e`, surface `#1e2126`,
  hover `#282c33`, text `#e4e8ee`, muted `#949eab`, accent `#d3d9e0`,
  secondary accent `#8b95a3`, dark-on-accent `#101216`, font
  `Agave Nerd Font`). Never hardcode colors or the font family in components —
  reference `Theme.*`.
- Interactions use Pomodoro-style motion: `ColorAnimation` 150–200ms on
  colors, small hover scale pops (`1.04`–`1.07`) with `OutCubic` easing.
- **Window lifetime is the shell's dominant performance cost.** quickshell
  destroys a layer/popup window the moment it stops being visible
  (`WlrLayershell::deleteOnInvisible` and `ProxyPopupWindow` both return true)
  and rebuilds it — Wayland surface, GL context, render thread, glyph atlas —
  on the next show. Anything bound to `mouse.containsMouse` therefore pays a
  whole window build per hover. `bar/Tip.qml` waits out a `showDelay` dwell
  (260ms) before its window is created and tracks existence with the explicit
  `windowUp` flag, so sweeping the pointer across the bar maps nothing and a
  tip that never appeared never lingers; click-driven tips (the clock's
  calendar) pass `showDelay: 0`. Keep that in mind before adding a
  hover-driven `visible`.
- **Fullscreen helper windows must bind `screen`.** A `PanelWindow` without an
  explicit screen follows the *focused* monitor, not the bar that owns it, so
  `bar/Catcher.qml` (click-outside shield) and `bar/Toasts.qml` (toast stack)
  each bind the screen of their bar — otherwise the catcher covered the wrong
  display and every monitor's toast stack piled up on the same corner.
- The launcher and the clipboard picker *cannot* stay mapped (Exclusive
  keyboard focus would swallow every key while hidden), so each open really
  does build a fullscreen window — keep the open path cheap instead.
  `bar/Launcher.qml` snapshots the entries into plain records (`{ id, entry,
  nameL, genericL }`) only when `DesktopEntries` changes, searches the
  pre-lowercased copies with plain string sorts (no `localeCompare`), memoizes
  resolved icon URLs, and both panels hand the `ListView` a new array only when
  the visible slice actually changed — assigning a fresh array rebuilds every
  delegate.
- `bar/Cava.qml` is a singleton that runs **one** `cava` process for the whole
  shell (the Player pill is per-monitor, so running it inside the pill would
  spawn one per screen) and publishes `levels`/`live`. cava runs with its own
  config (`quickshell/.config/quickshell/cava.conf`, reached via
  `Quickshell.shellPath`) that emits raw ASCII frames on stdout; `Process` +
  `SplitParser` read them, `stdbuf -oL` defeats pipe block-buffering.
  `bar/Player.qml`'s soundwave renders `Cava.levels` while `Cava.live`, and
  falls back to its synthetic animation otherwise — so the shell works fine
  when `cava` is not installed.
- `bar/Github.qml` (singleton) + `bar/GithubPill.qml` are the GitHub pill in the
  **top bar, immediately right of the tray**. The singleton polls `gh` (argv
  only) every 60 s and on panel open: `gh api graphql` for the viewer's open
  PRs + check rollup, `gh api notifications?per_page=50` for unread
  `PullRequest`/`CheckSuite` threads, and
  `gh api repos/<repo>/actions/runs?per_page=20` for queued/in-progress runs in
  the 8 most recently pushed repos plus repos touched by those PRs/notifications
  (cap 8; repos with Actions disabled are skipped). The panel is a `Tip` +
  `Catcher` (click-only, no hover window) showing unread notifications and
  running Actions first, then open PRs; rows open their URL with `xdg-open`.
  New notifications toast once via `notify-send -a GitHub`, deduped on
  `<thread id>|<updated_at>` and suppressed while `panelsOpen > 0`; the first
  successful poll only primes the set. `qs ipc call github toggle`
  (`SUPER+SHIFT+G`) opens the focused monitor's panel. The pill shows the open
  PR count, an unread bubble and a green dot while Actions run.
- `bar/TypeTest.qml` is the desktop "desk toys" window: a fullscreen
  **Bottom**-layer `PanelWindow` (namespace `quickshell-desk`) shown only while
  the focused monitor's active workspace has no toplevels
  (`monitor.activeWorkspace.toplevels`), following the focused monitor like the
  launcher. It hosts the monkeytype-style typing test AND the arcade games
  (`bar/DeskGames.qml`: 2048 / mines / dice / snake — the old arcade bar pill
  is gone).
  `view` picks what shows: -1 nothing, 0 typing, 1..4 games; a row of tabs at
  the bottom center toggles it — idle they sit flush in the bar's colour with
  only their outer top corners rounded (ONE "mound"), and on hover the gaps
  open, they lift and become pills (all one animation; `HoverHandler`, not a
  MouseArea, so the tabs keep their own hover/click). Keyboard is
  `WlrKeyboardFocus.OnDemand` (constant), **not** `Exclusive` — so Hyprland
  keybinds are never swallowed — and the surface unmaps whenever a window exists
  (an unmapped surface grabs nothing, which also dodges Hyprland's bug where
  dropping interactivity back to `None` strands the keyboard). Typed into
  directly via a hidden `TextInput` (launcher model); the 2048 board reads the
  arrow keys through it too. Modes: time (15/30/60) / words (10/25/50) +
  difficulty (normal/punct/num); metrics WPM/raw/accuracy/consistency. The word
  list is run-grouped RichText in a read-only `TextEdit` (only
  TextEdit/TextInput expose `positionToRectangle`, which the caret needs). PBs
  persist through the `TypeStore` singleton (`typing-pbs.json` in `stateDir`);
  `qs ipc call typetest toggle|enable|disable` flips the typing view.
- `bar/Assistant.qml` (singleton) + `bar/AssistantHud.qml` +
  `bar/AssistantOverlay.qml` + `bar/assistant-daemon.py` implement the fast
  voice assistant backed by Gemini 4 Live (`models/gemini-4-live` over `v1beta`
  WebSocket `BidiGenerateContent`). Triggered via `SUPER+A`
  (`qs ipc call assistant toggle`) or the launcher's `>` command palette (no
  bar pill); zero background processes run while closed. `assistant-daemon.py`
  streams 16kHz PipeWire mic audio (`pw-record`, multi-source auto-lock) and
  plays 24kHz PCM (`pw-cat -p`) with <30ms barge-in flush, live input/output
  transcriptions, Google Search grounding source chips, and a full direct PC
  action + GUI computer-use suite (`run_shell`, `files`, `open_url`,
  `launch_app`, `capture_screen` with HUD thumbnail, `control_audio`,
  `control_media` via MPRIS, `clipboard` + `cliphist`, `control_hyprland`,
  `control_system`, `control_network` Wi-Fi/BT/VPN, `set_timer`, plus Wayland
  mouse/keyboard automation `ui_click`, `ui_move`, `ui_drag`, `ui_scroll`,
  `ui_type`, `ui_key` via `hyprctl movecursor` + `ydotool` + `wtype` with
  normalized `0..1000` coordinates, automatic post-action screen refresh, HUD
  click-through ducking, and `AssistantOverlay` click-ripple feedback). Reads `GEMINI_API_KEY` from env or
  `~/.local/state/quickshell/gemini.key` (`0600`, outside the stowed repo),
  with an inline setup field in the HUD when missing. Opens minimized as a
  compact circular audio-wave orb on `SUPER+A` and stays minimized while tools
  or searches run (left-click expands into the full card view with live
  transcript and dynamic action cards, right-click mutes mic, middle-click or
  `SUPER+A` stops); clicking outside minimizes back without stopping the
  session, and voice output volume (0–150%) is adjustable live and persisted in
  `assistant-prefs.json`.
- Validate changes with `qmllint <file>.qml` (run from
  `quickshell/.config/quickshell/`) before finishing. Live reload with
  `qs` only if the user asks for it.

## Hyprland configs

- `hyprland.lua` is the single source of truth and uses the Lua config API
  (`hl.env`, `hl.exec_cmd`, `hl.monitor`, `hl.config`, `hl.curve`,
  `hl.animation`, `hl.bind`, …) — keep new settings there, do not create a
  parallel `hyprland.conf` or a panel-generated lua file. Monitors, look &
  feel, input, per-leaf animations and autostart all live in it and are
  **hand-edited**; the panel no longer writes any lua.
- The quickshell `hyprconf/` panel writes `wallpaper.conf`, `hyprlock.conf`, and
  `hypridle.conf` in place; keep its parse/serialize round-trip (`Conf.js`)
  lossless when touching that code. The wallpaper card writes both
  `wallpaper.conf` and the hyprlock `background.path`; its gallery targets are
  monitor rows (`galleryRow >= 0`), **set all** (`-1` = every monitor + lock)
  and lock-only (`-2`).
- Wallpapers run through **awww** (swww's successor), not hyprpaper, so
  animated GIFs work. `wallpaper.conf` is the source of truth
  (`transition = <awww type>` plus one hyprpaper-style `wallpaper { … }`
  block per monitor); `scripts/wallpaper-apply` parses it and issues
  `awww img -o <monitor> --resize <fit_mode>`, and is the single apply path
  used by both the autostart in `hyprland.lua` and the panel's Save.
  `awww-daemon` must be running first — the script polls `awww query` for it.

## SDDM (greeter)

- The greeter is **SilentSDDM** (`sddm-silent-theme`, AUR) with a custom preset,
  `sddm/.local/share/sddm-toast/toast.conf`, stowed at
  `~/.local/share/sddm-toast/`. It reuses the `hyprconf/Theme.qml` palette and
  Agave Nerd Font: `[LockScreen]` mirrors `hyprlock.conf` (clock top-right),
  `[LoginScreen]` puts the login area on the left, and both share the same
  `background = "toast-greeter.jpg"` plus the same brightness/saturation —
  pressing a key fades the form in, it never swaps the wallpaper. All greeter
  text is English (`en_US` date, "press any key", "logging in").
- Stow delivers `~/.local/share/sddm-toast/` and
  `~/.config/sddm-toast/wallpapers.conf`. `/etc/sddm.conf.d/10-toast.conf`,
  `/etc/systemd/system/sddm.service.d/10-toast-wallpapers.conf`,
  `/usr/local/bin/sddm-toast-apply`, `/usr/share/sddm/themes/silent/**`
  (including `metadata.desktop`'s `ConfigFile=`), the greeter cursor copy and
  `/usr/share/sddm/faces/<user>.face.icon` are root/pacman territory —
  `sudo ~/.local/share/sddm-toast/setup.sh` writes them, and `--undo` reverts.
  Never symlink the repo into `/usr/share`.
- **Greeter wallpaper** lives in `wallpapers.conf` (single `wallpaper` key;
  `~` is expanded against the owner's home, derived from the file's own path;
  the old `login`/`lock` keys are read as a fallback). The quickshell
  `GreeterSection` edits that file; `sddm-toast-apply` copies the image into
  the theme as `toast-greeter.jpg`. It is the single apply path and runs from
  the `sddm.service` drop-in (`ExecStartPre=-…`) and from `setup.sh` — the
  panel cannot write `/usr/share`, and a password prompt on every Save would
  be unusable. The wallpaper itself stays out of the repo.
- The avatar cannot live at `~/.face.icon`: the greeter runs as user `sddm`
  and `$HOME` is `0700`, so it is unreadable there. `setup.sh` installs
  `toast.face.icon` into the `FacesDir` instead.
- A `sddm-silent-theme` upgrade restores `metadata.desktop`'s
  `ConfigFile=configs/default.conf`; re-run the setup script after upgrading
  the package.
- **Greeter monitor layout**: the greeter's X server does not read
  `hyprland.lua`, so `sddm-toast-xsetup` (installed by `setup.sh`, wired as
  `[X11] DisplayCommand=`) applies the same arrangement with `xrandr`:
  `HDMI-A-1` rotated left at `0x0`, `DP-2` primary at `1080x0`. X11 has no
  negative coordinates, so the HDMI sits at x=0 and the DP-2 to its right —
  physical order preserved. **The Xorg output names differ from Wayland's**:
  on this hardware Xorg reports `DisplayPort-1` for the DRM `DP-2` and
  `HDMI-A-0` for the DRM `HDMI-A-1`, so the script detects by connector type
  (DisplayPort/DP, HDMI) with exact-name fast paths for both schemes. It also
  sets `--fb 3000x1920`, because the rotated HDMI (1080x1920) plus the DP
  (1920x1080) no longer fit the default framebuffer; without it `xrandr`
  silently leaves the layout unchanged. Check `journalctl -t
  sddm-toast-xsetup` after a greeter restart. SDDM 0.21 opens **one view per
  screen**, so each monitor renders the theme at its own size.
- **`fish` login shells are in the session path**: SDDM's `wayland-session`
  runs `$SHELL --login -c …` when the user shell is fish, which sources
  `config.fish`. The tty1 Hyprland autostart **must** stay guarded by
  `status is-interactive` — without it, `exec start-hyprland` replaces the
  session launch and picking Plasma boots Hyprland (and leaves
  `wayland-session` blocked until Hyprland exits).

## Conventions

- QML: 4-space indent in `hyprconf/`, 2-space in `bar/` — match the file
  you are editing.
- No build system or dependency install; plain file edits are the whole
  workflow.
