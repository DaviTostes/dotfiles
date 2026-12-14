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
| `~/.local/share/sddm-toast/sddm-toast-apply` | vai para `/usr/local/bin/` (apply dos wallpapers) |
| `~/.local/share/sddm-toast/sddm-toast-xsetup` | vai para `/usr/local/bin/` (layout dos monitores no greeter) |
| `~/.local/share/sddm-toast/toast.face.icon` | fonte do avatar |
| `~/.config/sddm-toast/wallpapers.conf` | wallpaper do greeter (o painel Hypr Config edita este arquivo) |

## Layout do greeter (monitores)

O X do greeter não lê o `hyprland.lua`, então o HDMI-A-1 aparecia deitado.
O `sddm-toast-xsetup` roda como root via `[X11] DisplayCommand=` e aplica o
mesmo layout do compositor:

- `HDMI-A-1` 1920x1080 `--rotate left` (equivale ao `transform = 1` do
  Hyprland) em `0x0`;
- `DP-2` 1920x1080, primário, em `1080x0`.

**O Xorg não usa os mesmos nomes do Wayland**: neste hardware, `DP-2` vira
`DisplayPort-1` e `HDMI-A-1` vira `HDMI-A-0`. O script por isso detecta pelo
tipo de conector (DisplayPort/DP e HDMI) em vez de fixar o nome; nomes exatos
dos dois esquemas são tentados primeiro.

O X11 não aceita posição negativa, então o HDMI fica em `x=0` e o DP à
direita — a ordem física (HDMI à esquerda) continua igual. O framebuffer
virtual também precisa crescer para caber o HDMI girado (1080x1920) + o DP
(1920x1080), por isso o script usa `--fb 3000x1920`. O greeter do SDDM 0.21
abre **uma view por monitor**, então cada tela desenha o tema no próprio
tamanho (o vertical não estica mais).

Se preferir o login só no monitor principal, troque o miolo do script por
`xrandr --output HDMI-A-0 --off` (ou o nome que o `xrandr -q` mostrar no
greeter).

## Wallpaper do greeter

`wallpapers.conf` tem **uma** chave — `wallpaper` — com caminho `~/...`. A
mesma imagem é usada na tela de trava (antes de qualquer tecla) e no login,
com o mesmo brilho/saturação: apertar uma tecla só faz o formulário aparecer,
não troca o papel de parede.

Quem aplica é o `sddm-toast-apply`, que copia a imagem para o tema como
`toast-greeter.jpg` (o nome fixo que o `toast.conf` referencia em
`[LockScreen]` e `[LoginScreen]`). O formato antigo (`login`/`lock`) ainda é
lido como fallback, se sobrar em algum lugar.

Ele roda em dois lugares:

- `sudo ~/.local/share/sddm-toast/setup.sh` (deploy manual);
- `ExecStartPre` do `sddm.service`, via
  `/etc/systemd/system/sddm.service.d/10-toast-wallpapers.conf`.

É por isso que o painel consegue salvar sem pedir senha: ele só escreve o
`.conf` no home (como faz com `hyprlock.conf`), e o root aplica na próxima vez
que o greeter subir. Para ver na hora: `sudo sddm-toast-apply
~/.config/sddm-toast/wallpapers.conf`.

## O que NÃO vem no stow (root / pacman)

- `/etc/sddm.conf.d/10-toast.conf`
- `/etc/systemd/system/sddm.service.d/10-toast-wallpapers.conf`
- `/usr/local/bin/sddm-toast-apply`
- `/usr/local/bin/sddm-toast-xsetup`
- `/usr/share/sddm/themes/silent/**` (config do tema, `metadata.desktop`)
- `/usr/share/icons/Sunity-cursors-white` (cópia do cursor, o greeter roda
  como usuário `sddm` e não enxerga `~/.local`)
- `/usr/share/sddm/faces/toast.face.icon` (avatar, mesmo motivo: `$HOME` é
  `0700`, então `~/.face.icon` fica ilegível para o `sddm`)

Todos são escritos pelo `setup.sh`.

## Deploy

```bash
yay -S --needed plasma-meta sddm sddm-silent-theme   # instala os pacotes
sudo ~/.local/share/sddm-toast/setup.sh              # deploy + enable do sddm
```

Idempotente: rodar de novo é a forma de republicar depois de mexer no
`toast.conf` ou no `wallpapers.conf`. **Atualizar `sddm-silent-theme` reseta o
`metadata.desktop`** (volta para `configs/default.conf`) — rode o script de
novo depois do upgrade.

## Preview sem reiniciar

```bash
cp -r /usr/share/sddm/themes/silent /tmp/silent-test
cd /tmp/silent-test && ./test.sh
```

## Visual

1. **Tela de trava** (`[LockScreen]`): o wallpaper do greeter (o mesmo que
   você escolhe no painel), relógio Agave 104px no canto superior direito,
   data em inglês, "press any key" no rodapé.
2. **Login** (`[LoginScreen]`): o mesmo wallpaper, avatar + nome + senha à
   esquerda, seletor de sessão no canto inferior esquerdo (Hyprland /
   Hyprland uwsm / Plasma), layout de teclado e power à direita.

A UI do greeter é toda em inglês (`en_US` na data, "press any key",
"logging in") — só o `toast.conf` define esses textos.

## Ajustes rápidos

- **Wallpaper**: pelo painel Hypr Config → Hyprland → *Greeter — SDDM* (galeria
  ou path), ou à mão no `wallpapers.conf` + `sudo sddm-toast-apply
  ~/.config/sddm-toast/wallpapers.conf`. É o mesmo antes e depois da tecla.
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

## Se escolher Plasma e abrir o Hyprland

Foi o `config.fish`: o `wayland-session` do SDDM roda `fish --login -c …`
(não-interativo) para capturar o ambiente, e o autostart do tty1 dava
`exec start-hyprland` no meio disso, engolindo a sessão. O guard
`status is-interactive` no bloco resolve. Sintoma: o `ps` mostra
`sddm-helper … startplasma-wayland` com um `Hyprland` como filho do
`wayland-session`, e a sessão fica pendurada até você sair.
