# DebPlus

![Release](https://img.shields.io/github/v/release/joaquinkiko/DebPlus)

A TUI installer for Debian 13 "trixie", derived from [butterknife](https://justaguy.dev/drew/butterknife), by the Butterbian project.

Terminal-based. Deliberately simple and elegant. Boot from ISO, choose your settings and windows manager, and reboot into your configured system. System setup kept simple.

A selection of packages and window manager setups are provided for the user, as well as optional full desktop enviroments.

Users may also choose special advanced features like enabling additional apt sources, multiarch-i386, or backports out-of-the-box.

## Features

- **Offline install:** with expanded features available for online modes
- **Partitioning:** both automatic (full disk wipe) and manual modes, with swap partitions
- **Filesystem:** btrfs, ext4, or xfs
- **Encryption:** optional LUKS2 support for added security
- **Snapshots:** optional snapper with scheduled snapshots
- **Secure Boot:** DKMs signing keys and enrollment
- **Hardware detection:** scans the machine and suggests best packages (GPU drivers, Wi-Fi firmware, and so on)
- **Desktops and WMs:** minimal Gnome, Xfce, KDE Plasma, and Sway setups
- **Advanced Options:** auto setup 32-bit (i386) support, backports, swappiness levels, firewall, and sources
- **Extras:** optional default software installs and setup (browsers, development tools, firmware)

## Build from source

```bash
# Requirements
sudo apt install debootstrap xorriso squashfs-tools mtools dosfstools \
  dpkg-dev debian-archive-keyring grub-pc-bin grub-efi-amd64-bin grub-common \
  util-linux coreutils

# Outputs ISO in project directory as 'debplus-trixie-<YYYYMMDD>.iso'
sudo bash build-iso.sh
```

## Testing

```bash
# Verify apt cache
./check-packages.sh

# Install requirements
sudo apt install python3 python3-urwid

# Start installer without editing local machine
sudo python3 -m installer --test
```

## Support

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/joaquinkiko)

## License

GPL-2.0
