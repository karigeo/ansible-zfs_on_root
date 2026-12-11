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

* `remoteaccess_device` defaults to the first entry of `ipv4.interfaces`. It is matched by its MAC address, so the name of the device inside ZFSBootMenu does not matter. It can also name a bond, bridge or VLAN of `ipv4`, see [Network Limits](#network-limits-bonds-bridges-and-vlans).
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

ZFSBootMenu has its own network configuration, independent of `ipv4`. `remoteaccess_device` selects what it brings up, with the address from `remoteaccess_ip_config` (DHCP or static, not the address of the installed system):

* a **physical interface** (default): brought up alone and untagged,
* a **bond** from `ipv4.bonds` (`remoteaccess_device: bond0`): the bond is built in the image from its `bond_slaves`, with `bond_mode`, `bond_miimon`, `bond_xmit_hash_policy`, `bond_lacp_rate` and `bond_primary` (same defaults as the installed system). The slaves are matched by their permanent MAC address (`ethtool -P`), the MTU is not set. With `802.3ad` the switch needs the LAG, as for the installed system,
* a **VLAN** from `ipv4.vlans` (`remoteaccess_device: vmbr0.50`): a tagged interface on the VLAN's parent, named `<link>.<id>` in the image. The VLAN ID is the number at the end of the name. When the parent is a bridge, the image uses the bridge's first port (a bond or an interface), because it has no bridges and a VLAN aware bridge passes the tagged frames through its port anyway,
* a **bridge** from `ipv4.bridges` (`remoteaccess_device: vmbr0`): its first port, untagged.

The image does not take addresses from `ipv4`: `remoteaccess_ip_config`/`remoteaccess_ip` apply to the device you chose, so for a VLAN use `dhcp` only if a DHCP server answers on that VLAN, otherwise `static` with an address, netmask and gateway of that VLAN.

Remote unlock does not work (the console prompt still does) if the interface is a **bond slave** brought up alone (with `802.3ad` the switch usually forwards nothing to a lone port, with `active-backup` it works only while this port is the active one: name the bond instead), or if the network is a **tagged VLAN** but the device is the bare interface (without a tag it cannot reach it: name the VLAN). The role prints a warning or note for these cases when it configures Dropbear.

### Changing the Dropbear Banner Text

The banner is defined in `templates/dracut_banner.txt.j2` and placed at `/etc/zfsbootmenu/dracut.conf.d/banner.txt`. After modifying that file, regenerate the image with `sudo generate-zbm --debug`.

### Dropbear Configuration File

The dracut configuration for Dropbear is defined in `templates/dracut_dropbear.conf.j2` and placed at `/etc/zfsbootmenu/dracut.conf.d/dropbear.conf`. After modifying that file, regenerate the image with `sudo generate-zbm --debug`.

[Back to README.md](../README.md)
