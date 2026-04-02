#!/bin/bash
# =============================================================================
#  void-install.sh — Installation complète de Void Linux
#  Niri + noctalia-qs + systemd-boot (UEFI) + Qt — ThinkPad T460s
#
#  CE SCRIPT S'EXÉCUTE DEPUIS LE LIVE USB EN CHROOT
#  Lire void-install-guide.md pour la procédure complète avant de commencer
#
#  Usage : bash void-install.sh
# =============================================================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERREUR]${RESET} $*"; exit 1; }
step()    { echo -e "\n${BOLD}${CYAN}┌─────────────────────────────────────────┐${RESET}"; \
            echo -e "${BOLD}${CYAN}│  $*${RESET}"; \
            echo -e "${BOLD}${CYAN}└─────────────────────────────────────────┘${RESET}"; }

# =============================================================================
# VÉRIFICATIONS PRÉALABLES
# =============================================================================
[[ $EUID -ne 0 ]] && error "Ce script doit être exécuté en root."
command -v xbps-install &>/dev/null || error "xbps-install introuvable. Es-tu bien en chroot Void Linux ?"

# Vérifier qu'on est bien en UEFI
[[ ! -d /sys/firmware/efi ]] && error "Pas de firmware EFI détecté. Ce script requiert un boot UEFI."

# =============================================================================
# COLLECTE DES INFORMATIONS
# =============================================================================
echo
echo -e "${BOLD}╔══════════════════════════════════════════════════════════════╗${RESET}"
echo -e "${BOLD}║        Void Linux — Installation ThinkPad T460s              ║${RESET}"
echo -e "${BOLD}║        Niri + noctalia-qs + systemd-boot + Qt                ║${RESET}"
echo -e "${BOLD}╚══════════════════════════════════════════════════════════════╝${RESET}"
echo

# Disque cible
echo -e "${BOLD}Disques disponibles :${RESET}"
lsblk -d -o NAME,SIZE,MODEL | grep -v loop
echo
read -rp "Disque cible (ex: sda, nvme0n1) : " DISK
DISK="/dev/${DISK}"
[[ ! -b "$DISK" ]] && error "Disque ${DISK} introuvable."

# Utilisateur
read -rp "Nom d'utilisateur : " TARGET_USER
[[ -z "$TARGET_USER" ]] && error "Nom d'utilisateur requis."
read -rsp "Mot de passe utilisateur : " USER_PASS; echo
read -rsp "Mot de passe root : " ROOT_PASS; echo
read -rp "Hostname : " HOSTNAME
[[ -z "$HOSTNAME" ]] && HOSTNAME="voidlinux"

# Timezone
read -rp "Timezone [America/Toronto] : " TIMEZONE
TIMEZONE="${TIMEZONE:-America/Toronto}"

CUSTOM_REPO="https://void-repo.r1xelelo.workers.dev/"
TARGET_HOME="/home/${TARGET_USER}"
CONFIG_DIR="${TARGET_HOME}/.config"

# Partitions selon convention (sda vs nvme)
if [[ "$DISK" == *"nvme"* ]]; then
    EFI_PART="${DISK}p1"
    ROOT_PART="${DISK}p2"
else
    EFI_PART="${DISK}1"
    ROOT_PART="${DISK}2"
fi

echo
echo -e "${BOLD}Résumé de l'installation :${RESET}"
echo "  Disque        : ${DISK}"
echo "  Partition EFI : ${EFI_PART}  (512 Mo — FAT32)"
echo "  Partition root: ${ROOT_PART} (reste — ext4)"
echo "  Utilisateur   : ${TARGET_USER}"
echo "  Hostname      : ${HOSTNAME}"
echo "  Timezone      : ${TIMEZONE}"
echo
echo -e "${RED}${BOLD}ATTENTION : Toutes les données sur ${DISK} seront effacées !${RESET}"
read -rp "Confirmer l'installation ? Taper 'oui' pour continuer : " CONFIRM
[[ "$CONFIRM" != "oui" ]] && { echo "Annulé."; exit 0; }

# =============================================================================
# ÉTAPE 1 — PARTITIONNEMENT
# =============================================================================
step "Partitionnement de ${DISK}"

# Effacer la table de partition existante
wipefs -af "$DISK"
sgdisk -Z "$DISK"

# Créer table GPT + partitions
sgdisk -n 1:0:+512M -t 1:ef00 -c 1:"EFI System"  "$DISK"
sgdisk -n 2:0:0     -t 2:8300 -c 2:"Void Linux"   "$DISK"

# Informer le kernel
partprobe "$DISK"
sleep 2

success "Table GPT créée"
echo "  ${EFI_PART}  — EFI System  (512 Mo)"
echo "  ${ROOT_PART} — Linux root  (reste)"

# =============================================================================
# ÉTAPE 2 — FORMATAGE
# =============================================================================
step "Formatage des partitions"

mkfs.fat -F32 -n "EFI" "$EFI_PART"
success "EFI formatée en FAT32"

mkfs.ext4 -L "voidroot" "$ROOT_PART"
success "Root formatée en ext4"

# =============================================================================
# ÉTAPE 3 — MONTAGE
# =============================================================================
step "Montage des partitions"

mount "$ROOT_PART" /mnt
mkdir -p /mnt/boot/efi
mount "$EFI_PART" /mnt/boot/efi

success "Partitions montées"
echo "  ${ROOT_PART} → /mnt"
echo "  ${EFI_PART}  → /mnt/boot/efi"

# =============================================================================
# ÉTAPE 4 — INSTALLATION DE BASE VOID LINUX
# =============================================================================
step "Installation du système de base Void Linux"

# Installer les paquets de base via xbps-install dans le chroot cible
XBPS_ARCH=x86_64 xbps-install -Sy \
    --repository=https://repo-default.voidlinux.org/current \
    -r /mnt \
    base-system \
    grub-x86_64-efi \
    efibootmgr \
    void-repo-nonfree

success "Système de base installé"

# =============================================================================
# ÉTAPE 5 — CONFIGURATION SYSTÈME (dans le chroot)
# =============================================================================
step "Configuration du système"

# fstab
ROOT_UUID="$(blkid -s UUID -o value "$ROOT_PART")"
EFI_UUID="$(blkid -s UUID -o value "$EFI_PART")"

cat > /mnt/etc/fstab << FSTABEOF
# <filesystem>              <mountpoint>  <type>  <options>         <dump> <pass>
UUID=${ROOT_UUID}  /             ext4    defaults,noatime  0      1
UUID=${EFI_UUID}   /boot/efi     vfat    defaults          0      2
tmpfs                           /tmp          tmpfs   defaults,nosuid,nodev 0 0
FSTABEOF
success "fstab généré"

# Hostname
echo "$HOSTNAME" > /mnt/etc/hostname
success "Hostname : ${HOSTNAME}"

# Timezone
ln -sf "/usr/share/zoneinfo/${TIMEZONE}" /mnt/etc/localtime
success "Timezone : ${TIMEZONE}"

# Locale fr_CA
cat > /mnt/etc/locale.gen << 'LOCEOF'
fr_CA.UTF-8 UTF-8
en_US.UTF-8 UTF-8
LOCEOF

cat > /mnt/etc/locale.conf << 'LOCCONFEOF'
LANG=fr_CA.UTF-8
LC_ALL=fr_CA.UTF-8
LOCCONFEOF
success "Locale fr_CA.UTF-8 configurée"

# rc.conf
cat > /mnt/etc/rc.conf << RCEOF
TIMEZONE="${TIMEZONE}"
KEYMAP="ca"
FONT="lat9w-16"
HARDWARECLOCK="UTC"
RCEOF
success "rc.conf configuré"

# Résolution de noms
cat > /mnt/etc/resolv.conf << 'RESOLVEOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
RESOLVEOF

# =============================================================================
# ÉTAPE 6 — CHROOT : reste de l'installation
# =============================================================================
step "Préparation du chroot"

# Monter les systèmes de fichiers virtuels
mount --rbind /sys  /mnt/sys;  mount --make-rslave /mnt/sys
mount --rbind /dev  /mnt/dev;  mount --make-rslave /mnt/dev
mount --rbind /proc /mnt/proc; mount --make-rslave /mnt/proc

# Copier la résolution DNS dans le chroot
cp /etc/resolv.conf /mnt/etc/resolv.conf

# Générer et exécuter le script interne au chroot
cat > /mnt/tmp/chroot-install.sh << CHROOTEOF
#!/bin/bash
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "\${CYAN}[INFO]\${RESET}  \$*"; }
success() { echo -e "\${GREEN}[OK]\${RESET}    \$*"; }
warn()    { echo -e "\${YELLOW}[WARN]\${RESET}  \$*"; }
step()    { echo -e "\n\${BOLD}\${CYAN}── \$* ──\${RESET}"; }

TARGET_USER="${TARGET_USER}"
TARGET_HOME="/home/\${TARGET_USER}"
CONFIG_DIR="\${TARGET_HOME}/.config"
CUSTOM_REPO="${CUSTOM_REPO}"
EFI_PART="${EFI_PART}"
HOSTNAME="${HOSTNAME}"

# ── Locale ────────────────────────────────────────────────────────────────────
step "Génération des locales"
xbps-reconfigure -f glibc-locales 2>/dev/null || locale-gen
success "Locales générées"

# ── Mots de passe ─────────────────────────────────────────────────────────────
step "Mots de passe"
echo "root:${ROOT_PASS}" | chpasswd
success "Mot de passe root défini"

# ── Utilisateur ───────────────────────────────────────────────────────────────
step "Création de l'utilisateur \${TARGET_USER}"
useradd -m -G wheel,audio,video,optical,storage,network,plugdev,input \
    -s /bin/bash "\${TARGET_USER}"
echo "\${TARGET_USER}:${USER_PASS}" | chpasswd
success "Utilisateur \${TARGET_USER} créé"

# sudo pour wheel
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel
chmod 440 /etc/sudoers.d/wheel
success "sudo configuré pour le groupe wheel"

# ── Dépôts xbps ───────────────────────────────────────────────────────────────
step "Configuration des dépôts xbps"
xbps-install -Syu --yes
echo "repository=\${CUSTOM_REPO}" > /etc/xbps.d/90-custom-noctalia.conf
xbps-install -S --yes || warn "Sync repo custom échoué — vérifier la clé après le reboot"
success "Dépôts configurés"

# ── systemd-boot ──────────────────────────────────────────────────────────────
step "Installation de systemd-boot"
bootctl --esp-path=/boot/efi install
success "systemd-boot installé"

ROOT_UUID="\$(blkid -s UUID -o value /dev/disk/by-label/voidroot 2>/dev/null || blkid -s UUID -o value ${ROOT_PART})"
KERNEL_FILE="\$(ls /boot/vmlinuz-* 2>/dev/null | head -1 | xargs basename 2>/dev/null || echo vmlinuz)"
INITRD_FILE="\$(ls /boot/initramfs-*.img 2>/dev/null | head -1 | xargs basename 2>/dev/null || echo initramfs.img)"

mkdir -p /boot/efi/loader/entries

cat > /boot/efi/loader/loader.conf << 'LOADEREOF'
default void.conf
timeout 3
console-mode auto
editor no
LOADEREOF

cat > /boot/efi/loader/entries/void.conf << ENTRYEOF
title   Void Linux
linux   /\${KERNEL_FILE}
initrd  /\${INITRD_FILE}
options root=UUID=\${ROOT_UUID} rw quiet loglevel=3
ENTRYEOF
success "Entrée de démarrage void.conf créée"
info "Kernel : \${KERNEL_FILE} | Initrd : \${INITRD_FILE}"

# Hook kernel post-install
mkdir -p /etc/kernel.d/post-install
cat > /etc/kernel.d/post-install/99-bootctl << 'HOOKEOF'
#!/bin/sh
bootctl update
HOOKEOF
chmod +x /etc/kernel.d/post-install/99-bootctl
success "Hook post-install kernel créé"

# ── Paquets essentiels ────────────────────────────────────────────────────────
step "Installation des paquets essentiels"
xbps-install -y \
    NetworkManager \
    iwd \
    dbus \
    elogind \
    polkit \
    polkit-kde-agent \
    socklog-void \
    chrony \
    bash-completion \
    curl wget \
    git \
    man-db man-pages \
    util-linux \
    e2fsprogs \
    dosfstools

success "Paquets essentiels installés"

# ── Niri + Wayland ────────────────────────────────────────────────────────────
step "Installation de Niri et de l'environnement Wayland"
xbps-install -y \
    niri \
    wayland wayland-protocols \
    xwayland \
    xdg-desktop-portal xdg-desktop-portal-gnome \
    xdg-utils \
    foot \
    grim slurp \
    wl-clipboard \
    cliphist \
    brightnessctl \
    playerctl \
    kanshi \
    pipewire wireplumber \
    libspa-bluetooth

success "Niri et Wayland installés"

# ── noctalia-qs ───────────────────────────────────────────────────────────────
step "Installation de noctalia-qs"
if xbps-install -y noctalia-qs; then
    success "noctalia-qs installé"
else
    warn "noctalia-qs échoué — vérifier la clé du repo custom après le reboot"
fi

xbps-install -y \
    qt6-base qt6-declarative qt6-wayland \
    qt6-svg qt6-quickcontrols2 \
    libxkbcommon

success "Dépendances Qt6 installées"

# ── Logiciels Qt ──────────────────────────────────────────────────────────────
step "Installation des logiciels Qt"
xbps-install -y \
    dolphin dolphin-plugins \
    konsole \
    yakuake \
    kate \
    gwenview \
    okular \
    ark \
    vlc \
    spectacle \
    kdeconnect \
    qbittorrent \
    qt6ct \
    firefox

success "Logiciels Qt installés"

# ── Polices ───────────────────────────────────────────────────────────────────
step "Installation des polices"
xbps-install -y \
    noto-fonts-ttf \
    noto-fonts-emoji \
    font-jetbrains-mono \
    liberation-fonts-ttf

success "Polices installées"

# ── Tela icon theme ───────────────────────────────────────────────────────────
step "Installation des icônes Tela"
TELA_TMP="\$(mktemp -d)"
git clone https://github.com/vinceliuice/Tela-icon-theme.git --depth=1 "\${TELA_TMP}"
bash "\${TELA_TMP}/install.sh" -d /usr/share/icons
rm -rf "\${TELA_TMP}"
success "Tela icon theme installé"

# ── Outils T460s ─────────────────────────────────────────────────────────────
step "Outils spécifiques ThinkPad T460s"
xbps-install -y \
    tlp tlp-rdw \
    acpi \
    lm-sensors \
    intel-ucode \
    mesa-dri \
    intel-video-accel \
    linux-firmware-intel \
    linux-firmware-iwlwifi

success "Outils ThinkPad et firmware Intel installés"

# ── Services runit ────────────────────────────────────────────────────────────
step "Activation des services runit"
for svc in dbus elogind NetworkManager tlp socklog-void nanoklogd; do
    if [[ -d "/etc/sv/\${svc}" ]]; then
        ln -sf "/etc/sv/\${svc}" /var/service/ 2>/dev/null || true
        success "Service activé : \${svc}"
    else
        warn "Service introuvable : \${svc}"
    fi
done

# ── Configuration Niri ────────────────────────────────────────────────────────
step "Configuration de Niri"
mkdir -p "\${CONFIG_DIR}/niri"
mkdir -p "\${TARGET_HOME}/Pictures/Screenshots"

# Détecter le binaire polkit-kde-agent
POLKIT_BIN=""
for candidate in \
    /usr/lib/polkit-kde-authentication-agent-1 \
    /usr/libexec/polkit-kde-authentication-agent-1 \
    /usr/lib/policykit-1-kde/polkit-kde-authentication-agent-1; do
    [[ -x "\$candidate" ]] && POLKIT_BIN="\$candidate" && break
done

POLKIT_SPAWN=""
if [[ -n "\$POLKIT_BIN" ]]; then
    POLKIT_SPAWN="spawn-at-startup \"\${POLKIT_BIN}\""
    success "polkit-kde-agent trouvé : \${POLKIT_BIN}"
else
    POLKIT_SPAWN='// polkit-agent non trouvé — à compléter manuellement'
    warn "polkit-kde-agent non trouvé, à corriger dans config.kdl"
fi

cat > "\${CONFIG_DIR}/niri/config.kdl" << KDLEOF
// ~/.config/niri/config.kdl — généré par void-install.sh

prefer-no-csd
hotkey-overlay {
  skip-at-startup
}

// ── INPUT ─────────────────────────────────────────────────────────────────────
input {
    keyboard {
        xkb {
            layout "ca"
            variant "multix"
        }
        numlock
    }

    touchpad {
        tap
        natural-scroll
    }

    focus-follows-mouse max-scroll-amount="0%"
}

// ── APPARENCE ─────────────────────────────────────────────────────────────────
cursor {
    xcursor-theme "breeze"
    xcursor-size 24
    hide-when-typing
}

layout {
    gaps 8
    center-focused-column "never"

    preset-column-widths {
        proportion 0.33333
        proportion 0.5
        proportion 0.66667
    }

    default-column-width { proportion 0.5; }

    focus-ring {
        width 4
        active-color "#7fc8ff"
        inactive-color "#505050"
    }

    shadow {
        softness 30
        spread 5
        offset x=0 y=5
        color "#0007"
    }
}

// ── DÉMARRAGE ─────────────────────────────────────────────────────────────────
spawn-at-startup "qs" "-c" "noctalia-shell"
spawn-sh-at-startup "sleep 3 && sed -i 's/\\\\[colors-dark\\\\]/[colors]/' ~/.config/foot/themes/noctalia"
\${POLKIT_SPAWN}

screenshot-path "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"

// ── RÈGLES DE FENÊTRES ────────────────────────────────────────────────────────
window-rule {
    match title="Firefox"
    open-maximized true
}

window-rule {
    match app-id=r#"firefox\$"# title="^Picture-in-Picture\$"
    open-floating true
}

window-rule {
    match app-id=r#"firefox\$"# title="^Incrustation vidéo\$"
    open-floating true
    default-column-width { proportion 0.45; }
    default-window-height { fixed 400; }
}

window-rule {
    match app-id="org.kde.dolphin"
    open-floating true
    default-column-width { proportion 0.45; }
    default-window-height { fixed 500; }
}

// ── ENVIRONNEMENT ─────────────────────────────────────────────────────────────
environment {
    QT_QPA_PLATFORM "wayland"
    QT_QPA_PLATFORMTHEME "qt6ct"
    CLIPHIST_MAX_ITEMS "50"
    XDG_MENU_PREFIX "plasma-"
    XDG_CURRENT_DESKTOP "niri"
    MOZ_ENABLE_WAYLAND "1"
    LANG "fr_CA.UTF-8"
    LC_ALL "fr_CA.UTF-8"
}

// ── RACCOURCIS ────────────────────────────────────────────────────────────────
binds {
    Mod+Shift+Slash { show-hotkey-overlay; }
    Mod+Return hotkey-overlay-title="Terminal (foot)" { spawn "foot"; }
    Mod+B hotkey-overlay-title="Firefox" { spawn "firefox"; }
    Mod+D hotkey-overlay-title="Noctalia Launcher" { spawn-sh "qs -c noctalia-shell ipc call launcher toggle"; }
    Mod+L hotkey-overlay-title="Verrouiller" { spawn-sh "qs -c noctalia-shell ipc call lockScreen lock"; }
    F10 hotkey-overlay-title="Clipboard" { spawn-sh "qs -c noctalia-shell ipc call launcher clipboard"; }

    XF86AudioRaiseVolume allow-when-locked=true { spawn-sh "wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1+ -l 1.0"; }
    XF86AudioLowerVolume allow-when-locked=true { spawn-sh "wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.1-"; }
    XF86AudioMute        allow-when-locked=true { spawn-sh "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"; }
    XF86AudioMicMute     allow-when-locked=true { spawn-sh "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"; }

    XF86AudioPlay  allow-when-locked=true { spawn-sh "playerctl play-pause"; }
    XF86AudioStop  allow-when-locked=true { spawn-sh "playerctl stop"; }
    XF86AudioPrev  allow-when-locked=true { spawn-sh "playerctl previous"; }
    XF86AudioNext  allow-when-locked=true { spawn-sh "playerctl next"; }

    XF86MonBrightnessUp   allow-when-locked=true { spawn "brightnessctl" "--class=backlight" "set" "+10%"; }
    XF86MonBrightnessDown allow-when-locked=true { spawn "brightnessctl" "--class=backlight" "set" "10%-"; }

    Mod+O repeat=false { toggle-overview; }
    Mod+Q repeat=false { close-window; }

    Mod+Left  { focus-column-left; }
    Mod+Down  { focus-window-down; }
    Mod+Up    { focus-window-up; }
    Mod+Right { focus-column-right; }
    Mod+H     { focus-column-left; }
    Mod+J     { focus-window-down; }
    Mod+K     { focus-window-up; }

    Mod+Ctrl+Left  { move-column-left; }
    Mod+Ctrl+Down  { move-window-down; }
    Mod+Ctrl+Up    { move-window-up; }
    Mod+Ctrl+Right { move-column-right; }
    Mod+Ctrl+H     { move-column-left; }
    Mod+Ctrl+J     { move-window-down; }
    Mod+Ctrl+K     { move-window-up; }
    Mod+Ctrl+L     { move-column-right; }

    Mod+Home      { focus-column-first; }
    Mod+End       { focus-column-last; }
    Mod+Ctrl+Home { move-column-to-first; }
    Mod+Ctrl+End  { move-column-to-last; }

    Mod+Shift+Left  { focus-monitor-left; }
    Mod+Shift+Down  { focus-monitor-down; }
    Mod+Shift+Up    { focus-monitor-up; }
    Mod+Shift+Right { focus-monitor-right; }
    Mod+Shift+H     { focus-monitor-left; }
    Mod+Shift+J     { focus-monitor-down; }
    Mod+Shift+K     { focus-monitor-up; }
    Mod+Shift+L     { focus-monitor-right; }

    Mod+Shift+Ctrl+Left  { move-column-to-monitor-left; }
    Mod+Shift+Ctrl+Down  { move-column-to-monitor-down; }
    Mod+Shift+Ctrl+Up    { move-column-to-monitor-up; }
    Mod+Shift+Ctrl+Right { move-column-to-monitor-right; }
    Mod+Shift+Ctrl+H     { move-column-to-monitor-left; }
    Mod+Shift+Ctrl+J     { move-column-to-monitor-down; }
    Mod+Shift+Ctrl+K     { move-column-to-monitor-up; }
    Mod+Shift+Ctrl+L     { move-column-to-monitor-right; }

    Mod+Page_Down      { focus-workspace-down; }
    Mod+Page_Up        { focus-workspace-up; }
    Mod+U              { focus-workspace-down; }
    Mod+I              { focus-workspace-up; }
    Mod+Ctrl+Page_Down { move-column-to-workspace-down; }
    Mod+Ctrl+Page_Up   { move-column-to-workspace-up; }
    Mod+Ctrl+U         { move-column-to-workspace-down; }
    Mod+Ctrl+I         { move-column-to-workspace-up; }

    Mod+Shift+Page_Down { move-workspace-down; }
    Mod+Shift+Page_Up   { move-workspace-up; }
    Mod+Shift+U         { move-workspace-down; }
    Mod+Shift+I         { move-workspace-up; }

    Mod+WheelScrollDown      cooldown-ms=150 { focus-workspace-down; }
    Mod+WheelScrollUp        cooldown-ms=150 { focus-workspace-up; }
    Mod+Ctrl+WheelScrollDown cooldown-ms=150 { move-column-to-workspace-down; }
    Mod+Ctrl+WheelScrollUp   cooldown-ms=150 { move-column-to-workspace-up; }

    Mod+WheelScrollRight      { focus-column-right; }
    Mod+WheelScrollLeft       { focus-column-left; }
    Mod+Ctrl+WheelScrollRight { move-column-right; }
    Mod+Ctrl+WheelScrollLeft  { move-column-left; }

    Mod+Shift+WheelScrollDown      { focus-column-right; }
    Mod+Shift+WheelScrollUp        { focus-column-left; }
    Mod+Ctrl+Shift+WheelScrollDown { move-column-right; }
    Mod+Ctrl+Shift+WheelScrollUp   { move-column-left; }

    Mod+1 { focus-workspace 1; }
    Mod+2 { focus-workspace 2; }
    Mod+3 { focus-workspace 3; }
    Mod+4 { focus-workspace 4; }
    Mod+5 { focus-workspace 5; }
    Mod+6 { focus-workspace 6; }
    Mod+7 { focus-workspace 7; }
    Mod+8 { focus-workspace 8; }
    Mod+9 { focus-workspace 9; }
    Mod+Ctrl+1 { move-column-to-workspace 1; }
    Mod+Ctrl+2 { move-column-to-workspace 2; }
    Mod+Ctrl+3 { move-column-to-workspace 3; }
    Mod+Ctrl+4 { move-column-to-workspace 4; }
    Mod+Ctrl+5 { move-column-to-workspace 5; }
    Mod+Ctrl+6 { move-column-to-workspace 6; }
    Mod+Ctrl+7 { move-column-to-workspace 7; }
    Mod+Ctrl+8 { move-column-to-workspace 8; }
    Mod+Ctrl+9 { move-column-to-workspace 9; }

    Mod+BracketLeft  { consume-or-expel-window-left; }
    Mod+BracketRight { consume-or-expel-window-right; }

    Mod+Comma  { consume-window-into-column; }
    Mod+Period { expel-window-from-column; }

    Mod+R       { switch-preset-column-width; }
    Mod+Shift+R { switch-preset-window-height; }
    Mod+Ctrl+R  { reset-window-height; }
    Mod+F       { maximize-column; }
    Mod+Shift+F { fullscreen-window; }
    Mod+Ctrl+F  { expand-column-to-available-width; }

    Mod+C      { center-column; }
    Mod+Ctrl+C { center-visible-columns; }

    Mod+Minus       { set-column-width "-10%"; }
    Mod+Equal       { set-column-width "+10%"; }
    Mod+Shift+Minus { set-window-height "-10%"; }
    Mod+Shift+Equal { set-window-height "+10%"; }

    Mod+V       { toggle-window-floating; }
    Mod+Shift+V { switch-focus-between-floating-and-tiling; }

    Mod+W { toggle-column-tabbed-display; }

    Print      { screenshot; }
    Ctrl+Print { screenshot-screen; }
    Alt+Print  { screenshot-window; }

    Mod+Escape allow-inhibiting=false { toggle-keyboard-shortcuts-inhibit; }

    Mod+Shift+E    { quit; }
    Ctrl+Alt+Delete { quit; }

    Mod+Shift+P { power-off-monitors; }
}

include "./noctalia.kdl"
KDLEOF

chown -R "\${TARGET_USER}:\${TARGET_USER}" "\${CONFIG_DIR}/niri" "\${TARGET_HOME}/Pictures"
success "config.kdl déployé"

# ── Thème foot noctalia ───────────────────────────────────────────────────────
step "Configuration de foot (thème noctalia)"
mkdir -p "\${CONFIG_DIR}/foot/themes"

cat > "\${CONFIG_DIR}/foot/themes/noctalia" << 'FOOTEOF'
[colors-dark]
background=1a1b26
foreground=c0caf5
selection-background=283457
selection-foreground=c0caf5
regular0=15161e
regular1=f7768e
regular2=9ece6a
regular3=e0af68
regular4=7aa2f7
regular5=bb9af7
regular6=7dcfff
regular7=a9b1d6
bright0=414868
bright1=f7768e
bright2=9ece6a
bright3=e0af68
bright4=7aa2f7
bright5=bb9af7
bright6=7dcfff
bright7=c0caf5
FOOTEOF

cat > "\${CONFIG_DIR}/foot/foot.ini" << 'FOOTINI'
[main]
font=JetBrainsMono:size=11
pad=8x8
include=~/.config/foot/themes/noctalia
FOOTINI

chown -R "\${TARGET_USER}:\${TARGET_USER}" "\${CONFIG_DIR}/foot"
success "foot configuré"

# ── Auto-démarrage de Niri ────────────────────────────────────────────────────
step "Configuration du démarrage automatique"
PROFILE_FILE="\${TARGET_HOME}/.bash_profile"
cat >> "\${PROFILE_FILE}" << 'PROFEOF'

# Démarrage automatique de Niri sur TTY1
if [[ -z "\$DISPLAY" && -z "\$WAYLAND_DISPLAY" && "\$(tty)" == "/dev/tty1" ]]; then
    exec niri-session
fi
PROFEOF
chown "\${TARGET_USER}:\${TARGET_USER}" "\${PROFILE_FILE}"
success "Auto-démarrage Niri configuré"

# ── Reconfiguration finale ────────────────────────────────────────────────────
step "Reconfiguration finale xbps"
xbps-reconfigure -fa
success "Système reconfiguré"

echo
echo -e "\${BOLD}\${GREEN}Chroot terminé avec succès.\${RESET}"
CHROOTEOF

chmod +x /mnt/tmp/chroot-install.sh

# Exécuter le script dans le chroot
info "Entrée dans le chroot..."
chroot /mnt /tmp/chroot-install.sh

# =============================================================================
# ÉTAPE 7 — NETTOYAGE ET FIN
# =============================================================================
step "Nettoyage et démontage"

rm -f /mnt/tmp/chroot-install.sh

umount -R /mnt
success "Partitions démontées"

echo
echo -e "${BOLD}${GREEN}╔══════════════════════════════════════════════════════════════╗${RESET}"
echo -e "${BOLD}${GREEN}║               Installation terminée !                        ║${RESET}"
echo -e "${BOLD}${GREEN}╚══════════════════════════════════════════════════════════════╝${RESET}"
echo
echo -e "${BOLD}Ce qui a été installé :${RESET}"
echo "  ├─ Void Linux base   → ${ROOT_PART} (ext4)"
echo "  ├─ systemd-boot      → ${EFI_PART} (UEFI)"
echo "  ├─ Niri              → config.kdl complet intégré"
echo "  ├─ noctalia-qs       → repo custom ${CUSTOM_REPO}"
echo "  ├─ foot              → thème noctalia Tokyo Night"
echo "  ├─ Tela icon theme   → /usr/share/icons/"
echo "  ├─ Suite Qt          → Dolphin, Konsole, Kate, Okular..."
echo "  ├─ TLP               → gestion batterie ThinkPad"
echo "  └─ Firmware Intel    → Wi-Fi iwlwifi + vidéo"
echo
echo -e "${BOLD}Prochaines étapes après le reboot :${RESET}"
echo "  1. Connecter au Wi-Fi : nmtui"
echo "  2. Configurer qt6ct   : style Fusion + palette Tokyo Night"
echo "  3. Vérifier noctalia  : find /usr -name 'shell.qml'"
echo "  4. Clé repo custom    : si noctalia-qs a échoué pendant l'install,"
echo "     importer la clé dans /var/db/xbps/keys/ puis xbps-install noctalia-qs"
echo
echo -e "${YELLOW}Tu peux maintenant retirer le live USB et redémarrer :${RESET}"
echo "  reboot"
echo
