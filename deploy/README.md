# Auto-deploy to cumulus

When a PR is merged to `main`, a **GitHub-hosted** runner connects to cumulus
over SSH. The key it uses can do one thing there: run the installed copy of
[`ssh-deploy.sh`](ssh-deploy.sh), which runs [`deploy.sh`](deploy.sh) for `main`.

```
PR merged -> push to main -> GitHub-hosted runner -> ssh cumulus (forced command)
          -> git fetch + reset --hard origin/main -> docker compose up -d --build
          -> health check (rollback on failure)
```

Until January 2027 this ran on a self-hosted runner on cumulus. This repo is
public, and a pull request from a fork can bring its own workflow that asks for
such a runner, so one wrong "Approve and run" click would have handed over the
server. Do not register a self-hosted runner for this repo again.

## How it is locked down

- **The key** is listed in `~cumulus/.ssh/authorized_keys` with
  `restrict,command="..."`. `restrict` turns off port, agent and X11 forwarding,
  the terminal and `~/.ssh/rc`. The forced command runs whatever the client asks.
- **The script** reads no arguments, no stdin and no `SSH_ORIGINAL_COMMAND`.
  Someone who steals the key can start a deploy of `main`, nothing else.
- **The secrets** `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS` and `DEPLOY_HOST` belong
  to the GitHub environment `production`, which only the branch `main` may use.
- **The server is checked too**: its host key is pinned in `DEPLOY_KNOWN_HOSTS`.

## One-time setup

`cumulus.tdlx.nl` is not in public DNS. The commands below expect an entry for it
in `~/.ssh/config` with the address; GitHub gets the address as `DEPLOY_HOST`.

The same steps work for another repo. Give every repo its own key, its own copy
of the script and its own `production` environment.

1. **Script.** Copy `deploy/ssh-deploy.sh`, set `NAME`, `DEPLOY_DIR` and
   `DEPLOY_BRANCH` at the top, and install it outside the checkout:

   ```bash
   scp deploy/ssh-deploy.sh cumulus@cumulus.tdlx.nl:.local/bin/deploy-energy-pebble-api
   ```

   The repo needs its own `deploy/deploy.sh`, and `DEPLOY_DIR` must be a checkout
   that can `git fetch` by itself. The user must be able to run `docker`.

2. **Key.** Make a key without a passphrase, for this purpose only, and add one
   line to `~/.ssh/authorized_keys` on the server. Keep a second SSH session open
   while you do this.

   ```bash
   ssh-keygen -t ed25519 -N '' -C gh-actions-energy-pebble-api -f ./deploy_key
   ```

   ```
   restrict,command="/home/cumulus/.local/bin/deploy-energy-pebble-api" ssh-ed25519 AAAA... gh-actions-energy-pebble-api
   ```

3. **GitHub.** Create the environment, allow only `main`, store the secrets:

   ```bash
   R=repos/thomaskgb/energy-pebble-api
   echo '{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' |
     gh api -X PUT $R/environments/production --input -
   gh api -X POST $R/environments/production/deployment-branch-policies -f name=main -f type=branch
   gh secret set DEPLOY_SSH_KEY --env production < deploy_key
   ssh-keygen -F cumulus.tdlx.nl | grep ssh-ed25519 | gh secret set DEPLOY_KNOWN_HOSTS --env production
   gh secret set DEPLOY_HOST --env production --body '<address of the server>'
   ```

   Compare that host key with `/etc/ssh/ssh_host_ed25519_key.pub` on the server.

4. **Test, then delete both key files.** Each command starts a real deploy of
   `main`, or says "nothing to deploy" when the server is up to date. The second
   must do the same as the first and not print a user id:

   ```bash
   ssh -i ./deploy_key -o IdentitiesOnly=yes cumulus@cumulus.tdlx.nl
   ssh -i ./deploy_key -o IdentitiesOnly=yes cumulus@cumulus.tdlx.nl id
   ```

5. **Workflow.** Copy `.github/workflows/deploy.yml` and change the site URL.

The installed script does not update itself. After a change to `ssh-deploy.sh`,
repeat step 1. Changes to `deploy.sh` need nothing: it is read from `main` on
every deploy.

`deploy.sh` does `git reset --hard`, which discards changes to tracked files in
`DEPLOY_DIR`. Runtime state under `data/` and the `../cumulus/edge` secrets are
gitignored and stay.

**To replace the key**, repeat steps 2 to 4 and take out the old line. **To stop
all deploys**, take out the line.

## Behaviour notes

- **Trigger:** any push to `main` (which is what merging a PR does) and manual
  **Run workflow** (`workflow_dispatch`).
- **Concurrency:** deploys never overlap; an in-flight deploy finishes before the
  next starts.
- **Migrations:** schema changes are idempotent and applied at app startup, so a
  restart migrates automatically; no separate step.
- **Rollback:** if the API doesn't answer `GET /api/sample` within ~60s after
  restart, the script resets to the previous commit and rebuilds, then fails the
  job so you get a red ❌ on the merge.
- **Logs:** each deploy is logged on the server in
  `~/.local/state/deploy/energy-pebble-api/`.
- **Dropped connection:** the deploy on the server runs on to its end. The
  GitHub job turns red; read the log on the server for the real result.
- **Manual run:** `~/.local/bin/deploy-energy-pebble-api` on the server does the
  same thing outside CI.

## Security note

This is convenience automation, not a hardened release gate. Because it deploys
whatever lands on `main`, protect `main` with a branch rule requiring PR review
(and, ideally, a passing test workflow) before merge; otherwise a direct push to
`main` deploys straight to production. Pair this with the fixes in
`FIRMWARE_SIGNING.md` and the platform security review before going commercial.
