#!/usr/bin/env bash
# Base system for CARE in a box on lumine (lumine/PLAN.md, docs/src/content/docs/services/care-box.md):
# packages, the cloudflared apt repo, the pinned VersityGW binary, the
# `care` and `versitygw` users and their directories, Postgres tuning and the
# `care` role/db, the systemd units in lumine/systemd/, the nginx sites, the
# cloudflared config and the Tailscale Service svc:care-box. Secrets are
# separate: lumine/render-secrets.sh.
#
# Idempotent: every step compares against the current state and only changes
# what differs, so re-running it is safe and is how edits under lumine/ get
# applied. It installs missing packages but never upgrades existing ones
# (that's `just box-upgrade`), and never touches /boot/firmware or the EEPROM.
#
# Runs from /usr/local/lib/care-box, the root-owned copy of lumine/ that
# `just box-sync` keeps current; the box has no repo checkout of its own.
#
#   just box-provision        (from the admin machine)
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "provision.sh: run as root" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
# runuser'd commands (postgres) can't read the repo checkout's cwd.
cd /
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DEBIAN_FRONTEND=noninteractive

# Checksums are pinned here rather than fetched next to the download, so the
# repo records exactly which bytes run on the box. VersityGW = the image tag
# in k8s/care/care.yaml.
VERSITYGW_VERSION=1.8.0
VERSITYGW_SHA256=b34051d33f5a9c457f790896acb7bd7d7e15ad8d92efb70616b924f37e401910
# "CloudFlare Software Packaging 2025": Cloudflare rolled its signing key on
# 2025-10-30 and the old one no longer verifies packages on trixie.
CLOUDFLARE_KEY_FPR=CC94B39C77AE7342A68B89628A682D308D4E5E73

PACKAGES=(
  postgresql-17 redis-server nginx cloudflared
  git rsync awscli curl ca-certificates gnupg
  # Build deps of CARE's venv: the same set as the builder stage of
  # upstream's docker/prod.Dockerfile, plus Debian's split-out venv/headers.
  build-essential python3-dev python3-venv libpq-dev libjpeg-dev zlib1g-dev
  libgmp-dev libffi-dev libopenjp2-7-dev
  # Runtime: compilemessages (gettext), python-magic (libmagic), weasyprint
  # PDF rendering (pango/harfbuzz).
  gettext libmagic1t64 libpango-1.0-0 libpangoft2-1.0-0 libharfbuzz0b
  libharfbuzz-subset0
  # Metrics for avocado's VictoriaMetrics (lumine/metrics/, docs/src/content/docs/services/care-box.md
  # "Metrics"). Debian's packages: each runs as `prometheus`, configured
  # through /etc/default/<name>.
  nftables prometheus-node-exporter prometheus-node-exporter-collectors
  prometheus-postgres-exporter prometheus-redis-exporter
  prometheus-nginx-exporter prometheus-process-exporter
)

log() { printf '==> %s\n' "$*"; }

# Install src to dest unless content, mode and owner already match. Succeeds
# only when something changed, so callers can `if put ...; then restart; fi`.
put() {
  local src=$1 dest=$2 mode=$3 owner=${4:-root:root}
  if [ -f "$dest" ] && cmp -s "$src" "$dest" &&
    [ "$(stat -c '%a %U:%G' "$dest")" = "$mode $owner" ]; then
    return 1
  fi
  install -D -m "$mode" -o "${owner%:*}" -g "${owner#*:}" "$src" "$dest"
  log "installed $dest"
}

# Primary-key fingerprint of a keyring file, or nothing unless it holds
# exactly one key: apt trusts every key in a signed-by file, so a second key
# would be trusted for the repo as well.
key_fpr() {
  local colons
  colons=$(gpg --show-keys --with-colons "$1" 2>/dev/null) || return 0
  [ "$(grep -c '^pub:' <<<"$colons")" -eq 1 ] || return 0
  awk -F: '$1 == "fpr" { print $10; exit }' <<<"$colons"
}

# --- apt: cloudflared repo + packages ---------------------------------------
cf_key=/usr/share/keyrings/cloudflare-main.gpg
if [ "$(key_fpr "$cf_key")" != "$CLOUDFLARE_KEY_FPR" ]; then
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o "$tmp/cf.key"
  [ "$(key_fpr "$tmp/cf.key")" = "$CLOUDFLARE_KEY_FPR" ] ||
    { echo "cloudflare signing key fingerprint mismatch" >&2; exit 1; }
  # signed-by=*.gpg must be a binary keyring.
  if grep -q 'BEGIN PGP' "$tmp/cf.key"; then
    gpg --dearmor <"$tmp/cf.key" >"$tmp/cf.gpg"
  else
    cp "$tmp/cf.key" "$tmp/cf.gpg"
  fi
  install -m 644 "$tmp/cf.gpg" "$cf_key"
  log "installed $cf_key"
fi
echo "deb [signed-by=$cf_key] https://pkg.cloudflare.com/cloudflared any main" >"$tmp/cloudflared.list"
sources_changed=false
if put "$tmp/cloudflared.list" /etc/apt/sources.list.d/cloudflared.list 644; then
  sources_changed=true
fi

# --- metrics firewall (before any exporter can start) --------------------------
# Exporters start the moment apt installs them, listening on every
# interface, so their tailnet-only rule goes in first (nftables ships with
# Raspberry Pi OS). Reloading is an atomic replace of our own table only.
if put "$here/systemd/care-box-firewall.service" /etc/systemd/system/care-box-firewall.service 644; then
  systemctl daemon-reload
fi
systemctl enable --quiet care-box-firewall.service
if systemctl is-active --quiet care-box-firewall.service; then
  systemctl reload care-box-firewall.service
else
  systemctl start care-box-firewall.service
fi

missing=()
for p in "${PACKAGES[@]}"; do
  [ "$(dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" = "ii " ] || missing+=("$p")
done
if $sources_changed || [ ${#missing[@]} -gt 0 ]; then
  apt-get update -q
fi
if [ ${#missing[@]} -gt 0 ]; then
  log "installing: ${missing[*]}"
  apt-get install -y -q --no-install-recommends "${missing[@]}"
fi

# Debian enables a catch-all welcome site on 0.0.0.0:80. Nothing should
# listen on the LAN by accident (lumine has no firewall); the CARE site is
# installed separately and binds where it means to.
if [ -L /etc/nginx/sites-enabled/default ]; then
  rm /etc/nginx/sites-enabled/default
  systemctl try-reload-or-restart nginx
  log "disabled nginx default site"
fi

# --- pinned release binaries -------------------------------------------------
# sops and just were needed while the box ran its own recipes from a repo
# clone. avocado is the control plane now (secrets arrive decrypted over
# SSH), so they're removed: nothing on the box can decrypt the repo's secrets.
if [ -e /usr/local/bin/sops ]; then
  rm -f /usr/local/bin/sops
  log "removed /usr/local/bin/sops"
fi
if [ "$(dpkg-query -W -f='${db:Status-Abbrev}' just 2>/dev/null)" = "ii " ]; then
  apt-get purge -y -q just
  log "purged just"
fi

# The tarball is what's checksummed upstream, so the installed binary is
# recognised by the version it reports.
if ! /usr/local/bin/versitygw --version 2>/dev/null | grep -qE "^Version *: $VERSITYGW_VERSION\$"; then
  vgw=versitygw_v${VERSITYGW_VERSION}_Linux_arm64
  curl -fsSL -o "$tmp/vgw.tar.gz" \
    "https://github.com/versity/versitygw/releases/download/v$VERSITYGW_VERSION/$vgw.tar.gz"
  echo "$VERSITYGW_SHA256  $tmp/vgw.tar.gz" | sha256sum -c --quiet
  tar -xzf "$tmp/vgw.tar.gz" -C "$tmp" "$vgw/versitygw"
  install -m 755 "$tmp/$vgw/versitygw" /usr/local/bin/versitygw
  log "installed versitygw $VERSITYGW_VERSION"
fi

# --- care user + directories -------------------------------------------------
# Home is /opt/care so pip/pipenv caches sit next to the (rebuildable) code
# and venv, keeping /var/lib/care for data that actually needs backing up.
if ! id care >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /opt/care --shell /usr/sbin/nologin care
  log "created user care"
fi
# Owns the uploaded files (/var/lib/care/s3). A static user, not DynamicUser=,
# so their ownership stays stable across restores and the later SSD move.
if ! id versitygw >/dev/null 2>&1; then
  useradd --system --user-group --no-create-home --home-dir /nonexistent \
    --shell /usr/sbin/nologin versitygw
  log "created user versitygw"
fi
install -d -m 755 -o care -g care /opt/care
install -d -m 755 /var/lib/care
# Holds the rendered env file with decrypted secrets: root only.
install -d -m 700 /etc/care

# --- backup source (avocado pulls) ----------------------------------------------
# avocado's care-box-backup service logs in as care-backup and can only run
# backup/backup-source.sh (a pg_dump or a read-only rsync of the uploads):
# the key is locked to it by a forced command in a root-owned
# authorized_keys, and sudo allows that script and nothing else. A real
# shell (/bin/sh) because sshd runs forced commands through it; the account
# has no password, so the key is the only way in.
if ! id care-backup >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /var/lib/care-backup --shell /bin/sh care-backup
  log "created user care-backup"
fi
install -d -m 755 /var/lib/care-backup /var/lib/care-backup/.ssh
put "$here/backup/authorized_keys" /var/lib/care-backup/.ssh/authorized_keys 644 || true
echo 'care-backup ALL=(root) NOPASSWD: /usr/local/lib/care-box/backup/backup-source.sh *' >"$tmp/sudoers"
visudo -cqf "$tmp/sudoers"
put "$tmp/sudoers" /etc/sudoers.d/care-backup 440 || true

# --- postgres ----------------------------------------------------------------
if put "$here/postgresql/care-box.conf" /etc/postgresql/17/main/conf.d/care-box.conf 644; then
  systemctl restart postgresql@17-main
fi
# Peer auth over the unix socket (Debian's default `local all all peer`):
# the `care` OS user is the `care` role, so no DB password exists anywhere.
# Not a superuser; as the db owner it can still create the trusted pg_trgm
# extension CARE's migrations need.
pg() { runuser -u postgres -- psql -XtAq -c "$1"; }
if [ "$(pg "SELECT 1 FROM pg_roles WHERE rolname = 'care'")" != 1 ]; then
  runuser -u postgres -- createuser care
  log "created postgres role care"
fi
if [ "$(pg "SELECT 1 FROM pg_database WHERE datname = 'care'")" != 1 ]; then
  runuser -u postgres -- createdb --owner care care
  log "created database care"
fi
# postgres-exporter's role: peer auth as the `prometheus` OS user the Debian
# package runs it as. pg_monitor = read-only access to every stats view.
if [ "$(pg "SELECT 1 FROM pg_roles WHERE rolname = 'prometheus'")" != 1 ]; then
  pg "CREATE ROLE prometheus LOGIN IN ROLE pg_monitor"
  log "created postgres role prometheus (pg_monitor)"
fi

# --- systemd units -------------------------------------------------------------
# Installed here, enabled by whatever needs them first (care.target by
# deploy-backend.sh, once there is a release to run).
changed_units=()
for f in "$here"/systemd/*; do
  if put "$f" "/etc/systemd/system/${f##*/}" 644; then
    changed_units+=("${f##*/}")
  fi
done
if [ ${#changed_units[@]} -gt 0 ]; then
  systemctl daemon-reload
  # Picks up the change in running units; stopped ones stay stopped.
  systemctl try-restart "${changed_units[@]}"
fi
# Come up at boot. The first start happens in render-secrets.sh, once their
# credentials exist (both units are ConditionPathExists= on them).
systemctl enable --quiet versitygw.service cloudflared-lumine.service
systemctl enable --quiet --now rpi-metrics.timer

# --- nginx + cloudflared config -------------------------------------------------
# An invalid file must not take nginx down: test it, and put the previous
# version back if the test fails. The snippet goes first: the new
# care-box.conf includes it.
for conf in snippets/care-box-static.conf conf.d/care-box.conf conf.d/stub-status.conf; do
  site=/etc/nginx/$conf
  rm -f "$tmp/site.bak"
  if [ -f "$site" ]; then cp -p "$site" "$tmp/site.bak"; fi
  if put "$here/nginx/${conf#conf.d/}" "$site" 644; then
    if nginx -t 2>"$tmp/nginx-t"; then
      systemctl reload nginx
    else
      cat "$tmp/nginx-t" >&2
      if [ -f "$tmp/site.bak" ]; then cp -p "$tmp/site.bak" "$site"; else rm -f "$site"; fi
      echo "provision.sh: nginx rejected lumine/nginx/${conf#conf.d/}; previous version kept" >&2
      exit 1
    fi
  fi
done
if put "$here/cloudflared/config.yml" /etc/cloudflared/config.yml 644; then
  systemctl try-restart cloudflared-lumine.service
fi

# --- Tailscale Service svc:care-box -------------------------------------------
# https://care-box.orthrus-bass.ts.net on the tailnet: tailscaled terminates
# TLS on the Service's own VIP and proxies to nginx's tailnet server on
# 127.0.0.1:8080 (so no firewall rule: nothing new listens off loopback).
# Only tagged nodes can host a Service, and the tag (tag:care-box) is applied
# in the admin console, so until then this is skipped rather than failed.
# The CLI, not `tailscale serve set-config`: a config file can't say "HTTPS
# on 443 to a plain-HTTP backend". tailscaled persists it across restarts.
# See docs/src/content/docs/services/care-box.md ("Tailnet: svc:care-box").
ts_svc=svc:care-box
ts_backend=http://127.0.0.1:8080
if ! tailscale status --self --json |
  python3 -c 'import json, sys; sys.exit(0 if json.load(sys.stdin)["Self"].get("Tags") else 1)'; then
  echo "provision.sh: lumine is not a tagged node; skipping Tailscale Service $ts_svc" >&2
else
  # Exactly: TCP 443 as HTTPS, one web listener on :443 whose only handler
  # proxies / to nginx.
  if ! tailscale serve status --json | python3 -c '
import json, sys
svc = (json.load(sys.stdin).get("Services") or {}).get(sys.argv[1]) or {}
web = [w for hp, w in (svc.get("Web") or {}).items() if hp.endswith(":443")]
ok = ((svc.get("TCP") or {}).get("443") or {}).get("HTTPS") is True and \
  len(web) == 1 and web[0].get("Handlers") == {"/": {"Proxy": sys.argv[2]}}
sys.exit(0 if ok else 1)' "$ts_svc" "$ts_backend"; then
    tailscale serve --service="$ts_svc" --https=443 "$ts_backend"
    log "serving $ts_svc on https:443 -> $ts_backend"
  fi
  # Advertised = this node offers it (a `tailscale serve drain` withdraws it).
  if ! tailscale debug prefs |
    python3 -c 'import json, sys; sys.exit(0 if sys.argv[1] in (json.load(sys.stdin).get("AdvertiseServices") or []) else 1)' "$ts_svc"; then
    tailscale serve advertise "$ts_svc"
    log "advertised $ts_svc"
  fi
fi

# --- metrics exporters -----------------------------------------------------------
# Scraped over the tailnet by avocado's vmagent
# (k8s/monitoring/care-box-scrape.yaml); the firewall above keeps them off
# the LAN.
for e in node postgres redis nginx process; do
  if put "$here/metrics/$e-exporter.default" "/etc/default/prometheus-$e-exporter" 644; then
    systemctl restart "prometheus-$e-exporter.service"
  fi
done
if put "$here/metrics/process-exporter.yml" /etc/prometheus/process-exporter.yml 644; then
  systemctl restart prometheus-process-exporter.service
fi
if put "$here/metrics/process-exporter.override.conf" \
  /etc/systemd/system/prometheus-process-exporter.service.d/care-box.conf 644; then
  systemctl daemon-reload
  systemctl restart prometheus-process-exporter.service
fi
systemctl enable --quiet prometheus-{node,postgres,redis,nginx,process}-exporter.service
# The collectors package ships timers for hardware this Pi doesn't have (no
# IPMI, Mellanox NIC, NVMe or SMART-capable disk; their tools aren't even
# installed). Left enabled, they'd fail and trip NodeSystemdServiceFailed.
# The apt timer (pending updates, reboot-required) stays.
for t in smartmon nvme ipmitool-sensor mellanox-hca-temp; do
  u=prometheus-node-exporter-$t
  if [ "$(systemctl is-enabled "$u.timer" 2>/dev/null)" != masked ]; then
    systemctl disable --now --quiet "$u.timer" 2>/dev/null || true
    systemctl mask --quiet "$u.timer" "$u.service"
    systemctl reset-failed "$u.service" 2>/dev/null || true
    log "masked $u (no such hardware)"
  fi
done

log "provisioned"
