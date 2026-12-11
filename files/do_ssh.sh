#!/bin/bash
#
# This is a helper script to reduce the amount of cut & paste 
# needed to get Live CD ready for ansible.
###############################################################

ANSIBLE_USER=ansible

# Create ansible account and a home directory to store SSH keys
echo
echo "-----------------------------------------------------------------------------"
sudo useradd -m $ANSIBLE_USER -s /bin/bash
if [[ $? -ne 0 ]]; then 
  echo ERROR: was unable to add $ANSIBLE_USER user, already created?
else
  echo Created user: $ANSIBLE_USER
fi

# Add user to sudoers file 
sudo bash -c "echo \"$ANSIBLE_USER ALL=(ALL) NOPASSWD:ALL\" >> /etc/sudoers.d/99_sudo_include_file"

# Validate sudoers file update
sudo visudo -cf /etc/sudoers.d/99_sudo_include_file
if [[ $? -ne 0 ]]; then 
  #Must return:   /etc/sudoers.d/99_sudo_include_file: parsed OK
  echo
  echo "ERROR: sudoers validation failed, something went wrong updating sudoers file."
  echo "Unable to continue."
  exit
fi

# The live image lists its boot medium as an apt source. A netboot only fetches
# the root filesystem, so that source does not exist and apt update fails on it.
LIVE_MEDIUM=/run/live/medium
if [[ ! -d $LIVE_MEDIUM/dists ]]; then
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
    [[ -f $f ]] && grep -q "file:$LIVE_MEDIUM" "$f" \
      && sudo sed -i -E "\\|^[[:space:]]*deb.*file:$LIVE_MEDIUM|s|^|# |" "$f"
  done
  for f in /etc/apt/sources.list.d/*.sources; do
    [[ -f $f ]] && grep -q "file:$LIVE_MEDIUM" "$f" || continue
    # deb822: mark the stanza naming the medium as disabled
    awk -v m="file:$LIVE_MEDIUM" 'BEGIN { RS = ""; ORS = "\n\n" }
      index($0, m) { gsub(/(^|\n)Enabled:[^\n]*/, ""); sub(/^\n/, ""); $0 = $0 "\nEnabled: no" }
      { print }' "$f" > /tmp/live-medium.sources \
      && sudo cp /tmp/live-medium.sources "$f"
  done
fi

# The package lists on the live image are as old as the image; superseded
# package versions are gone from the mirror, so refresh them first.
sudo apt update
if [[ $? -ne 0 ]]; then
  echo
  echo "ERROR: updating the package lists failed, check the network connection."
  exit
fi

# The role builds the ZFS module for the running kernel and needs its headers
# from the archive. A netboot image can boot an older kernel than the one its
# root filesystem contains (the headers of the old one are gone from the
# mirror). Then switch to the newer installed kernel with kexec.
has_headers() {
  apt-cache policy "linux-headers-$1" 2>/dev/null | grep -q 'Candidate: [^(]'
}
RUNNING_KERNEL=$(uname -r)
if ! has_headers "$RUNNING_KERNEL"; then
  NEWEST_KERNEL=$(ls /boot/vmlinuz-* 2>/dev/null | sed 's|^/boot/vmlinuz-||' | sort -V | tail -n 1)
  if [[ -z $NEWEST_KERNEL || $NEWEST_KERNEL == "$RUNNING_KERNEL" ]]; then
    echo
    echo "ERROR: the archive has no linux-headers-$RUNNING_KERNEL and there is no newer"
    echo "kernel installed to switch to. Boot a current Debian Live image instead."
    exit 1
  fi
  if [[ ! -f /boot/initrd.img-$NEWEST_KERNEL ]]; then
    echo
    echo "ERROR: found kernel $NEWEST_KERNEL but no /boot/initrd.img-$NEWEST_KERNEL."
    exit 1
  fi
  if ! has_headers "$NEWEST_KERNEL"; then
    echo
    echo "ERROR: the archive has no linux-headers-$NEWEST_KERNEL either."
    echo "Boot a current Debian Live image instead."
    exit 1
  fi
  echo
  echo "-----------------------------------------------------------------------------"
  echo "The running kernel $RUNNING_KERNEL has no headers in the archive."
  echo "Switching to the installed kernel $NEWEST_KERNEL with kexec."
  echo "This reloads the live system: everything done so far is lost, the system"
  echo "fetches its root filesystem again and may get a different IP address."
  echo "When it is back up, run this script again."
  echo "-----------------------------------------------------------------------------"
  sudo env DEBIAN_FRONTEND=noninteractive apt install --yes kexec-tools
  if [[ $? -ne 0 ]]; then
    echo
    echo "ERROR: installing kexec-tools failed."
    exit 1
  fi
  # kexec -s (kexec_file_load) is needed when Secure Boot locks down kexec_load
  sudo kexec -l "/boot/vmlinuz-$NEWEST_KERNEL" --initrd="/boot/initrd.img-$NEWEST_KERNEL" --reuse-cmdline \
    || sudo kexec -s -l "/boot/vmlinuz-$NEWEST_KERNEL" --initrd="/boot/initrd.img-$NEWEST_KERNEL" --reuse-cmdline
  if [[ $? -ne 0 ]]; then
    echo
    echo "ERROR: loading kernel $NEWEST_KERNEL with kexec failed."
    exit 1
  fi
  sleep 5
  sync
  sudo kexec -e
  echo "ERROR: kexec -e returned, the kernel switch failed."
  exit 1
fi

# The QEMU guest agent only makes sense in a QEMU/KVM guest. On bare metal (or
# other hypervisors) its service waits for a virtio port that never appears.
PACKAGES="openssh-server vim python3 python3-apt python3-pexpect mdadm btop htop"
VIRT=$(systemd-detect-virt --vm 2>/dev/null)
case "$VIRT" in
  kvm|qemu) QEMU_GUEST=true; PACKAGES="$PACKAGES qemu-guest-agent" ;;
  *)        QEMU_GUEST=false ;;
esac

# install SSH Server and Python to allow ansible to connect
sudo apt install --yes $PACKAGES
if [[ $? -ne 0 ]]; then
  echo
  echo "ERROR: installing required packages failed."
  exit
fi

# Disable swap partitions, we don't want them in use when partitions are removed.
sudo swapoff -a

# Disable automounting, if disk has been used before it will be mounted if not disabled
gsettings set org.gnome.desktop.media-handling automount false

# Disable hibernating, suspend, etc on Debian Live CD:
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target

# Enable qemu guest agent (QEMU/KVM guests only):
if [[ $QEMU_GUEST == true ]]; then
  sudo systemctl start qemu-guest-agent
fi

# # Run btop and kill it directly after start just to initialize btop.conf
# btop &
# sleep 2
# kill $!

# # Change Colormode to 256 colors (Truecolor is broken on Mac terminal)
# sed -i "/truecolor/s/\bTrue\b/False/g" ~/.config/btop/btop.conf 

# See if we are in a terminal or pipe
if [[ ! -p /dev/stdin ]]; then
  # In terminal ask user to define remote user password
  echo
  echo "-----------------------------------------------------------------------------"
  echo "Enter a temporary password for Ansible account. You will be prompted for this"
  echo "password when you attempt to push a generated SSH key to this account."
  echo
  echo "The password only exists on this live CD. The Ansible account of the new"
  echo "system has no password, only SSH key based login is allowed."
  echo
  sudo passwd $ANSIBLE_USER
  while [ $? -ne 0 ]; do
      echo
      sleep 1
      sudo passwd $ANSIBLE_USER
  done
  echo
  echo "-----------------------------------------------------------------------------"
  echo "Completed.  Now push your ansible ssh key to this instance from the Ansible"
  echo "Control node."
else
  # Running in a pipe, remind user to change remote user password
  echo "-----------------------------------------------------------------------------"
  echo "IMPORTANT: You need to set a temporary password for the user: $ANSIBLE_USER"
  echo
  echo "Such as:    sudo passwd $ANSIBLE_USER"
  echo
  echo "Once that has been completed, you can push your ansible ssh key to this"
  echo "instance from the Ansible Control node."
fi 
echo "-----------------------------------------------------------------------------"
echo "IMPORTANT: IP address and hostname of live system should already match the"
echo "           later system. Otherwise some issues can occur during setup when"
echo "           running sudo tasks in chroot."
echo "-----------------------------------------------------------------------------"
# Done
