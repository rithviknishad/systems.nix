---
title: "The fence"
description: "Mayfly runs arbitrary branches for agents, so its own reach is small:"
sidebar:
  order: 5
---

Mayfly runs arbitrary branches for agents, so its own reach is small:

| Layer | What | File |
|---|---|---|
| RBAC | Cluster-wide: namespaces + creating RoleBindings to `mayfly-instance`. Inside each instance: workload kinds, logs, events; it can create Secrets but never read them. Its own namespace: token Secrets. | `k8s/mayfly/rbac.yaml` |
| Admission | A ValidatingAdmissionPolicy limits every write by the mayfly ServiceAccount to managed `mf-*` namespaces (checked before *and* after, so it can't adopt a namespace by labelling it), Pod Security `baseline`/`restricted`, and RoleBindings to `mayfly-instance` for itself only. | `k8s/mayfly/fence-policy.yaml` |
| Per instance | ResourceQuota, LimitRange, default-deny NetworkPolicy (in: Traefik only; out: the internet and the shared Postgres, not the rest of the cluster, the LAN or the tailnet), `automountServiceAccountToken: false`, PriorityClass `mayfly-low` | created by the engine |
| Shared Postgres | Instance roles aren't superusers; `CONNECT` is revoked from `PUBLIC` on every database, so an instance can't reach another's database, a golden or Mayfly's own `mayfly` database (the audit log). Its NetworkPolicy admits only Mayfly and `mf-*` namespaces. | `k8s/mayfly/postgres.yaml` + the engine |
| Templates | Only workload kinds; image allowlist; no host access; instance Ingresses never get `gethomepage.dev/*` tiles | the engine's policy pass |

The admission policy exists because of the
[2026-08-31 incident](/services/care/#the-backup-pvc-must-outlive-its-namespace): a
reaper that deletes namespaces must not be able to touch `care` even with a
bug. It was tested in kind by impersonating the ServiceAccount (deleting an
unmanaged namespace, adopting one, binding `cluster-admin`, writing into
`kube-system` and reading any Secret were all refused), and on the live
cluster with a server-side dry run of deleting `care`.

On the database side, golden steps run as a separate throwaway build role
that never owns a database, because `REASSIGN OWNED` (which hands table
ownership over) also moves databases the role owns. Mayfly refuses to
reassign from any role that does, and only ever drops `mf_*` / `golden_*`
names.

`mayfly-low` has value `-10` and `preemptionPolicy: Never`: when avocado runs
short, instances are evicted first, and they never evict anything else.

:::caution[New pods can't talk for their first second]
k3s's network-policy
controller (kube-router) adds a new pod's IP to the policy allow-lists a
moment after the pod starts; until then its traffic is rejected, which
looks like "connection refused" even though the target is up. Anything an
instance runs must retry its first connection. The first CARE template's
snapshot Job didn't (it ran `psql` immediately), so every attempt failed
and the instance was marked failed (2026-12-17). Every Job now waits for
its database first. kind's network-policy engine doesn't have this delay,
so it only shows up on the real cluster.

It applies to Mayfly's own namespace too: the audit log's first backup run
was refused the same way and reported "nothing to dump" with success
(2026-12-23). `mayfly-db-backup` now waits for Postgres and fails if it
can't reach it.
:::
