#!/usr/bin/env bash
#
# The only thing the GitHub deploy key may do on cumulus.
#
# A copy of this file is installed on the server, outside any checkout, and
# named as the forced command of that key in ~/.ssh/authorized_keys. See
# deploy/README.md for the install steps and for reuse by another repo.
#
# It takes no input: arguments, stdin and whatever command the client asked
# for (SSH_ORIGINAL_COMMAND) are all ignored. Holding the key means being able
# to say "deploy main now", and nothing more.
set -euo pipefail

# The lines to change when another repo reuses this script.
NAME="energy-pebble-api"
DEPLOY_DIR="/home/cumulus/github/energy-pebble-api"
DEPLOY_BRANCH="main"

LOCK_WAIT_SECONDS=900

exec </dev/null
unset SSH_ORIGINAL_COMMAND
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEPLOY_DIR DEPLOY_BRANCH
umask 022

STATE_DIR="$HOME/.local/state/deploy/$NAME"
export STATE_DIR
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"

# One deploy at a time. The deploy below inherits the lock, so it stays held
# until that deploy ends, even if this script is gone by then.
exec 9>"$STATE_DIR/lock"
flock -w "$LOCK_WAIT_SECONDS" 9 || { echo "another deploy is still running" >&2; exit 1; }

LOG="$STATE_DIR/$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
echo "deploy of $NAME ($DEPLOY_BRANCH) requested" >"$LOG"

run_deploy() {
  # Run deploy.sh as it is on the branch being deployed, as the self-hosted
  # runner did. Running the copy in the checkout would use the previous
  # version, and `git reset --hard` would replace it while bash is reading it.
  git -C "$DEPLOY_DIR" fetch --prune origin "$DEPLOY_BRANCH"
  git -C "$DEPLOY_DIR" show "origin/$DEPLOY_BRANCH:deploy/deploy.sh" >"$STATE_DIR/deploy.sh"
  bash "$STATE_DIR/deploy.sh"
}
export -f run_deploy

# In its own session and writing to a file, so a dropped connection cannot
# stop a deploy half way. What GitHub shows is only a copy of the log.
# --norc because bash otherwise reads ~/.bashrc when started over SSH.
setsid bash --norc -euo pipefail -c run_deploy >>"$LOG" 2>&1 &
deploy_pid=$!
trap '' HUP PIPE
tail -n +1 -f --pid="$deploy_pid" "$LOG" 9>&- || true

status=0
wait "$deploy_pid" || status=$?
echo "finished with exit code $status" >>"$LOG"
exit "$status"
