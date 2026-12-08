#!/bin/bash
set -Eeuo pipefail
trap 'echo "Ошибка на строке $LINENO" >&2' ERR
[[ $EUID == 0 ]] || { echo 'Выполни под root'; exit 1; }
role=$(hostname -s | tr A-Z a-z)
ensure_journal_unit() {
  local unit=$1
  if ! systemctl cat "$unit" >/dev/null 2>&1; then
    echo "Устанавливаю systemd-journal-remote для $unit на $(hostname -s)"
    apt-get update </dev/null
    apt-get install -y systemd-journal-remote </dev/null
    systemctl daemon-reload
    systemctl cat "$unit" >/dev/null
  fi
}
units=/etc/systemd/system
if [[ $role == hq-srv && ${1:-} == receiver ]]; then
  ensure_journal_unit systemd-journal-remote.socket
  binary=$(command -v systemd-journal-remote || find /usr/lib/systemd /lib/systemd -name systemd-journal-remote -type f -print -quit)
  [[ -x $binary ]]
  getent group audit_team >/dev/null || groupadd audit_team
  id auditor1 >/dev/null 2>&1 || useradd -m auditor1
  usermod -aG audit_team auditor1
  install -d -o root -g audit_team -m 2770 /opt/audit_data
  setfacl --set 'u::rwx,g::rwx,o::---' /opt/audit_data
  setfacl -d --set 'u::rwx,g::rwx,o::---' /opt/audit_data
  chmod g+s /opt/audit_data
  install -d /usr/local/bin /etc/security/limits.d
  cat > /etc/security/limits.d/90-auditor1.conf <<'EOF'
auditor1 soft nofile 1024
auditor1 hard nofile 2048
EOF
  su -s /bin/bash - auditor1 -c 'test "$(ulimit -Sn)" = 1024 && test "$(ulimit -Hn)" = 2048'
  cat > /usr/local/bin/check_disk.sh <<'EOF'
#!/bin/bash
set -eu -o pipefail
used=$(df -P /var | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
[[ $used =~ ^[0-9]+$ ]]
if (( used > 80 )); then
  printf '%s ALERT: /var is over 80%%\n' "$(date -Is)" >> /var/log/disk_alert.log
fi
EOF
  chmod 755 /usr/local/bin/check_disk.sh
  cat > "$units/check_disk.service" <<'EOF'
[Service]
Type=oneshot
ExecStart=/usr/local/bin/check_disk.sh
EOF
  cat > "$units/check_disk.timer" <<'EOF'
[Timer]
OnCalendar=*:0/5
AccuracySec=1s
[Install]
WantedBy=timers.target
EOF
  install -d -o systemd-journal-remote -g systemd-journal-remote -m 0750 /var/log/remote_journals
  dir=$units/systemd-journal-remote.service.d
  mkdir -p "$dir" "$units/systemd-journal-remote.socket.d"
  printf '[Socket]\nListenStream=\nListenStream=19532\n' > "$units/systemd-journal-remote.socket.d/demo4.conf"
  printf '[Service]\nExecStart=\nExecStart=%s --listen-http=-3 --output=/var/log/remote_journals/\nReadWritePaths=/var/log/remote_journals\n' "$binary" > "$dir/demo4.conf"
  systemctl daemon-reload
  systemctl stop systemd-journal-remote.service systemd-journal-remote.socket
  systemctl enable --now check_disk.timer systemd-journal-remote.socket
  systemctl restart check_disk.timer
  systemctl start check_disk.service
  exit 0
fi
[[ $role == hq-cli ]] || { echo 'Начни на HQ-CLI'; exit 1; }
host=${HQ_SRV:-hq-srv.au-team.irpo}
ensure_journal_unit systemd-journal-upload.service
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sshcmd=(ssh -o ControlMaster=auto -o ControlPersist=60 -o "ControlPath=$tmp/ssh" -p "${SSH_PORT:-2027}" "sshuser@$host")
"${sshcmd[@]}" 'sudo -n bash -s -- receiver' < "$0"
rm -f /etc/systemd/journal-upload.conf.d/90-demo4.conf
if [[ -f /etc/systemd/journal-upload.conf ]]; then
  if grep -qE '^[[:space:]]*#?[[:space:]]*URL=' /etc/systemd/journal-upload.conf; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*URL=.*|URL=http://$host:19532|" /etc/systemd/journal-upload.conf
  elif grep -qFx '[Upload]' /etc/systemd/journal-upload.conf; then
    sed -i "/^\[Upload\]$/a URL=http://$host:19532" /etc/systemd/journal-upload.conf
  else
    printf '\n[Upload]\nURL=http://%s:19532\n' "$host" >> /etc/systemd/journal-upload.conf
  fi
else
  printf '[Upload]\nURL=http://%s:19532\n' "$host" > /etc/systemd/journal-upload.conf
fi
systemctl enable systemd-journal-upload.service
systemctl restart systemd-journal-upload.service
marker="demo4-$(cat /proc/sys/kernel/random/uuid)"
logger -t demo4 "$marker"
for ((i=0;i<30;i++)); do
  if "${sshcmd[@]}" "sudo -n journalctl -D /var/log/remote_journals -t demo4 -o cat --no-pager -n 100" | grep -Fx "$marker"; then
    echo 'Задание 4 выполнено. Сообщение HQ-CLI получено на HQ-SRV.'
    exit 0
  fi
  sleep 2
done
journalctl -u systemd-journal-upload -n 15 --no-pager
echo 'За минуту контрольное сообщение не найдено на HQ-SRV.' >&2
exit 1
