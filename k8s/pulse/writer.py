"""pulse writer: the only thing in this namespace that does any work.

Every PULSE_INTERVAL seconds it runs a fixed set of queries against
VictoriaMetrics, Gatus and the Kubernetes API, and atomically replaces
/data/v1/pulse.json. The nginx container next to it serves that one file and
nothing else, so no request from the internet ever causes a query: readers
only ever get the last snapshot written here.

What it publishes is deliberately coarse. Machine names (already public in
the repo), CPU/memory/network figures, pool and SMART health, pod counts per
namespace, probe results by name (already public on status.rithviknishad.dev)
and Mayfly instances WITHOUT their names, owners or hosts. No IPs, no
hostnames of internal endpoints, nothing read from a Secret.

Standard library only, so it runs on a stock python image with no build.
"""

import datetime as dt
import json
import os
import ssl
import sys
import time
import urllib.parse
import urllib.request

VM = os.environ.get("PULSE_VM", "http://vmsingle-victoria-metrics-k8s-stack-vmks.monitoring.svc:8428")
GATUS = os.environ.get("PULSE_GATUS", "http://gatus.monitoring.svc:8080")
OUT = os.environ.get("PULSE_OUT", "/data/v1/pulse.json")
INTERVAL = int(os.environ.get("PULSE_INTERVAL", "15"))
SA = "/var/run/secrets/kubernetes.io/serviceaccount"
MAYFLY = "mayfly.rithviknishad.dev"
# Namespaces the repo defines (k8s/<dir>) plus k3s's own. Set in pulse.yaml.
PUBLIC_NAMESPACES = {n.strip() for n in os.environ.get("PULSE_PUBLIC_NAMESPACES", "").split(",") if n.strip()}

# k3s nodes carry a `node` label (relabelled by the node-exporter scrape);
# lumine, the Pi, is scraped statically with `host="lumine"` (care-box-scrape).
SCOPES = [
    ('job="node-exporter",node!=""', "node"),
    ('job="node-exporter",host="lumine"', "host"),
]
# Virtual interfaces would double-count pod and tunnel traffic.
NIC = 'device!~"lo|veth.*|cni.*|flannel.*|tailscale.*|docker.*|br-.*|kube-.*"'

NODE_QUERIES = {
    "cpu": '1 - avg by ({by}) (rate(node_cpu_seconds_total{{{sel},mode="idle"}}[2m]))',
    "cores": 'count by ({by}) (node_cpu_seconds_total{{{sel},mode="idle"}})',
    "mem": "1 - sum by ({by}) (node_memory_MemAvailable_bytes{{{sel}}}) / sum by ({by}) (node_memory_MemTotal_bytes{{{sel}}})",
    "mem_bytes": "sum by ({by}) (node_memory_MemTotal_bytes{{{sel}}})",
    "load1": "max by ({by}) (node_load1{{{sel}}})",
    "uptime_s": "max by ({by}) (node_time_seconds{{{sel}}} - node_boot_time_seconds{{{sel}}})",
    "rx_bps": "sum by ({by}) (rate(node_network_receive_bytes_total{{{sel}," + NIC + "}}[2m])) * 8",
    "tx_bps": "sum by ({by}) (rate(node_network_transmit_bytes_total{{{sel}," + NIC + "}}[2m])) * 8",
    "temp_c": "max by ({by}) (node_hwmon_temp_celsius{{{sel}}})",
    "smart_ok": "min by ({by}) (smartmon_device_smart_healthy{{{sel}}})",
}


def now():
    return dt.datetime.now(dt.timezone.utc)


def iso(t):
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def get_json(url, headers=None, ctx=None, timeout=6):
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout, context=ctx) as r:
        return json.load(r)


def vm(query):
    q = urllib.parse.urlencode({"query": query})
    d = get_json(f"{VM}/api/v1/query?{q}")
    return d["data"]["result"]


def vm_range(query, minutes=30, step=60):
    end = int(time.time())
    q = urllib.parse.urlencode({"query": query, "start": end - minutes * 60, "end": end, "step": step})
    d = get_json(f"{VM}/api/v1/query_range?{q}")
    return d["data"]["result"]


def num(v, digits=3):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    if f != f or f in (float("inf"), float("-inf")):
        return None
    return round(f, digits)


def collect_vm():
    nodes = {}

    def slot(name):
        return nodes.setdefault(name, {"up": False})

    # Up: Ready for k3s nodes; the node-exporter scrape for lumine.
    for r in vm('kube_node_status_condition{condition="Ready",status="true"}'):
        slot(r["metric"]["node"])["up"] = r["value"][1] == "1"
    for r in vm('up{job="node-exporter",host="lumine"}'):
        slot("lumine")["up"] = r["value"][1] == "1"

    for key, tmpl in NODE_QUERIES.items():
        for sel, by in SCOPES:
            for r in vm(tmpl.format(sel=sel, by=by)):
                name = r["metric"].get(by)
                if name:
                    slot(name)[key] = num(r["value"][1])
    for sel, by in SCOPES:
        for r in vm(f"node_zfs_zpool_state{{{sel}}} == 1"):
            name = r["metric"].get(by)
            if name:
                slot(name).setdefault("pools", {})[r["metric"].get("zpool", "?")] = r["metric"].get("state", "?")
    for n in nodes.values():
        if "smart_ok" in n:
            n["smart_ok"] = n["smart_ok"] == 1
        if "cores" in n and n["cores"] is not None:
            n["cores"] = int(n["cores"])

    # Running pods per node and per namespace. Mayfly instances (mf-*) are
    # folded into one bucket: their namespace names carry instance names.
    for r in vm('sum by (node) (kube_pod_info{node!=""} * on (namespace, pod) group_left () (kube_pod_status_phase{phase="Running"} == 1))'):
        slot(r["metric"]["node"])["pods"] = int(float(r["value"][1]))
    # Only namespaces the repo defines are named; anything deployed by hand is
    # counted under "other", since the site publishes only what's in the repo.
    by_ns, mf_pods, other = [], 0, 0
    for r in vm('sum by (namespace) (kube_pod_status_phase{phase="Running"})'):
        ns, n = r["metric"].get("namespace", ""), int(float(r["value"][1]))
        if n <= 0:
            continue
        if ns.startswith("mf-"):
            mf_pods += n
        elif ns in PUBLIC_NAMESPACES:
            by_ns.append({"name": ns, "pods": n})
        else:
            other += n
    if other:
        by_ns.append({"name": "other", "pods": other})
    by_ns.sort(key=lambda x: (-x["pods"], x["name"]))
    namespaces = vm('count(kube_namespace_status_phase{phase="Active"} == 1)')
    cluster = {
        "pods": sum(x["pods"] for x in by_ns) + mf_pods,
        "namespaces": int(float(namespaces[0]["value"][1])) if namespaces else None,
        "by_namespace": by_ns,
        "mayfly_pods": mf_pods,
    }

    # 30 minutes of CPU and network per machine, one point a minute.
    history = {"step_s": 60, "cpu": {}, "net_bps": {}}
    for sel, by in SCOPES:
        for r in vm_range(NODE_QUERIES["cpu"].format(sel=sel, by=by)):
            name = r["metric"].get(by)
            if name:
                history["cpu"][name] = [num(v, 3) for _, v in r["values"]]
        q = f"(sum by ({by}) (rate(node_network_receive_bytes_total{{{sel},{NIC}}}[2m])) + sum by ({by}) (rate(node_network_transmit_bytes_total{{{sel},{NIC}}}[2m]))) * 8"
        for r in vm_range(q):
            name = r["metric"].get(by)
            if name:
                history["net_bps"][name] = [num(v, 0) for _, v in r["values"]]

    internet = {}
    # A failed speedtest run reports 0, so take the last successful one.
    for key, q in (
        ("down_bps", "last_over_time((speedtest_download_bits_per_second > 0)[6h:5m])"),
        ("up_bps", "last_over_time((speedtest_upload_bits_per_second > 0)[6h:5m])"),
        ("ping_ms", "last_over_time((speedtest_ping_latency_milliseconds > 0)[6h:5m])"),
    ):
        res = vm(q)
        if res:
            internet[key] = num(res[0]["value"][1], 1)

    return {"nodes": nodes, "cluster": cluster, "history": history, "internet": internet}


def collect_gatus():
    d = get_json(f"{GATUS}/api/v1/endpoints/statuses?page=1&pageSize=3")
    endpoints, groups = [], {}
    for e in d:
        results = e.get("results") or []
        last = results[-1] if results else None
        ok = bool(last and last.get("success"))
        g = groups.setdefault(e.get("group", ""), {"up": 0, "total": 0})
        g["total"] += 1
        g["up"] += ok
        endpoints.append({
            "group": e.get("group", ""),
            "name": e.get("name", ""),
            "ok": ok if last else None,
            "ms": round(last["duration"] / 1e6) if last and last.get("duration") else None,
        })
    endpoints.sort(key=lambda x: (x["group"], x["name"]))
    return {
        "up": sum(1 for x in endpoints if x["ok"]),
        "total": len(endpoints),
        "groups": groups,
        "endpoints": endpoints,
    }


def collect_mayfly():
    host = os.environ["KUBERNETES_SERVICE_HOST"]
    port = os.environ.get("KUBERNETES_SERVICE_PORT", "443")
    token = open(f"{SA}/token").read().strip()
    ctx = ssl.create_default_context(cafile=f"{SA}/ca.crt")
    sel = urllib.parse.quote(f"{MAYFLY}/managed=true")
    d = get_json(
        f"https://{host}:{port}/api/v1/namespaces?labelSelector={sel}",
        headers={"Authorization": f"Bearer {token}"},
        ctx=ctx,
    )
    out = []
    for ns in d.get("items", []):
        meta = ns.get("metadata", {})
        labels, ann = meta.get("labels") or {}, meta.get("annotations") or {}
        # Only coarse facts: no instance name, owner, creator, host or branch.
        out.append({
            "template": labels.get(f"{MAYFLY}/template"),
            "profile": ann.get(f"{MAYFLY}/profile"),
            "state": "deleting" if ns.get("status", {}).get("phase") == "Terminating" else ann.get(f"{MAYFLY}/state"),
            "created": ann.get(f"{MAYFLY}/created-at"),
            "expires": ann.get(f"{MAYFLY}/expires-at"),
            "warm": ann.get(f"{MAYFLY}/golden-hit") == "true",
        })
    out.sort(key=lambda x: x["created"] or "")
    return {"live": sum(1 for x in out if x["state"] not in ("deleting", "failed")), "instances": out}


def write(doc):
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    tmp = OUT + ".tmp"
    with open(tmp, "w") as f:
        json.dump(doc, f, separators=(",", ":"))
    os.replace(tmp, OUT)  # atomic: nginx never serves a half-written file


def main():
    sources = {
        "vm": {"fn": collect_vm, "data": None, "at": None},
        "gatus": {"fn": collect_gatus, "data": None, "at": None},
        "kube": {"fn": collect_mayfly, "data": None, "at": None},
    }
    while True:
        started = time.monotonic()
        for name, s in sources.items():
            try:
                s["data"], s["at"] = s["fn"](), now()
            except Exception as e:  # keep the last good data for this source
                print(f"{iso(now())} {name}: {type(e).__name__}: {e}", file=sys.stderr, flush=True)
        vmd = sources["vm"]["data"]
        if vmd is not None:
            # `at` is when the machine metrics were last read; the site uses it
            # to decide between live, stale and offline.
            write({
                "version": 1,
                "at": iso(sources["vm"]["at"]),
                "written": iso(now()),
                "interval_s": INTERVAL,
                **vmd,
                "probes": sources["gatus"]["data"],
                "mayfly": sources["kube"]["data"],
                "sources": {k: (iso(v["at"]) if v["at"] else None) for k, v in sources.items()},
            })
        time.sleep(max(1.0, INTERVAL - (time.monotonic() - started)))


if __name__ == "__main__":
    main()
