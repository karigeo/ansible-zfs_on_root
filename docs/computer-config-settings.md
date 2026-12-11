# Computer Configuration Settings

[Back to README.md](../README.md)

## UEFI or Legacy BIOS

Both are supported. The mode is taken from the live CD: UEFI if it was booted in UEFI mode (`/sys/firmware/efi` exists), otherwise legacy BIOS. rEFInd (UEFI) and syslinux (legacy BIOS, boot code in the protective MBR of every disk) are both installed on the ESP in either mode.

* The UEFI boot entries are only created when installing in UEFI mode. After installing in legacy BIOS mode, switching to UEFI needs a boot entry for `\EFI\refind\refind_x64.efi` (see [UEFI BIOS Bugs / Glitches / Issues](uefi-bugs-issues.md)). Multi-disk installs also get `startup.nsh` on the ESP, which the UEFI shell runs to start rEFInd.
* Only the boot mode used for the installation is covered by the VM tests.

## Default Domain Name

The default domain name to assign to computers can be defined here. This value can be overridden per host in the inventory file as needed.

```yaml
# Default domain hosts will use if not defined in inventory file
domain_name: "localdomain"
```

## rEFInd Boot Menu

```yaml
# rEFInd boot menu timeout in seconds (rEFInd default is 20)
refind_boot_menu_timeout: "5"

# Specify rEFInd display resolution to use (width height)
# Default is "0 0", which sets system default resolution
# "max" tries to set the maximum possible resolution
refind_resolution: "0 0"

# Enable a rEFInd theme, cloned from refind_theme_repo into themes/<refind_theme_name>.
refind_theming: true
refind_theme_name: refind-ambience
refind_theme_repo: https://github.com/karigeo/refind-ambience
```

The theme repository is cloned from its `master` branch. It must contain a `theme.conf` (included from `refind.conf`) and the icon `icons/os_proxmox.png`, which is used for the ZFSBootMenu entry. With `refind_theming: false` the default rEFInd look is used.

The ZFSBootMenu entry is the rEFInd default (`default_selection`). The ZFSBootMenu directory is not scanned by rEFInd (`refind_no_scan_dirs`), so it shows up only once.

## Locale, Timezone and Keyboard

```yaml
# Default locale (generated and set in /etc/default/locale)
default_locale: "en_US.UTF-8"
# Further locales that should be generated and present
locales_list:
  - "de_DE.UTF-8"

# Variables written to /etc/default/locale
apply_locale_settings:
  LANG: "{{ default_locale }}"

# Timezone of the new system
timezone_area: "Europe"
timezone_city: "Berlin"
localization_timezone: "{{ timezone_area }}/{{ timezone_city }}"

# Keyboard configuration written to /etc/default/keyboard
keyboard_model: "pc105"
keyboard_layout: "us"
keyboard_variant: ""
keyboard_options: ""
keyboard_backspace: "guess"
```

## Network

The network configuration of the new system is written to `/etc/network/interfaces` (physical interfaces and Linux bridges, as Proxmox VE expects them) and `/etc/resolv.conf`:

```yaml
# address_type can be "manual", "static" or "dhcp"; network_address uses CIDR notation.
ipv4:
  interfaces:  # List of physical interfaces
    - name: eno1
      address_type: manual
    - name: eno2
      address_type: manual
  bonds:  # Optional: bonds of the interfaces above, usable as bridge-ports
    - name: bond0
      bond_slaves: [eno1, eno2]
      bond_mode: 802.3ad
      address_type: manual
  bridges:  # List of bridges, each with their bridge-ports (reference to interface.name)
    - name: vmbr0
      address_type: static
      network_address: "192.168.100.10/24"
      gateway: 192.168.100.1
      bridge_ports:
        - bond0
      vlan_aware: true
      bridge_vids: "2-4094"
  vlans:  # Optional: host VLAN interfaces (e.g. vmbr0.50)
    - name: vmbr0.50
      address_type: static
      network_address: "10.10.50.254/24"
      gateway: none
  dns_nameservers:  # one to three servers, in the order they are queried
    - 192.168.100.1
    - 192.168.100.2
  dns_search_domain: my.do.main   # "none" to omit the search line
```

* `address_type` is `manual` (no address, e.g. a bridge port), `static` (needs `network_address` in CIDR notation and `gateway`) or `dhcp`.
* `ipv4.interfaces` must list at least one interface. The first one is also the default Dropbear device.
* Ansible reconnects to the same address after the first reboot, so the new system must come up with the address the live CD had (static address or DHCP reservation).
* `/etc/hosts` gets the first static address (bridges first), otherwise the live system's address.
* Use `bridges: []` for a plain host without bridges.
* `gateway: none` (or leaving `gateway` out) omits the `gateway` line of a static interface, bridge or VLAN. Only one interface should have a gateway.
* `ipv4.vlans` is optional (`[]` or omitted: nothing is written). Each entry becomes an `iface <name> inet <address_type>` stanza after the bridges, so the VLAN on a VLAN aware bridge (`vmbr0.50`) gets an address for the host itself. The bridge must carry that VLAN (`bridge_vids`). Same keys as the bridges (`address_type`, `network_address`, `gateway`), plus optionally `vlan_raw_device` for names without a dot (`name: vlan50`, `vlan_raw_device: vmbr0`; the VLAN ID is the number at the end of the name).
* `mtu` (optional, 68-65535) can be set on every interface, bridge and VLAN, e.g. `mtu: 9000` for jumbo frames on a storage network. Without it the system default (1500) stays. A bridge or VLAN must not have a larger MTU than its ports or parent, so set it on the physical interface as well.
* `dns_nameservers` is a list of one to three servers (the resolver uses three at most). The single `dns_nameserver: 192.168.100.1` of earlier versions still works; if both are set the list wins. `dns_search_domain` can be left out (same as `none`).
* Bonds and VLAN interfaces always get an `auto` line, even without an address: they have to be created at boot, which a bridge port or the VLAN's users rely on.
* `ipv4.bonds` is optional. A bond lists its physical interfaces in `bond_slaves` (each must also be in `ipv4.interfaces`, an interface can be in one bond only) and is used like an interface: it can have an address (`address_type`, `network_address`, `gateway`, `mtu`) or be listed in `bridge_ports` of a bridge. Options: `bond_mode` (`active-backup` by default, which needs no switch configuration; `802.3ad` is LACP and needs a matching link aggregation group on the switch, otherwise the host loses its network), `bond_miimon` (link check in ms, default 100), `bond_xmit_hash_policy` (default `layer2+3` for `802.3ad`, otherwise the kernel default), `bond_lacp_rate` (`slow`/`fast`) and `bond_primary` (one of the slaves, for `active-backup`). Set `mtu` on the physical interfaces as well when the bond has one. The role installs `ifenslave` for the first boot (classic ifupdown); ifupdown2 does not need it.
* `extra_addresses` and `routes` (optional, on every interface, bond, bridge and VLAN with `address_type` `static` or `dhcp`) add further IPv4 addresses (`extra_addresses: ["10.20.0.2/24"]`) and static routes (`routes: [{network: "10.30.0.0/16", gateway: "10.20.0.1", metric: 200}]`, `metric` optional, `network: default` for a second default route). They are written as `up ip addr replace ...` / `up ip route replace ...` lines (with a matching `down`), which work with ifupdown and ifupdown2 and can be repeated without errors. Use `gateway: none` for the interface itself when the default route belongs to another interface.
* Bridge options (all optional, the defaults are what the role always wrote): `bridge_stp` (`on`/`off`, default `off`), `bridge_fd` (forward delay in seconds, default `0`) and, on a `vlan_aware` bridge, `bridge_pvid` (native VLAN of the bridge itself, default 1). An empty `bridge_ports: []` creates a bridge without ports (`bridge-ports none`), e.g. an internal network behind NAT.
* Bridge port options (optional, on the physical interface or bond that is listed in `bridge_ports`; they need ifupdown2, i.e. they take effect once Proxmox VE is installed): `bridge_vids` (VLANs allowed on this port, e.g. `"10 20 30-40"`), `bridge_pvid` (untagged/native VLAN) or `bridge_access` (access port: untagged traffic of one VLAN only, cannot be combined with the other two).
* VLAN interfaces are not used for `/etc/hosts`, which takes the first static bridge or interface address.

## Disable IPv6 Networking

By default IPv6 networking will be disabled (in `final_setup`, tag `disable_ipv6`). If you need it, set `ipv6.disable: false`. The `disable_settings` lines are added to `conf_file` and applied with `apply_cmd <conf_file>`.

```yaml
ipv6:
  disable: true
  conf_file: "/etc/sysctl.d/99-sysctl.conf"
  disable_settings:
    - "net.ipv6.conf.all.disable_ipv6 = 1"
    - "net.ipv6.conf.default.disable_ipv6 = 1"
    - "net.ipv6.conf.lo.disable_ipv6 = 1"
  apply_cmd: "sysctl -p"
```

## Installed Packages

A minimal server package set (`packages_standard` in `vars/main.yml`, with recommends) is installed in `final_setup`. Additional packages (installed without recommends) can be defined in `defaults/main.yml`:

```yaml
# Additional packages to install once the build has completed
# (on top of packages_standard in vars/main.yml)
additional_install_packages:
  - udisks2
  - net-tools
  - fwupd
  - pollinate
```

[Back to README.md](../README.md)
