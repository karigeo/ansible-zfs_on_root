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

# The package lists on the live image are as old as the image; superseded
# package versions are gone from the mirror, so refresh them first.
sudo apt update
if [[ $? -ne 0 ]]; then
  echo
  echo "ERROR: updating the package lists failed, check the network connection."
  exit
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
