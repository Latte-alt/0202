# Задание 3

## Одна команда на весь стенд (пункты 1–9)

Подключи Additional.iso к BR-SRV. На ISP под root вставь:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp all
```

Это единственная команда для обычного запуска. Команды по отдельным машинам ниже нужны для диагностики. Повторный запуск шага `isp 3` вернёт прокси к промежуточной конфигурации RSA.

**Сертификаты и браузер.** HQ-SRV выпускает корневой ГОСТ-сертификат на 30 дней с параметрами TCB и два сертификата на 30 дней с параметрами A для web.au-team.irpo и docker.au-team.irpo. Файлы центра сертификации находятся в `/root/demo3-ca-gost`. ISP получает сертификаты сайтов и их ключи по SSH и проверяет оба подключения по TLS 1.2.

Если КриптоПро CSP ещё не установлен и на Additional.iso нет установщика, скачай на HQ-CLI архив КриптоПро CSP для Linux x64 (RPM) с [сайта производителя](https://cryptopro.ru/products/csp). Сохрани его под root как `/root/demo3-csp.tgz`. Например, из папки загрузки выполни `sudo install -m 600 linux-amd64.tgz /root/demo3-csp.tgz`, подставив настоящее имя файла. Оставь архив упакованным. Общая команда на ISP установит CSP и добавит корневой сертификат в системное хранилище, mRoot КриптоПро и uRoot обычного пользователя `user` на HQ-CLI. cptools и отдельный браузерный плагин для этого не требуются. Если архива на HQ-CLI нет, скрипт также ищет его на ISO подключённом к BR-SRV. Образ по-прежнему нужен для остальных файлов задания.

### Повторить только импорт ГОСТ CA в профиль браузера HQ-CLI

Если остальной стенд уже настроен, на HQ-CLI открой терминал прямо из графического сеанса пользователя браузера (не root). Команда проверяет импорт по отпечатку сертификата и не трогает остальные задания:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o ~/demo3.sh && bash ~/demo3.sh hq-cli gost_user
```

При запуске из графического сеанса используется текущий пользователь. При автоматическом запуске от root используется `user` (можно задать GOST_BROWSER_USER). Если проверка отпечатка не прошла, пришли вывод команды; если прошла, но браузер не открывает сайт, пришли точный код ошибки браузера. Полностью перезапусти Яндекс Браузер; если поддержка ГОСТ отключена, включи её в `browser://settings/system`.

После завершения перезапусти браузер с поддержкой ГОСТ на HQ-CLI. Открой `https://web.au-team.irpo` и войди под WEB. Затем открой `https://docker.au-team.irpo` — должно появиться testapp. Проверь, что браузер доверяет сертификату на обоих сайтах.

ISP подключается к BR-SRV через проброс порта 2027 на BR-RTR. BR-SRV использует готовый инвентарь Ansible задания 2 и права sudo на HQ-SRV и HQ-CLI. После настройки скрипт проверяет сайты с ISP и HQ-CLI. При ошибке смотри вывод последнего шага и журнал соответствующей машины. Отдельные команды ниже пригодятся для диагностики и повторного запуска конкретного этапа.

Общий запуск проверяет исходный HTTPS, выпускает ГОСТ-сертификаты и проверяет подключения к обоим сайтам по ГОСТ перед настройкой Bacula. Когда на ISP появится запрос, введи пароль irpoadmin из задания. Скрипт проверит копию восстановлением /etc/hosts. Вход доменного пользователя и печать страницы проверь с HQ-CLI.

### Если установка остановилась на ГОСТ

На HQ-CLI под root проверь установщик КриптоПро. Для скрипта нужен исходный архив для Linux x64 (RPM), сохранённый как `/root/demo3-csp.tgz`. Если уже установлен КриптоПро и есть `certmgr`, архив не нужен. Одиночный RPM нельзя переименовать в TGZ.

```bash
if test -x /opt/cprocsp/bin/amd64/certmgr; then echo 'certmgr установлен'; else tar -tf /root/demo3-csp.tgz >/dev/null && echo 'Архив читается'; fi
```

Если вывод содержит `Error: the following packages are missing:`, открой **HQ-CLI под root** и скопируй команду ниже. Она покажет названия пакетов после последнего такого сообщения.

```bash
awk 'tolower($0) ~ /the following packages are missing/ {left=16; out=""} left>0 {out=out $0 ORS; left--} END {printf "%s",out}' /root/demo_hq-cli_task3.log
```

Если не хватает `lsb-cprocsp-rdr`, `lsb-cprocsp-kc1`, `lsb-cprocsp-capilite` или `cprocsp-curl`, проверь состав архива на HQ-CLI:

```bash
tar -tf /root/demo3-csp.tgz | grep -E '(lsb-cprocsp-(rdr|kc1|capilite)|cprocsp-curl).*\.rpm, на ISP под root выведи сообщения из последнего этапа ГОСТ. Пришли строки с именем хоста и сообщением ошибки.

```bash
awk '/=== br-srv gost ===/{out=""} /FAILED!|UNREACHABLE!|tar: |error [0-9]+ at|[Ee]rror:|\[FAIL\]/{if ($0 !~ /command: \(/) out=out substr($0,1,250) "\n"} END{printf "%s",out}' /root/demo_isp_task3.log | tail -n 20
```

## Проверить сайты и задание с ISP

Под root на ISP скопируй строку. В выводе найди ISP WEB, ISP Docker, HQ-CLI WEB и HQ-CLI Docker. WEB ожидает HTTP 401 до ввода пароля, Docker — HTTP 2xx. Журнал на ISP: /root/task3-check.log.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

## Проверка браузера на HQ-CLI

Открой терминал на HQ-CLI под root и скопируй команду. Она проверит оба сайта с клиента и наличие certmgr. Для диагностики браузера нужны строки с адресами, HTTP, HQ-CLI WEB, HQ-CLI Docker и КриптоПро.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

### КриптоПро и браузер на HQ-CLI

Если обе проверки OpenSSL успешны, а браузер показывает ERR_SSL_VERSION_OR_CIPHER_MISMATCH, выполни в терминале обычного пользователя HQ-CLI:

```bash
rpm -qa | grep -Ei 'yandex-browser|lsb-cprocsp.*(curl|capilite|kc1)'
if [ -x /opt/cprocsp/bin/amd64/curl ]; then
  for host in web docker; do
    /opt/cprocsp/bin/amd64/curl -sS --max-time 12 -o /dev/null -w "$host HTTP %{http_code}\\n" "https://$host.au-team.irpo/"
  done
else
  echo 'curl КриптоПро отсутствует'
fi
```

## Повторить только Bacula

На BR-SRV под root выполни команду и введи пароль irpoadmin из задания. При вводе символы скрыты.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/bacula-lab.sh -o /root/bacula-lab.sh && grep -Fq -- '-e ansible_python_interpreter=/usr/bin/python3' /root/bacula-lab.sh && bash /root/bacula-lab.sh
```

## Ручные проверки для сдачи

### 1. Вход доменного пользователя на HQ-CLI

1. На BR-SRV под root выполни `samba-tool user list` и найди логин пользователя из CSV. Если неясно, кому принадлежит логин, выполни `samba-tool user show ИМЯ_ПОЛЬЗОВАТЕЛЯ --attributes=sAMAccountName,givenName,sn`.
2. В Proxmox открой графическую консоль HQ-CLI. На экране входа выбери «Другой пользователь» и введи `ЛОГИН@au-team.irpo` и пароль этого пользователя из CSV.
3. После входа открой терминал и выполни `id` и `whoami`. Для отчёта сфотографируй вывод уже после входа.

### 2–4. Оба сайта в браузере на HQ-CLI

1. Открой приватное окно браузера и перейди на [web.au-team.irpo](https://web.au-team.irpo/). Должен появиться запрос логина и пароля. Введи `WEB` и пароль из методички. После входа должно открыться приложение HQ-SRV без предупреждения о сертификате.
2. Открой [docker.au-team.irpo](https://docker.au-team.irpo/). Должен открыться testapp без запроса Basic-аутентификации и предупреждения о сертификате.
3. Сохрани скриншоты двух открытых страниц с адресной строкой. Для проверки сертификата нажми на значок слева от адреса и посмотри издателя и срок.

### 6. Печать PDF с HQ-CLI

На HQ-CLI в терминале графического сеанса пользователя выполни:

```bash
lpstat -d && printf 'Проверка печати из HQ-CLI\n' | lp
```

По умолчанию должна быть очередь `PDF`. На HQ-SRV выполни `lpstat -W completed -o PDF` и найди номер задания. Открой получившийся PDF на HQ-SRV. Если не знаешь, куда CUPS его сохранил, посмотри параметр `Out` командой `grep -i '^Out' /etc/cups/cups-pdf.conf`. Для отчёта сохрани номер задания и скриншот PDF с текстом.

#### Если в Desktop нет PDF

Запусти проверку на **HQ-SRV под root**. Если `Out` задан как `${HOME}/Desktop`, это рабочий стол учётной записи, под которой сервер обработал задание. Для сетевого задания от пользователя, которого сервер не смог сопоставить с локальной учётной записью, проверь также `AnonDirName`.

```bash
lpstat -o PDF; lpstat -W completed -o PDF | tail -n 10; grep -Ei '^[[:space:]]*(#?[[:space:]]*)?(Out|AnonDirName)[[:space:]]' /etc/cups/cups-pdf.conf; find /home /root /var/spool/cups-pdf /var/lib/cups-pdf -type f -iname '*.pdf' -mmin -60 -printf '%TY-%Tm-%Td %TH:%TM %p\n' 2>/dev/null | sort
```

Если задание завершилось, а файла нет и в этих каталогах, посмотри сообщения CUPS на HQ-SRV сразу после отправки теста:

```bash
journalctl -u cups -n 40 --no-pager; tail -n 40 /var/log/cups/error_log /var/log/cups/cups-pdf_log 2>/dev/null
```

### 8. Реальная блокировка SSH на HQ-SRV

1. Оставь открытой консоль **HQ-SRV в Proxmox** и проверь `fail2ban-client status sshd`. Тест выполняй с HQ-CLI, чтобы видеть его адрес отдельно.
2. На HQ-CLI запусти команду ниже трижды. Каждый раз введи один неправильный пароль и дождись завершения SSH.

```bash
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 -o ConnectTimeout=5 -p 2027 sshuser@192.168.0.2
```

3. Сразу после третьей попытки на HQ-SRV снова выполни `fail2ban-client status sshd`. Адрес HQ-CLI должен быть в `Banned IP list`. Сохрани скриншот. Через минуту проверь, что адрес исчез.

### Если не входит irpoadmin

`irpoadmin` — учётная запись консоли Bacula. Открывай её из терминала HQ-SRV под root с отдельным профилем. Пароль хранится в профиле и при входе обычно не запрашивается.

```bash
systemctl is-active bacula-dir && printf '.jobs\nquit\n' | bconsole -c /etc/bacula/demo3/irpoadmin.conf
```

Ожидается `active` и список с `HQ-SRV-etc`. Если директор остановлен, посмотри последние строки журнала на HQ-SRV:

```bash
journalctl -u bacula-dir -n 25 --no-pager
```

Если директор активен, а профиль отсутствует или Bacula сообщает об ошибке аутентификации, повтори [настройку только Bacula](#повторить-только-bacula) на BR-SRV. Введи нужный пароль `irpoadmin` из задания. Скрипт заново запишет пароль в конфигурацию директора и профиль консоли, затем проверит резервное копирование и восстановление. После этого снова запусти проверку на HQ-SRV.

### 9. Доступ irpoadmin и восстановление Bacula

На HQ-SRV под root открой консоль Bacula с профилем `irpoadmin`:

```bash
bconsole -c /etc/bacula/demo3/irpoadmin.conf
```

Внутри введи по очереди:

```text
.jobs
list jobs
quit
```

В списке заданий должен быть план `HQ-SRV-etc`. Для отчёта сохрани ID успешной копии и ID восстановления. Если вывод установки уже закрыт, на **HQ-SRV под root** выполни:

```bash
for f in /var/tmp/irpo-restore.*/etc/hosts; do [ -f "$f" ] || continue; printf '%s\n' "$f"; if cmp -s /etc/hosts "$f"; then echo 'Файлы совпадают'; else echo 'Файлы различаются'; fi; done
```

Команда покажет полный путь и результат сравнения для каждого найденного файла. Если вывод пустой, в этих каталогах нет сохранённого восстановленного файла.

 На HQ-CLI покажи защиту тома командой `lsattr /backup/.protected/irpo-*`. Буква `i` в атрибутах подтверждает защиту файла от изменения.

## Что приложить к отчёту

Сохрани документ как **ФамилияУчастникаЗадание3**. Приложи вход доменного пользователя, оба HTTPS-сайта, параметры atop и fail2ban, результат печати, два YAML-отчёта, пул irpo и консоль irpoadmin, узел HQ-CLI с путём /backup и успешную операцию с содержимым точки восстановления. Фактические результаты появятся после выполнения на стенде.


[Справочник по скрипту и параметрам стенда](task3/README.md) · [Материалы задания 1](docs/00-start.md)

```

Если нужных RPM нет, скачай **полный дистрибутив КриптоПро CSP для Linux x64 (RPM)** или возьми тот же архив, который успешно установился на другом стенде. Сохрани его на HQ-CLI под именем `/root/demo3-csp.tgz` и повтори запуск с ISP. Если все RPM на месте, проверь, лежат ли они рядом с выбранным `install.sh` внутри архива.

Если установка снова остановится по другой причине, на ISP под root выведи сообщения из последнего этапа ГОСТ. Пришли строки с именем хоста и сообщением ошибки.

```bash
awk '/=== br-srv gost ===/{out=""} /FAILED!|UNREACHABLE!|tar: |error [0-9]+ at|[Ee]rror:|\[FAIL\]/{if ($0 !~ /command: \(/) out=out substr($0,1,250) "\n"} END{printf "%s",out}' /root/demo_isp_task3.log | tail -n 20
```

## Проверить сайты и задание с ISP

Под root на ISP скопируй строку. В выводе найди ISP WEB, ISP Docker, HQ-CLI WEB и HQ-CLI Docker. WEB ожидает HTTP 401 до ввода пароля, Docker — HTTP 2xx. Журнал на ISP: /root/task3-check.log.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

## Проверка браузера на HQ-CLI

Открой терминал на HQ-CLI под root и скопируй команду. Она проверит оба сайта с клиента и наличие certmgr. Для диагностики браузера нужны строки с адресами, HTTP, HQ-CLI WEB, HQ-CLI Docker и КриптоПро.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

### КриптоПро и браузер на HQ-CLI

Если обе проверки OpenSSL успешны, а браузер показывает ERR_SSL_VERSION_OR_CIPHER_MISMATCH, выполни в терминале обычного пользователя HQ-CLI:

```bash
rpm -qa | grep -Ei 'yandex-browser|lsb-cprocsp.*(curl|capilite|kc1)'
if [ -x /opt/cprocsp/bin/amd64/curl ]; then
  for host in web docker; do
    /opt/cprocsp/bin/amd64/curl -sS --max-time 12 -o /dev/null -w "$host HTTP %{http_code}\\n" "https://$host.au-team.irpo/"
  done
else
  echo 'curl КриптоПро отсутствует'
fi
```

## Повторить только Bacula

На BR-SRV под root выполни команду и введи пароль irpoadmin из задания. При вводе символы скрыты.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/bacula-lab.sh -o /root/bacula-lab.sh && grep -Fq -- '-e ansible_python_interpreter=/usr/bin/python3' /root/bacula-lab.sh && bash /root/bacula-lab.sh
```

## Ручные проверки для сдачи

### 1. Вход доменного пользователя на HQ-CLI

1. На BR-SRV под root выполни `samba-tool user list` и найди логин пользователя из CSV. Если неясно, кому принадлежит логин, выполни `samba-tool user show ИМЯ_ПОЛЬЗОВАТЕЛЯ --attributes=sAMAccountName,givenName,sn`.
2. В Proxmox открой графическую консоль HQ-CLI. На экране входа выбери «Другой пользователь» и введи `ЛОГИН@au-team.irpo` и пароль этого пользователя из CSV.
3. После входа открой терминал и выполни `id` и `whoami`. Для отчёта сфотографируй вывод уже после входа.

### 2–4. Оба сайта в браузере на HQ-CLI

1. Открой приватное окно браузера и перейди на [web.au-team.irpo](https://web.au-team.irpo/). Должен появиться запрос логина и пароля. Введи `WEB` и пароль из методички. После входа должно открыться приложение HQ-SRV без предупреждения о сертификате.
2. Открой [docker.au-team.irpo](https://docker.au-team.irpo/). Должен открыться testapp без запроса Basic-аутентификации и предупреждения о сертификате.
3. Сохрани скриншоты двух открытых страниц с адресной строкой. Для проверки сертификата нажми на значок слева от адреса и посмотри издателя и срок.

### 6. Печать PDF с HQ-CLI

На HQ-CLI в терминале графического сеанса пользователя выполни:

```bash
lpstat -d && printf 'Проверка печати из HQ-CLI\n' | lp
```

По умолчанию должна быть очередь `PDF`. На HQ-SRV выполни `lpstat -W completed -o PDF` и найди номер задания. Открой получившийся PDF на HQ-SRV. Если не знаешь, куда CUPS его сохранил, посмотри параметр `Out` командой `grep -i '^Out' /etc/cups/cups-pdf.conf`. Для отчёта сохрани номер задания и скриншот PDF с текстом.

#### Если в Desktop нет PDF

Запусти проверку на **HQ-SRV под root**. Если `Out` задан как `${HOME}/Desktop`, это рабочий стол учётной записи, под которой сервер обработал задание. Для сетевого задания от пользователя, которого сервер не смог сопоставить с локальной учётной записью, проверь также `AnonDirName`.

```bash
lpstat -o PDF; lpstat -W completed -o PDF | tail -n 10; grep -Ei '^[[:space:]]*(#?[[:space:]]*)?(Out|AnonDirName)[[:space:]]' /etc/cups/cups-pdf.conf; find /home /root /var/spool/cups-pdf /var/lib/cups-pdf -type f -iname '*.pdf' -mmin -60 -printf '%TY-%Tm-%Td %TH:%TM %p\n' 2>/dev/null | sort
```

Если задание завершилось, а файла нет и в этих каталогах, посмотри сообщения CUPS на HQ-SRV сразу после отправки теста:

```bash
journalctl -u cups -n 40 --no-pager; tail -n 40 /var/log/cups/error_log /var/log/cups/cups-pdf_log 2>/dev/null
```

### 8. Реальная блокировка SSH на HQ-SRV

1. Оставь открытой консоль **HQ-SRV в Proxmox** и проверь `fail2ban-client status sshd`. Тест выполняй с HQ-CLI, чтобы видеть его адрес отдельно.
2. На HQ-CLI запусти команду ниже трижды. Каждый раз введи один неправильный пароль и дождись завершения SSH.

```bash
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 -o ConnectTimeout=5 -p 2027 sshuser@192.168.0.2
```

3. Сразу после третьей попытки на HQ-SRV снова выполни `fail2ban-client status sshd`. Адрес HQ-CLI должен быть в `Banned IP list`. Сохрани скриншот. Через минуту проверь, что адрес исчез.

### Если не входит irpoadmin

`irpoadmin` — учётная запись консоли Bacula. Открывай её из терминала HQ-SRV под root с отдельным профилем. Пароль хранится в профиле и при входе обычно не запрашивается.

```bash
systemctl is-active bacula-dir && printf '.jobs\nquit\n' | bconsole -c /etc/bacula/demo3/irpoadmin.conf
```

Ожидается `active` и список с `HQ-SRV-etc`. Если директор остановлен, посмотри последние строки журнала на HQ-SRV:

```bash
journalctl -u bacula-dir -n 25 --no-pager
```

Если директор активен, а профиль отсутствует или Bacula сообщает об ошибке аутентификации, повтори [настройку только Bacula](#повторить-только-bacula) на BR-SRV. Введи нужный пароль `irpoadmin` из задания. Скрипт заново запишет пароль в конфигурацию директора и профиль консоли, затем проверит резервное копирование и восстановление. После этого снова запусти проверку на HQ-SRV.

### 9. Доступ irpoadmin и восстановление Bacula

На HQ-SRV под root открой консоль Bacula с профилем `irpoadmin`:

```bash
bconsole -c /etc/bacula/demo3/irpoadmin.conf
```

Внутри введи по очереди:

```text
.jobs
list jobs
quit
```

В списке заданий должен быть план `HQ-SRV-etc`. Для отчёта сохрани ID успешной копии и ID восстановления. Если вывод установки уже закрыт, на **HQ-SRV под root** выполни:

```bash
for f in /var/tmp/irpo-restore.*/etc/hosts; do [ -f "$f" ] || continue; printf '%s\n' "$f"; if cmp -s /etc/hosts "$f"; then echo 'Файлы совпадают'; else echo 'Файлы различаются'; fi; done
```

Команда покажет полный путь и результат сравнения для каждого найденного файла. Если вывод пустой, в этих каталогах нет сохранённого восстановленного файла.

 На HQ-CLI покажи защиту тома командой `lsattr /backup/.protected/irpo-*`. Буква `i` в атрибутах подтверждает защиту файла от изменения.

## Что приложить к отчёту

Сохрани документ как **ФамилияУчастникаЗадание3**. Приложи вход доменного пользователя, оба HTTPS-сайта, параметры atop и fail2ban, результат печати, два YAML-отчёта, пул irpo и консоль irpoadmin, узел HQ-CLI с путём /backup и успешную операцию с содержимым точки восстановления. Фактические результаты появятся после выполнения на стенде.


[Справочник по скрипту и параметрам стенда](task3/README.md) · [Материалы задания 1](docs/00-start.md)
