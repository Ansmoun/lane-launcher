#!/bin/sh
set -e
AUTO_YES=0
while [ $# -gt 0 ]; do
    case "$1" in
        -y|--yes) AUTO_YES=1 ;;
        -h|--help) sed -n '2,3p' "$0"; exit 0 ;;
        *) echo "arg desconocido: $1" >&2; exit 1 ;;
    esac
    shift
done
echo "==> lane-launcher fue MOVIDO a lane-bar."
echo "    El launcher ahora vive embebido en el daemon de lane-bar,"
echo "    con cero spawn en cada toggle. Repo archivado."
echo
echo "    Instalar lane-bar:"
echo "      cd ~/proyectos/lane-bar && sudo tools/install.sh -y"
echo
echo "    Atajo (sxhkdrc):"
echo "      super + d"
echo "          /opt/lane-bar/bin/lane-bar toggle-launcher"
exit 1
SRC="${REAL_HOME}/proyectos/lane-launcher"
DST="/opt/lane-launcher"
if [ "$(id -u)" -ne 0 ]; then echo "necesita root"; exit 1; fi
if [ ! -f "$SRC/lane-launcher.lua" ]; then echo "falta $SRC/lane-launcher.lua"; exit 1; fi
if [ ! -d "/opt/lanetk/src/lib" ]; then echo "falta LaneTK"; exit 1; fi
if [ -d "$DST" ] && [ "$AUTO_YES" -eq 0 ]; then
    printf "==> Reemplazar $DST? [y/N] "
    read -r ans
    case "$ans" in y|Y|yes|YES) ;; *) echo "Cancelado."; exit 0 ;; esac
fi
echo "==> lane-launcher — instalación en $DST"
rm -rf "$DST"; mkdir -p "$DST"
tar -C "$SRC" --exclude='./.git' --exclude='*.bak' --exclude='*.bak-*' \
    --exclude='*.orig' --exclude='*.swp' --exclude='.DS_Store' \
    -cf - . | tar -C "$DST" -xf -
chmod -R a+rX,go-w "$DST"
chmod +x "$DST/run"
[ -f "$DST/tools/install.sh" ] && chmod +x "$DST/tools/install.sh"
[ -f "$DST/tools/lane-trigger.sh" ] && chmod +x "$DST/tools/lane-trigger.sh"
cd "$DST"
if ./run -e 'require("lib.app"); require("tab"); print("requires OK")' 2>&1; then
    echo "    OK"
else
    echo "    FALLO" >&2; exit 1
fi
# Instalar el .desktop en ~/.local/share/applications/ del usuario real.
# El .desktop vive en assets/ del repo y apunta a /opt/<app>/run.
# Sin esto, la entrada del menú de aplicaciones queda sin o con la ruta
# equivocada.
APP_NAME="lane-launcher"
DESKTOP_SRC="$DST/assets/$APP_NAME.desktop"
DESKTOP_DIR="$REAL_HOME/.local/share/applications"
if [ -f "$DESKTOP_SRC" ]; then
    mkdir -p "$DESKTOP_DIR"
    cp "$DESKTOP_SRC" "$DESKTOP_DIR/$APP_NAME.desktop"
    chown "$(id -u "${SUDO_USER:-$USER}"):$(id -g "${SUDO_USER:-$USER}" 2>/dev/null || id -g)" \
        "$DESKTOP_DIR/$APP_NAME.desktop" 2>/dev/null || true
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
    fi
    echo "==> .desktop instalado en $DESKTOP_DIR/$APP_NAME.desktop"
fi

echo "==> Instalación completa. lane-launcher en $DST"
