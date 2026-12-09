# Локальный SonarQube

SonarQube запускается отдельно от основного `docker-compose.yml` через
`docker-compose.sonarqube.yml` (SonarQube + PostgreSQL). Используется образ
`mc1arke/sonarqube-with-community-branch-plugin` — Community с open-source
плагином, который добавляет анализ веток и pull request'ов. Версия SonarQube
закреплена на `26.11`, потому что версия плагина должна совпадать с версией
сервера.

Дополнительно:

- [Развёртывание на Linux VM с GitLab](docs/SONARQUBE-GITLAB.md)
- [Как пользоваться SonarQube](docs/SONARQUBE-USAGE.md)

## Требования

- Docker Desktop (WSL2)
- .NET SDK 10
- `dotnet-sonarscanner`:

```powershell
dotnet tool install --global dotnet-sonarscanner
```

## Запуск

```powershell
.\scripts\sonar-up.ps1
```

Скрипт выставляет `vm.max_map_count` в WSL-дистрибутиве Docker, поднимает
контейнеры и ждёт готовности сервера.

- UI: <http://localhost:9000>
- Первый вход: `admin` / `admin` (пароль нужно сменить при первом входе)

## Токен для сканера

После смены пароля администратора:

```powershell
.\scripts\sonar-init.ps1 -AdminPassword '<пароль администратора>'
```

Токен сохраняется в `.sonarqube-token` (файл в `.gitignore`). Также токен можно
создать вручную: **My Account → Security → Generate Tokens** (имя
`agroadmin-local`).

## Анализ

```powershell
.\scripts\sonar-scan.ps1
```

Скрипт выполняет `sonarscanner begin` → `dotnet build AgroAdmin.slnx` →
`sonarscanner end`. Результаты доступны на
<http://localhost:9000/dashboard?id=AgroAdmin>.

Можно совместить запуск сервера и анализ:

```powershell
.\scripts\sonar-up.ps1 -Scan
```

## Проверка PR в GitHub

Workflow `.github/workflows/sonar.yml` умеет:

- **Run workflow** (`workflow_dispatch`) — вручную запустить анализ выбранной
  ветки;
- **push в `develop`** — обновить базовую ветку, относительно которой считается
  новый код;
- **pull_request** — проанализировать PR, дождаться Quality Gate и упасть, если
  гейт красный.

Проверка идёт на **self-hosted runner** (Windows), потому что локальный
SonarQube доступен только на этой машине.

### Установка runner

1. GitHub → **Settings → Actions → Runners → New self-hosted runner** →
   Windows x64.
2. Скачать и распаковать runner, например в `%USERPROFILE%\actions-runner`.
3. В папке runner выполнить:

```powershell
.\config.cmd --url https://github.com/Alexrudich/AgroAdmin --token <REGISTRATION_TOKEN>
.\run.cmd
```

Запускайте runner под своим пользователем (не как службу `SYSTEM`): иначе
`scripts/sonar-up.ps1` не сможет управлять Docker Desktop.

4. Токен сканера берётся из секрета `SONAR_TOKEN` или из локального файла
   `%USERPROFILE%\.sonar\agroadmin-token`.

### Защита ветки

GitHub → **Settings → Branches → develop → Require status checks to pass** →
выбрать проверку `SonarQube`. После этого PR не смёржится с красным Quality Gate.

> Workflow намеренно не запускается для PR из форков: self-hosted runner
> выполняет код из репозитория, и нельзя пускать на него чужой код.

## Остановка

```powershell
docker compose -f docker-compose.sonarqube.yml down
```

Удалить все данные SonarQube (проекты, историю, настройки):

```powershell
docker compose -f docker-compose.sonarqube.yml down -v
```

## Файлы

| Файл | Назначение |
| --- | --- |
| `docker-compose.sonarqube.yml` | SonarQube + PostgreSQL |
| `SonarQube.Analysis.xml` | Параметры проекта и исключения |
| `scripts/sonar-up.ps1` | Запуск сервера |
| `scripts/sonar-init.ps1` | Генерация токена сканера |
| `scripts/sonar-scan.ps1` | Запуск анализа |
| `.github/workflows/sonar.yml` | Ручная кнопка и проверка PR в GitHub |

## Замечания

- В Docker Desktop на WSL2 параметр `sysctls` из compose не применяется к ядру,
  поэтому `vm.max_map_count` выставляется в WSL-дистрибутиве `docker-desktop`.
  После перезапуска Docker Desktop достаточно снова запустить
  `scripts/sonar-up.ps1`.
- Для проекта создан отдельный Quality Gate `AgroAdmin (no coverage)`: он
  проверяет отсутствие новых нарушений и дублирования, но не требует покрытия,
  пока в решении нет тестов. Когда тесты появятся, в него можно добавить условие
  `new_coverage` (например, 80%).
- Покрытие кода сейчас 0%: в решении нет тестовых проектов. Когда появятся,
  отчёт OpenCover можно собирать командой
  `dotnet test --collect:"XPlat Code Coverage"` — путь к отчёту уже указан в
  `SonarQube.Analysis.xml`.
- Исключены из анализа: `bin`, `obj`, `node_modules`, `wwwroot/lib`, миграции и
  сгенерированный код.
- Community Build сам по себе не поддерживает PR-анализ. В проекте используется
  open-source плагин `mc1arke/sonarqube-community-branch-plugin`; он не
  поддерживается SonarSource и привязан к версии сервера. При обновлении
  SonarQube обновляйте образ и версию плагина вместе.
