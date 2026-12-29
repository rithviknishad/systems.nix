# Common commands for the NixOS hosts in this flake (avocado by default).
# Target another host by overriding `host`/`addr`, e.g.
#   just host=g8way addr=g8way.local deploy
# (see docs/src/content/docs/platform/deployment.md "Targeting another host").
# Run inside the dev shell (`nix develop` / direnv), where all tools live.
# List recipes with `just` or `just --list`.

host        := "avocado"
flake       := ".#" + host
# Connect over Tailscale MagicDNS — stable across DHCP/IP changes.
addr        := "avocado"
target      := "root@" + addr
user_target := "rithviknishad@" + addr
secrets     := "secrets/avocado.yaml"

# Avoid stale known_hosts entries when deploying to the box.
export NIX_SSHOPTS := "-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

# Show available recipes.
default:
    @just --list

# Build + activate the config on the box (build runs on the remote).
deploy:
    TMPDIR=/tmp nixos-rebuild switch --flake {{flake}} --target-host {{target}} --build-host {{target}}

# Stage the config for next boot without activating now (safe for risky changes).
boot:
    TMPDIR=/tmp nixos-rebuild boot --flake {{flake}} --target-host {{target}} --build-host {{target}}

# Show what activating would change, without committing to it.
dry:
    TMPDIR=/tmp nixos-rebuild dry-activate --flake {{flake}} --target-host {{target}} --build-host {{target}}

# Roll the box back to its previous generation.
rollback:
    ssh {{NIX_SSHOPTS}} {{target}} 'nixos-rebuild switch --rollback'

# Evaluate the full system config locally (no build) — fast sanity check.
eval:
    nix eval .#nixosConfigurations.{{host}}.config.system.build.toplevel.drvPath

# Format all Nix files.
fmt:
    nix fmt

# Update all flake inputs (or one: `just update nixpkgs`).
update *input:
    nix flake update {{input}}

# Pin Claude Code to an upstream release (default: the `latest` channel; also
# `stable` or an exact version like 2.1.331) by vendoring its manifest into
# pkgs/claude-code. Doesn't touch flake.lock. Then `just eval`, build and deploy
# (docs/src/content/docs/platform/claude-code.md).
claude-code-update version="latest":
    #!/usr/bin/env bash
    set -euo pipefail
    base=https://downloads.claude.ai/claude-code-releases
    v={{version}}
    if [ "$v" = latest ] || [ "$v" = stable ]; then v=$(curl -fsSL "$base/$v"); fi
    curl -fsSL "$base/$v/manifest.json" -o pkgs/claude-code/manifest.json
    echo "pkgs/claude-code pinned to $v"

# Edit the encrypted secrets file.
secrets:
    sops {{secrets}}

# View decrypted secrets (be mindful of your screen).
secrets-show:
    sops --decrypt {{secrets}}

# Re-encrypt secrets after changing recipients in .sops.yaml.
secrets-rekey:
    sops updatekeys {{secrets}}

# Generate a SHA-512 password hash to paste into secrets.
passwd:
    mkpasswd -m sha-512

# List the box's NixOS generations.
generations:
    ssh {{NIX_SSHOPTS}} {{target}} 'nixos-rebuild list-generations'

# SSH into the box as your user / as root.
ssh:
    ssh {{NIX_SSHOPTS}} {{user_target}}

ssh-root:
    ssh {{NIX_SSHOPTS}} {{target}}

# Tail the box's journal (optionally a unit: `just logs tailscaled`).
logs *unit:
    ssh {{NIX_SSHOPTS}} {{target}} 'journalctl -fb {{ if unit != "" { "-u " + unit } else { "" } }}'

# Fresh install onto the target with nixos-anywhere (DESTROYS both disks).
install:
    nix run github:nix-community/nixos-anywhere -- \
        --flake {{flake}} --build-on remote -L {{target}}

# Fetch the k3s kubeconfig to ~/.kube/avocado (server rewritten to avocado).
# Use it: export KUBECONFIG=~/.kube/avocado  (or load it into Lens).
kubeconfig:
    mkdir -p ~/.kube
    ssh {{NIX_SSHOPTS}} {{target}} 'cat /etc/rancher/k3s/k3s.yaml' \
        | sed 's/127.0.0.1/avocado/' > ~/.kube/avocado
    @echo "wrote ~/.kube/avocado — try: KUBECONFIG=~/.kube/avocado kubectl get nodes"

# --- Monitoring stack (VictoriaMetrics + Grafana + ntfy) --------------------
# All recipes below target the box via ~/.kube/avocado (run `just kubeconfig`
# once first). See k8s/monitoring/README.md for the full walkthrough.

kubeconfig_path := "~/.kube/avocado"

# Deploy/upgrade the monitoring stack: namespace + helm release + CR layer.
# The Grafana admin password is sops-decrypted from secrets/monitoring.enc.yaml
# into the gitignored values-secret.yaml just before `helmfile sync`.
mon-deploy:
    sops --decrypt secrets/monitoring.enc.yaml > k8s/monitoring/values-secret.yaml
    KUBECONFIG={{kubeconfig_path}} kubectl apply -f k8s/monitoring/namespace.yaml
    KUBECONFIG={{kubeconfig_path}} helmfile sync --file k8s/monitoring/helmfile.yaml
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/monitoring

# Show the state of the monitoring namespace (pods, services, rules).
mon-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring get pods,svc,ingress,vmrule

# Port-forward Grafana to http://localhost:3000 (admin / monitoring.enc.yaml password).
mon-grafana:
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring port-forward svc/grafana 3000:3000

# Port-forward Gatus (uptime dashboard) to http://localhost:8080.
mon-gatus:
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring port-forward svc/gatus 8080:8080

# Port-forward VictoriaLogs UI/API to http://localhost:9428 (try /select/vmui).
mon-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring port-forward svc/victorialogs 9428:9428

# Tail the ntfy bridge logs (shows alerts as they're pushed).
mon-ntfy-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring logs -f deploy/ntfy-alertmanager

# Print the latest speedtest results (runs a real test, ~30s, if cache expired).
mon-speedtest:
    # 127.0.0.1, not localhost: busybox wget tries ::1 first and the exporter
    # binds IPv4 only, which reads as a confusing "connection refused".
    KUBECONFIG={{kubeconfig_path}} kubectl -n monitoring exec deploy/speedtest-exporter -- \
        wget -qO- http://127.0.0.1:9798/metrics | grep '^speedtest_'

# Send a test push to an ntfy topic (default: avocado-alerts).
mon-ntfy-test topic="avocado-alerts":
    curl -H "Title: avocado monitoring test" -H "Tags: white_check_mark" \
        -d "ntfy wiring works" "https://ntfy.sh/{{topic}}"

# Remove the monitoring stack (CR layer + helm release). Keeps the namespace.
mon-destroy:
    -KUBECONFIG={{kubeconfig_path}} kubectl delete -k k8s/monitoring
    KUBECONFIG={{kubeconfig_path}} helmfile destroy --file k8s/monitoring/helmfile.yaml

# Edit the sops-encrypted monitoring secret (Grafana admin password, ntfy token).
mon-secrets:
    sops secrets/monitoring.enc.yaml

# Re-encrypt the monitoring secret after changing recipients in .sops.yaml.
mon-secrets-rekey:
    sops updatekeys secrets/monitoring.enc.yaml

# --- Storage / backup durability --------------------------------------------
# k3s's default `local-path` StorageClass uses reclaimPolicy: Delete, so
# deleting a namespace permanently destroys every volume in it. That is how
# the CARE database AND its 14 days of pg_dumps were lost on 2026-08-31.
# See k8s/storage/local-path-retain.yaml and docs/src/content/docs/platform/storage.md.

# Install the `local-path-retain` StorageClass (Retain reclaim policy) so that
# backup PVCs survive their namespace being deleted. Idempotent.
# Install the local-path-retain StorageClass (backup volumes survive ns delete)
storage-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/storage

# Retro-fit protection onto backup volumes that ALREADY exist. storageClassName
# is immutable on a live PVC, so an existing backup volume cannot simply be
# moved to local-path-retain — but the PV's reclaim policy CAN be patched in
# place, which buys the same protection without touching the data.
# Patch existing backup PVs to Retain so they outlive their namespace
backups-protect:
    #!/usr/bin/env sh
    set -eu
    export KUBECONFIG={{kubeconfig_path}}
    kubectl get pv -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.claimRef.namespace}{" "}{.spec.claimRef.name}{" "}{.spec.persistentVolumeReclaimPolicy}{"\n"}{end}' \
    | while read -r pv ns claim policy; do
        case "$claim" in
          *-db-backups) ;;
          *) continue ;;
        esac
        if [ "$policy" = "Retain" ]; then
          echo "ok      $ns/$claim ($pv) already Retain"
        else
          kubectl patch pv "$pv" -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}' >/dev/null
          echo "patched $ns/$claim ($pv) $policy -> Retain"
        fi
      done

# Show every backup volume, its reclaim policy, and the dumps it holds — the
# quickest way to answer "do I actually have a restorable backup right now?".
# Show backup volumes, reclaim policies, last CronJob success, and dumps on disk
backups-status:
    #!/usr/bin/env sh
    set -eu
    export KUBECONFIG={{kubeconfig_path}}
    # Capture once: piping the same stream into both `sed 1p` and `grep` would
    # let the first consumer swallow all of stdin.
    pvs="$(kubectl get pv -o custom-columns='PV:.metadata.name,NS:.spec.claimRef.namespace,CLAIM:.spec.claimRef.name,POLICY:.spec.persistentVolumeReclaimPolicy,STATUS:.status.phase')"
    echo "--- backup PVs (reclaim policy matters: Delete = dies with the namespace) ---"
    echo "$pvs" | sed -n 1p
    echo "$pvs" | grep -- '-db-backups' || echo '(none found)'
    echo
    cjs="$(kubectl get cronjob -A -o custom-columns='NS:.metadata.namespace,NAME:.metadata.name,SCHEDULE:.spec.schedule,LAST_SUCCESS:.status.lastSuccessfulTime')"
    echo "--- backup CronJobs (last successful run) ---"
    echo "$cjs" | sed -n 1p
    echo "$cjs" | grep -E -- '-backup( |$)' || echo '(none found)'
    echo
    # The local-path storage dir is root-only, so list it over the same
    # passwordless root ssh path the deploy recipes use.
    echo "--- dumps on disk ---"
    ssh {{NIX_SSHOPTS}} {{target}} 'for d in /var/lib/rancher/k3s/storage/*-db-backups; do [ -d "$d" ] || continue; echo "$d:"; ls -lh "$d" | tail -n +2; echo; done' || echo '(could not read storage dir)'

# --- Kite (Kubernetes dashboard) ---------------------------------------------
# Full cluster-admin console on k3s (k8s/kite). Gated by its OWN GitHub OAuth
# (only the mapped GitHub user gets in), so no Cloudflare Access in front.
#   https://kite.rithviknishad.dev  (Cloudflare Tunnel + GitHub OAuth)
#   http://avocado (Host: kite.avocado.local) over Tailscale.
# See docs/src/content/docs/services/kite.md.

# Deploy/upgrade Kite: kustomize manifests, then the sops-encrypted k8s Secret
# piped straight into kubectl (plaintext never touches disk). Ends with a
# rollout restart so the pod reloads the new secret and config.
kite-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/kite
    sops --decrypt secrets/kite.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    KUBECONFIG={{kubeconfig_path}} kubectl -n kite rollout restart deploy/kite

# Show the state of the kite namespace.
kite-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n kite get pods,svc,ingress,pvc

# Tail the Kite server logs.
kite-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n kite logs -f deploy/kite

# Edit the sops-encrypted Kite secret (JWT/encrypt keys, GitHub OAuth app,
# break-glass password). Redeploy after to apply.
kite-secrets:
    sops secrets/kite.enc.yaml

# Re-encrypt the Kite secret after changing recipients in .sops.yaml.
kite-secrets-rekey:
    sops updatekeys secrets/kite.enc.yaml

# --- Zerodha Kite MCP server (trading API for AI clients) ---------------------
# A Go MCP server (github:zerodha/kite-mcp-server) exposing the Kite Connect
# trading API. The image is built by Nix (pkgs/zerodha-kite, from the pinned
# `kite-mcp-server` flake input) and preloaded into k3s via services.k3s.images
# (modules/zerodha-kite.nix) during `just deploy` — no registry. Reached at
# http://avocado:30080 over the tailnet only (NodePort; see docs/src/content/docs/services/zerodha-kite.md).
# Named "zerodha-kite" to avoid clashing with the Kite k8s dashboard above.

# Deploy/upgrade the Kite MCP server: kustomize manifests, then the
# sops-encrypted k8s Secret (KITE_API_KEY/SECRET) piped straight into kubectl
# (plaintext never touches disk). Ends with a rollout restart so the pod picks
# up the new secret/config. NOTE: the image lands on the box via `just deploy`
# (k3s preload), not here.
zerodha-kite-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/zerodha-kite
    sops --decrypt secrets/zerodha-kite.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    KUBECONFIG={{kubeconfig_path}} kubectl -n zerodha-kite rollout restart deploy/zerodha-kite

# Show the state of the zerodha-kite namespace.
zerodha-kite-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n zerodha-kite get pods,svc

# Tail the Kite MCP server logs.
zerodha-kite-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n zerodha-kite logs -f deploy/zerodha-kite

# Edit the sops-encrypted Kite MCP secret (KITE_API_KEY + KITE_API_SECRET of
# your Kite Connect app). Redeploy after to apply.
zerodha-kite-secrets:
    sops secrets/zerodha-kite.enc.yaml

# Re-encrypt the Kite MCP secret after changing recipients in .sops.yaml.
zerodha-kite-secrets-rekey:
    sops updatekeys secrets/zerodha-kite.enc.yaml

# --- Settle Up MCP server (shared expenses for AI clients) -------------------
# A FastMCP (Python) server from our own repo github:rithviknishad/settle-up-mcp
# exposing Settle Up groups/members/transactions/balances/recurring templates as
# 26 read AND write tools — including deletes (gated by a required `confirm`).
# Unlike zerodha-kite it is NOT Nix-built: the upstream repo publishes a
# multi-arch image to GHCR on every push to main, and the pod tracks `:latest`
# with imagePullPolicy: Always — so `settle-up-mcp-deploy` alone is the whole
# upgrade path (no `just deploy`, no flake input). Reached over the tailnet only
# at https://avocado.orthrus-bass.ts.net:10000/mcp (see docs/src/content/docs/services/settle-up-mcp.md).

# Deploy/upgrade the Settle Up MCP server: kustomize manifests, then the
# sops-encrypted k8s Secret (Settle Up credentials + Firebase key + MCP bearer
# token) piped straight into kubectl (plaintext never touches disk). Ends with a
# rollout restart, which also re-pulls `:latest` — run this alone to pick up a
# new upstream build.
settle-up-mcp-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/settle-up-mcp
    sops --decrypt secrets/settle-up-mcp.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    KUBECONFIG={{kubeconfig_path}} kubectl -n settle-up-mcp rollout restart deploy/settle-up-mcp

# Show the state of the settle-up-mcp namespace.
settle-up-mcp-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n settle-up-mcp get pods,svc

# Tail the Settle Up MCP server logs.
settle-up-mcp-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n settle-up-mcp logs -f deploy/settle-up-mcp

# Edit the sops-encrypted Settle Up MCP secret (account email/password, live
# Firebase Web API key, MCP bearer token). Redeploy after to apply.
settle-up-mcp-secrets:
    sops secrets/settle-up-mcp.enc.yaml

# Re-encrypt the Settle Up MCP secret after changing recipients in .sops.yaml.
settle-up-mcp-secrets-rekey:
    sops updatekeys secrets/settle-up-mcp.enc.yaml

# --- CARE (Open Healthcare Network HMIS + TeleICU) ---------------------------
# Two stacks: k8s/care (VersityGW + Postgres + Redis + Django API/celery + SPA
# + care-abdm MFE) and k8s/care-teleicu (gateway middleware + RTSPtoWeb +
# devices MFE + mock devices). Public hosts (flattened to one label —
# Cloudflare Universal SSL only covers *.rithviknishad.dev):
#   https://care.rithviknishad.dev                   ONE origin, path-routed:
#       /api/* -> backend, /mfe-plugs/abdm/* -> ABDM MFE,
#       /care-uploads/*, /care-facility/* -> VersityGW, /* -> SPA
#   https://care-api.rithviknishad.dev               Django API (TeleICU, admin)
#   https://care-teleicu-gateway.rithviknishad.dev   TeleICU gateway
#   https://care-teleicu-devices.rithviknishad.dev   devices micro-frontend
#   https://mock-ptz-camera.rithviknishad.dev        mock camera 1 web UI (admin/admin)
# Custom images are built ON the box with docker (modules/docker.nix) and
# imported straight into k3s's containerd — no registry. See docs/src/content/docs/services/care.md.

care_build := ".build"
care_origin := "https://care.rithviknishad.dev"

# Backend image only. Split out of care-images because the two repos have
# independent branches: a backend feature branch (e.g. ENG-998) usually has no
# counterpart in care_fe, so building both from one ref would fail on the SPA
# clone. `repo` allows forks. care-backend:local bakes the plugs in at build
# time (upstream pip-installs ADDITIONAL_PLUGS in the Dockerfile). The tag is
# shared, so this overwrites whatever ref was built last — roll back by
# rebuilding from develop. Restart the three consumers afterwards to pick the
# new image up:
#   just care-backend-image ENG-998                          # upstream branch
#   just care-backend-image my-branch rithviknishad/care     # fork
#   kubectl -n care rollout restart deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
#
# The append below carries ohcnetwork/care#3761 (still open): care-abdm's
# signals import ReportUpload, whose FK targets emr.Template, but core never
# imports the report models at app load — so Django's model check fails
# (fields.E300) and all three backend pods crash-loop, beat included, so
# nothing migrates. Verified still needed on develop 2026-12-04. The grep
# makes it a no-op on any ref that already has the imports; delete this step
# once #3761 merges. The imports must go LAST (the report models import from
# care.emr.models itself).
care-backend-image ref="develop" repo="ohcnetwork/care":
    rm -rf {{care_build}}/care
    mkdir -p {{care_build}}
    git clone --depth 1 --branch {{ref}} https://github.com/{{repo}} {{care_build}}/care
    f={{care_build}}/care/care/emr/models/__init__.py; grep -q '^from \.report\.report_upload import' "$f" \
        || { printf 'from .report.template import *  # noqa F403\nfrom .report.report_upload import *  # noqa F403\n' >> "$f" \
        && echo "applied care#3761 (report-model registration) to $f"; }
    docker build -t care-backend:local \
        --build-arg ADDITIONAL_PLUGS="$(cat k8s/care/additional-plugs.json)" \
        -f {{care_build}}/care/docker/prod.Dockerfile {{care_build}}/care
    docker save care-backend:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

# SPA image only. The API URL is compiled into the bundle (.env.local beats
# the repo's .env for Vite): it is the app's own origin, since /api is
# path-routed on it. REACT_MFE_REGISTERED_COMPONENTS names every core
# component a plug may override — AddFacilitySheet is care-abdm's; a plug
# overriding an unlisted component silently gets no override. Then:
#   kubectl -n care rollout restart deploy/care-fe
care-fe-image ref="develop" repo="ohcnetwork/care_fe":
    rm -rf {{care_build}}/care_fe
    mkdir -p {{care_build}}
    git clone --depth 1 --branch {{ref}} https://github.com/{{repo}} {{care_build}}/care_fe
    printf 'REACT_CARE_API_URL={{care_origin}}\nREACT_MFE_REGISTERED_COMPONENTS=AddFacilitySheet\n' \
        > {{care_build}}/care_fe/.env.local
    docker build -t care-fe:local {{care_build}}/care_fe
    docker save care-fe:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

# ABDM plug frontend (module-federation remote), from k8s/care/abdm-fe/. The
# commit is read from the abdm entry in k8s/care/additional-plugs.json so the
# FE and BE halves of the plug are always the same revision; bump it there.
#   kubectl -n care rollout restart deploy/care-abdm-fe
care-abdm-fe-image:
    docker build -t care-abdm-fe:local \
        --build-arg CARE_ABDM_REF="$(python3 -c 'import json; print(next(p for p in json.load(open("k8s/care/additional-plugs.json")) if p["name"] == "abdm")["package_name"].split("@")[1].split("#")[0])')" \
        k8s/care/abdm-fe
    docker save care-abdm-fe:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

# Build + import all core images. Both refs default to develop; the repos'
# branches are independent, so pass each explicitly for feature work. Import
# goes through root ssh (same passwordless path as `just deploy`) because
# k3s ctr needs root.
care-images be_ref="develop" fe_ref="develop" be_repo="ohcnetwork/care" fe_repo="ohcnetwork/care_fe": (care-backend-image be_ref be_repo) (care-fe-image fe_ref fe_repo) care-abdm-fe-image

# Build + import the TeleICU custom images (devices MFE, mock PTZ camera — one
# image for all four mock cameras, k8s/care-teleicu/mock-ptz-cameras.yaml).
# The gateway (middleware + celery) and its nginx reverse proxy track the
# gateway repo's `develop` via the published ghcr :latest images — no build;
# `kubectl -n care-teleicu rollout restart` picks up a newer develop build.
care-teleicu-images:
    rm -rf {{care_build}}/care_teleicu_devices_fe {{care_build}}/mock-ptz-camera
    mkdir -p {{care_build}}
    git clone --depth 1 https://github.com/10bedicu/care_teleicu_devices_fe {{care_build}}/care_teleicu_devices_fe
    docker build -t care-teleicu-devices-fe:local {{care_build}}/care_teleicu_devices_fe
    git clone --depth 1 https://github.com/10bedicu/mock-ptz-camera {{care_build}}/mock-ptz-camera
    docker build -t mock-ptz-camera:local {{care_build}}/mock-ptz-camera
    docker save care-teleicu-devices-fe:local mock-ptz-camera:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

# Deploy/upgrade the core care stack: manifests via kustomize, then the
# sops-encrypted Secret piped straight into kubectl (plaintext never touches
# disk). Secret changes need a rollout restart of the consumers to be seen.
care-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/care
    sops --decrypt secrets/care.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Deploy/upgrade the TeleICU stack (same pattern as care-deploy).
care-teleicu-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/care-teleicu
    sops --decrypt secrets/care-teleicu.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Show the state of both care namespaces.
care-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n care get pods,svc,ingress,pvc,jobs,cronjobs
    KUBECONFIG={{kubeconfig_path}} kubectl -n care-teleicu get pods,svc,ingress,pvc,cronjobs

# Tail a care component's logs (care-backend, care-celery-worker,
# care-celery-beat, care-fe, care-abdm-fe, postgres, redis, versitygw).
care-logs component="care-backend":
    KUBECONFIG={{kubeconfig_path}} kubectl -n care logs -f deploy/{{component}}

# Tail a TeleICU component's logs (teleicu-middleware, teleicu-celery,
# stream-server, reverse-proxy, teleicu-devices-fe, mock-ptz-camera,
# mock-ptz-camera-{2,3,4}, mock-vitals-hl7, mock-vitals-ventilator, postgres,
# redis).
care-teleicu-logs component="teleicu-middleware":
    KUBECONFIG={{kubeconfig_path}} kubectl -n care-teleicu logs -f deploy/{{component}}

# Run a manage.py command in the care backend (e.g. `just care-manage
# createsuperuser`, `just care-manage load_fixtures`).
care-manage *args:
    KUBECONFIG={{kubeconfig_path}} kubectl -n care exec -it deploy/care-backend -- python manage.py {{args}}

# Register (or update) a CARE micro-frontend plug via the plug_config API, so
# the SPA loads its remoteEntry.js on next load. No UI clicks needed.
# Idempotent (PUT if the slug exists, else POST). `meta` is the plug's JSON
# meta object (no single quotes). Needs an admin (is_staff) login — defaults
# to the load_fixtures admin/admin, so pass real creds once that's rotated.
care-register-plug slug meta user="admin" pass="admin":
    #!/usr/bin/env sh
    set -eu
    api={{care_origin}}
    token=$(curl -fsS -X POST "$api/api/v1/auth/login/" -H 'Content-Type: application/json' \
        -d '{"username":"{{user}}","password":"{{pass}}"}' \
        | python3 -c "import sys,json; print(json.load(sys.stdin)['access'])")
    body=$(python3 -c 'import json,sys; print(json.dumps({"slug": sys.argv[1], "meta": json.loads(sys.argv[2])}))' '{{slug}}' '{{meta}}')
    if curl -fs -o /dev/null "$api/api/v1/plug_config/{{slug}}/" -H "Authorization: Bearer $token"; then
        curl -fsS -X PUT "$api/api/v1/plug_config/{{slug}}/" -H "Authorization: Bearer $token" \
            -H 'Content-Type: application/json' -d "$body" >/dev/null
        echo "updated plug_config: {{slug}}"
    else
        curl -fsS -X POST "$api/api/v1/plug_config/" -H "Authorization: Bearer $token" \
            -H 'Content-Type: application/json' -d "$body" >/dev/null
        echo "created plug_config: {{slug}}"
    fi

# The TeleICU devices MFE (served from its own host, k8s/care-teleicu):
#   just care-register-mfe myadmin 's3cr3t'
care-register-mfe user="admin" pass="admin": (care-register-plug "teleicu-devices" '{"url":"https://care-teleicu-devices.rithviknishad.dev/assets/remoteEntry.js","name":"CARE TeleICU Devices","plug":"teleicu-devices"}' user pass)

# The care-abdm MFE (same origin, /mfe-plugs/abdm). `name` must be the
# federation name from the plug's vite.config.ts.
care-register-abdm user="admin" pass="admin": (care-register-plug "abdm" '{"url":"https://care.rithviknishad.dev/mfe-plugs/abdm/assets/remoteEntry.js","localPath":"/mfe-plugs/abdm","name":"care_abdm_fe","plug":"abdm"}' user pass)

# Load CARE's demo fixtures (default_fixtures.py: facilities, org tree, demo
# users incl. admin/admin). Faker is a dev-only dependency, so it's pip-
# installed into the running pod first (ephemeral: gone on the next restart,
# which is fine). load_fixtures refuses to run when IS_PRODUCTION is set;
# config.settings.deployment leaves it False. Run on an EMPTY, migrated DB
# (see care-db-reset), then rotate the admin password. The fixture context
# also refuses unless settings.DEBUG, so DJANGO_DEBUG is set for this one
# process only — the serving pods keep DEBUG off.
care-seed-demo:
    KUBECONFIG={{kubeconfig_path}} kubectl -n care exec deploy/care-backend -- \
        sh -c 'pip install -q Faker==38.2.0 && DJANGO_DEBUG=true python manage.py load_fixtures'

# Take an on-demand dump into the backups PVC under pinned/ (the nightly
# prune only touches the top level, so pinned dumps are kept until deleted by
# hand). Prints the TOC size + sha256 as a quick integrity check.
#   just care-db-pin before-upgrade
care-db-pin tag=("manual-" + datetime("%Y%m%d-%H%M%S")):
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n care "$@"; }
    job=care-db-pin-$(date +%s)
    k create -f - <<EOF
    apiVersion: batch/v1
    kind: Job
    metadata: { name: $job }
    spec:
      backoffLimit: 0
      ttlSecondsAfterFinished: 3600
      template:
        spec:
          restartPolicy: Never
          containers:
            - name: pin
              image: postgres:17-alpine
              envFrom: [{ secretRef: { name: care-secret } }]
              command:
                - sh
                - -c
                - |
                  set -eu
                  f=/backups/pinned/care-{{tag}}.dump
                  mkdir -p /backups/pinned
                  pg_dump "\$DATABASE_URL" -Fc -f "\$f"
                  echo "TOC entries: \$(pg_restore --list "\$f" | grep -vc '^;')"
                  sha256sum "\$f"; ls -lh /backups/pinned
              volumeMounts: [{ name: backups, mountPath: /backups }]
          volumes:
            - { name: backups, persistentVolumeClaim: { claimName: care-db-backups } }
    EOF
    until [ -n "$(k get job "$job" -o jsonpath='{.status.succeeded}{.status.failed}')" ]; do sleep 2; done
    k logs "job/$job"
    [ "$(k get job "$job" -o jsonpath='{.status.succeeded}')" = 1 ]

# DESTRUCTIVE: wipe the care DB to empty (pins a dump first), flush Redis,
# then bring the backend back so celery-beat re-runs every migration from
# scratch. Seed afterwards with `just care-seed-demo`. Does NOT touch
# VersityGW objects (orphaned uploads are harmless) or the TeleICU stack.
[confirm("Pin a dump, then DROP the care database and flush Redis?")]
care-db-reset: (care-db-pin ("pre-reset-" + datetime("%Y%m%d-%H%M%S")))
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n care "$@"; }
    k scale --replicas=0 deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
    k wait --for=delete pod -l 'app in (care-backend,care-celery-worker,care-celery-beat)' --timeout=120s || true
    k exec deploy/postgres -- sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres \
        -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE)" \
        -c "CREATE DATABASE \"$POSTGRES_DB\" OWNER \"$POSTGRES_USER\""'
    k exec deploy/redis -- redis-cli FLUSHALL
    k scale --replicas=1 deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
    echo "DB reset; watch migrations with: just care-logs care-celery-beat"

# DESTRUCTIVE: replace the care DB with a dump from the backups PVC (path
# relative to it, e.g. pinned/care-pre-abdm-reset-2026-09-29.dump or
# care-2026-09-28.dump). Pins the current state first. Beat migrates forward
# on start if the dump predates the running code; restoring a dump NEWER than
# the code (unknown migrations) is not supported — rebuild the matching image.
[confirm("Pin a dump, then REPLACE the care database with the given dump?")]
care-db-restore file: (care-db-pin ("pre-restore-" + datetime("%Y%m%d-%H%M%S")))
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n care "$@"; }
    k scale --replicas=0 deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
    k wait --for=delete pod -l 'app in (care-backend,care-celery-worker,care-celery-beat)' --timeout=120s || true
    k exec deploy/postgres -- sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres \
        -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE)" \
        -c "CREATE DATABASE \"$POSTGRES_DB\" OWNER \"$POSTGRES_USER\""'
    job=care-db-restore-$(date +%s)
    k create -f - <<EOF
    apiVersion: batch/v1
    kind: Job
    metadata: { name: $job }
    spec:
      backoffLimit: 0
      ttlSecondsAfterFinished: 3600
      template:
        spec:
          restartPolicy: Never
          containers:
            - name: restore
              image: postgres:17-alpine
              envFrom: [{ secretRef: { name: care-secret } }]
              command: [sh, -c, 'pg_restore --no-owner --exit-on-error -d "\$DATABASE_URL" "/backups/{{file}}"']
              volumeMounts: [{ name: backups, mountPath: /backups, readOnly: true }]
          volumes:
            - { name: backups, persistentVolumeClaim: { claimName: care-db-backups } }
    EOF
    until [ -n "$(k get job "$job" -o jsonpath='{.status.succeeded}{.status.failed}')" ]; do sleep 2; done
    k logs "job/$job"
    [ "$(k get job "$job" -o jsonpath='{.status.succeeded}')" = 1 ]
    k exec deploy/redis -- redis-cli FLUSHALL
    k scale --replicas=1 deploy/care-backend deploy/care-celery-worker deploy/care-celery-beat
    echo "restored {{file}}; watch: just care-logs care-celery-beat"

# Register an ONVIF camera's RTSP feed with the in-cluster RTSPtoWeb and print
# its stream_id — the value to put in the CARE camera device's `stream_id`
# (the device itself is a separate POST /device/ call, see docs/src/content/docs/services/care.md).
# Runs scripts/register-camera-stream.py inside the middleware pod (has
# onvif-zeep). onvif_port is 80 for real cameras, 8080 for the mock. Pass a
# stream_id as the last arg to re-register the SAME id.
# NOTE: this writes the stream to RTSPtoWeb's API at RUNTIME, so it's lost on a
# stream-server/node restart. For a camera that should PERSIST, make it
# declarative instead with `just care-resolve-camera` (below):
#   just care-register-camera 192.168.1.50 admin 's3cr3t'
care-register-camera ip user pass profile="0" onvif_port="80" stream_id="":
    KUBECONFIG={{kubeconfig_path}} kubectl -n care-teleicu exec -i deploy/teleicu-middleware -- \
        python - '{{ip}}' '{{user}}' '{{pass}}' '{{profile}}' '{{onvif_port}}' '{{stream_id}}' \
        < k8s/care-teleicu/scripts/register-camera-stream.py

# Resolve a camera's RTSP URL over ONVIF and print a RTSPtoWeb `streams`
# fragment (keyed by stream_id) for DECLARATIVE persistence. Paste/merge the
# output under "streams" in RTSPTOWEB_CONFIG_JSON via `just care-teleicu-secrets`,
# then `just care-teleicu-deploy` + `kubectl -n care-teleicu rollout restart
# deploy/stream-server`. The stream_id MUST match the CARE device's stream_id
# (read it from the device detail API). onvif_port is 80 for real cameras, 8080
# for the mock. See docs/src/content/docs/services/care.md "Declarative camera streams":
#   just care-resolve-camera 192.168.1.50 admin 's3cr3t' <stream-id>
care-resolve-camera ip user pass stream_id profile="0" onvif_port="80":
    KUBECONFIG={{kubeconfig_path}} kubectl -n care-teleicu exec -i deploy/teleicu-middleware -- \
        python - '{{ip}}' '{{user}}' '{{pass}}' '{{stream_id}}' '{{profile}}' '{{onvif_port}}' \
        < k8s/care-teleicu/scripts/resolve-camera-stream.py

# (Re)create the TeleICU devices (gateway + one camera per persisted RTSPtoWeb
# stream + the mock HL7 monitor) on a CARE facility — run after every
# care-db-reset/restore that loses them. Idempotent (PUTs existing devices by
# registered_name). Camera host/creds come from the sops stream config and
# are never printed. Prints the new GATEWAY_DEVICE_ID to put in
# k8s/care-teleicu/care-teleicu.yaml (then care-teleicu-deploy + restart the
# middleware). Defaults to the load_fixtures admin; pass real creds later:
#   just care-wire-devices <facility-uuid> myadmin 's3cr3t'
care-wire-devices facility user="admin" pass="admin":
    sops --decrypt --output-type json secrets/care-teleicu.enc.yaml | \
        python3 k8s/care-teleicu/scripts/wire-devices.py '{{facility}}' '{{user}}' '{{pass}}'

# Edit the sops-encrypted care secret (see k8s/care/secret.example.yaml).
care-secrets:
    sops secrets/care.enc.yaml

care-secrets-rekey:
    sops updatekeys secrets/care.enc.yaml

# Edit the sops-encrypted TeleICU secret (see k8s/care-teleicu/secret.example.yaml).
care-teleicu-secrets:
    sops secrets/care-teleicu.enc.yaml

care-teleicu-secrets-rekey:
    sops updatekeys secrets/care-teleicu.enc.yaml

# One-time: point the public care hostnames at the tunnel. Needs the
# cloudflared login cert (cloudflared tunnel login) on this machine.
care-dns:
    for h in care care-api care-teleicu-gateway care-teleicu-devices mock-ptz-camera; do \
        cloudflared tunnel route dns avocado "$h.rithviknishad.dev"; done

# --- Mayfly: throwaway CARE instances for agents and people (k8s/mayfly) ------
# Portal + MCP + REST at https://mayfly.rithviknishad.dev; each instance is an
# mf-* namespace at mf-<id>.rithviknishad.dev with its own Cloudflare CNAME
# (made and removed by Mayfly) and its own database on the shared Postgres
# (mayfly-postgres), cloned from a golden template. Engine + templates:
# github:rithviknishad/mayfly, shipped as ghcr.io/rithviknishad/mayfly:latest.
# See docs/src/content/docs/mayfly/overview.md.

mayfly_url := "https://mayfly.rithviknishad.dev"

# Apply the manifests and the sops secret, then roll the server. The shared
# Postgres's superuser password (Secret mayfly-postgres) is generated
# in-cluster on the first run and never printed; it's kept on later runs, or
# Postgres would lose its password. Everything in that Postgres is disposable.
mayfly-deploy:
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly "$@"; }
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/mayfly
    sops --decrypt secrets/mayfly.enc.yaml | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    if ! k get secret mayfly-postgres >/dev/null 2>&1; then
        k create secret generic mayfly-postgres \
            --from-literal=MAYFLY_PG_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
    fi
    k rollout status statefulset/mayfly-postgres --timeout=180s
    k rollout restart deploy/mayfly
    k rollout status deploy/mayfly

# Roll the server onto the newest :latest image (after a push to the mayfly
# repo: engine, portal or template changes). The reaper pulls on every run.
mayfly-restart:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly rollout restart deploy/mayfly
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly rollout status deploy/mayfly

# Edit the sops-encrypted Mayfly secret (see k8s/mayfly/secret.example.yaml).
# On first use it creates the file from the example with a random bootstrap
# token and session key; the plaintext only ever passes through a pipe.
mayfly-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    f=secrets/mayfly.enc.yaml
    if [ ! -f "$f" ]; then
        python3 -c 'import secrets as s, sys; p = "<openssl rand -hex 32>"; sys.stdout.write(sys.stdin.read().replace(p, s.token_hex(32), 1).replace(p, s.token_hex(32), 1))' \
            < k8s/mayfly/secret.example.yaml \
            | sops --encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f.new"
        mv "$f.new" "$f"
        echo "Created $f. Fill in the Cloudflare token + zone ID and the GitHub App's client ID + secret (the app must be public)."
    fi
    sops "$f"

mayfly-secrets-rekey:
    sops updatekeys secrets/mayfly.enc.yaml

# One-time: point the portal's own host at the tunnel (instances get their
# records from Mayfly). Needs the cloudflared login cert on this machine.
mayfly-dns:
    cloudflared tunnel route dns avocado mayfly.rithviknishad.dev

# Instances, the server and the reaper's last runs.
mayfly-status:
    KUBECONFIG={{kubeconfig_path}} kubectl get namespaces -l mayfly.rithviknishad.dev/managed=true \
        -L mayfly.rithviknishad.dev/template
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly get pods,cronjob,jobs

mayfly-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly logs -f deploy/mayfly

# Make sure a golden database exists for today's images now, instead of
# waiting for the next 6-hourly mayfly-warm run (e.g. right after care
# publishes a new :latest).
mayfly-warm-now:
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly "$@"; }
    job=mayfly-warm-$(date +%s)
    k create job "$job" --from=cronjob/mayfly-warm
    k wait --for=condition=complete "job/$job" --timeout=2700s
    k logs "job/$job" | tail -n 1

# List the golden databases on the shared Postgres: name, template, created,
# last used, clone count.
mayfly-goldens:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly exec statefulset/mayfly-postgres -- \
        psql -U postgres -tAc "SELECT datname, shobj_description(oid, 'pg_database') FROM pg_database WHERE datname LIKE 'golden\_%' ORDER BY 1"

# The portal's /history is the full view; this reads the `mayfly` database
# over the Postgres pod's local socket, for when the portal is down.
# Mayfly's audit log, newest first: who asked for what, via where, result
mayfly-history rows="30":
    KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly exec statefulset/mayfly-postgres -- \
        psql -U postgres -d mayfly -c "SELECT id, to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS') AS at_utc, actor, coalesce(token_creator, '') AS minted_by, via, action, coalesce(instance, '') AS instance, CASE WHEN ok THEN 'ok' ELSE coalesce(message, 'failed') END AS result FROM events ORDER BY id DESC LIMIT {{rows}}"

# E.g. right after the first deploy of k8s/mayfly/backup.yaml;
# `just backups-status` lists the dumps on disk.
# Dump Mayfly's audit log now instead of waiting for 03:15
mayfly-backup-now:
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly "$@"; }
    job=mayfly-db-backup-$(date +%s)
    k create job "$job" --from=cronjob/mayfly-db-backup
    k wait --for=condition=complete "job/$job" --timeout=300s
    k logs "job/$job"

# Run the reaper now instead of waiting for the next 5-minute tick.
mayfly-reap-now:
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly "$@"; }
    job=mayfly-reap-$(date +%s)
    k create job "$job" --from=cronjob/mayfly-reaper
    k wait --for=condition=complete "job/$job" --timeout=180s
    k logs "job/$job" | tail -n 1

# Kill switch: delete EVERY Mayfly instance, its DNS record and its database
# now. Golden template databases are kept (nothing secret, rebuilt anyway).
[confirm("Delete every Mayfly instance (namespaces, databases, DNS records)?")]
mayfly-reap-all:
    #!/usr/bin/env sh
    set -eu
    k() { KUBECONFIG={{kubeconfig_path}} kubectl -n mayfly "$@"; }
    job=mayfly-reap-all-$(date +%s)
    k create job "$job" --from=cronjob/mayfly-reaper --dry-run=client -o json \
        | python3 -c 'import json, sys; j = json.load(sys.stdin); j["spec"]["template"]["spec"]["containers"][0].setdefault("env", []).append({"name": "MAYFLY_REAP_ALL", "value": "1"}); print(json.dumps(j))' \
        | k apply -f -
    k wait --for=condition=complete "job/$job" --timeout=180s
    k logs "job/$job" | tail -n 1

# End-to-end check through DNS, the tunnel and Traefik: create a `hello`
# instance (one whoami pod), fetch its public URL, destroy it. Uses the
# bootstrap token from sops without printing it.
mayfly-smoke:
    #!/usr/bin/env bash
    set -euo pipefail
    tok=$(sops --decrypt --extract '["stringData"]["MAYFLY_BOOTSTRAP_TOKEN"]' secrets/mayfly.enc.yaml)
    api() { curl -fsS -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' "$@"; }
    id=$(api -X POST {{mayfly_url}}/v1/instances -d '{"template":"hello","name":"smoke","owner":"just mayfly-smoke","ttl":"15m"}' \
        | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')
    trap 'api -X DELETE {{mayfly_url}}/v1/instances/'"$id"' >/dev/null || true' EXIT
    state=$(api -X POST "{{mayfly_url}}/v1/instances/$id/wait?timeout=120" \
        | python3 -c 'import json, sys; print(json.load(sys.stdin)["instance"]["state"])')
    echo "$id: $state"
    [ "$state" = ready ]
    # A brand-new name can take a few seconds to resolve.
    for _ in $(seq 1 12); do
        if curl -fsS "https://$id.rithviknishad.dev/" | grep -q "Name: $id"; then echo "https://$id.rithviknishad.dev answers"; exit 0; fi
        sleep 5
    done
    echo "https://$id.rithviknishad.dev did not answer" >&2
    exit 1

# Add the Mayfly MCP server to Claude Code on this machine (user scope) with
# the bootstrap token. Prefer a personal token from the portal's Tokens page
# once sign-in works; this is for the very first setup.
mayfly-mcp-add:
    #!/usr/bin/env bash
    set -euo pipefail
    tok=$(sops --decrypt --extract '["stringData"]["MAYFLY_BOOTSTRAP_TOKEN"]' secrets/mayfly.enc.yaml)
    claude mcp add --scope user --transport http mayfly {{mayfly_url}}/mcp --header "Authorization: Bearer $tok"

# --- pulse: the live summary behind the landing page (k8s/pulse) -------------
# A writer rewrites one JSON file every 15 s; nginx serves only that file at
# https://pulse.rithviknishad.dev/v1/pulse.json. See the "Pulse" docs page.

pulse_url := "https://pulse.rithviknishad.dev/v1/pulse.json"

# Apply the manifests (namespace, RBAC, Deployment, Ingress, NetworkPolicy).
# Editing writer.py or nginx.conf changes the ConfigMap's hash, so this alone
# rolls the pod.
pulse-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/pulse
    KUBECONFIG={{kubeconfig_path}} kubectl -n pulse rollout status deploy/pulse --timeout=180s

# One-time: point pulse.rithviknishad.dev at the tunnel (the catch-all rule
# forwards it to Traefik). Needs the cloudflared login cert on this machine.
pulse-dns:
    cloudflared tunnel route dns avocado pulse.rithviknishad.dev

# Pod state and the writer's recent errors (it logs only failures).
pulse-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n pulse get pods,svc,ingress
    KUBECONFIG={{kubeconfig_path}} kubectl -n pulse logs deploy/pulse -c writer --tail=20

# Fetch the public file and print its age and headline numbers.
pulse-get:
    #!/usr/bin/env python3
    import datetime as d, json, urllib.request
    # Cloudflare refuses Python's default user agent with a 403.
    req = urllib.request.Request("{{pulse_url}}", headers={"User-Agent": "systems-pulse-check/1"})
    p = json.load(urllib.request.urlopen(req, timeout=10))
    at = d.datetime.fromisoformat(p["at"].replace("Z", "+00:00"))
    age = (d.datetime.now(d.timezone.utc) - at).total_seconds()
    up = sorted(n for n, v in p["nodes"].items() if v.get("up"))
    probes, mayfly = p.get("probes") or {}, p.get("mayfly") or {}
    print("at", p["at"], "(%ds old)" % age, "· up:", ", ".join(up),
          "· pods", p["cluster"]["pods"], "· probes %s/%s" % (probes.get("up"), probes.get("total")),
          "· mayfly", mayfly.get("live"))

# --- site: systems.rithviknishad.dev (docs/) ----------------------------------
# The landing page, the Mayfly page and the docs: Astro + Starlight in docs/.
# CI (.github/workflows/site.yml) builds and deploys it to Cloudflare Pages on
# every push to main. See the "This site" docs page.

# Install the site's dependencies (pnpm, from the dev shell).
site-install:
    cd docs && pnpm install --frozen-lockfile

# Serve the site on http://localhost:4321 with live reload.
site-dev: site-install
    cd docs && pnpm dev

# Build into docs/dist: generated reference pages, brand check, link check.
site-build: site-install
    cd docs && pnpm build

# What CI runs before deploying; fails on a broken link or a hard-coded name.
site-check: site-build
    @echo "site OK: docs/dist"

# Refresh the committed pulse snapshot the site falls back to when the live
# endpoint can't be reached at build time.
site-snapshot:
    curl -fsS -A "site-snapshot/1" {{pulse_url}} | python3 -c 'import json, sys; d = json.load(sys.stdin); assert d["version"] == 1; json.dump(d, open("docs/src/data/pulse-fallback.json", "w"), indent=1); print("snapshot at", d["at"])'

# Re-render the social card (docs/public/og.png) from the /og/ page after a
# brand or design change. Needs a local build (site-build) and Chromium.
site-og: site-build
    #!/usr/bin/env bash
    set -euo pipefail
    cd docs
    pnpm preview --port 4329 >/dev/null 2>&1 & pid=$!
    trap 'kill $pid' EXIT
    sleep 4
    nix shell nixpkgs#chromium -c chromium --headless=new --no-sandbox --hide-scrollbars \
        --window-size=1200,630 --virtual-time-budget=3000 --screenshot="$PWD/public/og.png" http://localhost:4329/og/
    echo "wrote docs/public/og.png"

# --- careapps: public host for frontend-only CARE plugs (k8s/careapps) -------
# Module-federation remotes served at
# https://careapps.rithviknishad.dev/plugs/<name>/ for any CARE deployment to
# load cross-origin. See docs/src/content/docs/services/careapps.md.

careapps_origin := "https://careapps.rithviknishad.dev"

# Build every plug into one nginx image and import it into avocado's k3s.
# Branches are resolved to commit SHAs first and printed, so the build log
# and the image labels record exactly what is served (a SHA passes through).
# After a rebuild: `just careapps-restart`.
careapps-image dental_ref="care-3.1" io_balance_ref="care-3.1" pressure_sore_ref="care-3.1":
    #!/usr/bin/env sh
    set -eu
    sha() { s=$(git ls-remote "https://github.com/rithviknishad/$1" "$2" | head -n1 | cut -f1); echo "${s:-$2}"; }
    dental=$(sha care_dental_fe '{{dental_ref}}')
    io=$(sha care_io_balance_fe '{{io_balance_ref}}')
    sore=$(sha care_pressure_sore_fe '{{pressure_sore_ref}}')
    echo "care_dental_fe        {{dental_ref}} @ $dental"
    echo "care_io_balance_fe    {{io_balance_ref}} @ $io"
    echo "care_pressure_sore_fe {{pressure_sore_ref}} @ $sore"
    docker build -t careapps-plugs:local \
        --build-arg CARE_DENTAL_FE_REF="$dental" \
        --build-arg CARE_IO_BALANCE_FE_REF="$io" \
        --build-arg CARE_PRESSURE_SORE_FE_REF="$sore" \
        k8s/careapps/plugs
    docker save careapps-plugs:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

careapps-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/careapps

# Roll the pod onto a freshly imported :local image.
careapps-restart:
    KUBECONFIG={{kubeconfig_path}} kubectl -n careapps rollout restart deploy/careapps-plugs
    KUBECONFIG={{kubeconfig_path}} kubectl -n careapps rollout status deploy/careapps-plugs

careapps-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n careapps get pods,svc,ingress

# Register (idempotently) one careapps plug on a CARE instance (default:
# avocado's care.rithviknishad.dev):
#   just careapps-register care_dental_fe
#   just careapps-register care_dental_fe https://care-box.rithviknishad.dev myadmin 's3cr3t'
# slug and `name` are the federation name. localPath must be the FULL plug
# URL: care_fe fetches <localPath>/locale/<lng>.json and, without one, falls
# back to the remoteEntry's bare ORIGIN (careapps.../locale/), which 404s.
careapps-register plug origin=care_origin user="admin" pass="admin":
    just care_origin={{origin}} care-register-plug {{plug}} '{"url":"{{careapps_origin}}/plugs/{{plug}}/assets/remoteEntry.js","localPath":"{{careapps_origin}}/plugs/{{plug}}","name":"{{plug}}"}' '{{user}}' '{{pass}}'

# --- ONVIF Camera Testing Console (10bedicu/onvif-console) --------------------
# Vendor-neutral ONVIF PTZ testing console (k8s/onvif-console). Public host is
# Access-gated (no auth of its own; relays camera credentials). See
# docs/src/content/docs/services/onvif-console.md.

# Build + import the console image (Next UI + FastAPI sidecar, one image).
# Same no-registry pattern as care-images: docker build on the box, then pipe
# `docker save` into k3s's containerd over root ssh.
#
# The `packageManager` pin is load-bearing: upstream's package.json has no pin,
# so corepack pulls the latest pnpm (11.x), which makes an *ignored build
# script* (sharp) a FATAL error and breaks the Dockerfile's `pnpm install`.
# pnpm 9 only warns, and reads the repo's lockfileVersion 9.0 natively. The
# Dockerfile copies only package.json + the lockfile before install, so the pin
# has to live in package.json (a pnpm-workspace.yaml would not be copied).
onvif-console-images ref="main":
    rm -rf {{care_build}}/onvif-console
    mkdir -p {{care_build}}
    git clone --depth 1 --branch {{ref}} https://github.com/10bedicu/onvif-console {{care_build}}/onvif-console
    python3 -c "import json,pathlib; p=pathlib.Path('{{care_build}}/onvif-console/package.json'); d=json.loads(p.read_text()); d['packageManager']='pnpm@9.15.9'; p.write_text(json.dumps(d,indent=2)+chr(10))"
    docker build -t onvif-console:local {{care_build}}/onvif-console
    docker save onvif-console:local | ssh {{NIX_SSHOPTS}} {{target}} 'k3s ctr images import -'

# Deploy/upgrade the console (kustomize apply). The public host only goes live
# once the Cloudflare Access app + tunnel DNS route exist (see docs).
onvif-console-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/onvif-console

# Show the state of the onvif-console namespace.
onvif-console-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n onvif-console get pods,svc,ingress

# Tail the console logs.
onvif-console-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n onvif-console logs -f deploy/onvif-console

# --- ps5-watch: is the PS5 in its place? (k8s/ps5-watch) ---------------------
# An experiment on the physical TeleICU camera; its answer is the `home/ps5`
# entry on status.rithviknishad.dev. See docs/src/content/docs/services/ps5-watch.md.

# Apply the manifests, then the sops-encrypted Secret (the camera's stream ID).
# Editing the code or config.toml changes the ConfigMap's hash, so this alone
# rolls the pod. The first start downloads ~300 MB of packages and the model.
ps5-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/ps5-watch
    sops --decrypt secrets/ps5-watch.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch rollout status deploy/ps5-watch --timeout=600s

# Pod state, the state changes it logged, and the current answer.
ps5-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch get pods,pvc
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch logs deploy/ps5-watch -c ps5-watch --tail=20
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch exec deploy/ps5-watch -c ps5-watch -- python3 -c 'import urllib.request as r; print(r.urlopen("http://localhost:8080/ps5").read().decode())'

# One fresh reading, without waiting for the loop (exit 1 = absent, 2 = unknown).
ps5-check:
    -KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch exec deploy/ps5-watch -c ps5-watch -- python3 /app/ps5watch.py check

# Save the current frame as a reference. The PS5 must be in place! References
# add up (day, night, ...); `just ps5-calibrate --replace` drops the old ones.
ps5-calibrate *args:
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch exec deploy/ps5-watch -c ps5-watch -- python3 /app/ps5watch.py calibrate {{args}}

# Run the detector on edited copies of the reference (gone, dark, blocked, ...).
ps5-selftest:
    KUBECONFIG={{kubeconfig_path}} kubectl -n ps5-watch exec deploy/ps5-watch -c ps5-watch -- python3 /app/ps5watch.py selftest

# --- Attic (self-hostable Nix binary cache) ----------------------------------
# A single `atticd` (API + GC) backed by SQLite + a local NAR/chunk store on one
# PVC. Public image (ghcr.io/zhaofengli/attic), so no build-on-box step. Gated
# by JWT tokens minted with atticadm. NOT exposed publicly — reach it only over
# Tailscale/LAN at http://avocado (Host: attic.avocado.local). See docs/src/content/docs/services/attic.md.

# Deploy/upgrade Attic: kustomize manifests, then the sops-encrypted Secret
# piped straight into kubectl (plaintext never touches disk). A secret change
# needs a rollout restart of atticd to be seen.
attic-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/attic
    sops --decrypt secrets/attic.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Show the state of the attic namespace.
attic-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n attic get pods,svc,ingress,pvc

# Tail the atticd logs.
attic-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n attic logs -f deploy/atticd

# Mint an access token with atticadm inside the pod (it reads the same HS256
# secret from the env; -f points it at the mounted config). `sub` names the
# token holder; this grants full rights on all caches — narrow the globs for
# least privilege. e.g. `just attic-token laptop`. Copy the printed token into
# `attic login`.
attic-token sub validity="1y":
    KUBECONFIG={{kubeconfig_path}} kubectl -n attic exec deploy/atticd -- \
        atticadm make-token -f /attic/server.toml --sub {{sub}} --validity {{validity}} \
        --pull '*' --push '*' --create-cache '*' --configure-cache '*' \
        --configure-cache-retention '*' --destroy-cache '*' --delete '*'

# Edit the sops-encrypted Attic secret (the HS256 signing key). Redeploy after.
attic-secrets:
    sops secrets/attic.enc.yaml

attic-secrets-rekey:
    sops updatekeys secrets/attic.enc.yaml

# --- suchi (self-hosted document archive) ------------------------------------
# One `suchi serve` process: SQLite + content-addressed blobs + the credential
# key, all on one 50Gi PVC (local-path-retain, so it survives a namespace
# delete). Upstream -full image (OCRmyPDF) pinned by digest; no secret needed.
# Gated by suchi's own accounts rather than Cloudflare Access, because the
# Companion mobile app and API-token clients must reach it directly.
#   https://suchi.rithviknishad.dev   web app + API, public
#   http://suchi.suchi.svc:8000       in-cluster
# See docs/src/content/docs/services/suchi.md.

# Deploy/upgrade suchi (kustomize). Upgrades = bump the digest in
# k8s/suchi/suchi.yaml after the backup checklist in docs/src/content/docs/services/suchi.md.
suchi-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/suchi

# Show the state of the suchi namespace.
suchi-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi get pods,svc,ingress,pvc

# Tail the suchi server logs.
suchi-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi logs -f deploy/suchi

# Only logged while no admin exists; it's a one-time credential, so treat the
# output as a secret and use it immediately at /bootstrap.
# Print the first-boot setup token for creating the first admin.
suchi-setup-token:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi logs deploy/suchi | grep token_minted

# Reports schema, filesystem, OCR binaries/languages, job health and the
# active egress list — without printing secrets.
# Run `suchi doctor` inside the running pod.
suchi-doctor:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi exec deploy/suchi -- suchi doctor

# Run any suchi CLI subcommand inside the running pod (e.g. `just suchi-cli gc`).
suchi-cli *args:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi exec -it deploy/suchi -- suchi {{args}}

# Break-glass access when the Cloudflare edge is down: http://localhost:8000.
# Port-forward suchi to http://localhost:8000.
suchi-ui:
    KUBECONFIG={{kubeconfig_path}} kubectl -n suchi port-forward svc/suchi 8000:8000

# Needs the cloudflared login cert (cloudflared tunnel login) on this machine.
# One-time: point the public suchi hostname at the tunnel.
suchi-dns:
    cloudflared tunnel route dns avocado suchi.rithviknishad.dev

# --- Mailpit (Mailtrap-style SMTP sink + web inbox) ---------------------------
# Catches all mail sent to it; nothing is delivered for real. Dev/staging mail
# sink for CARE stacks (today: the CARE box on lumine). SMTP needs auth; the
# inbox has its own separate basic-auth credential. Both live in
# secrets/mailpit.enc.yaml.
#   mailpit.mailpit.svc.cluster.local:1025   SMTP, in-cluster
#   avocado:1025                             SMTP, tailnet (+ LAN)
#   https://mailpit.rithviknishad.dev        web inbox, public
#   http://avocado:8025                      web inbox, tailnet (+ LAN)
# See docs/src/content/docs/services/mailpit.md.

# Applies the kustomize manifests, then pipes the sops-encrypted auth Secret
# straight into kubectl (plaintext never touches disk), then restarts the pod
# because Mailpit only reads its password files at startup.
# Deploy/upgrade Mailpit (manifests + sops auth secret + restart).
mailpit-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/mailpit
    sops --decrypt secrets/mailpit.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -
    KUBECONFIG={{kubeconfig_path}} kubectl -n mailpit rollout restart deploy/mailpit

# Show the state of the mailpit namespace.
mailpit-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mailpit get pods,svc,ingress,pvc

# Tail the Mailpit logs.
mailpit-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mailpit logs -f deploy/mailpit

# Log in with the `ui-auth` credential from secrets/mailpit.enc.yaml.
# Port-forward the Mailpit inbox to http://localhost:8025.
mailpit-ui:
    KUBECONFIG={{kubeconfig_path}} kubectl -n mailpit port-forward svc/mailpit 8025:8025

# Redeploy after, and update any app holding the SMTP password (incl.
# EMAIL_PASSWORD via `just box-secrets` + `just box-secrets-render`).
# Edit the sops-encrypted Mailpit auth secret (SMTP + web UI password files).
mailpit-secrets:
    sops secrets/mailpit.enc.yaml

# Re-encrypt the Mailpit secret after changing recipients in .sops.yaml.
mailpit-secrets-rekey:
    sops updatekeys secrets/mailpit.enc.yaml

# Needs the cloudflared login cert (cloudflared tunnel login) on this machine.
# One-time: point the public Mailpit hostname at the tunnel.
mailpit-dns:
    cloudflared tunnel route dns avocado mailpit.rithviknishad.dev

# --- Moments: Immich v4 photo + video library (k8s/moments) ------------------
# Gated by Immich's own accounts, not Cloudflare Access (the mobile app needs
# the API).
#   https://moments.rithviknishad.dev        public (tunnel; <=100 MB/request)
#   http://avocado:2283                      tailnet + LAN (klipper LB):
#                                            bulk imports and big videos
#   http://immich-server.moments.svc:2283    in-cluster
# Backed up nightly by restic to g8way (k8s/restic).
# See docs/src/content/docs/services/moments.md.

# Applies the manifests (incl. immich-config.yaml as a hashed ConfigMap, so a
# settings change rolls the server), then pipes the sops-encrypted Secret
# straight into kubectl (plaintext never touches disk). On the very first
# deploy the pods wait for that Secret, then start on their own.
# Deploy/upgrade Moments (manifests + settings + sops secret)
moments-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/moments
    sops --decrypt secrets/moments.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Show the state of the moments namespace.
moments-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n moments get pods,svc,ingress,pvc,cronjob,jobs

# Tail a component's logs (immich-server, immich-machine-learning, postgres, valkey).
moments-logs component="immich-server":
    KUBECONFIG={{kubeconfig_path}} kubectl -n moments logs -f deploy/{{component}}

# Break-glass when both the edge and the LB are out: http://localhost:2283.
# Port-forward Moments to http://localhost:2283.
moments-ui:
    KUBECONFIG={{kubeconfig_path}} kubectl -n moments port-forward svc/immich-server 2283:2283

# Needs the cloudflared login cert (cloudflared tunnel login) on this machine.
# Run it only AFTER creating the admin account over http://avocado:2283:
# Immich's first sign-up becomes admin.
# One-time: point the public Moments hostname at the tunnel.
moments-dns:
    cloudflared tunnel route dns avocado moments.rithviknishad.dev

# Edit the sops-encrypted Moments secret (Postgres password, restic repo URL +
# repo password). The DB password only applies at Postgres's first start.
# Edit the sops-encrypted Moments secret
moments-secrets:
    sops secrets/moments.enc.yaml

# Re-encrypt the Moments secret after changing recipients in .sops.yaml.
moments-secrets-rekey:
    sops updatekeys secrets/moments.enc.yaml

# Run the nightly restic backup now, as a one-off Job from the CronJob.
moments-backup-now:
    KUBECONFIG={{kubeconfig_path}} kubectl -n moments create job --from=cronjob/moments-backup moments-backup-manual-$(date +%s)

# One-off pod with the backup Job's label (so rest-server's NetworkPolicy lets
# it in) and only the two RESTIC_* keys. Read-only uses: `snapshots`,
# `stats --mode raw-data`, `check`, `ls latest`. It can also run destructive
# subcommands (forget, prune), so think before typing those.
# Run a restic subcommand against the Moments backup repo on g8way
moments-restic +args:
    #!/usr/bin/env bash
    set -euo pipefail
    export KUBECONFIG={{kubeconfig_path}}
    img=docker.io/restic/restic:0.20.0@sha256:93999df80d4ac6cb148e82d2ef1fe6a81996f17ff535e772723538211b31555a
    name="moments-restic-$(date +%s)"
    # The pod spec as JSON, so each word of `args` stays its own argument. The
    # container keeps the pod's name, which is the one `run -i` attaches to.
    overrides=$(python3 -c 'import json, sys
    ref = lambda k: {"name": k, "valueFrom": {"secretKeyRef": {"name": "moments-secret", "key": k}}}
    print(json.dumps({"spec": {"containers": [{"name": sys.argv[1], "image": sys.argv[2], "args": sys.argv[3:],
        "env": [ref("RESTIC_REPOSITORY"), ref("RESTIC_PASSWORD"), {"name": "RESTIC_CACHE_DIR", "value": "/tmp/restic"}]}]}}))' "$name" "$img" {{args}})
    kubectl -n moments run "$name" --rm -i --restart=Never --quiet \
        --image="$img" --labels=app.kubernetes.io/name=moments-backup --overrides="$overrides"

# --- Metabase: BI over the CARE database (k8s/metabase) ---------------------
# k8s/care-analytics (in the care namespace) keeps the database side in sync:
# the read-only, read-everything role metabase_ro. k8s/metabase is the BI
# tool itself, behind its own login. See
# docs/src/content/docs/services/metabase.md.

# Deploy/upgrade the care-side role sync (CronJob + SQL ConfigMap), then its
# sops secret (metabase_ro's password). Doesn't touch the CARE stack itself.
care-analytics-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/care-analytics
    sops --decrypt secrets/care-analytics.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Run the metabase_ro sync now instead of waiting for the hourly run (e.g.
# after rotating its password), and show its log.
care-analytics-sync:
    #!/usr/bin/env sh
    set -eu
    export KUBECONFIG={{kubeconfig_path}}
    job=care-analytics-sync-manual-$(date +%s)
    kubectl -n care create job --from=cronjob/care-analytics-sync "$job"
    kubectl -n care wait --for=condition=complete "job/$job" --timeout=180s \
        || { kubectl -n care logs "job/$job"; exit 1; }
    kubectl -n care logs "job/$job"

# Edit the sops-encrypted metabase_ro password (see
# k8s/care-analytics/secret.example.yaml: it also lives in Metabase's secret).
care-analytics-secrets:
    sops secrets/care-analytics.enc.yaml

# Deploy/upgrade Metabase: manifests, then its sops secret. A secret change
# needs `kubectl -n metabase rollout restart deploy/metabase`.
metabase-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/metabase
    sops --decrypt secrets/metabase.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# One-shot API bootstrap (k8s/metabase/setup): admin user, the "CARE
# (avocado)" data source, the care_analytics_sql import and the "CARE
# overview" dashboard. Only creates what's missing; never overwrites UI edits.
# Run it BEFORE metabase-dns on a fresh install (the first-run setup must not
# be reachable from the internet).
metabase-setup:
    #!/usr/bin/env sh
    set -eu
    export KUBECONFIG={{kubeconfig_path}}
    kubectl apply -k k8s/metabase >/dev/null
    kubectl -n metabase delete job metabase-setup --ignore-not-found
    kubectl apply -f k8s/metabase/setup/job.yaml
    kubectl -n metabase wait --for=condition=ready pod -l job-name=metabase-setup --timeout=120s || true
    kubectl -n metabase logs -f job/metabase-setup

# Show the state of the metabase namespace.
metabase-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n metabase get pods,svc,ingress,pvc,jobs

# Tail a component's logs (metabase, postgres).
metabase-logs component="metabase":
    KUBECONFIG={{kubeconfig_path}} kubectl -n metabase logs -f deploy/{{component}}

# Port-forward Metabase to http://localhost:3000 (break-glass, or before DNS).
metabase-ui:
    KUBECONFIG={{kubeconfig_path}} kubectl -n metabase port-forward svc/metabase 3000:3000

# Edit the sops-encrypted Metabase secret (app-db password, encryption key,
# first admin's login, metabase_ro's password).
metabase-secrets:
    sops secrets/metabase.enc.yaml

# Needs the cloudflared login cert on this machine. Only AFTER metabase-setup.
# One-time: point the public Metabase hostname at the tunnel.
metabase-dns:
    cloudflared tunnel route dns avocado metabase.rithviknishad.dev

# --- Garage: mileage and fuel spending from photos (k8s/garage) ----------------
# The app lives in github:rithviknishad/garage, which publishes the image. See
# docs/src/content/docs/services/garage.md.

# Deploy/upgrade Garage: manifests, then its sops secret.
garage-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/garage
    sops --decrypt secrets/garage.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# After a push to the garage repo's main, or a changed secret.
# Restart Garage on the newest image
garage-restart:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage rollout restart deploy/garage
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage rollout status deploy/garage

# The first run creates the file: it asks for the Claude API key, makes the
# random values itself, and prints the one line rest-server needs (`just
# restic-secrets`, then `just restic-deploy`). It only encrypts, so it needs no
# private key; later runs open the file in sops, which does.
# Create or edit the sops-encrypted Garage secret
garage-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    f=secrets/garage.enc.yaml
    if [ -f "$f" ]; then exec sops "$f"; fi
    read -rsp "Claude API key (Enter to add it later): " ANTHROPIC_API_KEY; echo
    export ANTHROPIC_API_KEY
    export REST_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
    python3 -c '
    import json, os, secrets, sys
    text = sys.stdin.read()
    text = text.replace("GARAGE_SECRET_KEY: REPLACE_ME", "GARAGE_SECRET_KEY: " + secrets.token_hex(32))
    text = text.replace("RESTIC_PASSWORD: REPLACE_ME", "RESTIC_PASSWORD: " + secrets.token_hex(32))
    text = text.replace("garage:REPLACE_ME@", "garage:" + os.environ["REST_PASSWORD"] + "@")
    text = text.replace("ANTHROPIC_API_KEY: \"\"", "ANTHROPIC_API_KEY: " + json.dumps(os.environ["ANTHROPIC_API_KEY"].strip()))
    assert "REPLACE_ME" not in text
    sys.stdout.write(text)' < k8s/garage/secret.example.yaml \
        | sops --encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f.new"
    mv "$f.new" "$f"
    echo "Created $f. Add this line to the htpasswd in \`just restic-secrets\`:"
    echo "    garage:$(printf '%s' "$REST_PASSWORD" | mkpasswd -m bcrypt -s)"

# Re-encrypt the Garage secret after changing recipients in .sops.yaml.
garage-secrets-rekey:
    sops updatekeys secrets/garage.enc.yaml

# Needs the cloudflared login cert on this machine. The tunnel's catch-all
# rule already routes the name, so no `just deploy`.
# One-time: point the public Garage hostname at the tunnel.
garage-dns:
    cloudflared tunnel route dns avocado garage.rithviknishad.dev

# Prints a link that adds a passkey; it works once, for a day.
# One-time: create the first (admin) account
garage-owner handle name:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage exec deploy/garage -- python manage.py create_owner "{{handle}}" --name "{{name}}"

# A new one-time link for somebody who lost every passkey.
garage-sign-in-link handle:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage exec deploy/garage -- python manage.py sign_in_link "{{handle}}"

# Reads nothing again, so it's free. "Saved wrong" should stay at zero.
# How well photos were read so far, against later corrections
garage-evaluate:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage exec deploy/garage -- python manage.py evaluate

# Show the state of the garage namespace.
garage-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage get pods,svc,ingress,pvc,cronjob,jobs

garage-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage logs -f deploy/garage

# Run the nightly restic backup now, as a one-off Job from the CronJob.
garage-backup-now:
    KUBECONFIG={{kubeconfig_path}} kubectl -n garage create job --from=cronjob/garage-backup garage-backup-manual-$(date +%s)

# --- Blip: the day's tasks on a map (k8s/blip) --------------------------------
# The app lives in github:rithviknishad/blip, which publishes the images and
# the manifests in k8s/blip/base. See docs/src/content/docs/services/blip.md.

# Deploy/upgrade Blip: manifests, then its two sops secrets.
blip-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/blip
    sops --decrypt secrets/blip.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Replaces k8s/blip/base with the release's own copy, which also names its
# images. Read the diff and Blip's release notes, take a backup (`just
# blip-backup-now`: an older version may not understand a migrated database),
# then `kubectl apply -k k8s/blip`.
# Take the manifests of another Blip release, e.g. `just blip-upgrade 0.4.0`
blip-upgrade version:
    #!/usr/bin/env bash
    set -euo pipefail
    src=$(mktemp -d); trap 'rm -rf "$src"' EXIT
    # Only deploy/k8s/base: the whole repo is ~96 MB of mostly pictures.
    git clone --quiet --depth 1 --filter=blob:none --sparse --branch "v{{version}}" \
        https://github.com/rithviknishad/blip.git "$src/blip"
    git -C "$src/blip" sparse-checkout set deploy/k8s/base
    test -f "$src/blip/deploy/k8s/base/kustomization.yaml"
    rm -rf k8s/blip/base
    cp -r "$src/blip/deploy/k8s/base" k8s/blip/base
    kubectl kustomize k8s/blip >/dev/null
    git --no-pager diff --stat -- k8s/blip/base

# After a changed secret, which the pods read only when they start.
# Restart the parts of Blip that read secrets
blip-restart:
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip rollout restart deploy/blip-api deploy/blip-maps deploy/blip-alerts
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip rollout status deploy/blip-api

# The first run creates the file: it makes the random values itself and prints
# the one line rest-server needs (`just restic-secrets`, then `just
# restic-deploy`). It also applies the two Secrets, since it only encrypts, and
# the machine it runs on may hold no key to read them back. Later runs open the
# file in sops, which needs one.
# Create or edit the sops-encrypted Blip secrets
blip-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    f=secrets/blip.enc.yaml
    if [ -f "$f" ]; then exec sops "$f"; fi
    export REST_PASSWORD="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
    # Kept in a variable and passed on by a builtin: never on disk, never in `ps`.
    manifest="$(python3 -c '
    import os, secrets, sys
    text = sys.stdin.read()
    text = text.replace("blip:REPLACE_ME@", "blip:" + os.environ["REST_PASSWORD"] + "@")
    for key in ("POSTGRES_PASSWORD", "DJANGO_SECRET_KEY", "RESTIC_PASSWORD"):
        text = text.replace(key + ": REPLACE_ME", key + ": " + secrets.token_hex(32))
    assert "REPLACE_ME" not in text
    sys.stdout.write(text)' < k8s/blip/secret.example.yaml)"
    printf '%s\n' "$manifest" \
        | sops --encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f.new"
    mv "$f.new" "$f"
    export KUBECONFIG={{kubeconfig_path}}
    kubectl apply -f k8s/blip/base/namespace.yaml
    printf '%s\n' "$manifest" | kubectl apply -f -
    echo "Created $f. Add this line to the htpasswd in \`just restic-secrets\`:"
    echo "    blip:$(printf '%s' "$REST_PASSWORD" | mkpasswd -m bcrypt -s)"

# Re-encrypt the Blip secrets after changing recipients in .sops.yaml.
blip-secrets-rekey:
    sops updatekeys secrets/blip.enc.yaml

# Needs the cloudflared login cert on this machine. The tunnel's catch-all
# rule already routes the name, so no `just deploy`.
# One-time: point the public Blip hostname at the tunnel.
blip-dns:
    cloudflared tunnel route dns avocado blip.rithviknishad.dev

# Asks for the password. Blip has no sign-up page: this is the only way in.
# One-time: create the account that owns the map
blip-owner name:
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip exec -it deploy/blip-api -c api -- python manage.py create_owner "{{name}}"

# Also ends every session, on every device.
# Change the password of the account
blip-password name:
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip exec -it deploy/blip-api -c api -- python manage.py changepassword "{{name}}"

# Show the state of the blip namespace.
blip-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip get pods,svc,ingress,pvc,cronjob,jobs -o wide

# One part's logs: api, web, maps, alerts or mcp.
blip-logs part="api":
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip logs -f deploy/blip-{{part}}

# Run the nightly restic backup now, as a one-off Job from the CronJob.
blip-backup-now:
    KUBECONFIG={{kubeconfig_path}} kubectl -n blip create job --from=cronjob/blip-backup blip-backup-manual-$(date +%s)

# --- Quits: splitting expenses with friends (k8s/quits) -----------------------
# The app lives in github:rithviknishad/quits, which publishes the image. See
# docs/src/content/docs/services/quits.md.

# Deploy/upgrade Quits: manifests, then its sops secret.
quits-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/quits
    just _sops-decrypt secrets/quits.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Prints a sops file, or one value of it (`--extract`), to stdout: only ever
# pipe it. Without a personal age key (avocado has none) it reads with the
# host's own key through sudo, which resets PATH, hence sops by full path.
[private]
[positional-arguments]
_sops-decrypt *args:
    #!/usr/bin/env bash
    set -euo pipefail
    if plain="$(sops --decrypt "$@" 2>/dev/null)"; then
        printf '%s\n' "$plain"
        exit
    fi
    echo "No age key of yours opens this; using this host's, through sudo." >&2
    exec sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt "$(command -v sops)" --decrypt "$@"

# After a push to the quits repo's main, or a changed secret.
# Restart Quits on the newest image
quits-restart:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits rollout restart deploy/quits
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits rollout status deploy/quits

# Asks for nothing: it copies the Claude API key out of Garage's secret, makes
# the random values itself, and prints the one line rest-server needs (`just
# restic-secrets`, then `just restic-deploy`). The key only passes through
# pipes, a shell variable and one process's environment: never on screen, on
# disk or in `ps`.
# One-time: create the sops-encrypted Quits secret, with Garage's Claude API key
quits-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    f=secrets/quits.enc.yaml
    if [ -e "$f" ]; then
        echo "$f already exists, so nothing was changed. To edit it, run \`sops $f\`, or on avocado:" >&2
        echo "    sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt $(command -v sops) $f" >&2
        exit 1
    fi
    trap 'rm -f "$f.new"' EXIT
    claude_key="$(just _sops-decrypt --extract '["stringData"]["ANTHROPIC_API_KEY"]' secrets/garage.enc.yaml)"
    if [ -z "$claude_key" ]; then
        echo "secrets/garage.enc.yaml has no Claude API key to copy." >&2
        exit 1
    fi
    rest_password="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
    ANTHROPIC_API_KEY="$claude_key" REST_PASSWORD="$rest_password" python3 -c '
    import json, os, secrets, sys
    text = sys.stdin.read()
    text = text.replace("QUITS_SECRET_KEY: REPLACE_ME", "QUITS_SECRET_KEY: " + secrets.token_hex(32))
    text = text.replace("RESTIC_PASSWORD: REPLACE_ME", "RESTIC_PASSWORD: " + secrets.token_hex(32))
    text = text.replace("quits:REPLACE_ME@", "quits:" + os.environ["REST_PASSWORD"] + "@")
    text = text.replace("ANTHROPIC_API_KEY: \"\"", "ANTHROPIC_API_KEY: " + json.dumps(os.environ["ANTHROPIC_API_KEY"].strip()))
    assert "REPLACE_ME" not in text and "ANTHROPIC_API_KEY: \"\"" not in text
    sys.stdout.write(text)' < k8s/quits/secret.example.yaml \
        | sops --encrypt --filename-override "$f" --input-type yaml --output-type yaml /dev/stdin > "$f.new"
    mv "$f.new" "$f"
    echo "Created $f. Add this line to the htpasswd in \`just restic-secrets\`:"
    echo "    quits:$(printf '%s' "$rest_password" | mkpasswd -m bcrypt -s)"

# Re-encrypt the Quits secret after changing recipients in .sops.yaml.
quits-secrets-rekey:
    sops updatekeys secrets/quits.enc.yaml

# Needs the cloudflared login cert on this machine. The tunnel's catch-all
# rule already routes the name, so no `just deploy`.
# One-time: point the public Quits hostname at the tunnel.
quits-dns:
    cloudflared tunnel route dns avocado quits.rithviknishad.dev

# Prints a sign-in link that works once.
# One-time: create the first (admin) account
quits-owner handle name:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits exec deploy/quits -- python manage.py create_owner "{{handle}}" --name "{{name}}"

# A new one-time link for somebody who can't get in any more.
quits-sign-in-link handle:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits exec deploy/quits -- python manage.py sign_in_link "{{handle}}"

# It only reads from Settle Up: k8s/quits/settleup-dump.py runs inside the
# Settle Up MCP pod, which holds the login, and prints one JSON document.
# That goes straight into Quits through a pipe; nothing is stored on the way.
# Copy the groups and expenses from Settle Up into Quits, for that account
quits-import handle:
    #!/usr/bin/env bash
    set -euo pipefail
    export KUBECONFIG={{kubeconfig_path}}
    kubectl -n settle-up-mcp exec -i deploy/settle-up-mcp -- python - < k8s/quits/settleup-dump.py \
        | kubectl -n quits exec -i deploy/quits -- python manage.py import_settleup --owner "{{handle}}"

# Show the state of the quits namespace.
quits-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits get pods,svc,ingress,pvc,cronjob,jobs

quits-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits logs -f deploy/quits

# Run the nightly restic backup now, as a one-off Job from the CronJob.
quits-backup-now:
    KUBECONFIG={{kubeconfig_path}} kubectl -n quits create job --from=cronjob/quits-backup quits-backup-manual-$(date +%s)

# --- restic rest-server: off-box backup target on g8way (k8s/restic) ---------
# The first backup target on a DIFFERENT disk than avocado's stripe. One
# htpasswd user per client (--private-repos), 150 GiB cap (--max-size).
# Clients reach it in-cluster only; a NetworkPolicy admits just their backup
# Job pods.
#   http://rest-server.restic.svc.cluster.local:8000/<user>/
# See docs/src/content/docs/platform/storage.md ("Off-box backups").

# Applies the manifests, then pipes the sops-encrypted htpasswd Secret
# straight into kubectl (plaintext never touches disk). rest-server re-reads
# the htpasswd file on change, so no restart.
# Deploy/upgrade the restic rest-server on g8way (manifests + htpasswd)
restic-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/restic
    just _sops-decrypt secrets/restic.enc.yaml \
        | KUBECONFIG={{kubeconfig_path}} kubectl apply -f -

# Show the rest-server pod (and which node it's on) and its volume.
restic-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n restic get pods,svc,pvc -o wide

# Tail the rest-server logs.
restic-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n restic logs -f deploy/rest-server

# Add a client: `mkpasswd -m bcrypt -s` for the hash, one `<user>:<hash>`
# line per client (k8s/restic/secret.example.yaml). Redeploy after.
# On avocado, which has no personal age key, it opens with the host's own.
# Edit the sops-encrypted rest-server htpasswd
restic-secrets:
    #!/usr/bin/env bash
    set -euo pipefail
    f=secrets/restic.enc.yaml
    if sops --decrypt "$f" >/dev/null 2>&1; then exec sops "$f"; fi
    exec sudo env SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt EDITOR="${EDITOR:-nano}" "$(command -v sops)" "$f"

# Re-encrypt the rest-server htpasswd after changing recipients in .sops.yaml.
restic-secrets-rekey:
    sops updatekeys secrets/restic.enc.yaml

# --- App gallery (Homepage launcher) ------------------------------------------
# The old launcher, superseded by https://systems.rithviknishad.dev/apps/:
#   https://apps.rithviknishad.dev   redirects there (k8s/homepage/redirect.yaml)
#   http://apps.avocado.local        still Homepage, LAN/tailnet via Traefik
# Tiles come from `gethomepage.dev/*` annotations on each app's own Ingress, so
# they go live with that app's deploy (e.g. `just mailpit-deploy`), not this one.
# See docs/src/content/docs/services/apps.md.

# Homepage reads its config at startup: bump `checksum/config` in
# k8s/homepage/homepage.yaml after editing the ConfigMap, or the pod won't roll.
# Deploy/upgrade the gallery (namespace, RBAC, config, Deployment, Ingress).
apps-deploy:
    KUBECONFIG={{kubeconfig_path}} kubectl apply -k k8s/homepage

# Show the state of the homepage namespace.
apps-status:
    KUBECONFIG={{kubeconfig_path}} kubectl -n homepage get pods,svc,ingress

# Tail the Homepage logs (discovery/RBAC errors and widget failures land here).
apps-logs:
    KUBECONFIG={{kubeconfig_path}} kubectl -n homepage logs -f deploy/homepage

# Needs the cloudflared login cert (cloudflared tunnel login) on this machine.
# One-time: point the public gallery hostname at the tunnel.
apps-dns:
    cloudflared tunnel route dns avocado apps.rithviknishad.dev

# --- lumine: CARE in a box (https://care-box.rithviknishad.dev) --------------
# Raspberry Pi 5 on Raspberry Pi OS (no Nix, no k8s): CARE as plain systemd
# units, configured from lumine/. This machine (avocado or the Mac) is its
# control plane: the recipes run HERE and drive lumine over SSH + sudo. The
# box has no repo checkout and no sops: `box-sync` ships lumine/ to a
# root-owned copy on the box, and secrets are decrypted here and streamed in
# over SSH. See docs/src/content/docs/services/care-box.md.

box_ssh    := "rithviknishad@lumine"
box_ops    := "/usr/local/lib/care-box"
box_origin := "https://care-box.rithviknishad.dev"
# The Tailscale Service svc:care-box (tailnet only; see docs/src/content/docs/services/care-box.md).
box_ts_origin := "https://care-box.orthrus-bass.ts.net"

# Root-owned and read-only to everyone else: root runs these, so the care
# user (which owns /opt/care) must not be able to rewrite them. PLAN.md stays
# behind; avocado's plug list and this checkout's revision ride along for
# deploy-backend.sh. Every recipe that runs a script on the box syncs first.
# Ship lumine/ (scripts + config) to the box's /usr/local/lib/care-box.
box-sync:
    #!/usr/bin/env bash
    set -euo pipefail
    stage=$(mktemp -d)
    trap 'rm -rf "$stage"' EXIT
    chmod 755 "$stage"
    # care_fe/ is box-fe's build input on the control plane, not used on the box.
    rsync -a --exclude PLAN.md --exclude /care_fe/ lumine/ "$stage/"
    cp k8s/care/additional-plugs.json "$stage/care/"
    rev=$(git rev-parse --short HEAD)
    [ -z "$(git status --porcelain -- lumine k8s/care/additional-plugs.json)" ] || rev=$rev-dirty
    echo "$rev" >"$stage/SYSTEMS_NIX_REVISION"
    rsync -rlpt --delete --rsync-path='sudo rsync' --chown=root:root --chmod=go-w \
        "$stage/" "{{box_ssh}}:{{box_ops}}/"

# Packages, cloudflared apt repo, pinned VersityGW, the care user/dirs,
# Postgres tuning + role, units, nginx site, tunnel config. Idempotent: run it
# after editing anything under lumine/.
# Converge lumine's base system (lumine/provision.sh).
box-provision: box-sync
    ssh {{box_ssh}} sudo {{box_ops}}/provision.sh

# Kept out of box-provision so upgrades are always deliberate. Kernel and
# firmware updates take effect on the next reboot (ask before rebooting).
# apt full-upgrade lumine.
box-upgrade:
    ssh -t {{box_ssh}} 'sudo apt-get update -q && sudo DEBIAN_FRONTEND=noninteractive apt-get -y -q full-upgrade'

# Partitions + formats `disk` (refuses a non-empty one without --force), then
# rsyncs the running SD-card system onto it: one live pass, one with
# postgres/redis/VersityGW/CARE stopped (~1 min down). New partition ids, so
# the SD stays a working fallback. --poweroff powers off after the copy instead
# of restarting the services (pull the SD, power on). Boot order already tries
# NVMe then USB when no SD card is present.
#   just box-clone-ssd /dev/sda
# Clone lumine's SD card onto an SSD (lumine/clone-to-ssd.sh).
box-clone-ssd disk *flags: box-sync
    ssh {{box_ssh}} sudo {{box_ops}}/clone-to-ssd.sh {{disk}} {{flags}}

# Decrypted HERE with this machine's age key; the plaintext goes to the box
# only over SSH stdin (never argv, never a temp file) and lands in root-only
# files there, one per consumer: /etc/care/care.env (care-*),
# /etc/care/versitygw.env, the tunnel creds. Values are never printed; the
# env files are checked through systemd's own parser. Restarts whatever
# consumes a changed file.
# Render lumine's secrets onto the box (lumine/render-secrets.sh).
box-secrets-render: box-sync
    #!/usr/bin/env bash
    set -euo pipefail
    app=$(sops -d secrets/care-box.enc.env)
    tunnel=$(sops -d --input-type binary --output-type binary secrets/lumine-cloudflared.json | base64 | tr -d '\n')
    printf '%s\n_TUNNEL_JSON_B64=%s\n' "$app" "$tunnel" | ssh {{box_ssh}} sudo {{box_ops}}/render-secrets.sh

# Then: just box-secrets-render.
# Edit lumine's app secrets (secrets/care-box.enc.env).
box-secrets:
    sops secrets/care-box.enc.env

# Defaults to the tracked branch (lumine/care/deploy-backend.sh); a no-op when
# the running release already is its head with the same plugs + settings.
# Restarts care.target, which blocks until beat's migrations are done, then
# waits for gunicorn to answer:
#   just box-deploy                                   # tracked branch head
#   just box-deploy develop ohcnetwork/care           # another ref/repo
# Build + roll out the CARE backend on lumine (lumine/care/deploy-backend.sh).
[positional-arguments]
box-deploy *args: box-sync && _box-wait-api
    #!/usr/bin/env bash
    set -euo pipefail
    q=; [ $# -eq 0 ] || q=$(printf '%q ' "$@")
    ssh {{box_ssh}} sudo {{box_ops}}/care/deploy-backend.sh "$q"

# The backend only (beat + API + worker); postgres, redis, VersityGW, nginx
# and the tunnel keep running. Not persistent: care.target is enabled, so a
# reboot starts it again. The services are named explicitly so systemctl
# waits for them to be down (a stop of the target alone returns first).
# Stop / start / restart CARE on lumine (care.target).
box-stop:
    ssh {{box_ssh}} sudo systemctl stop care.target care-api.service care-worker.service care-beat.service

# Beat re-runs migrations before the API + worker start; both recipes wait
# for that and then for gunicorn to answer.
box-start: && _box-wait-api
    ssh {{box_ssh}} sudo systemctl start care.target

box-restart: && _box-wait-api
    ssh {{box_ssh}} sudo systemctl restart care.target

# gunicorn --preload imports Django before it listens: ~10 s on the Pi after
# its unit is already "active".
[private]
_box-wait-api:
    #!/usr/bin/env bash
    ssh {{box_ssh}} bash -s <<'EOF'
    for _ in $(seq 60); do
      if curl -fs -m 2 -o /dev/null -H 'Host: care-box.rithviknishad.dev' http://127.0.0.1:9000/api/v1/plug_config/; then
        echo "care-api ready"
        exit 0
      fi
      sleep 2
    done
    echo "care-api not answering after 120 s: just box-logs care-api" >&2
    exit 1
    EOF

# Takes the public URL down (Cloudflare then serves its own 530 error page)
# while the backend keeps running for maintenance over SSH. Not persistent
# across reboots either.
# Cut / restore care-box's public access (the lumine tunnel).
box-offline:
    ssh {{box_ssh}} sudo systemctl stop cloudflared-lumine.service

box-online:
    ssh {{box_ssh}} sudo systemctl start cloudflared-lumine.service

# Fixtures load only once (demo users + Ohcn@123 passwords, public!); the
# password step runs every time. The password is decrypted HERE and reaches
# the box on SSH stdin only. See lumine/care/seed-demo.sh.
# Load CARE's demo fixtures, then set admin's password from BOX_ADMIN_PASSWORD.
box-seed-demo: box-sync
    #!/usr/bin/env bash
    set -euo pipefail
    pw=$(sops -d secrets/care-box.enc.env | sed -n 's/^BOX_ADMIN_PASSWORD=//p')
    printf '%s\n' "$pw" | ssh {{box_ssh}} sudo {{box_ops}}/care/seed-demo.sh

# Via the ORM on the box (no admin credentials); clears the cached plug list.
# Register the ABDM MFE (plug_config `abdm`) for the care-box origin.
box-register-abdm: box-sync
    ssh {{box_ssh}} sudo {{box_ops}}/care/manage.sh shell -v 0 < lumine/care/register_abdm.py

# Mirrors avocado's versitygw-buckets Job (minus TeleICU's bucket).
# Create CARE's buckets + the care-facility policy on VersityGW. Idempotent.
box-buckets: box-sync
    ssh {{box_ssh}} sudo {{box_ops}}/care/buckets.sh

# Show lumine's units, running revisions, memory, disk and Pi health.
box-status:
    #!/usr/bin/env bash
    ssh {{box_ssh}} bash -s <<'EOF'
    systemctl list-units --no-pager --all 'care*' postgresql@17-main.service redis-server.service nginx.service versitygw.service cloudflared-lumine.service
    for d in backend fe abdm-fe; do
      echo "--- $d: $(readlink /opt/care/$d/current)"
      grep -E '^(repo|ref|sha|systems.nix)=' /opt/care/$d/current/REVISION 2>/dev/null || echo "not deployed"
    done
    echo "--- ops scripts: systems.nix $(cat /usr/local/lib/care-box/SYSTEMS_NIX_REVISION 2>/dev/null || echo 'not synced')"
    echo "--- tailscale serve (svc:care-box)"
    tailscale serve status
    echo "--- system"
    uptime
    free -h
    df -h / /boot/firmware
    echo "$(vcgencmd measure_temp) $(vcgencmd get_throttled) (0x0 = never throttled/under-volted since boot)"
    EOF

# Every unit active and nothing failed, the local endpoints (postgres, redis,
# VersityGW, gunicorn, both nginx origins) on the box, then the public URL
# end to end through Cloudflare and the tailnet Service through tailscaled.
# Exits non-zero if anything is down, so it's scriptable.
# Health-check care-box: units + local endpoints on lumine, then both URLs.
box-health:
    #!/usr/bin/env bash
    set -uo pipefail
    rc=0
    echo "--- on lumine"
    ssh {{box_ssh}} bash -s <<'EOF' || rc=1
    rc=0
    check() { if "${@:2}" >/dev/null 2>&1; then echo "  ok    $1"; else echo "  FAIL  $1"; rc=1; fi; }
    for u in postgresql@17-main redis-server nginx versitygw cloudflared-lumine care-beat care-api care-worker; do
      check "unit $u" systemctl is-active --quiet "$u"
    done
    check "no failed units" test -z "$(systemctl --failed --no-legend --plain)"
    check "postgres accepts connections" pg_isready -q
    check "redis PING" redis-cli ping
    host='Host: care-box.rithviknishad.dev'
    check "versitygw /health" curl -fsS -m 5 http://127.0.0.1:7070/health
    check "gunicorn /api/v1/plug_config/" curl -fsS -m 10 -H "$host" http://127.0.0.1:9000/api/v1/plug_config/
    check "nginx / (SPA)" curl -fsS -m 5 -H "$host" http://127.0.0.1/
    ts='Host: care-box.orthrus-bass.ts.net'
    check "nginx tailnet / (SPA)" curl -fsS -m 5 -H "$ts" http://127.0.0.1:8080/
    # The plug list carries the public origin; this server must rewrite it.
    check "nginx tailnet API rewrites the origin" sh -c "curl -fsS -m 10 -H '$ts' http://127.0.0.1:8080/api/v1/plug_config/ | grep -q 'care-box.orthrus-bass.ts.net/mfe-plugs/'"
    exit $rc
    EOF
    for o in {{box_origin}} {{box_ts_origin}}; do
        echo "--- $o"
        for path in / /api/v1/plug_config/ /api/abdm/health /mfe-plugs/abdm/assets/remoteEntry.js; do
            if curl -fsS -m 15 -o /dev/null "$o$path"; then echo "  ok    $path"; else echo "  FAIL  $path"; rc=1; fi
        done
    done
    exit $rc

# Follow the journal of every care-* unit, or one: just box-logs care-beat.
box-logs unit="care-*":
    ssh -t {{box_ssh}} "sudo journalctl -f -u '{{unit}}'"

# Interactive commands get a pty: just box-manage createsuperuser. Arguments
# are shell-quoted for the remote side, so they arrive exactly as given.
# Run manage.py on lumine as care with the units' environment (lumine/care/manage.sh).
[positional-arguments]
box-manage *args: box-sync
    #!/usr/bin/env bash
    set -euo pipefail
    t=-T; if [ -t 0 ] && [ -t 1 ]; then t=-t; fi
    q=; [ $# -eq 0 ] || q=$(printf '%q ' "$@")
    ssh "$t" {{box_ssh}} sudo {{box_ops}}/care/manage.sh "$q"

# SSH into lumine.
box-ssh:
    ssh {{box_ssh}}

# --- care-box backups: pulled to avocado nightly (modules/care-box.nix) -------
# /var/lib/care-box-backups/<UTC stamp>/{care.dump,s3/,MANIFEST}, 7 days kept.

# Same service the nightly timer runs; waits for it and prints this run's log.
# Pull a care-box backup to avocado now.
box-backup:
    ssh {{NIX_SSHOPTS}} {{target}} 'systemctl start care-box-backup.service; rc=$?; journalctl --no-pager -o cat _SYSTEMD_INVOCATION_ID=$(systemctl show -p InvocationID --value care-box-backup.service); exit $rc'

# List care-box's backups on avocado, their sizes and the next scheduled run.
box-backups:
    ssh {{NIX_SSHOPTS}} {{target}} 'cd /var/lib/care-box-backups && for d in 20*Z; do [ -d "$d" ] && echo "$d  $(grep -h -E "^(db_bytes|files|files_bytes)=" "$d/MANIFEST" | tr "\n" " ")"; done; echo "latest -> $(readlink latest)"; echo "on disk (hardlinks counted once): $(du -sh . | cut -f1)"; systemctl list-timers --no-pager care-box-backup.timer'

# Run ON AVOCADO: the Vite build needs ~4 GB of RAM and lumine has 2 GB, while
# the output is architecture-independent static files. Builds care_fe at the
# head of `ref` with no origin baked in (relative API URL; otherwise the
# same .env.local as care-fe-image, plus the care-box logo and login-page
# description) and lumine/care_fe/ overlaid on the checkout (files under
# public/ are served from /), and the ABDM MFE from
# k8s/care/abdm-fe at the sha pinned in additional-plugs.json (identical to
# avocado's: the MFE bakes in no origin).
# Copies the files out of the images and rsyncs them to lumine as
# /opt/care/{fe,abdm-fe}/<id>/{html,REVISION}, then flips each `current`
# symlink; nginx serves the new files on the next request. Keeps the two
# previous builds of each (rollback: `sudo ln -sfn <id> /opt/care/fe/current`
# on lumine). Skips a half whose <id> (sha + build config) is already live.
# Build care_fe + the ABDM MFE for care-box and ship them to lumine.
box-fe ref="3.1/immunization-policies" repo="ohcnetwork/care_fe":
    #!/usr/bin/env bash
    set -euo pipefail
    # Same-origin on BOTH of care-box's names (public + the tailnet Service):
    # an empty REACT_CARE_API_URL (validate-env.ts allows "") makes API calls
    # relative to whichever name the SPA was loaded from. REACT_*_LOGO is a
    # JSON string, single-quoted so dotenv leaves it alone; validate-env.ts
    # fails the build unless light/dark are absolute URLs (z.url()), so the
    # logo is inlined as a data: URL rather than tied to one origin.
    logo="data:image/svg+xml;base64,$(base64 <lumine/care_fe/public/images/CareOnABox_flat.svg | tr -d '\n')"
    envlocal=$(printf '%s\n' \
        'REACT_CARE_API_URL=' \
        'REACT_MFE_REGISTERED_COMPONENTS=AddFacilitySheet' \
        "REACT_STATE_LOGO='{\"light\": \"$logo\", \"dark\": \"$logo\"}'" \
        'REACT_CUSTOM_DESCRIPTION="This instance of CARE is running on **Raspberry Pi 5 (2GB)**. Read more at: https://rithviknishad.github.io/systems.nix/care-box.html"')
    overlay=lumine/care_fe
    sha=$(git ls-remote https://github.com/{{repo}} refs/heads/{{ref}} | cut -f1)
    [ -n "$sha" ] || { echo "no branch {{ref}} in {{repo}}" >&2; exit 1; }
    abdm=$(python3 -c 'import json; print(next(p for p in json.load(open("k8s/care/additional-plugs.json")) if p["name"] == "abdm")["package_name"].split("@")[1].split("#")[0])')
    fe_id=${sha:0:12}-$({ printf '%s\n' "$envlocal"; cd "$overlay" && find . -type f | LC_ALL=C sort | xargs sha256sum; } | sha256sum | cut -c1-8)
    abdm_id=${abdm:0:12}-$(cat k8s/care/abdm-fe/* | sha256sum | cut -c1-8)
    live() { [ "$(ssh {{box_ssh}} readlink "/opt/care/$1/current" || true)" = "$2" ]; }
    out=$(mktemp -d)
    trap 'rm -rf "$out"' EXIT
    # Static files out of an image, without running it.
    extract() { local cid; cid=$(docker create "$1"); docker cp "$cid:$2" "$3"; docker rm "$cid" >/dev/null; }
    # Upload as root-owned read-only files, then flip `current` + prune.
    ship() {
        ssh {{box_ssh}} sudo install -d -m 755 "/opt/care/$1"
        rsync -a --delete --rsync-path='sudo rsync' --chown=root:root --chmod=D755,F644 \
            "$3/" "{{box_ssh}}:/opt/care/$1/$2/"
        ssh {{box_ssh}} sudo sh -seu -- "$1" "$2" <<'EOF'
    d=/opt/care/$1; id=$2
    ln -sfn "$id" "$d/current.new"
    mv -T "$d/current.new" "$d/current"
    find "$d" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' | sort -rn | cut -d' ' -f2 |
        grep -vx "$id" | tail -n +3 | while read -r old; do rm -rf "${d:?}/$old"; echo "pruned $1/$old"; done
    EOF
        echo "care-box $1 -> $2"
    }
    if live fe "$fe_id"; then
        echo "fe up to date: {{repo}}@{{ref}} = $fe_id"
    else
        src={{care_build}}/care_fe-box
        rm -rf "$src"
        mkdir -p {{care_build}}
        git clone -q --depth 1 --branch {{ref}} https://github.com/{{repo}} "$src"
        [ "$(git -C "$src" rev-parse HEAD)" = "$sha" ] || { echo "{{ref}} moved during the build; re-run" >&2; exit 1; }
        printf '%s\n' "$envlocal" >"$src/.env.local"
        cp -r "$overlay/." "$src/"
        docker build -t care-fe:box "$src"
        mkdir -p "$out/fe/html"
        extract care-fe:box /usr/share/nginx/html/. "$out/fe/html/"
        printf 'repo={{repo}}\nref={{ref}}\nsha=%s\nbuilt=%s\n' "$sha" "$(date -Iseconds)" >"$out/fe/REVISION"
        ship fe "$fe_id" "$out/fe"
    fi
    if live abdm-fe "$abdm_id"; then
        echo "abdm-fe up to date: care-abdm@$abdm = $abdm_id"
    else
        docker build -t care-abdm-fe:box --build-arg CARE_ABDM_REF="$abdm" k8s/care/abdm-fe
        mkdir -p "$out/abdm-fe/html"
        extract care-abdm-fe:box /usr/share/nginx/html/mfe-plugs "$out/abdm-fe/html/"
        printf 'repo=ohcnetwork/care-abdm\nsha=%s\nbuilt=%s\n' "$abdm" "$(date -Iseconds)" >"$out/abdm-fe/REVISION"
        ship abdm-fe "$abdm_id" "$out/abdm-fe"
    fi
