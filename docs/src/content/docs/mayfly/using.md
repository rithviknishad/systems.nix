---
title: "Using Mayfly"
description: "Sign-in is GitHub OAuth; only logins in auth.githuballowlist (ConfigMap) get in, re-checked on every request. Everyone on the list shares this one Mayfly and sees every instance. The Tokens page…"
sidebar:
  order: 3
---

## People: the portal

Sign-in is GitHub OAuth; only logins in `auth.github_allowlist` (ConfigMap)
get in, re-checked on every request. Everyone on the list shares this one
Mayfly and sees every instance. The **Tokens** page mints personal bearer
tokens for agents (stored as SHA-256 hashes, one Secret each in the `mayfly`
namespace; revoke = delete).

To allow someone: add their GitHub login to the ConfigMap, bump
`checksum/config` on the Deployment, `just mayfly-deploy`.

## Agents: MCP + skill

```sh
just mayfly-mcp-add      # first setup on this machine, with the bootstrap token
# later, per host: a personal token from the portal's Tokens page
claude mcp add --scope user --transport http mayfly https://mayfly.rithviknishad.dev/mcp \
  --header "Authorization: Bearer <token>"
```

Or install the plugin (server + skill) from the mayfly repo:
`claude plugin marketplace add rithviknishad/mayfly`, then
`claude plugin install mayfly@mayfly`, with `MAYFLY_TOKEN` exported. The
skill tells agents the loop: reuse by owner (`<repo>@<branch>`), create,
`wait_until_ready`, `reset_database` between test runs, destroy when done.

The MCP tools: `list_templates`, `create_instance`, `wait_until_ready`,
`get_instance`, `list_instances`, `extend_instance`, `reset_database`,
`get_logs` (every container of a pod, init containers first), and
`destroy_instance`.

## Scripts and CI: the CLI

```sh
uv tool install git+https://github.com/rithviknishad/mayfly
export MAYFLY_TOKEN=mft_...      # a personal token
mayfly create care --name login-flow --profile playwright-backend --owner care_fe@feat/x --wait
mayfly reset mf-care-login-flow-k3x9
mayfly logs mf-care-login-flow-k3x9 care-backend
mayfly destroy mf-care-login-flow-k3x9
```

On avocado you can run it inside the server pod with the bootstrap token,
which never leaves the pod:

```sh
kubectl -n mayfly exec deploy/mayfly -- sh -c \
  'MAYFLY_URL=http://localhost:8000 MAYFLY_TOKEN="$MAYFLY_BOOTSTRAP_TOKEN" mayfly ls'
```

## Limits

From the `mayfly-config` ConfigMap: TTL 2h by default, at most 24h per
request or extension, 72h in total; 16 live instances, 4 per owner (the warm
instances don't count); reaper every 5 minutes. A CARE instance needs about
1.5 GiB; the shared Postgres asks for 512 MiB, up to 2 GiB.

Instances run on avocado: the agent nodes are tainted opt-in (see
[Cluster nodes](/platform/fleet/#how-scheduling-works)) and Mayfly adds no
toleration. Every image an instance uses is registry-pulled, so they could
run on headless and g8way by adding the toleration under
`scheduling.tolerations` in the config, which is also when the cap should
rise.
