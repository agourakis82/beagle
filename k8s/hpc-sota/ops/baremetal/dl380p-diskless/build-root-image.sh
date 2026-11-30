#!/bin/bash
set -euo pipefail

IMAGE="/mnt/hpc-local-nvme/nvmeof-boot-dl380p-2m221201bl.img"
MOUNTPOINT="/mnt/dl380p-root-build"
NQN="nqn.2026-10.dev.sounio:boot-dl380p-2m221201bl"
NS_ENABLE="/sys/kernel/config/nvmet/subsystems/$NQN/namespaces/1/enable"
ASSETS="/opt/dl380p-diskless/assets"

[[ "$(hostname)" == "r740-proxmox" ]] || { echo "Refusing: wrong host" >&2; exit 1; }
[[ -f "$IMAGE" ]] || { echo "Refusing: backing image missing" >&2; exit 1; }
[[ "$(stat -c %s "$IMAGE")" == "137438953472" ]] || { echo "Refusing: unexpected image size" >&2; exit 1; }
[[ -d "$ASSETS" ]] || { echo "Refusing: assets missing" >&2; exit 1; }

cleanup() {
  set +e
  for path in run sys proc dev/pts dev; do
    mountpoint -q "$MOUNTPOINT/$path" && umount -l "$MOUNTPOINT/$path"
  done
  mountpoint -q "$MOUNTPOINT" && umount "$MOUNTPOINT"
  [[ -e "$NS_ENABLE" ]] && echo 1 > "$NS_ENABLE"
}
trap cleanup EXIT

echo 0 > "$NS_ENABLE"
mkdir -p "$MOUNTPOINT"
if [[ "$(blkid -s TYPE -o value "$IMAGE" 2>/dev/null || true)" != "ext4" ]]; then
  mkfs.ext4 -F -L dl380p-root "$IMAGE"
fi
mount -o loop,nodiscard "$IMAGE" "$MOUNTPOINT"

if [[ ! -s "$MOUNTPOINT/etc/debian_version" ]]; then
  debootstrap --arch=amd64 --components=main,contrib,non-free-firmware trixie "$MOUNTPOINT" http://deb.debian.org/debian
fi

install -m 0644 "$ASSETS/hostname" "$MOUNTPOINT/etc/hostname"
install -m 0644 "$ASSETS/hosts" "$MOUNTPOINT/etc/hosts"
install -m 0644 "$ASSETS/default-locale" "$MOUNTPOINT/etc/default/locale"
install -m 0644 "$ASSETS/interfaces" "$MOUNTPOINT/etc/network/interfaces"
install -D -m 0644 "$ASSETS/10-dl380p-underlay.link" "$MOUNTPOINT/etc/systemd/network/10-dl380p-underlay.link"
install -m 0644 "$ASSETS/sources.list" "$MOUNTPOINT/etc/apt/sources.list"
install -D -m 0644 "$ASSETS/pve-no-subscription.sources" "$MOUNTPOINT/etc/apt/sources.list.d/pve-no-subscription.sources"
install -D -m 0644 /usr/share/keyrings/proxmox-archive-keyring.gpg "$MOUNTPOINT/usr/share/keyrings/proxmox-archive-keyring.gpg"
install -D -m 0600 /root/.ssh/authorized_keys "$MOUNTPOINT/root/.ssh/authorized_keys"
install -D -m 0644 "$ASSETS/hostnqn" "$MOUNTPOINT/etc/nvme/hostnqn"
install -D -m 0644 "$ASSETS/initramfs-modules" "$MOUNTPOINT/etc/initramfs-tools/modules"
install -D -m 0755 "$ASSETS/initramfs-hook-nvmeof-root" "$MOUNTPOINT/etc/initramfs-tools/hooks/nvmeof-root"
install -D -m 0755 "$ASSETS/initramfs-local-top-nvmeof-root" "$MOUNTPOINT/etc/initramfs-tools/scripts/local-top/nvmeof-root"
install -m 0644 "$ASSETS/fstab" "$MOUNTPOINT/etc/fstab"
root_uuid="$(blkid -s UUID -o value "$IMAGE")"
sed -i "s/ROOT_UUID/$root_uuid/" "$MOUNTPOINT/etc/fstab"
cp -L /etc/resolv.conf "$MOUNTPOINT/etc/resolv.conf"

mount --bind /dev "$MOUNTPOINT/dev"
mount --bind /dev/pts "$MOUNTPOINT/dev/pts"
mount -t proc proc "$MOUNTPOINT/proc"
mount -t sysfs sys "$MOUNTPOINT/sys"
mount --bind /run "$MOUNTPOINT/run"

in_chroot() {
  unshare --uts --fork chroot "$MOUNTPOINT" /bin/sh -c \
    'hostname dl380p-proxmox; exec "$@"' sh "$@"
}

in_chroot /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get update
in_chroot /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get install -y \
  proxmox-default-kernel proxmox-ve initramfs-tools nvme-cli ifupdown2 \
  openssh-server chrony open-iscsi sudo curl ca-certificates vim-tiny
in_chroot systemctl enable ssh chrony networking
in_chroot passwd -l root
in_chroot update-initramfs -u -k all

mkdir -p /srv/tftp/dl380p
kernel="$(find "$MOUNTPOINT/boot" -maxdepth 1 -name 'vmlinuz-*-pve' -printf '%f\n' | sort -V | tail -n 1)"
version="${kernel#vmlinuz-}"
install -m 0644 "$MOUNTPOINT/boot/$kernel" "/srv/tftp/dl380p/vmlinuz-$version"
install -m 0644 "$MOUNTPOINT/boot/initrd.img-$version" "/srv/tftp/dl380p/initrd.img-$version"
install -m 0644 "$MOUNTPOINT/etc/fstab" /srv/tftp/dl380p/fstab
printf '%s\n' "$version" > /srv/tftp/dl380p/kernel-version

echo "Root image ready: UUID=$root_uuid kernel=$version"
