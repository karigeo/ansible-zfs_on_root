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

# The role builds the ZFS module for the running kernel: it needs the modules
# and headers of exactly that kernel. A netboot image can boot an older kernel
# than its root filesystem contains (no /lib/modules for it), and the archive
# only keeps the current kernel. Then fetch the packages of the running kernel
# from snapshot.debian.org, which keeps every version Debian has published.
KERNEL=$(uname -r)
if [[ ! -d /lib/modules/$KERNEL ]] \
  || ! apt-cache policy "linux-headers-$KERNEL" 2>/dev/null | grep -q 'Candidate: [^(]'; then
  if [[ $KERNEL != *-amd64 ]]; then
    echo
    echo "ERROR: unexpected kernel $KERNEL, only Debian amd64 kernels are handled."
    exit 1
  fi
  KERNEL_ABI=${KERNEL%-amd64}
  echo
  echo "-----------------------------------------------------------------------------"
  echo "The modules or headers of the running kernel $KERNEL are missing."
  echo "Fetching its packages from snapshot.debian.org (about 125 MB)."
  echo "-----------------------------------------------------------------------------"
  sudo apt install --yes ca-certificates python3
  KERNEL_DEBS=$(mktemp -d)
  chmod 755 "$KERNEL_DEBS"
  for pkg in "linux-image-$KERNEL" "linux-headers-$KERNEL" \
             "linux-headers-$KERNEL_ABI-common" "linux-kbuild-$KERNEL_ABI"; do
    echo "Downloading $pkg"
    python3 -I - "$pkg" "$KERNEL_DEBS" <<'EOF'
import json, os, sys, urllib.parse, urllib.request
pkg, dest = sys.argv[1], sys.argv[2]
base = "https://snapshot.debian.org/mr/binary/" + urllib.parse.quote(pkg, safe="")
ver = json.load(urllib.request.urlopen(base + "/"))["result"][0]["binary_version"]
d = json.load(urllib.request.urlopen(base + "/" + urllib.parse.quote(ver, safe="") + "/binfiles?fileinfo=1"))
r = next(r for r in d["result"] if r["architecture"] in ("amd64", "all"))
i = d["fileinfo"][r["hash"]][0]
url = "https://snapshot.debian.org/archive/%s/%s%s/%s" % (i["archive_name"], i["first_seen"], i["path"], i["name"])
urllib.request.urlretrieve(url, os.path.join(dest, i["name"]))
EOF
    if [[ $? -ne 0 ]]; then
      echo
      echo "ERROR: downloading $pkg from snapshot.debian.org failed."
      exit 1
    fi
  done
  chmod 644 "$KERNEL_DEBS"/*.deb
  sudo apt install --yes "$KERNEL_DEBS"/*.deb
  if [[ $? -ne 0 || ! -d /lib/modules/$KERNEL ]]; then
    echo
    echo "ERROR: installing the packages of the running kernel failed."
    exit 1
  fi
  rm -rf "$KERNEL_DEBS"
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
