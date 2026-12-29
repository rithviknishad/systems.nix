---
title: "Pulse: the live summary behind the landing page"
description: "The landing page at https://systems.rithviknishad.dev opens with a live map of the machines. Its numbers come from pulse, a small read-only endpoint in k8s/pulse/:"
sidebar:
  label: "Pulse"
  order: 10
---

The landing page at `https://systems.rithviknishad.dev` opens with a live map
of the machines. Its numbers come from **pulse**, a small read-only endpoint
in `k8s/pulse/`. The [apps page](/services/apps/) reads it too.

```
https://pulse.rithviknishad.dev/v1/pulse.json
```

| | |
|---|---|
| Namespace | `pulse` (Pod Security `restricted`) |
| Refresh | every 15 s, by the writer |
| Served by | nginx, one static file, `Cache-Control: public, max-age=10`, CORS `*` |
| Rate limit | 2 requests/s per client, burst 20, 8 connections; excess gets 429 |
| Health | Gatus `pulse` (internal) and `pulse.rithviknishad.dev` (public, TLS expiry) |

## How it works

```mermaid
flowchart LR
    subgraph monitoring[ns monitoring]
        vm[(VMSingle)]
        gatus[Gatus]
    end
    api[Kubernetes API<br/>namespace list]
    subgraph pulse[ns pulse · one pod]
        writer[writer<br/>every 15 s] -->|atomic replace| file[(/data/v1/pulse.json<br/>in-memory volume)]
        file --> nginx[nginx<br/>serves the file only]
    end
    vm --> writer
    gatus --> writer
    api --> writer
    browser[Landing and apps pages] -->|GET, polled| edge[Cloudflare edge] --> tunnel[cloudflared catch-all] --> traefik[Traefik] --> nginx
```

- **Readers never cause work.** The writer runs on its own clock and replaces
  the file with an atomic rename. nginx serves that file and returns 404 for
  every other path and 403 for anything but GET/HEAD. A flood costs at most
  nginx's own CPU limit (100m), never a query against VictoriaMetrics,
  Gatus or the API server.
- **Rate limits key on the real client.** The pod only sees Traefik's
  address, so nginx keys on `CF-Connecting-IP`, which Cloudflare sets (and
  overwrites) on every request it proxies. Tailnet and LAN requests have no
  such header and fall back to the peer address. Cloudflare's own DDoS
  protection sits in front of all of it.
- **Last known data.** If a source fails, the writer keeps its last good
  data for that source and logs the error. `at` is when the machine metrics
  were last read; the landing page shows "live" while it's fresh, "stale"
  after a minute and a dated snapshot when the endpoint can't be reached.
  The writer's liveness probe restarts it if the file stops changing for two
  minutes.
- **The token stays with the writer.** Its ServiceAccount (`pulse`) can only
  get and list namespaces. The token is a projected volume mounted into the
  writer container only; the internet-facing nginx container has none.

## What it publishes

Only what the repo already makes public, plus live figures:

| Key | Contents | Source |
|---|---|---|
| `nodes.<name>` | `up`, `cpu`, `cores`, `mem`, `mem_bytes`, `load1`, `uptime_s`, `rx_bps`/`tx_bps`, `temp_c`, `pools` (ZFS state), `smart_ok`, `pods` | node-exporter, kube-state-metrics |
| `cluster` | running pods, active namespaces, pods per namespace | kube-state-metrics |
| `history` | 30 min of CPU and network per machine, 1-min steps | VMSingle range queries |
| `probes` | up/total, per group, and each endpoint's name, group, result and latency | Gatus status API (already public on `status.rithviknishad.dev`) |
| `mayfly` | live count and each instance's template, profile, state, created and expiry times, warm or cold | `mf-*` namespace labels and annotations |
| `internet` | last successful speedtest: down, up, ping | speedtest-exporter |

It never publishes IP or MAC addresses, internal URLs, anything from a
Secret, or a Mayfly instance's name, owner, creator or host. Namespaces are
named only if the repo defines them (`PULSE_PUBLIC_NAMESPACES` in
`k8s/pulse/pulse.yaml`); pods anywhere else are counted under `other`.

:::note[Adding a workload?]
Add its namespace to `PULSE_PUBLIC_NAMESPACES`, or
its pods show up as `other` on the landing page.
:::

## Operating it

```sh
just pulse-deploy    # apply k8s/pulse; editing writer.py or nginx.conf rolls the pod
just pulse-dns       # one-time: CNAME pulse.rithviknishad.dev -> the tunnel
just pulse-status    # pods, ingress, and the writer's recent errors
just pulse-get       # fetch the public file: age, machines up, pods, probes
```

The writer logs only failures. Right after a deploy you may see one
`Connection refused` per source: k3s's network-policy controller admits a
new pod a moment after it starts (see
[Mayfly](/mayfly/fence/) for the same gotcha). The next cycle succeeds.

Cloudflare answers Python's default user agent with 403, so scripts that
read the endpoint should send their own `User-Agent` (as `just pulse-get`
does). Browsers are unaffected.

## Files

| Path | What |
|---|---|
| `k8s/pulse/pulse.yaml` | namespace, ServiceAccount + ClusterRole, Deployment (writer + nginx), Service, Ingress, NetworkPolicy |
| `k8s/pulse/writer.py` | the writer: fixed queries, atomic write (standard library only) |
| `k8s/pulse/nginx.conf` | the single-file server and its rate limits |
| `k8s/pulse/kustomization.yaml` | ships both files as a hashed ConfigMap |
| `k8s/monitoring/networkpolicies.yaml` | `allow-pulse-to-vmsingle`, `allow-pulse-to-gatus` |
| `k8s/monitoring/gatus.yaml` | the two pulse probes |
