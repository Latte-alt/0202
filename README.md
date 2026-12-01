# Задание 3 на ALT Linux 11.1

## Одна команда на весь стенд (пункты 1–8)

Подключи Additional.iso к BR-SRV. На ISP под root вставь:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp all
```

ISP подключается к BR-SRV через проброс порта 2027 на BR-RTR. BR-SRV использует готовый инвентарь Ansible задания 2 и права sudo на HQ-SRV и HQ-CLI. После настройки скрипт проверяет сайты с ISP и HQ-CLI. При ошибке смотри вывод последнего шага и журнал соответствующей машины. Отдельные команды ниже пригодятся для диагностики и повторного запуска конкретного этапа.

Пункт 9 запускается с BR-SRV по разделу Bacula. Вход доменного пользователя и печать страницы проверь с HQ-CLI.

Начинай на готовом стенде задания 2. Команды ниже выполняются в консоли той машины, которая указана в заголовке. Для пунктов 1–8 используется [demo3.sh](task3/demo3.sh).

## Шаг 1. Подготовь четыре машины

На BR-SRV подключи Additional.iso через Proxmox → BR-SRV → Оборудование → CD/DVD → выбрать ISO. Внутри должны быть import.sh, users.csv и каталог playbook. Команды запуска выполняй под root. Каждая строка запуска сама получает актуальный скрипт из GitHub.

На ISP проверь пробросы из задания 2:

```bash
curl -I http://172.16.1.2:8080
curl -I http://172.16.2.2:8080
```

Оба адреса должны ответить по HTTP. При тайм-ауте сначала проверь приложение и проброс 8080 на соответствующем маршрутизаторе.

### Переход на ГОСТ для уже настроенного стенда

Под root выполни одну и ту же команду **сначала на HQ-SRV, затем на HQ-CLI, последней на ISP**.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/gost3.sh -o /root/gost3.sh && bash /root/gost3.sh
```

- **HQ-SRV** выпускает ГОСТ CA и сертификаты для web и docker на 30 дней. Повторный запуск сохраняет действующий CA и перевыпускает просроченные, повреждённые или не подходящие к ключу сертификаты.
- **HQ-CLI** устанавливает корневой ГОСТ-сертификат в системное хранилище. Для открытия сайтов нужен браузер с настроенной поддержкой ГОСТ.
- **ISP** переключает оба сайта, сохраняет настройки прокси и проверяет два TLS-подключения. При сбое автоматически возвращает прежний конфиг. Повторный запуск получает текущие сертификаты с HQ-SRV.

Скрипту нужны пакет openssl-gost-engine из репозиториев ALT и доступ по SSH, настроенный в задании 3. После переключения открой оба сайта с HQ-CLI. Основной сценарий `demo3.sh isp 3` заново настраивает RSA, поэтому для обновления ГОСТ повторяй команду выше. Общая автоматическая проверка рассчитана на исходную RSA-конфигурацию, для ГОСТ используй вывод проверки на ISP и браузер.

## Шаг 2. HQ-SRV — центр сертификации, мониторинг, принтер и защита SSH

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-srv 3
```

Скрипт выпускает сертификаты обоих сайтов на 30 дней, включает сбор atop каждые 420 секунд, публикует очередь PDF и настраивает блокировку после трёх ошибок входа на 60 секунд. Проверь:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-srv check
```

Если снова появился FAIL, посмотри последние строки:

```bash
tail -n 25 /root/demo_hq-srv_task3.log
```

Смотри команду после `command:` и сообщение перед ней. Например, если остановился CUPS, после исправления причины повтори `bash /root/demo3.sh hq-srv cups`, затем запусти `bash /root/demo3.sh hq-srv fail2ban`. Если ошибка в сертификатах, повторяется отдельно `bash /root/demo3.sh hq-srv ca`.

## Шаг 3. BR-SRV — импорт пользователей с ISO

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh br-srv import
samba-tool user list
```

Выбери учётную запись из users.csv и проверь её атрибуты командой `samba-tool user show ИМЯ`, подставив логин. На HQ-CLI выйди из текущего сеанса и войди этим доменным пользователем с паролем из его строки CSV. При ошибке импорта открой на BR-SRV `less /root/demo3-import/import.log`. Там могут быть пароли.

## Шаг 4. ISP — оба сайта через HTTPS

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp 3 && bash /root/demo3.sh isp check
```

ISP получает сертификаты с HQ-SRV через SSH на порту 2027 и запускает nginx. Для web ожидается запрос пароля, для docker — ответ приложения. Если SSH сообщает об ошибке доступа, на ISP проверь `ssh -p 2027 sshuser@172.16.1.2`, а после входа — `sudo -n true`. Обе команды должны завершиться успешно.

## Шаг 5. HQ-CLI — доверие сайтам и печать

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-cli 3 && bash /root/demo3.sh hq-cli check
```

1. Перезапусти браузер и открой `https://web.au-team.irpo`. Введи логин `WEB` и пароль `пароль из задания`. Должно открыться приложение HQ-SRV.
2. Открой `https://docker.au-team.irpo`. Должно открыться testapp. На обоих сайтах проверь отсутствие предупреждения о сертификате. Если curl проходит проверку, а браузер использует отдельное хранилище, импортируй в его доверенные центры сертификации файл `/etc/pki/ca-trust/source/anchors/au-team-demo3.crt`.
3. Выполни `lpstat -d`. Очередь по умолчанию — PDF. Отправь страницу командой `echo 'Test HQ-CLI' | lp`. На HQ-SRV проверь `lpstat -W completed -o PDF` и выходной каталог, указанный параметром Out в настройках cups-pdf.

## Пункт 7. BR-SRV — инвентаризация через Ansible

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh br-srv ansible && bash /root/demo3.sh br-srv check
cat /etc/ansible/PC-INFO/*.yml
```

Ожидаются два отчёта, по одному на HQ-SRV и HQ-CLI. Сверь имя и IP каждого с выводом `hostname` и `ip -br -4 addr` на самой машине. Если скрипт вывел несколько плейбуков, выбери файл инвентаризации с ISO и передай его полный путь через переменную PLAYBOOK.

## Пункт 8. HQ-SRV — защита SSH через Fail2ban

Общий запуск с ISP уже включает этот пункт. На HQ-SRV проверь состояние защиты:

```bash
fail2ban-client status sshd
fail2ban-client get sshd maxretry
fail2ban-client get sshd bantime
```

Ожидается активная группа sshd, 3 попытки и блокировка на 60 секунд. Если нужно выполнить настройку отдельно, на HQ-SRV под root вставь одну строку:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-srv fail2ban
```

## Пункт 9. Bacula 13

**Первый и повторный запуск.** В Proxmox открой консоль **BR-SRV**, войди под `root` и скопируй строку целиком. Она скачивает текущую версию из ветки `main` и сразу запускает её.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/bacula-lab.sh -o /root/bacula-lab.sh && bash /root/bacula-lab.sh
```

**Если на HQ-SRV упал `bacula-dir.service`**, сначала с BR-SRV получи состояние службы и журнал. Команда ничего не перезапускает:

```bash
cd /etc/ansible && ansible hq-srv -i hosts -b -m shell -a 'systemctl status bacula-dir --no-pager -l; journalctl -b -u bacula-dir -n 40 --no-pager -o cat'
```

Если видишь `MyCatalog`, `Database=bacula` и `-t -c /etc/bacula/bacula-dir.conf`, исправь предварительную проверку на уже настроенном стенде. На BR-SRV выполни:

```bash
cd /etc/ansible && ansible hq-srv -i hosts -b -m shell -a 'set -e; bacula-dir -t -c /etc/bacula/demo3/dir.conf; mkdir -p /etc/systemd/system/bacula-dir.service.d; printf "[Service]\nExecStartPre=\nExecStartPre=/usr/sbin/bacula-dir -t -c /etc/bacula/demo3/dir.conf\n" > /etc/systemd/system/bacula-dir.service.d/zz-demo3-pre.conf; systemctl daemon-reload; systemctl restart bacula-dir; systemctl is-active bacula-dir'
```

После `active` повтори основную команду пункта 9 для создания и проверки копии.

Ищи первую ошибку процесса Bacula перед сообщением systemd о завершении службы. Строка MYSQL_OPT_RECONNECT сама по себе причину остановки не устанавливает.

**Если прошлый запуск остановился на «Не найдена схема mysql.sql Bacula»**, повтори команду выше. Обновлённый скрипт ищет средство создания таблиц в установленных RPM на HQ-SRV и проверяет каталог перед продолжением. Задания 1–8 повторять не требуется.

Введи пароль irpoadmin из задания. Нужны работающий инвентарь Ansible для HQ-SRV и HQ-CLI, доступ к пакетам ALT и локальный административный доступ root к MariaDB на HQ-SRV через mysql. Скрипт выделяет каталог demo3_bacula, настраивает Director и агент на HQ-SRV, службу хранения в /backup на HQ-CLI и ежедневный план для /etc. Пул irpo и ACL консоли irpoadmin задают область администрирования. На этапе проверки выполняется полная копия и восстановление /etc/hosts в отдельный каталог. После проверки том копируется в /backup/.protected с атрибутом immutable. Это защита копии от изменения обычным процессом, root на хранилище может снять атрибут. Новые тома попадают в защищённый каталог при повторном запуске сценария. Для отчёта сохрани JobId, путь восстановления и вывод lsattr. Проверка на реальных ВМ требуется.

## Проверка всего задания 3

На ISP под root после установки Bacula выполни одну строку:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

При старте появится `check3: csv-names-v2`. Если проверка сообщает номер строки и 0 совпадений, в Samba не найдена соответствующая пара имени и фамилии. При ошибке достаточно сохранить первые строки диагностики пункта 1. При запросе SSH введи пароль sshuser на BR-SRV. ISP использует установленный /root/demo3.sh для проверки прокси и через BR-SRV проверяет обе машины HQ. Необходимы CSV импорта на BR-SRV и готовая копия Bacula с тестовым восстановлением. Итоговый журнал — /root/task3-check.log на ISP. Код 0 означает успех автоматических проверок. Для входа в графический сеанс, браузера, печати, блокировки SSH и проверки прав Bacula смотри [ручные проверки](#ручные-проверки-для-сдачи). Проверка Bacula читает каталог заданий и сравнивает ранее восстановленный hosts с текущим файлом.

### Если в пункте 1 нет совпадения для строки 299

В консоли **BR-SRV** под `root` скопируй строку ниже. Она покажет имя и фамилию из последней записи CSV и наличие переноса в конце файла. Пароль не выводится.

```bash
p=/root/demo3-import/users.csv; if [ -r "$p" ]; then tail -n 1 "$p" | cut -d ';' -f 1,2; if [ "$(tail -c 1 "$p" | wc -l)" -eq 1 ]; then echo 'Перенос в конце файла: есть'; else echo 'Перенос в конце файла: нет'; fi; else echo 'CSV не найден. Проверь, что открыта консоль BR-SRV под root.'; fi
```

**Если переноса нет и проверка показала 0 совпадений для последней записи**, на BR-SRV под root выполни одну строку. Она создаст временный CSV с заголовком и последним пользователем, добавит перенос и запустит исходный импорт в отдельном каталоге. Исходный CSV останется на месте.

```bash
(set -e; umask 077; src=/root/demo3-import; tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT; cp "$src/import.sh" "$tmp/import.sh"; bash -n "$tmp/import.sh"; { head -n 1 "$src/users.csv"; printf '%s\n' "$(tail -n 1 "$src/users.csv")"; } > "$tmp/users.csv"; cd "$tmp"; bash ./import.sh "$tmp/users.csv" > /root/demo3-last-import.log 2>&1 && echo 'Импорт завершился. Проверь пункт 1 с ISP.')
```

Затем повтори проверку задания с ISP. Если импорт завершится с ошибкой, журнал лежит на BR-SRV в `/root/demo3-last-import.log`. Журнал может содержать пароль, поэтому целиком его не отправляй.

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
