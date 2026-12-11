# Dropbear Configuration Settings

[Back to README.md](../README.md)

## Dropbear in ZFSBootMenu

This adds a small SSH server ([Dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html), via the [dracut-crypt-ssh](https://github.com/dracut-crypt-ssh/dracut-crypt-ssh) module) to the ZFSBootMenu image. You can connect remotely at boot time to enter the encryption passphrase (LUKS or ZFS native). Once entered, the system continues to boot. Without encryption there is no need to enable this.

* Dropbear only runs inside ZFSBootMenu (port 222). There is no dropbear service on the installed system and no dropbear in its initramfs.
* Dropbear uses the system's OpenSSH host keys (ECDSA, ED25519), so it presents the same host keys as `sshd`.
* Login is key-based only, always as `root`.

### Enable Dropbear

Dropbear is configured in `defaults/main.yml` (task file `18_enable_dropbear.yml`, after the first reboot):

```yaml
enable_dropbear_support: true
apply_dropbear_settings:
  # Physical network device to bring up for remote access
  remoteaccess_device: "{{ ipv4.interfaces[0].name }}"
  # IP configuration for ZFSBootMenu remote access (dracut ip= option):
  # "dhcp", "dhcp6", "on", "any", "auto6", "link6" or "static"
  remoteaccess_ip_config: "dhcp"
  # Remote access static IP address to connect to ZFSBootMenu
  # Only used with "static", not used for dhcp or dhcp6 automatic IP configuration
  remoteaccess_ip: "192.168.100.10"
  # Remote access subnet mask
  # Only used with "static", not used for dhcp or dhcp6 automatic IP configuration
  remoteaccess_netmask: "255.255.255.0"
  # Remote access gateway
  # Only used with "static"
  remoteaccess_gateway: "192.168.100.1"
  # List of public keys (authorized_keys lines) allowed to log in to dropbear.
  # Note that login to dropbear is "root" regardless of the key used.
  public_key_for_dropbear: ["ssh-ed25519 ABCDEFG user@machine"]
```

* `remoteaccess_device` defaults to the first entry of `ipv4.interfaces`. It is matched by its MAC address, so the name of the device inside ZFSBootMenu does not matter.
* With `remoteaccess_ip_config: "static"` set `remoteaccess_ip`, `remoteaccess_netmask` and `remoteaccess_gateway`.
* The network configuration is written to `/etc/cmdline.d/dracut-network.conf`. `rd.neednet=1` is not set, so the system still boots without network.

### Dropbear Keys

`public_key_for_dropbear` is a list of public keys. They are written to `/etc/dropbear/authorized_keys`, which is included in the ZFSBootMenu image. After changing that file manually, regenerate the image:

```shell
sudo generate-zbm --debug
```

### Manual Execution or Refresh Settings

To install Dropbear or update its configuration later, run only this step:

```bash
ansible-playbook -i inventory.yml ./playbook.yml -l <remote_host_name> --tags="install_dropbear"
```

### Connecting to Dropbear

When the system boots, connect as `root` on port 222 with one of the configured keys:

```bash
$ ssh -i ~/.ssh/dropbear_ed25519 -p 222 root@<remote_host_name>

Welcome to the ZFSBootMenu initramfs shell. Enter "zfsbootmenu" or "zbm" to start ZFSBootMenu.
zfsbootmenu ~ >
```

* **LUKS:** enter `unlock-luks`. It lists the partitions to unlock and asks for the passphrase. The LUKS hook of ZFSBootMenu asks on the console only and ZFSBootMenu waits for it; `unlock-luks` answers it from the SSH session, after that ZFSBootMenu continues on the console and boots the default boot environment. Enter `zbm` to choose another one instead.
* **ZFS native encryption:** enter `zbm`. The prompt names the pool (`Enter passphrase for '<root_pool_name>':`).
* Select what to boot (or roll back to a snapshot). The connection is closed and the system boots. Dropbear does not run once the system has booted.
* With `remoteaccess_ip_config: "dhcp"` ZFSBootMenu requests its own lease. Depending on the DHCP server it can get a different address than the installed system (e.g. a reservation for the MAC address that is not applied), use `"static"` if the address must be known.

### Network Limits: Bonds, Bridges and VLANs

ZFSBootMenu has its own network configuration, independent of `ipv4`: it brings up `remoteaccess_device` alone and untagged, as a plain DHCP or static interface. That is enough when the interface reaches the network by itself, but remote unlock does not work (the console prompt still does) if:

* the interface is a **bond slave** (`ipv4.bonds`): with `802.3ad` the switch usually forwards nothing to a lone port, with `active-backup` it works only while this port is the active one,
* the network is a **tagged VLAN** (e.g. management on `vmbr0.50`): without a tag the interface cannot reach it,
* `remoteaccess_device` names a **bond, bridge or VLAN** from `ipv4`: only physical interfaces are supported.

The role prints a warning or note for these cases when it configures Dropbear. Use a physical interface that reaches the network untagged and alone, for example a spare port or a switch port with a native VLAN.

### Changing the Dropbear Banner Text

The banner is defined in `templates/dracut_banner.txt.j2` and placed at `/etc/zfsbootmenu/dracut.conf.d/banner.txt`. After modifying that file, regenerate the image with `sudo generate-zbm --debug`.

### Dropbear Configuration File

The dracut configuration for Dropbear is defined in `templates/dracut_dropbear.conf.j2` and placed at `/etc/zfsbootmenu/dracut.conf.d/dropbear.conf`. After modifying that file, regenerate the image with `sudo generate-zbm --debug`.

[Back to README.md](../README.md)
