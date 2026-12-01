# SDDM "toast"

Tema do greeter: **SilentSDDM** (`sddm-silent-theme`) rodando com um preset
próprio que reusa a paleta do `quickshell/hyprconf/Theme.qml` (bg `#161719`,
surface `#1e2126`, border `#282a2e`, text `#e4e8ee`, muted `#949eab`, accent
`#d3d9e0`), **Agave Nerd Font** e cantos de 8px.

## O que este pacote stow instala

| caminho | o quê |
|---|---|
| `~/.local/share/sddm-toast/setup.sh` | deploy/undo dos arquivos root-only |
| `~/.local/share/sddm-toast/toast.conf` | preset do tema |
| `~/.local/share/sddm-toast/10-toast.conf` | vai para `/etc/sddm.conf.d/` |
| `~/.local/share/sddm-toast/toast.face.icon` | fonte do avatar, copiado para `/usr/share/sddm/faces/toast.face.icon` |

O avatar **não** pode ficar em `~/.face.icon`: o greeter roda como usuário
`sddm` e `$HOME` é `0700`, então ele nem consegue ler o arquivo. Vai para o
`FacesDir` (`/usr/share/sddm/faces/<user>.face.icon`), que é world-readable.

## O que NÃO vem no stow (root / pacman)

- `/etc/sddm.conf.d/10-toast.conf`
- `/usr/share/sddm/themes/silent/**` (config do tema, `metadata.desktop`)
- `/usr/share/icons/Sunity-cursors-white` (cópia do cursor, o greeter roda
  como usuário `sddm` e não enxerga `~/.local`)
- `/usr/share/sddm/faces/toast.face.icon` (avatar, mesmo motivo: `$HOME` é
  `0700`)

Todos são escritos pelo `setup.sh`.

## Deploy

```bash
yay -S --needed plasma-meta sddm sddm-silent-theme   # instala os pacotes
sudo ~/.local/share/sddm-toast/setup.sh              # deploy + enable do sddm
```

Idempotente: rodar de novo é a forma de republicar depois de mexer no
`toast.conf`. **Atualizar `sddm-silent-theme` reseta o `metadata.desktop`**
(volta para `configs/default.conf`) — rode o script de novo depois do upgrade.

## Preview sem reiniciar

```bash
cp -r /usr/share/sddm/themes/silent /tmp/silent-test
cd /tmp/silent-test && ./test.sh
```

## Visual

1. **Tela de trava** (`[LockScreen]`): mesmo wallpaper do `hyprlock` (o Mac
   "hello."), relógio Agave 104px no canto superior direito, data em pt_BR,
   "pressione qualquer tecla" no rodapé.
2. **Login** (`[LoginScreen]`): wallpaper da katana dessaturado e escurecido,
   avatar + nome + senha à esquerda, seletor de sessão no canto inferior
   esquerdo (Hyprland / Hyprland uwsm / Plasma), layout de teclado e power à
   direita.

## Ajustes rápidos

- **Wallpapers**: trocados por nome no topo do `setup.sh`; os arquivos são
  copiados de `~/.config/backgrounds/` (nunca commitados — o repo ignora
  `backgrounds/`).
- **Posição do login**: `[LoginScreen.LoginArea] position = "left" | "center" | "right"`
  (com `center` use `margin = -1` para centralizar de verdade).
- **Sem tela de trava** (direto ao login): `[LockScreen] display = false`.
- **Sessão padrão**: `[Users] DefaultSession=` no `10-toast.conf`
  (`hyprland.desktop` ou `plasma.desktop`).
- **Greeter Wayland**: `sudo pacman -S weston` e `DisplayServer=wayland`
  (o SDDM 0.21 chama `weston --shell=kiosk`). X11 é o padrão do Arch e não
  precisa de nada extra.

## Se o greeter não subir

`Ctrl+Alt+F2` → login no TTY → `sudo systemctl disable sddm`, ou
`sudo ~/.local/share/sddm-toast/setup.sh --undo`.
