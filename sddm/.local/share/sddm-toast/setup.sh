#!/usr/bin/env bash
# Deploy do preset "toast" do SilentSDDM.
#
# Roda como:  sudo ~/.local/share/sddm-toast/setup.sh
# Reverter:   sudo ~/.local/share/sddm-toast/setup.sh --undo
#
# Os wallpapers do greeter NÃO ficam aqui: eles vêm de
# ~/.config/sddm-toast/wallpapers.conf (editado pelo painel Hypr Config) e são
# copiados para o tema pelo sddm-toast-apply — tanto aqui quanto no
# ExecStartPre do sddm.service, para o painel salvar sem pedir senha.
set -euo pipefail

THEME_DIR=/usr/share/sddm/themes/silent
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CURSOR=Sunity-cursors-white
HELPER=/usr/local/bin/sddm-toast-apply
XSETUP=/usr/local/bin/sddm-toast-xsetup
UNIT_DIR=/etc/systemd/system/sddm.service.d
UNIT=$UNIT_DIR/10-toast-wallpapers.conf
SDDM_CONF=/etc/sddm.conf.d/10-toast.conf

if [[ $EUID -ne 0 ]]; then
    echo "erro: rode com sudo (sudo $0)" >&2
    exit 1
fi

# home de quem chamou o sudo (com sudo, $HOME vira /root)
LEAD_HOME="${SUDO_USER:+$(getent passwd "$SUDO_USER" | cut -d: -f6)}"
LEAD_HOME="${LEAD_HOME:-$HOME}"
GREETER_CONF="$LEAD_HOME/.config/sddm-toast/wallpapers.conf"

if [[ "${1:-}" == "--undo" ]]; then
    echo ">> desabilitando o SDDM (você volta a logar no TTY)"
    systemctl disable sddm.service || true
    rm -f "$SDDM_CONF" "$UNIT" "$HELPER" "$XSETUP"
    rm -f /usr/share/sddm/faces/*.face.icon
    rmdir "$UNIT_DIR" 2>/dev/null || true
    systemctl daemon-reload || true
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

# ---------- tema ----------
echo ">> instalando config do tema"
install -m644 "$SRC/toast.conf" "$THEME_DIR/configs/toast.conf"

echo ">> apontando metadata.desktop -> configs/toast.conf"
if grep -q '^ConfigFile=' "$THEME_DIR/metadata.desktop"; then
    sed -i 's|^ConfigFile=.*|ConfigFile=configs/toast.conf|' "$THEME_DIR/metadata.desktop"
else
    printf '\nConfigFile=configs/toast.conf\n' >> "$THEME_DIR/metadata.desktop"
fi

# ---------- apply dos wallpapers ----------
echo ">> instalando $HELPER"
install -m755 "$SRC/sddm-toast-apply" "$HELPER"

echo ">> instalando $XSETUP (layout do greeter)"
install -m755 "$SRC/sddm-toast-xsetup" "$XSETUP"

echo ">> drop-in do sddm.service (ExecStartPre = $HELPER)"
install -d -m755 "$UNIT_DIR"
cat > "$UNIT" <<EOF
# gerado por ~/.local/share/sddm-toast/setup.sh — não edite à mão
[Service]
ExecStartPre=-$HELPER "$GREETER_CONF"
EOF
systemctl daemon-reload

if [[ -f $GREETER_CONF ]]; then
    echo ">> aplicando wallpapers de $GREETER_CONF"
    "$HELPER" "$GREETER_CONF" || echo "   aviso: alguma wallpaper falhou (o tema mantém a anterior)"
else
    echo ">> aviso: $GREETER_CONF não existe; tema fica com os wallpapers atuais" >&2
fi

# ---------- config do sddm ----------
echo ">> $SDDM_CONF"
install -d -m755 /etc/sddm.conf.d
install -m644 "$SRC/10-toast.conf" "$SDDM_CONF"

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
