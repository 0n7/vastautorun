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
base=https://raw.githubusercontent.com/0n7/vastautorun/e625b0da0860e9620803d16bfc3d475149d8bdac
tmp=$(mktemp -d "$root/.stage.XXXXXX")
trap 'rm -f "$tmp/glimmer-kawaii.sh" "$tmp/bot.py" "$tmp/telegram_ui.py"; rmdir "$tmp"' EXIT
fetch() {
  local file=$1 digest=$2
  if [[ -f "$file" ]] && printf '%s  %s\n' "$digest" "$file" | sha256sum --check --status; then return; fi
  curl -fsSL --retry 5 --retry-all-errors --max-time 120 --connect-timeout 15 --proto '=https' --proto-redir '=https' "$base/$file" -o "$tmp/$file"
  printf '%s  %s\n' "$digest" "$tmp/$file" | sha256sum --check
}
fetch glimmer-kawaii.sh 989a88194b13b5033c19e2c28e7949ec2a3a8046ce0ef88419c65548e0372885
fetch telegram_ui.py ed94b6f50b39aa13d3fe2f87179e2973ae8674672652edc4973c05aa3a4b1dd9
fetch bot.py 5c04228a241aab3b6310945cff6cd034db1bd8676da009f2ef6cc175cfcd31e5
for name in glimmer-kawaii.sh telegram_ui.py bot.py; do
  if [[ -f "$tmp/$name" ]]; then mv -f -- "$tmp/$name" "$name"; fi
done
rmdir "$tmp"
trap - EXIT
export TG_BOT_TOKEN="$secret"
unset secret
exec /usr/bin/python3 -I -u "$root/bot.py" 9>&-
