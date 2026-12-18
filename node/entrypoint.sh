#!/usr/bin/env bash
set -euo pipefail

log() { echo "[one-lab:node] $*"; }

ONE_HOME="/var/lib/one"
ONE_SSH="${ONE_HOME}/.ssh"
SETUP_NAT="${SETUP_NAT:-false}"
NAT_BRIDGE="${NAT_BRIDGE:-br0}"
NAT_SUBNET="${NAT_SUBNET:-10.10.10.0/24}"

LIBVIRTD_CONF="/etc/libvirt/libvirtd.conf"
HOST_UUID_STATE="${ONE_HOME}/.libvirt-host-uuid"
MACHINE_ID_FILE="/etc/machine-id"
MACHINE_ID_STATE="${ONE_HOME}/.machine-id"
DBUS_MACHINE_ID="/var/lib/dbus/machine-id"

dbus_ready() {
  dbus-send --system --print-reply --dest=org.freedesktop.DBus \
    / org.freedesktop.DBus.GetId >/dev/null 2>&1
}

wait_for_dbus() {
  local i
  for i in $(seq 1 30); do
    if dbus_ready; then
      return 0
    fi
    sleep 1
  done
  return 1
}

start_dbus() {
  if dbus_ready; then
    return 0
  fi
  if pgrep -x dbus-daemon >/dev/null 2>&1; then
    log "dbus running but not responding, restarting"
    pkill -x dbus-daemon 2>/dev/null || true
    sleep 1
  fi
  rm -f /run/dbus/system_bus_socket /run/dbus/pid \
    /var/run/dbus/system_bus_socket /var/run/dbus/pid
  mkdir -p /run/dbus /var/run/dbus
  dbus-daemon --system --fork || log "WARN: dbus-daemon --system failed"
  wait_for_dbus
}

libvirt_ready() {
  timeout 10 su -s /bin/bash oneadmin -c \
    "virsh -c qemu:///system hostname" >/dev/null 2>&1
}

wait_for_libvirt() {
  local timeout="${1:-30}" i
  for ((i = 0; i < timeout; i++)); do
    if libvirt_ready; then
      return 0
    fi
    sleep 1
  done
  return 1
}

launch_libvirtd() {
  log "Starting libvirtd"
  mkdir -p /run/libvirt
  rm -f /run/libvirt/libvirt-sock /run/libvirt/libvirt-sock-ro \
    /run/libvirt/libvirt-admin-sock /run/libvirtd.pid \
    /run/libvirt/libvirtd.pid
  libvirtd -d --listen 2>/dev/null || /usr/sbin/libvirtd -d || {
    # fallback: no daemonize flag on some builds
    /usr/sbin/libvirtd >/tmp/libvirtd.out 2>/tmp/libvirtd.err &
  }
  sleep 2
}

restart_libvirtd() {
  log "Restarting libvirtd"
  pkill -x libvirtd 2>/dev/null || true
  for i in $(seq 1 10); do
    if ! pgrep -x libvirtd >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
  launch_libvirtd
}

configure_host_identity() {
  local host_uuid machine_id
  mkdir -p /etc/libvirt

  if [ -s "${HOST_UUID_STATE}" ] \
    && grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' \
      "${HOST_UUID_STATE}"; then
    host_uuid="$(tr -d '\r\n' < "${HOST_UUID_STATE}")"
  else
    host_uuid="$(cat /proc/sys/kernel/random/uuid)"
    printf '%s\n' "${host_uuid}" > "${HOST_UUID_STATE}"
  fi

  if [ -f "${LIBVIRTD_CONF}" ]; then
    sed -i -E '/^[[:space:]]*host_uuid[[:space:]]*=/d' "${LIBVIRTD_CONF}"
    printf 'host_uuid = "%s"\n' "${host_uuid}" >> "${LIBVIRTD_CONF}"
  fi
  log "libvirt host UUID: ${host_uuid}"

  if [ -s "${MACHINE_ID_STATE}" ] && [ -s "${MACHINE_ID_FILE}" ] \
    && [ "$(cat "${MACHINE_ID_STATE}")" = "$(cat "${MACHINE_ID_FILE}")" ]; then
    machine_id="$(cat "${MACHINE_ID_FILE}")"
  else
    machine_id="$(tr -d '-' < /proc/sys/kernel/random/uuid)"
    chmod 644 "${MACHINE_ID_FILE}" 2>/dev/null || true
    printf '%s\n' "${machine_id}" > "${MACHINE_ID_FILE}"
    printf '%s\n' "${machine_id}" > "${MACHINE_ID_STATE}"
    if [ -e "${DBUS_MACHINE_ID}" ] || [ -d /var/lib/dbus ]; then
      mkdir -p /var/lib/dbus
      chmod 644 "${DBUS_MACHINE_ID}" 2>/dev/null || true
      printf '%s\n' "${machine_id}" > "${DBUS_MACHINE_ID}"
    fi
  fi
  chmod 444 "${MACHINE_ID_FILE}" 2>/dev/null || true
  log "machine-id: ${machine_id}"
}

log "OpenNebula KVM node starting"

# --- oneadmin ----------------------------------------------------------------
if ! id oneadmin >/dev/null 2>&1; then
  useradd --create-home --home-dir "${ONE_HOME}" --shell /bin/bash oneadmin
fi
mkdir -p "${ONE_HOME}" "${ONE_SSH}" /var/log/one
chown -R oneadmin:oneadmin "${ONE_HOME}" /var/log/one

# oneadmin must manage libvirt/qemu
usermod -aG libvirt oneadmin 2>/dev/null || true
usermod -aG kvm oneadmin 2>/dev/null || true
usermod -aG libvirt-qemu oneadmin 2>/dev/null || true
# /dev/kvm group id can differ inside containers (host kvm vs container sgx)
if [ -e /dev/kvm ]; then
  KVM_GID="$(stat -c '%g' /dev/kvm 2>/dev/null || echo "")"
  if [ -n "${KVM_GID}" ]; then
    getent group "${KVM_GID}" >/dev/null 2>&1 || groupadd -g "${KVM_GID}" kvm-device 2>/dev/null || true
    usermod -aG "${KVM_GID}" oneadmin 2>/dev/null || true
  fi
  chmod 666 /dev/kvm 2>/dev/null || true
fi
if [ -e /dev/vhost-net ]; then
  chmod 666 /dev/vhost-net 2>/dev/null || true
fi

# run qemu processes as oneadmin (package usually does this; enforce for containers)
QEMU_CONF="/etc/libvirt/qemu.conf"
if [ -f "${QEMU_CONF}" ]; then
  if grep -q '^user\s*=' "${QEMU_CONF}"; then
    sed -i 's/^user\s*=.*/user = "oneadmin"/' "${QEMU_CONF}"
  else
    echo 'user = "oneadmin"' >> "${QEMU_CONF}"
  fi
  if grep -q '^group\s*=' "${QEMU_CONF}"; then
    sed -i 's/^group\s*=.*/group = "libvirt"/' "${QEMU_CONF}"
  else
    echo 'group = "libvirt"' >> "${QEMU_CONF}"
  fi
fi

# --- unique host identity (needed before dbus/libvirtd) ----------------------
configure_host_identity

# --- sshd host keys + authorized_keys from shared volume ---------------------
if [ ! -f /etc/ssh/ssh_host_rsa_key ]; then
  log "Generating SSH host keys"
  ssh-keygen -A
fi

log "Waiting for FE public key (shared volume ${ONE_SSH})"
for i in $(seq 1 120); do
  if [ -f "${ONE_SSH}/id_rsa.pub" ]; then
    break
  fi
  sleep 1
  if [ "$i" -eq 120 ]; then
    log "ERROR: ${ONE_SSH}/id_rsa.pub never appeared"
    exit 1
  fi
done

mkdir -p "${ONE_SSH}"
# If the volume is mounted at /var/lib/one/.ssh on both sides, pubkey is already here.
# Ensure authorized_keys contains it (idempotent).
touch "${ONE_SSH}/authorized_keys"
if ! grep -qf "${ONE_SSH}/id_rsa.pub" "${ONE_SSH}/authorized_keys" 2>/dev/null; then
  cat "${ONE_SSH}/id_rsa.pub" >> "${ONE_SSH}/authorized_keys"
fi
# also drop a copy in home in case sshd looks elsewhere
mkdir -p /home/oneadmin/.ssh
touch /home/oneadmin/.ssh/authorized_keys
if ! grep -qf "${ONE_SSH}/id_rsa.pub" /home/oneadmin/.ssh/authorized_keys 2>/dev/null; then
  cat "${ONE_SSH}/id_rsa.pub" >> /home/oneadmin/.ssh/authorized_keys
fi
chmod 700 "${ONE_SSH}" /home/oneadmin/.ssh
chmod 600 "${ONE_SSH}/authorized_keys" /home/oneadmin/.ssh/authorized_keys
chown -R oneadmin:oneadmin "${ONE_SSH}" /home/oneadmin/.ssh
log "oneadmin authorized_keys ready"

# sshd: pubkey only, keep PAM (Debian needs it), tolerate FE retry floods
# MaxStartups format: start:rate:full — rate is a percentage (0-100)
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/one-lab.conf <<'EOF'
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
MaxStartups 100:30:1000
MaxAuthTries 6
LoginGraceTime 30
EOF
if ! /usr/sbin/sshd -t; then
  log "ERROR: sshd config invalid"
  cat /etc/ssh/sshd_config.d/one-lab.conf
fi

# --- dbus (required for virsh/libvirt qemu:///system in containers) ----------
log "Starting system dbus"
if ! start_dbus; then
  log "ERROR: system dbus did not become ready"
  exit 1
fi

# --- virtlogd/virtlockd (libvirt needs these to create qemu domains) ---------
log "Starting virtlogd + virtlockd"
mkdir -p /run/libvirt
if ! pgrep -x virtlogd >/dev/null 2>&1; then
  rm -f /run/libvirt/virtlogd-sock /run/libvirt/virtlogd-admin-sock
  virtlogd -d 2>/dev/null || /usr/sbin/virtlogd -d 2>/dev/null \
    || /usr/sbin/virtlogd >/tmp/virtlogd.out 2>/tmp/virtlogd.err &
fi
if ! pgrep -x virtlockd >/dev/null 2>&1; then
  rm -f /run/libvirt/virtlockd-sock /run/libvirt/virtlockd-admin-sock
  virtlockd -d 2>/dev/null || /usr/sbin/virtlockd -d 2>/dev/null \
    || /usr/sbin/virtlockd >/tmp/virtlockd.out 2>/tmp/virtlockd.err &
fi
sleep 1
ls -la /run/libvirt/ 2>/dev/null || true

# --- libvirtd ---------------------------------------------------------------
launch_libvirtd
if wait_for_libvirt 30; then
  log "libvirt OK"
else
  log "libvirt check failed, restarting libvirtd"
  restart_libvirtd
  if wait_for_libvirt 30; then
    log "libvirt OK"
  else
    log "WARN: libvirt still unavailable; supervisor will retry"
  fi
fi

# --- lab bridges (dummy/vnet XML references onebr0 etc; libvirt needs them) --
log "Creating lab bridges"
for br in onebr0 onebr.10 br0; do
  if ! ip link show "${br}" >/dev/null 2>&1; then
    ip link add name "${br}" type bridge || true
  fi
  ip link set "${br}" up || true
done

# --- optional NAT bridge -----------------------------------------------------
# The VNM driver may delete br0 when the last VM on it is cleaned up.
# Re-apply gateway + MASQUERADE whenever SETUP_NAT=true (boot + supervisor).
setup_nat_bridge() {
  if [ "${SETUP_NAT}" != "true" ]; then
    return 0
  fi
  if ! ip link show "${NAT_BRIDGE}" >/dev/null 2>&1; then
    ip link add name "${NAT_BRIDGE}" type bridge || true
  fi
  ip addr replace "${NAT_SUBNET%/*}.1/24" dev "${NAT_BRIDGE}" 2>/dev/null \
    || ip addr replace 10.10.10.1/24 dev "${NAT_BRIDGE}" 2>/dev/null \
    || true
  ip link set "${NAT_BRIDGE}" up || true
  sysctl -w net.ipv4.ip_forward=1 >/dev/null || true
  iptables -t nat -C POSTROUTING -s "${NAT_SUBNET}" ! -d "${NAT_SUBNET}" -j MASQUERADE 2>/dev/null \
    || iptables -t nat -A POSTROUTING -s "${NAT_SUBNET}" ! -d "${NAT_SUBNET}" -j MASQUERADE || true
  iptables -C FORWARD -i "${NAT_BRIDGE}" -j ACCEPT 2>/dev/null \
    || iptables -A FORWARD -i "${NAT_BRIDGE}" -j ACCEPT || true
  iptables -C FORWARD -o "${NAT_BRIDGE}" -j ACCEPT 2>/dev/null \
    || iptables -A FORWARD -o "${NAT_BRIDGE}" -j ACCEPT || true
}

if [ "${SETUP_NAT}" = "true" ]; then
  log "Setting up NAT bridge ${NAT_BRIDGE} (${NAT_SUBNET})"
  setup_nat_bridge
fi

# --- sshd --------------------------------------------------------------------
log "Starting sshd"
if ! /usr/sbin/sshd; then
  log "ERROR: sshd failed to start (will keep retrying in supervisor loop)"
fi

# --- stay up -----------------------------------------------------------------
log "Node ready (hostname=$(hostname))"
trap 'log "Shutting down"; pkill libvirtd 2>/dev/null; pkill sshd 2>/dev/null; exit 0' SIGTERM SIGINT
while true; do
  dbus_restarted=0
  # dbus: stale socket after daemon death breaks virsh/libvirt (IM probes)
  if ! dbus_ready; then
    log "dbus died or stale socket, restarting"
    if start_dbus; then
      dbus_restarted=1
    else
      log "WARN: dbus restart failed; will retry"
    fi
  fi

  if [ "${dbus_restarted}" -eq 1 ]; then
    log "dbus restarted, restarting libvirtd"
    restart_libvirtd
  elif [ "${dbus_restarted}" -eq 0 ] && ! dbus_ready; then
    log "WARN: dbus not ready; skipping libvirtd checks"
  elif ! pgrep -x libvirtd >/dev/null 2>&1; then
    log "libvirtd died, restarting"
    launch_libvirtd
  elif ! libvirt_ready; then
    log "libvirt check failed, restarting libvirtd"
    restart_libvirtd
  fi

  if ! pgrep -x virtlogd >/dev/null 2>&1; then
    log "virtlogd died, restarting"
    virtlogd -d 2>/dev/null || /usr/sbin/virtlogd -d 2>/dev/null || true
  fi
  if ! pgrep -x sshd >/dev/null 2>&1; then
    log "sshd died, restarting"
    /usr/sbin/sshd || true
  fi
  # VNM can delete br0 on VM cleanup; keep NAT gateway alive for guests
  setup_nat_bridge || true
  sleep 10
done
