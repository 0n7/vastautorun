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
base=https://raw.githubusercontent.com/0n7/vastautorun/b57ef56762709d2fca1491580658fb27755d03b1
tmp=$(mktemp -d "$root/.stage.XXXXXX")
trap 'rm -f "$tmp/glimmer-kawaii.sh" "$tmp/bot.py" "$tmp/telegram_ui.py"; rmdir "$tmp"' EXIT
fetch() {
  local file=$1 digest=$2
  if [[ -f "$file" ]] && printf '%s  %s\n' "$digest" "$file" | sha256sum --check --status; then return; fi
  curl -fsSL --retry 5 --retry-all-errors --max-time 120 --connect-timeout 15 --proto '=https' --proto-redir '=https' "$base/$file" -o "$tmp/$file"
  printf '%s  %s\n' "$digest" "$tmp/$file" | sha256sum --check
}
fetch glimmer-kawaii.sh ee72b00986ce061873f78ab851f57f7b9682055aa973e5f6393022f4146ab90e
fetch telegram_ui.py c8ea749bbde789f459d5228edd1f55e06569289a36f46d674dc7e17a6e3484ee
fetch bot.py 5c04228a241aab3b6310945cff6cd034db1bd8676da009f2ef6cc175cfcd31e5
for name in glimmer-kawaii.sh telegram_ui.py bot.py; do
  if [[ -f "$tmp/$name" ]]; then mv -f -- "$tmp/$name" "$name"; fi
done
rmdir "$tmp"
trap - EXIT
export TG_BOT_TOKEN="$secret"
unset secret
exec /usr/bin/python3 -I -u "$root/bot.py" 9>&-
