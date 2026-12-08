#!/bin/bash
# Run as root on BR-SRV using the task-2 inventory.
set -Eeuo pipefail
umask 077
if [[ ${HOSTNAME%%.*} != br-srv && $(hostname -s | tr '[:upper:]' '[:lower:]') != br-srv ]]; then
  echo 'Открой консоль BR-SRV в Proxmox и запусти команду там под root.' >&2
  exit 1
fi
[[ -s /etc/ansible/hosts ]] || { echo 'На BR-SRV нужен инвентарь задания 2: /etc/ansible/hosts'; exit 1; }
export ANSIBLE_PYTHON_INTERPRETER=/usr/bin/python3
cd /etc/ansible
base=/var/lib/demo3/bacula
mkdir -p "$base"
exec 9>"$base/lock"
flock -n 9 || exit 1
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
targets=$(ansible-inventory -i hosts --list | python3 -c '
import sys,json
v=json.load(sys.stdin)["_meta"]["hostvars"]
for role in ("hq-srv","hq-cli"):
 a=[(k,str(w.get("ansible_host",k))) for k,w in v.items() if role in (k.lower().split(".")[0],str(w.get("ansible_host","")).lower().split(".")[0])]
 if len(a)!=1: sys.exit("Проверь инвентарь для "+role)
 print(*a[0])')
read -r srv srvaddr <<< "$(head -1 <<< "$targets")"
read -r cli cliaddr <<< "$(tail -1 <<< "$targets")"
ansible "$srv,$cli" -i hosts -b -m raw -a "/usr/bin/python3 -c 'import json' || (apt-get update && apt-get install -y python3 && /usr/bin/python3 -c 'import json')"
remote(){ ansible "$1" -e ansible_python_interpreter=/usr/bin/python3 -i hosts -b -m shell -a "$2"; }
put(){ ansible "$1" -e ansible_python_interpreter=/usr/bin/python3 -i hosts -b -m copy -a "src=$t/$2 dest=/etc/bacula/demo3/$2 mode=0600"; }
for key in sd fd console db; do
  [[ -s $base/$key ]] || openssl rand -hex 24 > "$base/$key"
done
sd=$(cat "$base/sd"); fd=$(cat "$base/fd"); con=$(cat "$base/console"); db=$(cat "$base/db")
read -rsp 'Пароль irpoadmin из задания: ' admin
echo
[[ -n $admin && $admin != *\"* && $admin != *\\* ]] || exit 1
remote "$srv" 'apt-get update && apt-get install -y bacula13-director-mysql bacula13-client bacula13-console && install -d -g bacula -m 750 /etc/bacula/demo3'
remote "$cli" 'apt-get update && { for v in 13 11 9; do if apt-cache show "bacula$v-storage" 2>/dev/null | grep "^Package: bacula$v-storage$" >/dev/null; then break; fi; done; apt-get install -y "bacula$v-storage" "bacula$v-client"; } && install -d -g bacula -m 750 /etc/bacula/demo3 && install -d -o bacula -g bacula -m 750 /backup'
cat > "$t/catalog.sql" <<SQL
CREATE DATABASE IF NOT EXISTS demo3_bacula;
CREATE USER IF NOT EXISTS 'demo3_bacula'@'localhost' IDENTIFIED BY '$db';
GRANT ALL ON demo3_bacula.* TO 'demo3_bacula'@'localhost';
SQL
put "$srv" catalog.sql
cat > "$t/init-catalog.sh" <<'INIT'
set -eu
mysql < /etc/bacula/demo3/catalog.sql
ready() {
  mysql demo3_bacula -Nse 'SELECT VersionId FROM Version' | grep -Eq '^[0-9]+$' &&
    mysql demo3_bacula -e 'SELECT JobId FROM Job LIMIT 0; SELECT FileId FROM File LIMIT 0'
}
if ready 2>/dev/null; then exit 0; fi
files=$(rpm -qal | grep -Ei '/(make_mysql_tables(\.sh)?|mysql\.sql|make_bacula_tables)$' || true)
helper=$(printf '%s\n' "$files" | grep -Ei '/make_mysql_tables(\.sh)?$' | head -1)
schema=$(printf '%s\n' "$files" | grep -Ei '/bacula[^ ]*/.*mysql\.sql$' | head -1)
wrapper=$(printf '%s\n' "$files" | grep '/make_bacula_tables$' | head -1)
if [[ -f $helper ]]; then
  db_name=demo3_bacula sh "$helper"
elif [[ -f $schema ]]; then
  mysql demo3_bacula < "$schema"
elif [[ -f $wrapper ]]; then
  db_name=demo3_bacula sh "$wrapper" mysql
else
  echo 'В установленных RPM отсутствуют средства создания каталога Bacula MySQL.' >&2
  rpm -qa | grep -i bacula >&2
  exit 1
fi
ready
INIT
put "$srv" init-catalog.sh
remote "$srv" 'bash /etc/bacula/demo3/init-catalog.sh'
cat > "$t/sd.conf" <<CFG
Storage {
 Name = irpo-sd
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
}
Director {
 Name = irpo-dir
 Password = "$sd"
}
Device {
 Name = irpo-disk
 Media Type = File
 Archive Device = /backup
 Random Access = yes
 Removable Media = no
 Automatic Mount = yes
 Label Media = yes
}
Messages {
 Name = Standard
 director = irpo-dir = all
}
CFG
cat > "$t/fd.conf" <<CFG
Director {
 Name = irpo-dir
 Password = "$fd"
}
FileDaemon {
 Name = irpo-fd
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
}
Messages {
 Name = Standard
 director = irpo-dir = all
}
CFG
cat > "$t/dir.conf" <<CFG
Director {
 Name = irpo-dir
 Password = "$con"
 QueryFile = /etc/bacula/demo3/query.sql
 Working Directory = /var/lib/bacula
 Pid Directory = /run/bacula
 Messages = Standard
}
Catalog {
 Name = irpo-catalog
 dbname = demo3_bacula
 dbuser = demo3_bacula
 dbpassword = "$db"
}
Client {
 Name = irpo-fd
 Address = 127.0.0.1
 FDPort = 9102
 Catalog = irpo-catalog
 Password = "$fd"
}
Storage {
 Name = irpo-storage
 Address = "$cliaddr"
 SDPort = 9103
 Password = "$sd"
 Device = irpo-disk
 Media Type = File
}
FileSet {
 Name = irpo-etc
 Include {
  Options {
   signature = SHA256
  }
  File = /etc
 }
}
Pool {
 Name = irpo
 Pool Type = Backup
 Label Format = "irpo-"
 Maximum Volume Jobs = 1
 Recycle = no
 AutoPrune = no
}
Messages {
 Name = Standard
 console = all
 catalog = all
}
Schedule {
 Name = irpo-daily
 Run = Full daily at 23:00
}
Job {
 Name = HQ-SRV-etc
 Type = Backup
 Level = Full
 Client = irpo-fd
 FileSet = irpo-etc
 Storage = irpo-storage
 Pool = irpo
 Messages = Standard
 Schedule = irpo-daily
}
Job {
 Name = Restore-etc
 Type = Restore
 Client = irpo-fd
 FileSet = irpo-etc
 Storage = irpo-storage
 Pool = irpo
 Messages = Standard
 Where = /var/tmp/irpo-restore
}
Console {
 Name = irpoadmin
 Password = "$admin"
 JobACL = HQ-SRV-etc, Restore-etc
 PoolACL = irpo
 ClientACL = irpo-fd
 StorageACL = irpo-storage
 FileSetACL = irpo-etc
 CatalogACL = irpo-catalog
 CommandACL = run, restore, wait, status, list, messages, .jobs, .clients, .filesets, .pools, .storage
}
CFG
cat > "$t/console.conf" <<CFG
Director {
 Name = irpo-dir
 Address = localhost
 DIRport = 9101
 Password = "$con"
}
CFG
cp "$t/console.conf" "$t/irpoadmin.conf"
cat >> "$t/irpoadmin.conf" <<CFG
Console {
 Name = irpoadmin
 Password = "$admin"
}
CFG
for f in fd.conf dir.conf console.conf irpoadmin.conf; do put "$srv" "$f"; done
put "$cli" sd.conf
start(){ local target=$1 daemon=$2 cfg=$3
 remote "$target" "set -e; install -d -o bacula -g bacula /var/lib/bacula /run/bacula; bacula-$daemon -t -c /etc/bacula/demo3/$cfg; mkdir -p /etc/systemd/system/bacula-$daemon.service.d; printf '[Service]\\nType=simple\\nExecStartPre=\\nExecStartPre=/usr/sbin/bacula-$daemon -t -c /etc/bacula/demo3/$cfg\\nExecStart=\\nExecStart=/usr/sbin/bacula-$daemon -f -c /etc/bacula/demo3/$cfg\\n' > /etc/systemd/system/bacula-$daemon.service.d/demo3.conf; systemctl daemon-reload; systemctl enable bacula-$daemon; if ! systemctl restart bacula-$daemon || ! systemctl is-active --quiet bacula-$daemon; then journalctl -u bacula-$daemon -n 35 --no-pager >&2; exit 1; fi"
}
remote "$srv" 'touch /etc/bacula/demo3/query.sql; chgrp bacula /etc/bacula/demo3/dir.conf /etc/bacula/demo3/fd.conf /etc/bacula/demo3/console.conf /etc/bacula/demo3/irpoadmin.conf; chmod 640 /etc/bacula/demo3/dir.conf /etc/bacula/demo3/fd.conf /etc/bacula/demo3/console.conf /etc/bacula/demo3/irpoadmin.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/dir.conf /etc/bacula/bacula-dir.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/fd.conf /etc/bacula/bacula-fd.conf; install -o root -g bacula -m 640 /etc/bacula/demo3/console.conf /etc/bacula/bconsole.conf'
remote "$cli" 'chgrp bacula /etc/bacula/demo3/sd.conf && chmod 640 /etc/bacula/demo3/sd.conf && install -o root -g bacula -m 640 /etc/bacula/demo3/sd.conf /etc/bacula/bacula-sd.conf'
start "$cli" sd sd.conf
start "$srv" fd fd.conf
start "$srv" dir dir.conf
cat > "$t/verify.sh" <<'VERIFY'
set -eu
bc(){ bconsole -c /etc/bacula/demo3/console.conf; }
job(){
  result=$(printf '%s\n' "$1" | bc)
  id=$(sed -n 's/.*JobId=\([0-9][0-9]*\).*/\1/p' <<< "$result" | tail -1)
  [[ -n $id ]] || { echo "$result" >&2; return 1; }
  printf 'wait jobid=%s\n' "$id" | bc >&2
  [[ $(mysql -N demo3_bacula -e "SELECT JobStatus FROM Job WHERE JobId=$id") == T ]] || return 1
  echo "$id"
}
id=$(job 'run job=HQ-SRV-etc yes')
to=$(mktemp -d /var/tmp/irpo-restore.XXXXXX)
job "restore jobid=$id file=/etc/hosts restorejob=Restore-etc where=$to yes"
cmp /etc/hosts "$to/etc/hosts"
echo "Копия JobId=$id проверена восстановлением в $to"
VERIFY
put "$srv" verify.sh
remote "$srv" 'bash /etc/bacula/demo3/verify.sh'

# Keep a root-owned immutable copy of each completed single-job volume.
remote "$cli" 'set -eu; install -d -m 700 /backup/.protected; for vol in /backup/irpo-*; do test -f "$vol" || exit 1; dst=/backup/.protected/${vol##*/}; if ! test -f "$dst"; then tmp=$(mktemp /backup/.protected/.incoming.XXXXXX); cp --reflink=auto "$vol" "$tmp" && chmod 400 "$tmp" && mv "$tmp" "$dst" || exit 1; fi; chattr +i "$dst"; lsattr "$dst"; done'
