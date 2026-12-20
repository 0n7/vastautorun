#!/usr/bin/env bash
# Vast.ai runner. On the Jupyter template, start this in the background BEFORE entrypoint.sh.
set -Eeuo pipefail
umask 077
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
unset PYTHONPATH PYTHONHOME
: "${TG_BOT_TOKEN:?Configure TG_BOT_TOKEN in the private instance environment}"
: "${TG_GROUP_ID:?Configure TG_GROUP_ID}"
: "${TG_ADMIN_ID:?Configure TG_ADMIN_ID}"
if [[ $EUID != 0 ]]; then echo 'Run on Vast as root'; exit 1; fi
# Keep the token out of package installers and downloads.
secret=$TG_BOT_TOKEN
unset TG_BOT_TOKEN
root=/workspace/glimmer-autostart
install -d -m 700 "$root" "$root/state"
cd "$root"
exec 9>bootstrap.lock
flock -n 9 || { echo 'Bootstrap already active'; exit 0; }
if [[ ! -x /usr/bin/python3 ]] || ! command -v curl >/dev/null; then
  (umask 022; apt-get -o Acquire::Retries=3 update; apt-get install -y curl ca-certificates python3)
fi
base=https://raw.githubusercontent.com/0n7/vastautorun/3ee8ba0d07f1e9e80b129847964afd9578a24e5e
tmp=$(mktemp -d "$root/.stage.XXXXXX")
trap 'rm -f "$tmp/glimmer-kawaii.sh" "$tmp/bot.py" "$tmp/telegram_ui.py"; rmdir "$tmp"' EXIT
fetch() {
  local file=$1 digest=$2
  if [[ -f "$file" ]] && printf '%s  %s\n' "$digest" "$file" | sha256sum --check --status; then return; fi
  curl -fsSL --retry 5 --retry-all-errors --max-time 120 --connect-timeout 15 --proto '=https' --proto-redir '=https' "$base/$file" -o "$tmp/$file"
  printf '%s  %s\n' "$digest" "$tmp/$file" | sha256sum --check
}
fetch glimmer-kawaii.sh 7be68227c1f8e4e4fbf41d4c4c08b355852b4866a454c1e93a55596a0990cf98
fetch telegram_ui.py 78dba1ea7757b31a86253e89bc056a32f97f5e8c08e64e8ffc2cb9ffffe63fe9
fetch bot.py 603c3505a9de70c4d45ff36f9de86064a2e3914e5dee93ced98399cd5c4c51e0
for name in glimmer-kawaii.sh telegram_ui.py bot.py; do
  if [[ -f "$tmp/$name" ]]; then mv -f -- "$tmp/$name" "$name"; fi
done
rmdir "$tmp"
trap - EXIT
# Vast may assign the visible mapping shortly after container creation.
for _ in {1..30}; do
  if nvidia-smi --query-gpu=uuid --format=csv,noheader 2>/dev/null | grep -q GPU; then break; fi
  sleep 2
done
export TG_BOT_TOKEN="$secret"
unset secret
exec /usr/bin/python3 -I -u "$root/bot.py" 9>&-
