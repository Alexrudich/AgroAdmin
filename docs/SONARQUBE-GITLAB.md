# SonarQube на Linux VM рядом с GitLab в Docker

Пошаговая инструкция: развернуть SonarQube на той же Linux-машине, где уже
работают GitLab и GitLab Runner, и подключить анализ как этап MR-пайплайна.

Пример проверен на SonarQube 26.11 + community branch plugin + .NET 10.

---

## 1. Архитектура

```
┌────────────────────────── Linux VM ──────────────────────────┐
│                                                              │
│  GitLab (Docker)          GitLab Runner        SonarQube     │
│  ┌──────────────┐         ┌────────────┐       ┌───────────┐ │
│  │ web/api      │◄────────│ job        │──────►│ :9000     │ │
│  │ registry     │  API    │ container  │ HTTP  │ PostgreSQL│ │
│  └──────────────┘         └────────────┘       └───────────┘ │
│         ▲                        ▲                           │
│         │                        │                           │
│         └──────── пользователь ──┘                           │
└──────────────────────────────────────────────────────────────┘
```

Ключевые связи:

- **GitLab Runner → SonarQube** — отправляет результат анализа.
- **SonarQube → GitLab API** — публикует комментарии и статус Quality Gate в MR.
- **Браузер пользователя → SonarQube** — открывает дашборд и ссылки из MR.

---

## 2. Требования к VM

- Linux (Ubuntu/Debian), Docker + Docker Compose.
- **Минимум 4 ГБ RAM** (лучше 8 ГБ): SonarQube + PostgreSQL + GitLab + runner.
- 10+ ГБ свободного диска.
- Открытый порт `9000` (или reverse proxy с HTTPS).
- Java на runner (для сканера) — JDK/JRE 17+; проще поставить 21.
- .NET SDK 10 на runner, если он собирает .NET-проекты.

Проверка:

```bash
docker --version
docker compose version
free -h
df -h
```

---

## 3. Подготовка хоста

### 3.1. Обязательный sysctl для Elasticsearch

SonarQube внутри использует Elasticsearch. Без этого контейнер падает при
старте:

```bash
sudo sysctl -w vm.max_map_count=524288
echo 'vm.max_map_count=524288' | sudo tee /etc/sysctl.d/99-sonarqube.conf
sudo sysctl --system
```

Проверка:

```bash
sysctl vm.max_map_count
# vm.max_map_count = 524288
```

> **Подводный камень из Windows/WSL2.** В Docker Desktop параметр `sysctls` в
> compose не применяется («not in a separate kernel namespace»). На Linux VM
> выставляйте его на хосте, как выше. В compose `sysctls` можно оставить как
> дополнительную страховку, но не полагайтесь только на него.

### 3.2. Сеть Docker

Если GitLab Runner запускает job'ы в контейнерах, `localhost` внутри job — это
сам job-контейнер, а не хост. Нужна одна из схем:

1. **Общая Docker-сеть** (рекомендуется) — SonarQube и job-контейнеры в одной
   сети, обращение по имени `http://sonarqube:9000`.
2. **IP хоста** — `http://192.168.x.x:9000`, если runner может до него достучаться.
3. **host.docker.internal** — только если настроен `extra_hosts`.

Ниже создаётся сеть `sonar_net`. Если у GitLab уже есть своя сеть, можно
подключить SonarQube к ней, но для первого запуска проще отдельная.

---

## 4. docker-compose.yml

Создайте каталог:

```bash
mkdir -p ~/sonarqube && cd ~/sonarqube
```

`docker-compose.yml`:

```yaml
name: sonarqube

services:
  sonarqube:
    # ВАЖНО: версия плагина должна совпадать с версией SonarQube.
    # Этот образ уже содержит community branch plugin.
    image: mc1arke/sonarqube-with-community-branch-plugin:26.11.0.134175-community
    container_name: sonarqube
    depends_on:
      db:
        condition: service_healthy
    environment:
      SONAR_JDBC_URL: jdbc:postgresql://db:5432/sonar
      SONAR_JDBC_USERNAME: sonar
      SONAR_JDBC_PASSWORD: ${SONAR_DB_PASSWORD:?set SONAR_DB_PASSWORD in .env}
      SONAR_CE_JAVAOPTS: -Xmx2g -Xms512m
      SONAR_WEB_JAVAOPTS: -Xmx1g -Xms512m
      # Если SonarQube за reverse proxy с HTTPS, задайте публичный URL:
      # SONAR_CORE_SERVERBASEURL: https://sonar.example.com
    ports:
      - "9000:9000"
    volumes:
      - sonarqube_data:/opt/sonarqube/data
      - sonarqube_extensions:/opt/sonarqube/extensions
      - sonarqube_logs:/opt/sonarqube/logs
    sysctls:
      - vm.max_map_count=524288
    ulimits:
      nofile:
        soft: 131072
        hard: 131072
    networks:
      - sonar_net
    restart: unless-stopped

  db:
    image: postgres:16
    container_name: sonarqube_db
    environment:
      POSTGRES_USER: sonar
      POSTGRES_PASSWORD: ${SONAR_DB_PASSWORD:?set SONAR_DB_PASSWORD in .env}
      POSTGRES_DB: sonar
    volumes:
      - sonarqube_db:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U sonar -d sonar"]
      interval: 10s
      timeout: 5s
      retries: 10
    networks:
      - sonar_net
    restart: unless-stopped

networks:
  sonar_net:
    name: sonar_net

volumes:
  sonarqube_data:
  sonarqube_extensions:
  sonarqube_logs:
  sonarqube_db:
```

`.env` (не коммитить в Git):

```dotenv
SONAR_DB_PASSWORD=change-me-to-a-strong-password
```

Права:

```bash
chmod 600 .env
```

Запуск:

```bash
docker compose up -d
docker compose logs -f sonarqube
```

Ждём статус `UP`:

```bash
until curl -fsS http://localhost:9000/api/system/status | grep -q '"status":"UP"'; do
  echo "waiting for SonarQube..."
  sleep 5
done
echo "SonarQube is up"
```

> Первый старт может занять 1–3 минуты. Если контейнер перезапускается —
> смотрите `docker compose logs sonarqube` и проверьте `vm.max_map_count`.

---

## 5. Первичная настройка SonarQube

### 5.1. Сменить пароль admin

Откройте `http://<vm-ip>:9000`, войдите `admin` / `admin` и сразу смените пароль.

То же через API:

```bash
SONAR_URL=http://localhost:9000
curl -s -u admin:admin -X POST \
  "$SONAR_URL/api/users/change_password?login=admin&previousPassword=admin&password=NEW_STRONG_PASSWORD"
```

### 5.2. Создать токен для CI

```bash
SONAR_TOKEN=$(curl -s -u admin:NEW_STRONG_PASSWORD -X POST \
  "$SONAR_URL/api/user_tokens/generate?name=gitlab-ci" | jq -r .token)
echo "$SONAR_TOKEN"
```

Сохраните его в GitLab: **Settings → CI/CD → Variables**:

- `SONAR_TOKEN` — masked, protected (см. предупреждение ниже);
- `SONAR_HOST_URL` — например `http://sonarqube:9000` или `http://<vm-ip>:9000`.

> **Подводный камень.** Protected-переменные недоступны в MR-пайплайнах из
> незащищённых веток. Если MR приходит из feature-ветки, либо снимите
> protected с `SONAR_TOKEN`, либо защитите все рабочие ветки.

### 5.3. Quality Gate без coverage (пока нет тестов)

По умолчанию «Sonar way» требует 80% покрытия нового кода. Если тестов нет,
Quality Gate будет красным. Создайте отдельный гейт:

```bash
GATE_NAME="GitLab (no coverage)"

curl -s -X POST -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/qualitygates/create?name=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$GATE_NAME")"

# Удаляем условие new_coverage (если оно скопировалось из default gate)
GATE_JSON=$(curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/qualitygates/show?name=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$GATE_NAME")")
COVERAGE_ID=$(echo "$GATE_JSON" | jq -r '.conditions[] | select(.metric=="new_coverage") | .id')
if [ -n "$COVERAGE_ID" ] && [ "$COVERAGE_ID" != "null" ]; then
  curl -s -X POST -H "Authorization: Bearer $SONAR_TOKEN" \
    "$SONAR_URL/api/qualitygates/delete_condition?id=$COVERAGE_ID"
fi
```

Гейт привязывается к проекту **после первого анализа** (когда проект появился):

```bash
PROJECT_KEY=agroadmin
curl -s -X POST -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/qualitygates/select?projectKey=$PROJECT_KEY&gateName=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$GATE_NAME")"
```

> Когда появятся тесты, добавьте условие `new_coverage` (например, 80%) через
> UI: **Quality Gates → гейт → Add condition**.

---

## 6. Подключение GitLab

### 6.1. GitLab PAT

Создайте отдельного пользователя-бота (например, `sonar-bot`) с доступом
Developer/Maintainer к проекту. От его имени создайте Personal Access Token:

- Scope: **`api`** (этого достаточно для комментариев и статусов).
- Срок: по политике.

> **Подводный камень.** Если токен создан от обычного пользователя, все
> комментарии в MR будут от его имени. Лучше отдельный бот.

### 6.2. Интеграция в SonarQube

**Administration → Configuration → DevOps Platform Integrations → GitLab**:

- GitLab URL: `https://gitlab.example.com` (внешний URL, доступный из SonarQube);
- Personal Access Token: токен бота;
- Сохранить.

Затем в проекте: **Project Settings → DevOps Platform Binding → GitLab** —
выберите конфигурацию и укажите проект (`group/project`).

Если GitLab в Docker на той же машине и наружу опубликован, из контейнера
SonarQube `localhost` НЕ указывает на GitLab. Используйте IP хоста или общую
Docker-сеть (`http://gitlab:80`).

### 6.3. Публичный URL SonarQube

**Administration → Configuration → General → Server base URL**:

```
http://<vm-ip>:9000
```

или HTTPS-адрес reverse proxy. Без него ссылки в комментариях MR будут
неправильными.

> **Подводный камень.** Если GitLab с самоподписанным сертификатом, JVM
> SonarQube не доверяет ему. Импортируйте CA в truststore контейнера или
> используйте валидный сертификат. Иначе интеграция упадёт с SSL-ошибкой.

---

## 7. Настройка репозитория

### 7.1. SonarQube.Analysis.xml

.NET-сканер **не читает** `sonar-project.properties`. Ему нужен
`SonarQube.Analysis.xml` (или параметры `/d:`). Положите файл в корень репо:

```xml
<?xml version="1.0" encoding="utf-8"?>
<!--
  Настройки SonarScanner for .NET.
  projectKey/projectName/projectVersion задаются в CI через /k, /n, /v.
-->
<SonarQubeAnalysisProperties xmlns="http://www.sonarsource.com/msbuild/integration/2015/1">
  <Property Name="sonar.sourceEncoding">UTF-8</Property>
  <Property Name="sonar.cs.analyzeRazorCode">true</Property>

  <!-- НЕ задавайте sonar.sources: MSBuild-интеграция сама добавляет проекты,
       иначе файлы индексируются дважды. -->

  <Property Name="sonar.exclusions">**/bin/**,**/obj/**,**/node_modules/**,**/wwwroot/lib/**,**/Migrations/**,**/*.Designer.cs,**/*.g.cs</Property>

  <Property Name="sonar.cs.opencover.reportsPaths">**/TestResults/**/coverage.opencover.xml</Property>
</SonarQubeAnalysisProperties>
```

> **Подводный камень.** XML-комментарий не может содержать `--` (два дефиса).
> Ошибка `Unable to read the analysis settings file` часто именно из-за этого.

> **Подводный камень.** `sonar.sources=.` вместе с MSBuild-сканером даёт
> `File ... can't be indexed twice`. Не задавайте `sonar.sources`.

### 7.2. .gitlab-ci.yml

Пример для .NET 10 в Docker-исполнителе:

```yaml
stages:
  - build
  - sonar

variables:
  SONAR_PROJECT_KEY: "agroadmin"
  SONAR_USER_HOME: "$CI_PROJECT_DIR/.sonar"
  NUGET_PACKAGES: "$CI_PROJECT_DIR/.nuget/packages"

workflow:
  rules:
    - if: $CI_PIPELINE_SOURCE == "merge_request_event"
    - if: $CI_COMMIT_BRANCH == $CI_DEFAULT_BRANCH
    - if: $CI_COMMIT_BRANCH && $CI_OPEN_MERGE_REQUESTS
      when: never
    - if: $CI_COMMIT_BRANCH

sonar:
  stage: sonar
  image: mcr.microsoft.com/dotnet/sdk:10.0
  interruptible: true
  cache:
    key: "sonar-$CI_COMMIT_REF_SLUG"
    paths:
      - .sonar/cache
      - .nuget/packages
  before_script:
    - apt-get update
    - apt-get install -y --no-install-recommends git openjdk-21-jre-headless curl jq
    - dotnet tool install --global dotnet-sonarscanner --version 12.1.0
    - export PATH="$PATH:$HOME/.dotnet/tools"
  script:
    - |
      DOTNET_SONAR_ARGS=""
      if [ -n "$CI_MERGE_REQUEST_IID" ]; then
        DOTNET_SONAR_ARGS="/d:sonar.pullrequest.key=$CI_MERGE_REQUEST_IID \
          /d:sonar.pullrequest.branch=$CI_MERGE_REQUEST_SOURCE_BRANCH_NAME \
          /d:sonar.pullrequest.base=$CI_MERGE_REQUEST_TARGET_BRANCH_NAME \
          /d:sonar.scm.revision=$CI_COMMIT_SHA"
      else
        DOTNET_SONAR_ARGS="/d:sonar.branch.name=$CI_COMMIT_REF_NAME"
      fi

      dotnet sonarscanner begin \
        /k:"$SONAR_PROJECT_KEY" \
        /n:"AgroAdmin" \
        /s:"$CI_PROJECT_DIR/SonarQube.Analysis.xml" \
        /d:sonar.host.url="$SONAR_HOST_URL" \
        /d:sonar.token="$SONAR_TOKEN" \
        /d:sonar.qualitygate.wait=true \
        /d:sonar.qualitygate.timeout=300 \
        $DOTNET_SONAR_ARGS

      dotnet build AgroAdmin.slnx -c Release --no-incremental

      dotnet sonarscanner end /d:sonar.token="$SONAR_TOKEN"
  rules:
    - if: $CI_PIPELINE_SOURCE == "merge_request_event"
    - if: $CI_COMMIT_BRANCH == $CI_DEFAULT_BRANCH
```

Пояснения:

- `CI_MERGE_REQUEST_IID` есть только в **merge request pipeline**. В branch
  pipeline его нет, поэтому передаётся `sonar.branch.name`.
- `sonar.qualitygate.wait=true` — job ждёт обработку и **падает**, если гейт
  красный. Это и есть блокировка мержа.
- `sonar.scm.revision=$CI_COMMIT_SHA` — важно для корректного анализа PR/MR
  (особенно для GitHub; для GitLab тоже безопасно).
- Целевая ветка MR должна быть хотя бы раз проанализирована, иначе новый код и
  декорация могут не посчитаться. Запустите пайплайн на default branch.
- Если runner — **shell executor**, image/before_script не нужны: просто
  установите .NET SDK 10, Java 21 и `dotnet-sonarscanner` на VM.

---

## 8. Как runner ходит в SonarQube

`SONAR_HOST_URL` зависит от типа runner'а:

| Runner | SONAR_HOST_URL |
| --- | --- |
| Shell executor на той же VM | `http://localhost:9000` |
| Docker executor, общая сеть `sonar_net` | `http://sonarqube:9000` |
| Docker executor, без общей сети | `http://<vm-ip>:9000` |
| Kubernetes | URL Service/Ingress |

Для Docker executor можно добавить в `config.toml`:

```toml
[[runners]]
  [runners.docker]
    network_mode = "sonar_net"
    extra_hosts = ["host.docker.internal:host-gateway"]
```

> **Подводный камень.** `localhost:9000` из job-контейнера — это не хост.
> Самая частая причина ошибки `Connection refused` в CI.

---

## 9. Проверка

### 9.1. Базовый анализ default branch

Запустите пайплайн на `main`/`develop` (push или вручную). В SonarQube должен
появиться проект и main-ветка.

Проверка через API:

```bash
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/project_branches/list?project=$PROJECT_KEY" | jq
```

### 9.1.1. Выровнять main-ветку SonarQube с default-веткой GitLab

SonarQube по умолчанию называет главную ветку `main`, а GitLab может использовать
`develop` (или `master`). Сканер в CI автоматически подставляет
`sonar.branch.name=<ветка>`, поэтому анализ push'а в `develop` может создать в
Сонаре **отдельную ветку** `develop`, а старая `main` останется со старыми
метриками. В итоге дашборд «main» показывает не тот код.

Порядок исправления:

1. Убедитесь, что анализ default-ветки уже прошёл (ветка `develop` появилась в
   SonarQube).
2. Назначьте её главной:

```bash
curl -s -X POST -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/project_branches/set_main?project=$PROJECT_KEY&branch=$DEFAULT_BRANCH"
```

   В UI это **Project Settings → Branches & Pull Requests → Set as main branch**.
3. Удалите устаревшую ветку `main` (если она больше не главная):

```bash
curl -s -X POST -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/project_branches/delete?project=$PROJECT_KEY&branch=main"
```

4. Проверьте:

```bash
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/project_branches/list?project=$PROJECT_KEY" | jq \
  '.branches[] | {name, isMain}'
```

Теперь push в `develop` обновляет главную ветку, а не создаёт параллельную.

> **Подводный камень.** Если этого не сделать, CI-проверки могут быть зелёными
> (они смотрят на PR/MR), а главный дашборд проекта — красным и устаревшим.
> Это сбивает с толку при разборе «почему Sonar всё ещё показывает старые
> ошибки».

### 9.2. MR-пайплайн

1. Создайте MR из feature-ветки.
2. Убедитесь, что pipeline имеет источник `merge_request_event`.
3. В SonarQube появится PR/MR-анализ:
   ```bash
   curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
     "$SONAR_URL/api/project_pull_requests/list?project=$PROJECT_KEY" | jq
   ```
4. В GitLab MR появятся комментарии/статус от бота (если настроена интеграция).
5. Job `sonar` зелёный при прохождении Quality Gate.

### 9.3. Запретить мерж с красным гейтом

GitLab: **Settings → Merge requests → Merge checks**:

- включить **Pipelines must succeed**;
- на Premium/Ultimate можно добавить **Status checks must pass** и выбрать
  `sonar`.

Плюс защита default-ветки: **Settings → Repository → Protected branches**.

---

## 10. Обслуживание

### Логи

```bash
docker compose logs -f sonarqube
docker compose logs -f db
```

### Остановка / запуск

```bash
docker compose stop
docker compose start
```

### Бэкап

```bash
docker compose exec db pg_dump -U sonar sonar > sonar-backup.sql
docker run --rm -v sonarqube_sonarqube_data:/data -v "$PWD":/backup alpine \
  tar czf /backup/sonarqube-data.tar.gz -C /data .
```

### ❗ Не делайте `docker compose down -v` на рабочей машине

`-v` удаляет volumes: проекты, историю, настройки и базу. Используйте только
для чистого пересоздания локального стенда.

### Обновление

1. Сделайте бэкап.
2. Обновите **и SonarQube, и плагин** до совпадающих версий.
3. `docker compose pull && docker compose up -d`.
4. После старта запустите анализ default-ветки заново.

> Community Build не поддерживает PR-анализ штатно. Плагин
> `mc1arke/sonarqube-community-branch-plugin` не поддерживается SonarSource и
> привязан к версии сервера. Для официальной поддержки нужен Developer Edition
> (платно).

---

## 11. Подводные камни (чек-лист)

| # | Проблема | Решение |
| --- | --- | --- |
| 1 | SonarQube падает/перезапускается | `vm.max_map_count=524288` на хосте |
| 2 | `sysctls` не применяются | на Linux задать host sysctl; на Windows/WSL2 это была основная причина |
| 3 | Плагин не загрузился | версия плагина = версия SonarQube; пиновать образ |
| 4 | Нет PR-анализа | Community не умеет; плагин или Developer Edition |
| 5 | `Unable to read SonarQube.Analysis.xml` | в XML-комментарии нет `--`; корректный namespace |
| 6 | `sonar-project.properties` игнорируется | .NET-сканер читает `SonarQube.Analysis.xml` или `/d:` |
| 7 | `File ... can't be indexed twice` | не задавать `sonar.sources` |
| 8 | Шум от миграций/сгенерированного кода | `sonar.exclusions` |
| 9 | CI: `Connection refused` к Sonar | job не видит `localhost`; сеть/имя/IP |
| 10 | Нет комментариев в GitLab | Sonar не видит GitLab API; URL/IP, PAT scope `api`, бот |
| 11 | SSL-ошибка к GitLab | импортировать CA/self-signed сертификат в JVM |
| 12 | Ссылки в MR битые | задать `sonar.core.serverBaseURL` |
| 13 | Protected variable недоступна в MR | снять protected или защитить ветки |
| 14 | Quality Gate красный из-за coverage | кастомный гейт без coverage или добавить тесты |
| 15 | Java не найдена | JRE 21 в образе/на runner (или дать сканеру скачать JRE) |
| 16 | Мало памяти | VM 4–8 ГБ, `SONAR_CE_JAVAOPTS=-Xmx2g` |
| 17 | `sonar.qualitygate.wait` timeout | `sonar.qualitygate.timeout=300` |
| 18 | Дубли pipeline (branch + MR) | `workflow: rules`, `CI_OPEN_MERGE_REQUESTS` |
| 19 | Новый код считается неверно | сначала проанализировать target/base branch |
| 20 | Токен в репозитории | только CI variable, masked |
| 21 | `down -v` удалил данные | делать бэкап, не использовать `-v` в проде |
| 22 | Обновление сломало UI | обновлять SonarQube и плагин вместе |
| 23 | Главный дашборд показывает старое, PR — зелёные | выровнять main через `project_branches/set_main` |
| 24 | Анализ default-ветки создал отдельную ветку | `set_main` на эту ветку + удалить старую `main` |

---

## 12. Минимальный порядок действий на завтра

1. `sudo sysctl -w vm.max_map_count=524288` + сохранить в `/etc/sysctl.d`.
2. Создать `~/sonarqube/docker-compose.yml` и `.env` из раздела 4.
3. `docker compose up -d`, дождаться `status=UP`.
4. Зайти `admin/admin`, сменить пароль.
5. Создать токен `gitlab-ci`.
6. Создать Quality Gate без coverage.
7. Создать GitLab PAT (бот, scope `api`) и настроить интеграцию в SonarQube.
8. Прописать `serverBaseURL`.
9. В GitLab добавить `SONAR_TOKEN` и `SONAR_HOST_URL`.
10. В репозиторий добавить `SonarQube.Analysis.xml` и `.gitlab-ci.yml`.
11. Запустить пайплайн на default branch (создать проект и базу).
12. Выровнять main-ветку SonarQube с default-веткой GitLab (раздел 9.1.1).
13. Привязать Quality Gate к проекту (раздел 5.3).
14. Создать MR и проверить анализ + декорацию.
15. Включить **Pipelines must succeed** и защиту ветки.
