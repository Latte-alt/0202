# Демоэкзамен 09.02.06 — Задание 3 (ALT Linux 11.1)

## Проверить сайты и задание с ISP

Под root на ISP скопируй строку. В выводе найди ISP WEB, ISP Docker, HQ-CLI WEB и HQ-CLI Docker. WEB ожидает HTTP 401 до ввода пароля, Docker — HTTP 2xx. Журнал на ISP: /root/task3-check.log.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/e8e4c71d7e3d004801e832ecf6376404babe44d3/task3/check3.sh -o /root/check3.sh && bash /root/check3.sh
```

## Одна команда на весь стенд (пункты 1–9)

Подключи Additional.iso к BR-SRV. На ISP под root вставь:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/52cefa2f89c64404792c6b337266e94e6b357440/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp all
```

Это единственная команда для обычного запуска. Команды по отдельным машинам ниже нужны для диагностики. Повторный запуск шага `isp 3` вернёт прокси к промежуточной конфигурации RSA.

**Сертификаты и браузер.** HQ-SRV выпускает корневой ГОСТ-сертификат на 30 дней с параметрами TCB и два сертификата на 30 дней с параметрами A для web.au-team.irpo и docker.au-team.irpo. Файлы центра сертификации находятся в `/root/demo3-ca-gost`. ISP получает сертификаты сайтов и их ключи по SSH и проверяет оба подключения по TLS 1.2.

Если КриптоПро CSP ещё не установлен и на Additional.iso нет установщика, скачай на HQ-CLI архив КриптоПро CSP для Linux x64 (RPM) с [сайта производителя](https://cryptopro.ru/products/csp). Сохрани его под root как `/root/demo3-csp.tgz`. Например, из папки загрузки выполни `sudo install -m 600 linux-amd64.tgz /root/demo3-csp.tgz`, подставив настоящее имя файла. Оставь архив упакованным. Общая команда на ISP установит CSP и добавит корневой сертификат в системное хранилище, mRoot КриптоПро и uRoot обычного пользователя `user` на HQ-CLI. cptools и отдельный браузерный плагин для этого не требуются. Если архива на HQ-CLI нет, скрипт также ищет его на ISO подключённом к BR-SRV. Образ по-прежнему нужен для остальных файлов задания.

### Повторить только импорт ГОСТ CA в профиль браузера HQ-CLI

Если остальной стенд уже настроен, на HQ-CLI под root скопируй одну строку. Она не перевыпускает сертификаты и не трогает остальные задания:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/52cefa2f89c64404792c6b337266e94e6b357440/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-cli gost_user
```

По умолчанию сертификат устанавливается в uRoot пользователя `user`. Для другого уже существующего пользователя укажи `GOST_BROWSER_USER=логин bash /root/demo3.sh hq-cli gost_user`. Полностью перезапусти Яндекс Браузер; если поддержка ГОСТ отключена, включи её в `browser://settings/system`.

После завершения перезапусти браузер с поддержкой ГОСТ на HQ-CLI. Открой `https://web.au-team.irpo` и войди под WEB. Затем открой `https://docker.au-team.irpo` — должно появиться testapp. Проверь, что браузер доверяет сертификату на обоих сайтах.

ISP подключается к BR-SRV через проброс порта 2027 на BR-RTR. BR-SRV использует готовый инвентарь Ansible задания 2 и права sudo на HQ-SRV и HQ-CLI. После настройки скрипт проверяет сайты с ISP и HQ-CLI. При ошибке смотри вывод последнего шага и журнал соответствующей машины. Отдельные команды ниже пригодятся для диагностики и повторного запуска конкретного этапа.

Общий запуск проверяет исходный HTTPS, выпускает ГОСТ-сертификаты и проверяет подключения к обоим сайтам по ГОСТ перед настройкой Bacula. Когда на ISP появится запрос, введи пароль irpoadmin из задания. Скрипт проверит копию восстановлением /etc/hosts. Вход доменного пользователя и печать страницы проверь с HQ-CLI.

Продолжение подхода [demo0202](https://github.com/altlinuxPROsto/demo0202): одна команда на машину, отдельные подшаги, проверки и отчёты. Скрипт не изменяет Задания 1 и 2, адреса, маршрутизацию, Docker, базу данных или историю команд. Исходный репозиторий не изменён.

## 1. Подготовка

- Задание 2 должно быть выполнено: Samba DC на BR-SRV, HQ-CLI в домене, оба сайта, DNS, пробросы портов 8080 и 2027, Ansible и доступ sshuser с sudo без пароля на HQ-SRV.
- Подключить Additional.iso к BR-SRV. В нём должны быть оригинальные import.sh, users.csv и папка playbook. Содержимое ISO не предоставлено автору скрипта; интерфейс импорта и результаты плейбука надо сверить с реальными файлами.
- Выполняй команды быстрого запуска под root на указанной машине.
- Если имя машины отличается от роли, скрипт остановится. Только после проверки машины можно добавить `ALLOW_ROLE_MISMATCH=1`.

## 2. Поэтапный запуск для диагностики

### Запуск напрямую из GitHub

На каждой машине войти под root (`su -`) и выполнить соответствующую команду. При работающем интернете скачивать скрипт вручную не нужно. Перед запуском на учебном стенде проверьте содержимое скрипта и сделайте снимки ВМ.

**HQ-SRV**

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-srv 3
```

**BR-SRV — импорт**

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh br-srv import
```

**ISP**

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh isp 3
```

**HQ-CLI**

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh hq-cli 3
```

**BR-SRV — Ansible**

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/main/task3/demo3.sh -o /root/demo3.sh && bash /root/demo3.sh br-srv ansible
```

При поэтапном запуске выполни пункт 9 по разделу ниже. Если всё лежит на готовом стенде и сеть работает, можно использовать `bash demo3.sh br-srv 3` вместо отдельных команд импорта и Ansible после настройки HQ-CLI.

## 3. Адресация

Берётся из DNS стенда; запасные значения совпадают с Заданием 2 в README исходного репозитория:

| Машина | Адрес |
|---|---|
| ISP (HQ / BR) | 172.16.1.1 / 172.16.2.1 |
| HQ-RTR (WAN) | 172.16.1.2 |
| BR-RTR (WAN) | 172.16.2.2 |
| HQ-SRV | 192.168.0.2 |
| BR-SRV | 192.168.4.2 |
| HQ-CLI | 192.168.1.4 |

DNS: web.au-team.irpo → ISP (172.16.2.1), docker.au-team.irpo → ISP (172.16.1.1). Оба имени должны разрешаться с HQ-CLI. Nginx на ISP обращается к HQ-RTR:8080 и BR-RTR:8080 соответственно. Новые настройки роутеров не требуются, если пробросы второго задания работают.

Переопределение параметров: `T3_HQ_SRV=192.168.0.2 T3_HQ_CLI=192.168.1.5 bash demo3.sh hq-cli 3`. Можно передать `HQ_RTR_WAN`, `BR_RTR_WAN`, `ISP_HQ`, `ISP_BR`, `T3_BR_SRV`, `WEB_UPSTREAM`, `DOCKER_UPSTREAM`, `SSH_PORT`, `SSH_USER`, `CA_SSH_HOST`, `ISO`, `PASS`. Пароль по умолчанию `пароль из задания` как в учебном стенде. Если SSH-пароль отличается от WEB, используйте `SSH_INTERACTIVE=1` (пароль вводится в терминале). Не применяйте эти учебные пароли в реальной инфраструктуре.

## 4. Отдельные шаги и проверка

| Пункт | Команда | Проверка |
|---|---|---|
| 1 | BR-SRV: `bash demo3.sh br-srv import` | `samba-tool user list`, `samba-tool user show ИМЯ`; войти под импортированным пользователем на HQ-CLI |
| 2–3 | ISP: `bash demo3.sh isp proxy` | `nginx -t`; временно HTTP, без передачи пароля до настройки HTTPS |
| 4 | HQ-SRV: `bash demo3.sh hq-srv ca`; ISP: `bash demo3.sh isp https`; HQ-CLI: `bash demo3.sh hq-cli trust` | Открыть оба HTTPS-адреса в браузере. WEB / пароль из задания. Не должно быть предупреждений |
| 5 | HQ-SRV: `bash demo3.sh hq-srv atop` | `systemctl status atop-demo3`; `atop -r /var/log/atop/demo3.raw` (для второго замера подождать 7 минут) |
| 6 | HQ-SRV: `bash demo3.sh hq-srv cups`; HQ-CLI: `bash demo3.sh hq-cli cups` | `lpstat -t`; на HQ-CLI `echo test | lp -d PDF`; проверить, что PDF создан сервером |
| 7 | BR-SRV: `bash demo3.sh br-srv ansible` | `ls /etc/ansible/PC-INFO`; открыть оба .yml и сверить IP, имя машины |
| 8 | HQ-SRV: `bash demo3.sh hq-srv fail2ban` | `fail2ban-client status sshd`; `fail2ban-client get sshd maxretry`; `fail2ban-client get sshd bantime` |

Для импорта по умолчанию запускается оригинальный скрипт `bash import.sh /root/demo3-import/users.csv` из каталога с CSV. Если оригинальный скрипт принимает другой синтаксис, проверьте его `less /mnt/add/import.sh`; при отсутствии аргументов укажите `IMPORT_MODE=noarg`. Повторное выполнение с теми же файлами пропускается; `FORCE_IMPORT=1` только если проверили, что повторный импорт безопасен. Лог импорта содержит потенциально чувствительные данные и хранится отдельно с ограниченными правами.

Если в каталоге playbook несколько YAML, выберите оригинальный инвентаризационный плейбук: `PLAYBOOK=/mnt/add/playbook/имя.yml bash demo3.sh br-srv ansible`. Скрипт использует существующий /etc/ansible/hosts, ограничивает запуск HQ-SRV и HQ-CLI. Он проверяет наличие двух файлов, но содержимое нужно сверить вручную. Если в оригинальном плейбуке другой шаблон имён хостов, его нужно адаптировать к инвентарю, не заменяя исходный незаметно.

Поэтапные команды из таблицы настраивают промежуточный HTTPS с RSA. Итоговую конфигурацию ГОСТ применяет общий запуск с ISP. При первой связи SSH принимает новый ключ (сравнить отпечаток с HQ-SRV); изменённый ключ не принимается. Проверить доступ к 2027 до запуска Fail2ban; при необходимости `CA_SSH_HOST=192.168.0.2` или фактический адрес. Для CUPS разрешено печатать из маршрутизируемых подсетей лабораторного стенда (не выставлять этот порт в интернет); локальные персональные настройки печати могут переопределить системный принтер.

## Повторить только Bacula

На BR-SRV под root выполни команду и введи пароль irpoadmin из задания. При вводе символы скрыты.

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/9b104b23906596c04b0818b2e640792416f4ce25/task3/bacula-lab.sh -o /root/bacula-lab.sh && grep -Fq -- '-e ansible_python_interpreter=/usr/bin/python3' /root/bacula-lab.sh && bash /root/bacula-lab.sh
```

## Пункт 9. Bacula 13

На BR-SRV под root выполни одну строку:

```bash
curl -fsSL https://raw.githubusercontent.com/latte-alt/0202/9b104b23906596c04b0818b2e640792416f4ce25/task3/bacula-lab.sh -o /root/bacula-lab.sh && grep -Fq -- '-e ansible_python_interpreter=/usr/bin/python3' /root/bacula-lab.sh && bash /root/bacula-lab.sh
```

Введи пароль irpoadmin из задания. Нужны работающий инвентарь Ansible для HQ-SRV и HQ-CLI, доступ к пакетам ALT и локальный административный доступ root к MariaDB на HQ-SRV через mysql. Скрипт выделяет каталог demo3_bacula, настраивает Director и агент на HQ-SRV, службу хранения в /backup на HQ-CLI и ежедневный план для /etc. Пул irpo и ACL консоли irpoadmin задают область администрирования. На этапе проверки выполняется полная копия и восстановление /etc/hosts в отдельный каталог. После проверки том копируется в /backup/.protected с атрибутом immutable. Это защита копии от изменения обычным процессом, root на хранилище может снять атрибут. Новые тома попадают в защищённый каталог при повторном запуске сценария. Для отчёта сохрани JobId, путь восстановления и вывод lsattr. Проверка на реальных ВМ требуется.

## 6. Итоговые проверки и отчёт

На каждой машине:

```bash
bash demo3.sh isp check
bash demo3.sh hq-srv check
bash demo3.sh br-srv check
bash demo3.sh hq-cli check
```

Выполнять только команду своей роли. `[OK]` / `[FAIL]` и итоговый счётчик. Проверки не меняют сервисы, но добавляют журнал и файл отчёта. Проверить вход доменного пользователя, работу браузера, печать PDF, реальные блокировки Fail2ban и резервную копию вручную. Проверку блокировки проводить с отдельной машины, не с единственного административного подключения; после трёх неверных попыток блокировка должна длиться 60 секунд.

Логи: `/root/demo_<роль>_task3.log`; сведения: `/root/report_<роль>_task3_<шаг>.txt`. Итоговый документ назвать `ФамилияУчастникаЗадание3`. Скрипт не генерирует ложные результаты и не очищает историю.

Проверено: синтаксис Bash и вывод справки. На реальных ВМ ALT Linux 11.1 скрипт не запускался; пакетные зависимости, фактический ISO, доступность сети и установка Bacula требуют проверки на стенде.
