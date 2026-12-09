# Как пользоваться SonarQube

Практическая шпаргалка: куда смотреть, что важно, что можно игнорировать.

---

## 1. Запуск и анализ

```powershell
# поднять SonarQube локально
.\scripts\sonar-up.ps1

# прогнать анализ текущей ветки
.\scripts\sonar-scan.ps1

# или всё сразу
.\scripts\sonar-up.ps1 -Scan
```

- UI: <http://localhost:9000>
- Проект: <http://localhost:9000/dashboard?id=AgroAdmin>
- В GitHub/GitLab анализ запускается pipeline'ом; вручную — кнопкой
  **Run workflow** (GitHub) или запуском job (GitLab).

---

## 2. Главный экран проекта

Открывайте **Projects → AgroAdmin → Overview**.

Обращайте внимание на:

| Блок | Что означает |
| --- | --- |
| **Quality Gate** | Passed / Failed — главный светофор. Для MR важен именно он. |
| **New Code / Overall Code** | Переключатель. Для PR/MR смотрите **New Code**, а не общий долг. |
| **Security / Reliability / Maintainability** | Оценки A–E. D/E — повод разобраться. |
| **Coverage** | Покрытие тестами. Пока 0%, потому что тестов нет. |
| **Duplications** | Дублирование. Обычно держат ниже 3% на новом коде. |
| **Issues** | Количество багов, уязвимостей и code smells. |

> Главное правило: **на MR смотрим только New Code**. Старый долг можно
> разбирать постепенно, он не должен блокировать каждый PR.

---

## 3. Issues — список замечаний

**Issues** в верхнем меню или вкладка проекта.

Фильтры, которыми пользуйтесь чаще всего:

- **New Code** — только то, что добавлено в текущей ветке/PR.
- **Type**: Bug, Vulnerability, Code Smell, Security Hotspot.
- **Severity**: Blocker → Critical → Major → Minor → Info.
- **Software qualities**: Security, Reliability, Maintainability.

Клик по замечанию показывает:

- правило и объяснение, почему это проблема;
- точное место в коде;
- как исправить (пример);
- кнопки **Assign**, **Comment**, **False Positive**, **Won't Fix**, **Accept**.

### Приоритет разбора

1. **Bug + Blocker/Critical** — чинить сразу.
2. **Vulnerability** — чинить или осознанно принять риск.
3. **Security Hotspot** — проверить вручную (Safe / Fixed / Risk).
4. **Code Smell + Blocker/Critical** — чинить, если просто.
5. Остальные code smells — технический долг, не повод блокировать мерж.

> Не гонитесь за нулём по всему проекту. Цель — не ухудшать новый код и
> постепенно снижать долг.

---

## 4. Security Hotspots

Это **не** уязвимости, а места, требующие ручной проверки (например,
`Random` вместо криптостойкого ГПСЧ, работа с файлами, SQL).

Откройте **Security Hotspots**:

- **To review** — надо посмотреть;
- **Safe** — проверили, всё ок;
- **Fixed** — исправили;
- **Risk** — подтвердили проблему (создастся уязвимость).

Если хотспот висит ненастроенным, Quality Gate может быть красным по условию
`new_security_hotspots_reviewed`.

---

## 5. Quality Gate

**Quality Gates** в верхнем меню.

Гейт — это набор условий на **New Code**. Например:

- `new_violations = 0`;
- `new_duplicated_lines_density < 3%`;
- `new_coverage ≥ 80%` (если есть тесты);
- `new_security_hotspots_reviewed = 100%`.

В проекте используется `AgroAdmin (no coverage)` — без требования покрытия,
пока нет тестов.

Если гейт красный в CI:

1. Откройте job → ссылку на анализ.
2. Посмотрите, какое условие не выполнено.
3. Исправьте новые замечания (не общий долг).
4. Перезапустите pipeline.

---

## 6. Pull / Merge Request

### GitHub

В PR появится check **SonarQube / sonar**:

- зелёный — Quality Gate пройден;
- красный — гейт не пройден, job падает;
- в логах job видно, какие условия нарушены.

### GitLab

В MR появятся:

- комментарии/обсуждения от бота Sonar (если настроена интеграция);
- статус Quality Gate;
- job `sonar` в pipeline.

Чтобы MR нельзя было смержить с красным гейтом, включите
**Pipelines must succeed** (и/или required status check) в настройках проекта.

---

## 7. Rules и Quality Profiles

**Quality Profiles** определяют, какие правила включены.

- `Sonar way` — базовый профиль.
- Можно создать свой профиль и отключить шумные правила.
- Внешние Roslyn-анализаторы (`CAxxxx`) приходят из .NET SDK; их severity
  удобно настраивать в `.editorconfig`, а не в Сонаре.

Не отключайте правило глобально, если можно поставить **False Positive** на
конкретном месте с комментарием.

---

## 8. Administration

- **Users / Tokens** — доступы и токены сканера. Токены не коммитить.
- **Projects** — управление проектами и привязкой к Git.
- **DevOps Platform Integrations** — GitLab/GitHub, комментарии в MR.
- **Server base URL** — публичный URL, чтобы ссылки в MR работали.
- **Backup** — PostgreSQL + volumes; `down -v` удаляет всё.

---

## 9. API-шпаргалка

```bash
SONAR_URL=http://localhost:9000
SONAR_TOKEN=...

# статус сервера
curl -s "$SONAR_URL/api/system/status"

# список замечаний
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/issues/search?componentKeys=AgroAdmin&resolved=false&ps=20"

# метрики
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/measures/component?component=AgroAdmin&metricKeys=bugs,vulnerabilities,code_smells,coverage"

# статус Quality Gate
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/qualitygates/project_status?projectKey=AgroAdmin"

# PR/MR-анализы
curl -s -H "Authorization: Bearer $SONAR_TOKEN" \
  "$SONAR_URL/api/project_pull_requests/list?project=AgroAdmin"
```

---

## 10. Если что-то не работает

| Симптом | Куда смотреть |
| --- | --- |
| SonarQube не стартует | `docker compose logs sonarqube`, `vm.max_map_count` |
| CI не видит Sonar | `SONAR_HOST_URL`, сеть runner'а, `curl` из job |
| Анализ прошёл, но MR без комментариев | интеграция GitLab, PAT scope `api`, `serverBaseURL` |
| Quality Gate красный | условия гейта, **New Code**, coverage/hotspots |
| Неверный «новый код» | проанализировать целевую ветку, проверить `sonar.pullrequest.*` |
| Сканер не читает настройки | используется ли `SonarQube.Analysis.xml` |
| Файлы индексируются дважды | убрать `sonar.sources` |
| Шумят миграции | `sonar.exclusions` |

---

## 11. Что важно запомнить

1. **Смотрите на New Code, а не на общий долг.**
2. **Quality Gate — это контракт для мержа**, а не приговор проекту.
3. **Bug/Critical и уязвимости — в первую очередь.**
4. **Hotspots проверяются вручную**, это не автоматические баги.
5. **False Positive лучше, чем отключение правила.**
6. **Токены — только в CI variables**, не в репозитории.
7. **Бэкапьте данные**, `down -v` — только для чистого стенда.
