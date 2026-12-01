#!/bin/bash
set -eu
p=/root/CyberBackup_18_64-bit.x86_64
if [[ ! -s $p ]]; then
  t=$(mktemp /root/CyberBackup.download.XXXXXX)
  trap 'rm -f "$t"' EXIT
  ssh -p 2027 -o ConnectTimeout=10 sshuser@192.168.0.2 "sudo -n cat $p" > "$t"
  test -s "$t"
  chmod 700 "$t"
  mv "$t" "$p"
fi
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh
BACKUP_INSTALLER="$p" bash /root/demo3.sh hq-cli backup
