#!/usr/bin/env bash
# Deploy do preset "toast" do SilentSDDM (tema em /usr/share, root-only).
#
# Roda como:  sudo ~/.local/share/sddm-toast/setup.sh
# Reverter:   sudo ~/.local/share/sddm-toast/setup.sh --undo
#
# Os wallpapers NÃO ficam no repo (gitignored em backgrounds/): o script copia
# de ~/.config/backgrounds na hora do deploy. Trocar aqui se mudar de paper.
set -euo pipefail

THEME_DIR=/usr/share/sddm/themes/silent
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CURSOR=Sunity-cursors-white

KATANA_NAME=a_sword_with_a_black_background.jpg   # tela de login
HELLO_NAME=a_black_computer_monitor_with_a_white_screen.jpg  # tela de trava

if [[ $EUID -ne 0 ]]; then
    echo "erro: rode com sudo (sudo $0)" >&2
    exit 1
fi

# home de quem chamou o sudo (com sudo, $HOME vira /root)
LEAD_HOME="${SUDO_USER:+$(getent passwd "$SUDO_USER" | cut -d: -f6)}"
LEAD_HOME="${LEAD_HOME:-$HOME}"
BG_DIR="$LEAD_HOME/.config/backgrounds"

if [[ "${1:-}" == "--undo" ]]; then
    echo ">> desabilitando o SDDM (você volta a logar no TTY)"
    systemctl disable sddm.service || true
    rm -f /etc/sddm.conf.d/10-toast.conf
    rm -f /usr/share/sddm/faces/*.face.icon
    if [[ -f $THEME_DIR/metadata.desktop ]]; then
        sed -i 's|^ConfigFile=configs/toast.conf|ConfigFile=configs/default.conf|' \
            "$THEME_DIR/metadata.desktop"
    fi
    echo ">> pronto. Reinicie quando quiser."
    exit 0
fi

# ---------- sanidade ----------
for pkg in sddm sddm-silent-theme; do
    pacman -Qq "$pkg" >/dev/null 2>&1 || {
        echo "erro: pacote '$pkg' não instalado." >&2
        echo "      rode antes: yay -S --needed plasma-meta sddm sddm-silent-theme" >&2
        exit 1
    }
done

[[ -d $THEME_DIR ]] || { echo "erro: $THEME_DIR não existe" >&2; exit 1; }

for f in "$BG_DIR/$KATANA_NAME" "$BG_DIR/$HELLO_NAME"; do
    [[ -f $f ]] || { echo "erro: wallpaper não encontrado: $f" >&2; exit 1; }
done

# ---------- tema ----------
echo ">> copiando wallpapers de $BG_DIR"
install -d -m755 "$THEME_DIR/backgrounds"
install -m644 "$BG_DIR/$HELLO_NAME"  "$THEME_DIR/backgrounds/toast-hello.jpg"
install -m644 "$BG_DIR/$KATANA_NAME" "$THEME_DIR/backgrounds/toast-katana.jpg"

echo ">> instalando config do tema"
install -m644 "$SRC/toast.conf" "$THEME_DIR/configs/toast.conf"

echo ">> apontando metadata.desktop -> configs/toast.conf"
if grep -q '^ConfigFile=' "$THEME_DIR/metadata.desktop"; then
    sed -i 's|^ConfigFile=.*|ConfigFile=configs/toast.conf|' "$THEME_DIR/metadata.desktop"
else
    printf '\nConfigFile=configs/toast.conf\n' >> "$THEME_DIR/metadata.desktop"
fi

# ---------- config do sddm ----------
echo ">> /etc/sddm.conf.d/10-toast.conf"
install -d -m755 /etc/sddm.conf.d
install -m644 "$SRC/10-toast.conf" /etc/sddm.conf.d/10-toast.conf

# ---------- cursor (o greeter roda como usuário sddm, não enxerga ~/.local) ----------
if [[ -d $LEAD_HOME/.local/share/icons/$CURSOR && ! -d /usr/share/icons/$CURSOR ]]; then
    echo ">> copiando cursor $CURSOR para /usr/share/icons"
    cp -r "$LEAD_HOME/.local/share/icons/$CURSOR" /usr/share/icons/
fi

# ---------- avatar ----------
# o greeter roda como usuário `sddm` e $HOME é 0700, então ~/.face.icon não é
# legível: o avatar tem que ir para o FacesDir (/usr/share/sddm/faces).
AVATAR_USER="${SUDO_USER:-$(basename "$LEAD_HOME")}"
if [[ -f $SRC/toast.face.icon ]]; then
    echo ">> avatar -> /usr/share/sddm/faces/$AVATAR_USER.face.icon"
    install -d -m755 /usr/share/sddm/faces
    install -m644 "$SRC/toast.face.icon" "/usr/share/sddm/faces/$AVATAR_USER.face.icon"
fi

# ---------- habilita ----------
echo ">> habilitando sddm.service (não inicia agora, só no próximo boot)"
systemctl enable sddm.service

cat <<'EOF'

Pronto. Antes de reiniciar, teste o tema numa janela:
    cp -r /usr/share/sddm/themes/silent /tmp/silent-test
    cd /tmp/silent-test && ./test.sh

Se o greeter não subir depois do reboot:
    Ctrl+Alt+F2 -> login no TTY -> sudo systemctl disable sddm
    (ou: sudo ~/.local/share/sddm-toast/setup.sh --undo)
EOF
