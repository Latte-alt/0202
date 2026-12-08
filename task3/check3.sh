#!/bin/bash
set -uo pipefail
umask 077
bad=0
check() {
  local title=$1
  shift
  if "$@"; then echo "[OK] $title"; else echo "[FAIL] $title"; bad=1; fi
}
role=$(hostname -s | tr A-Z a-z)
domain=au-team.irpo
queue=${QUEUE:-PDF}
gost_site() {
  local site=$1 address=$2 ca=$3 expected=$4 host="$1.$domain" response
  getent ahostsv4 "$address" | awk 'NR==1 {print "Адрес:",$1}' || return 1
  [[ -s $ca ]] || { echo "Отсутствует CA: $ca"; return 1; }
  response=$(printf 'GET / HTTP/1.0\r\nHost: %s\r\nConnection: close\r\n\r\n' "$host" |
    timeout 12 openssl s_client -engine gost -connect "$address:443" -servername "$host" -tls1_2 \
      -cipher GOST2012-GOST8912-GOST8912 -verify_hostname "$host" -verify_return_error -CAfile "$ca" -quiet |
    awk 'NR==1 {print $2}') || return 1
  echo "$host HTTP $response"
  [[ $response == $expected ]]
}
cert() {
  local name=$1 dir=/root/demo3-ca-gost dates begin end
  openssl verify -engine gost -purpose sslserver -verify_hostname "$name" -trusted "$dir/ca.crt" "$dir/$name.crt" || return 1
  dates=$(openssl x509 -in "$dir/$name.crt" -noout -dates) || return 1
  begin=$(date -d "$(sed -n 's/^notBefore=//p' <<< "$dates")" +%s) || return 1
  end=$(date -d "$(sed -n 's/^notAfter=//p' <<< "$dates")" +%s) || return 1
  (( end - begin == 30 * 86400 ))
}
jail() {
  local port
  port=$(sshd -T | awk '$1=="port"{print $2; exit}')
  [[ -n $port && $(fail2ban-client get sshd maxretry) == 3 && $(fail2ban-client get sshd bantime) == 60 ]] || return 1
  fail2ban-client -d 2>/dev/null | grep -w sshd | grep -w port | grep -w "$port" >/dev/null
}
backup() {
  local id path
  id=$(mysql -N demo3_bacula -e "SELECT JobId FROM Job WHERE Name='HQ-SRV-etc' AND Type='B' AND JobStatus='T' AND JobFiles>0 ORDER BY JobId DESC LIMIT 1") || return 1
  [[ $id =~ ^[0-9]+$ ]] || return 1
  echo "Backup JobId=$id"
  mysql -N demo3_bacula -e "SELECT JobId FROM Job WHERE Type='R' AND JobStatus='T' AND JobFiles>0 AND JobId>$id LIMIT 1" | grep -E '^[0-9]+$' || return 1
  for path in /var/tmp/irpo-restore.*/etc/hosts; do
    [[ -f $path ]] && cmp -s /etc/hosts "$path" && { echo "$path"; return 0; }
  done
  return 1
}
volumes() {
  local v flags
  for v in /backup/irpo-*; do
    [[ -s $v ]] || return 1
    flags=$(lsattr -d "/backup/.protected/${v##*/}") || return 1
    [[ ${flags%% *} == *i* ]] && cmp -s "$v" "/backup/.protected/${v##*/}" || return 1
  done
}
case "$role" in
isp)
  log=/root/task3-check.log
  exec > >(tee "$log") 2>&1
  echo "check3: gost-v3"
  date -Is
  check 'nginx' systemctl is-active nginx
  leaf=$(awk '$1=="ssl_certificate" {sub(/;$/,"",$2);print $2;exit}' /etc/nginx/sites-enabled.d/demo3.conf)
  check 'ISP WEB ГОСТ' gost_site web "${ISP_BR:-172.16.2.1}" "${leaf%/*}/ca.crt" 401
  check 'ISP Docker ГОСТ' gost_site docker "${ISP_HQ:-172.16.1.1}" "${leaf%/*}/ca.crt" '2??' 
  target=${BR_SSH_TARGET:-sshuser@172.16.2.2}
  # Stream a read-only checker to BR-SRV. SSH reads the password from the terminal.
  check 'Проверки на BR-SRV, HQ-SRV и HQ-CLI' ssh -o ConnectTimeout=8 -p "${SSH_PORT:-2027}" "$target" 'sudo -n bash -c '\''set -e; f=$(mktemp); trap "rm -f $f" EXIT; cat > "$f"; bash "$f"'\''' < "${BASH_SOURCE[0]}"
  echo "Отчёт: $log"
  ;;
br-srv)
  export ANSIBLE_PYTHON_INTERPRETER=/usr/bin/python3
  cd /etc/ansible || exit 1
  check '1. Импорт и наличие учётных записей CSV в Samba' python3 - <<'PY'
import csv, subprocess
from pathlib import Path
src=Path("/root/demo3-import/users.csv")
with src.open(encoding="utf-8-sig",newline="") as f:
    dialect=csv.Sniffer().sniff(f.readline(),delimiters=",;\t")
    f.seek(0)
    rows=csv.DictReader(f,dialect=dialect)
    def norm(s):
        return "".join(c for c in s.casefold() if c.isalnum())
    aliases={"login","username","samaccountname","userlogin","логин","имяпользователя","accountname","логинпользователя","userprincipalname","upn","учетнаязапись","учётнаязапись"}
    keys=[k for k in rows.fieldnames if norm(k) in aliases]
    columns={norm(k):k for k in rows.fieldnames}
    if not keys and {"firstname","lastname"} <= columns.keys():
        from collections import Counter
        import base64
        def pair(first,last):
            return (first.strip().casefold(),last.strip().casefold())
        found=Counter()
        logins=subprocess.check_output(["samba-tool","user","list"],text=True).splitlines()
        for login in logins:
            output=subprocess.check_output(["samba-tool","user","show",login,"--attributes=givenName,sn"],text=True)
            fields={}
            for line in output.replace("\n ","").splitlines():
                attr,sep,val=line.partition(":")
                if sep and attr.lower() in ("givenname","sn"):
                    fields[attr.lower()]=base64.b64decode(val[1:].strip()).decode() if val.startswith(":") else val.strip()
            if "givenname" in fields and "sn" in fields:
                found[pair(fields["givenname"],fields["sn"])]+=1
        seen=set()
        failed=False
        for line,row in enumerate(rows,2):
            name=pair(row[columns["firstname"]],row[columns["lastname"]])
            if not all(name) or name in seen or found[name]!=1:
                print(f"Строка {line}: совпадений в Samba {found[name]}, повтор в CSV: {name in seen}")
                failed=True
            seen.add(name)
        print("Проверено уникальных пар имя/фамилия:",len(seen))
        raise SystemExit(int(failed or not seen))
    if len(keys)!=1:
        raise SystemExit("Не удалось однозначно определить поля пользователя в CSV")
    key=keys[0]
    expected=set()
    for row in rows:
        value=(row.get(key) or "").strip().casefold()
        if not value: raise SystemExit("Пустой логин в строке "+str(rows.line_num))
        if value.endswith("@au-team.irpo"): value=value.split("@")[0]
        expected.add(value)
actual=subprocess.check_output(["samba-tool","user","list"],text=True).casefold().splitlines()
missing=expected.difference(actual)
print("Логинов в CSV:",len(expected),"отсутствуют:",", ".join(sorted(missing)) or "0")
raise SystemExit(int(not expected or bool(missing)))
PY
  for host in hq-srv hq-cli; do
    alias=$(ansible-inventory -i hosts --list | python3 -c 'import json,sys; h=sys.argv[1]; hosts=json.load(sys.stdin)["_meta"]["hostvars"]; names=[k for k,v in hosts.items() if h in (k.lower().split(".")[0],str(v.get("ansible_host","")).lower().split(".")[0])]; sys.exit("Хост отсутствует или неоднозначен: "+h) if len(names)!=1 else print(names[0])' "$host") || { bad=1; continue; }
    check "7. Отчёт Ansible $host: имя и текущий IP" python3 - "$host" "$alias" <<'PY'
import json,re,subprocess,sys,yaml
from pathlib import Path
h=sys.argv[1]
files=[p for p in Path("PC-INFO").glob("*.yml") if p.stem.lower() in {h,h+".au-team.irpo"}]
if len(files)!=1: raise SystemExit("Ожидается один YAML для "+h)
data=yaml.safe_load(files[0].read_text())
out=subprocess.check_output(["ansible",sys.argv[2],"-i","hosts","-m","setup","-a","filter=ansible_default_ipv4"],text=True)
ip=json.loads(out[out.index("{"):])["ansible_facts"]["ansible_default_ipv4"]["address"]
def values(v):
    if isinstance(v,dict):
        for k,item in v.items(): yield str(k); yield from values(item)
    elif isinstance(v,list):
        for item in v: yield from values(item)
    else: yield str(v)
v=list(values(data))
print(files[0],ip)
raise SystemExit(int(not any(x.lower().split(".")[0]==h for x in v) or ip not in v))
PY
    check "Проверки $host" ansible "$alias" -i hosts -b -m script -a "${BASH_SOURCE[0]}"
  done
  ;;
hq-srv)
  for site in web docker; do check "4. Сертификат $site на 30 дней" cert "$site.$domain"; done
  check '5. atop активен' systemctl is-active atop
  check '5. Интервал 420 секунд' bash -c 'grep -Eq "ExecStart=.* 420'\''?$" /etc/systemd/system/atop.service.d/demo3.conf /etc/systemd/system/atop.service 2>/dev/null && grep -Eq "^(LOG)?INTERVAL=420$" /etc/sysconfig/atop /etc/default/atop 2>/dev/null'
  check '5. Файл мониторинга содержит данные' bash -c 'test -s "/var/log/atop/atop_$(date +%Y%m%d)"'
  check '6. Опубликованная очередь CUPS' lpstat -v "$queue"
  check '8. SSH jail' fail2ban-client status sshd
  check '8. Порт SSH, три ошибки, бан 60 секунд' jail
  check '9. Director и агент' bash -c 'systemctl is-active bacula-dir && systemctl is-active bacula-fd'
  check '9. irpoadmin видит план HQ-SRV-etc' bash -o pipefail -c 'printf ".jobs\n" | timeout 15 bconsole -c /etc/bacula/demo3/irpoadmin.conf | grep -w HQ-SRV-etc'
  check '9. Штатная bconsole подключается к irpo-dir' bash -o pipefail -c 'printf ".jobs\n" | timeout 15 bconsole | grep -w HQ-SRV-etc'
  check '9. План включает /etc' grep -Eq '^[[:space:]]*File[[:space:]]*=[[:space:]]*/etc[[:space:]]*$' /etc/bacula/demo3/dir.conf
  check '9. Копия /etc и результаты ранее выполненного восстановления' backup
  ;;
hq-cli)

  ca=/etc/pki/ca-trust/source/anchors/au-team-demo3-gost.crt
  check 'HQ-CLI WEB ГОСТ' gost_site web "web.$domain" "$ca" 401
  check 'HQ-CLI Docker ГОСТ' gost_site docker "docker.$domain" "$ca" '2??'
  check 'КриптоПро certmgr' test -x /opt/cprocsp/bin/amd64/certmgr
  check '6. PDF назначен по умолчанию' bash -c 'LC_ALL=C lpstat -d | grep -Fx "system default destination: $1"' _ "$queue"
  check '9. Узел хранения' systemctl is-active bacula-sd
  check '9. Тома и идентичные защищённые копии' volumes
  ;;
*) echo "Неизвестная роль: $role"; exit 2;;
esac
echo "[$role] Код результата: $bad"
if [[ $role == isp ]]; then echo '[Вручную] Вход доменного пользователя с паролем CSV, оба сайта в браузере, печать страницы, фактический бан и права irpoadmin.'; fi
exit "$bad"
