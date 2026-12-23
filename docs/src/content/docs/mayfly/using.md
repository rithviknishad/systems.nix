---
title: "Using Mayfly"
description: "Set Mayfly up for any agent with one copied prompt, use the portal (GitHub sign-in, allowlist), add the MCP server and skill by hand, or script it with the CLI."
sidebar:
  order: 3
---

## Set it up with one prompt

The quickest way in, for Claude Code or any other agent that can run
commands: copy this prompt, paste it into a session, and hand over your
token when it asks. It adds the MCP server for your user (all projects),
installs the skill, and checks the token first. Start a new session
afterwards so the tools and the skill load.

You need a personal token from the portal's
[Tokens page]({{brand.mayfly}}/tokens) (GitHub sign-in; your login has to be
on the allowlist below). The agent asks for it; it never goes into a project
directory or into git.

```markdown
@snippet mayfly-setup-prompt
```

The same text is at [/mayfly/setup.md](/mayfly/setup.md) as plain text, for
agents that can fetch a URL, and behind the **Copy prompt** button on
[Mayfly at a glance](/mayfly/#setup). Its source is
`docs/src/data/mayfly-setup-prompt.txt`: edit it there, and all three follow.

## People: the portal

Sign-in is with GitHub, through the public `mayfly.rithviknishad.dev`
GitHub App, which asks for no permissions. Only logins in
`auth.github_allowlist` (ConfigMap) get in, re-checked on every request. Everyone on the list shares this one
Mayfly and sees every instance. The **Tokens** page mints personal bearer
tokens for agents (stored as SHA-256 hashes, one Secret each in the `mayfly`
namespace; revoke = delete).

The **History** page answers "who asked for what": every create, extend,
reset, destroy and token change, by whom (a GitHub login, or a token's name
and who minted it), through which door (portal, MCP, API, CLI, reaper), with
the request and how it went, refused requests included. Filter it by person
(their tokens' changes included), change, door or instance. It's kept
forever, so an instance that's long gone still has a page at `/i/<id>` with
its request and timeline. Details in
[History: the audit log](/mayfly/operating/#history-the-audit-log).

To allow someone: add their GitHub login to the ConfigMap, bump
`checksum/config` on the Deployment, `just mayfly-deploy`. Nothing changes
on GitHub's side. If they get GitHub's 404 instead of Mayfly's portal, see
[troubleshooting](/mayfly/operating/#troubleshooting).

## Agents: MCP + skill, by hand

What the prompt above does, if you'd rather run it yourself.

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

From the `mayfly-config` ConfigMap: TTL 2h by default; anyone can ask for
up to 30 days at create or per extension, 30 days in total from creation;
16 live instances, 4 per owner (the warm instances don't count); reaper
every 5 minutes. A CARE instance needs about 1.5 GiB; the shared Postgres
asks for 512 MiB, up to 2 GiB.

Long-lived instances are for stacks people keep using, such as a plug
under review on the `passkeys` profile. They still expire: nothing in
Mayfly lives forever, so nothing piles up. Their data is as disposable as
any instance's: the shared Postgres isn't backed up (only Mayfly's own
audit log is), and an instance keeps the image digests it was created
with, so recreate it (or `reset`) to pick up newer code.

Instances run on avocado: the agent nodes are tainted opt-in (see
[Cluster nodes](/platform/fleet/#how-scheduling-works)) and Mayfly adds no
toleration. Every image an instance uses is registry-pulled, so they could
run on the agents (g8way, headless, mars) by adding the toleration under
`scheduling.tolerations` in the config, which is also when the cap should
rise.
