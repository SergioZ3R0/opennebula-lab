# Changelog

Notable changes to the lab images and scripts. Images are published as
`7.4` and `latest`; each published image also carries
`org.opencontainers.image.revision` with the source commit, so you can match a
pulled digest to the repository history.

## Unreleased - 2026-12-19

### Fixed
- **Multi-node live migration:** each node container now generates and persists
  a unique libvirt host UUID (`host_uuid` in `/etc/libvirt/libvirtd.conf`) and
  `/etc/machine-id`, avoiding `Attempt to migrate guest to the same host <uuid>`.
- **D-Bus/libvirt startup:** node waits for system D-Bus with
  `dbus-send ... org.freedesktop.DBus.GetId`, validates libvirt as `oneadmin`
  with `virsh -c qemu:///system hostname`, and restarts `libvirtd` when D-Bus
  or libvirt health checks fail.
- **Stale libvirt sockets:** `virtlogd`/`virtlockd` sockets are cleaned up on
  restart before the daemons are started.

### Changed
- README documents the multi-node host-identity requirement, live-migration
  verification and the node-recreate caveat.
- Image metadata now includes a description and a link to this changelog.

## 2026-12-16

### Fixed
- Front-end image includes `python3` and `python3-yaml` for the OneDRS
  optimizer.
- OneKS readiness probe timeout raised from 60s to 180s.

## 2026-11-11

### Added
- Optional `INSTALL_ONEKS=true` installs `opennebula-ks`, `oneks-server`,
  tproxy and the `lab-k8s-priv` network.
- Front-end sets `ONEGATE_ENDPOINT` and configures tproxy for OneKS guests.

### Fixed
- Node entrypoint supervises D-Bus and keeps NAT bridge/gateway alive.

## 2026-10-06

### Fixed
- `make smoke` waits briefly for `oned`/XML-RPC on first boot.
- Documentation for `one9s` vault initialization.

## 2026-10-05

### Added
- Functional learning base seeded with `lab-nat` (NAT/internet),
  `lab-public`, Ubuntu cloud image/template, OneGate and OneFlow.
- FireEdge browser consoles via official `guacd`.
- `onevm ssh` support for NAT guests via ProxyJump and seeded SSH keys.
- Lint CI workflow for shell scripts, YAML and Compose config.

### Fixed
- Node image supports booting real KVM VMs (KVM/cgroup/libvirt setup).
- Image publishing only rebuilds when `frontend/**`, `node/**` or workflow
  sources change.
