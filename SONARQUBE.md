# Локальный SonarQube

SonarQube Community запускается отдельно от основного `docker-compose.yml` через
`docker-compose.sonarqube.yml` (SonarQube + PostgreSQL).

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
