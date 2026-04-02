# Guide d'installation — Void Linux sur ThinkPad T460s
## Niri + noctalia-qs + systemd-boot + Qt

---

## Vue d'ensemble

```
Live USB  →  WiFi  →  bash void-install.sh  →  reboot  →  nmtui
```

Le script `void-install.sh` fait tout automatiquement :
partitionnement, formatage, installation, chroot, config Niri, noctalia-qs.
Tu n'as besoin de rien d'autre que le live USB et une connexion réseau.

---

## 1. Créer le live USB

Sur une autre machine :

```bash
# Télécharger l'ISO Void Linux (glibc, x86_64)
# https://voidlinux.org/download/

# Linux
dd if=void-live-x86_64-*.iso of=/dev/sdX bs=4M status=progress conv=fsync

# Windows : utiliser Rufus ou balenaEtcher
```

---

## 2. Démarrer depuis le live USB

1. Insérer le live USB dans le T460s
2. Allumer → appuyer sur **F12** pour le menu de démarrage
3. Sélectionner le USB dans la liste UEFI (pas Legacy)
4. Au menu Void Linux → choisir **Void Linux (RAM)**
5. Login : `root` / mot de passe : `voidlinux`

---

## 3. Connexion au Wi-Fi depuis le live USB

### Option A — iwd (recommandé, déjà présent sur le live)

```bash
# Démarrer iwd
sv start iwd   # ou :  iwctl

# Dans le shell iwctl :
iwctl
[iwd]# device list                    # repérer wlan0 ou similaire
[iwd]# station wlan0 scan
[iwd]# station wlan0 get-networks     # lister les réseaux visibles
[iwd]# station wlan0 connect "NomDuWiFi"
# → saisir le mot de passe quand demandé
[iwd]# exit

# Vérifier la connexion
ping -c 3 voidlinux.org
```

### Option B — wpa_supplicant (si iwd absent)

```bash
# Scanner les réseaux
ip link set wlan0 up
iw dev wlan0 scan | grep SSID

# Se connecter
wpa_passphrase "NomDuWiFi" "MotDePasse" > /tmp/wifi.conf
wpa_supplicant -B -i wlan0 -c /tmp/wifi.conf
dhclient wlan0

# Vérifier
ping -c 3 voidlinux.org
```

### Option C — Câble Ethernet

Brancher le câble → connexion automatique dans la plupart des cas.
Si non : `dhclient eth0`

---

## 4. Transférer et exécuter le script

### Depuis une clé USB secondaire

```bash
# Lister les périphériques
lsblk

# Monter la clé (ex: sdb1)
mount /dev/sdb1 /mnt
cp /mnt/void-install.sh /root/
umount /mnt
```

### Depuis le réseau (wget/curl)

```bash
# Si tu as hébergé le script quelque part
wget https://ton-serveur.exemple/void-install.sh
# ou
curl -O https://ton-serveur.exemple/void-install.sh
```

### Exécuter

```bash
chmod +x void-install.sh
bash void-install.sh
```

Le script va demander :
- Le disque cible (ex: `sda`)
- Un nom d'utilisateur
- Un mot de passe utilisateur
- Un mot de passe root
- Un hostname
- La timezone (défaut: `America/Toronto`)

Puis il affiche un résumé et demande confirmation avant d'effacer quoi que ce soit.

---

## 5. Schéma de partitionnement créé par le script

```
Disque : /dev/sda  (ou nvme0n1 selon le T460s)
┌─────────────────────────────────────────────────┐
│  /dev/sda1  │  512 Mo  │  FAT32  │  /boot/efi  │  EFI System
│  /dev/sda2  │  reste   │  ext4   │  /           │  Void Linux root
└─────────────────────────────────────────────────┘
```

Pas de partition swap séparée — configurer un swapfile après si besoin :
```bash
dd if=/dev/zero of=/swapfile bs=1M count=4096
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap defaults 0 0' >> /etc/fstab
```

---

## 6. Après le reboot — Première connexion

### Se connecter

Login sur TTY1 avec ton nom d'utilisateur.
Niri démarre automatiquement depuis `~/.bash_profile`.

### Wi-Fi avec NetworkManager

```bash
# Interface texte simple
nmtui

# Ou en ligne de commande
nmcli device wifi list
nmcli device wifi connect "NomDuWiFi" password "MotDePasse"
```

### Vérifier noctalia-qs

```bash
# Localiser les fichiers QML
find /usr -name 'shell.qml' 2>/dev/null

# Si noctalia-qs a échoué pendant l'install (clé manquante)
# Importer la clé du repo custom, puis :
sudo xbps-install noctalia-qs
```

### Configurer qt6ct

Lancer `qt6ct` depuis un terminal, puis :
- **Style** : Fusion
- **Palette** : choisir "Personnalisée" et appliquer les couleurs Tokyo Night
- **Icônes** : Tela ou Tela-dark
- Sauvegarder et relancer les applications Qt

---

## 7. Résolution de problèmes courants

### Le système ne démarre pas après install

```bash
# Redémarrer depuis le live USB
# Monter les partitions
mount /dev/sda2 /mnt
mount /dev/sda1 /mnt/boot/efi

# Vérifier l'entrée systemd-boot
cat /mnt/boot/efi/loader/entries/void.conf

# Vérifier que le kernel et l'initrd existent aux chemins indiqués
ls /mnt/boot/efi/
ls /mnt/boot/

# Corriger si nécessaire et régénérer
chroot /mnt bootctl update
```

### noctalia-qs refuse de s'installer (signature)

```bash
# Depuis le système installé
# Trouver et importer la clé publique du repo
ls /var/db/xbps/keys/
# La clé du repo custom doit être présente — contacter le mainteneur
# du repo https://void-repo.r1xelelo.workers.dev/ pour obtenir la clé publique
```

### Wi-Fi Intel non détecté

```bash
# Vérifier que le firmware est chargé
dmesg | grep iwlwifi

# Si absent
sudo xbps-install linux-firmware-iwlwifi
sudo reboot
```

### Niri ne démarre pas

```bash
# Tester en ligne de commande
niri --version
niri validate-config  # vérifier la config kdl

# Vérifier les logs
journalctl --user -xe
```

---

## 8. Références

- Void Linux Handbook : https://docs.voidlinux.org/
- Niri wiki : https://github.com/YaLTeR/niri/wiki
- noctalia-qs : https://github.com/rxyhn/noctalia
- systemd-boot : https://wiki.archlinux.org/title/systemd-boot
- Tela icons : https://github.com/vinceliuice/Tela-icon-theme
- Repo custom : https://void-repo.r1xelelo.workers.dev/
