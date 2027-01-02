<div align="center">

<img src=".github/assets/kilocode-nosigill.png" alt="kilo-nosigill" width="140"/>

# kilo-nosigill

**Kilo Code CLI для CPU без SSE4.2/AVX: Core 2, Phenom, K10.**

[![build](https://github.com/NoSIGILL/kilo-nosigill/actions/workflows/build.yml/badge.svg)](https://github.com/NoSIGILL/kilo-nosigill/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/NoSIGILL/kilo-nosigill)](https://github.com/NoSIGILL/kilo-nosigill/releases/latest)
![ISA floor](https://img.shields.io/badge/ISA_floor-SSE2-success)
[![License](https://img.shields.io/github/license/NoSIGILL/kilo-nosigill)](LICENSE)

Неофициальная сборка [Kilo-Org/kilocode](https://github.com/Kilo-Org/kilocode) для CPU без SSE4.2/AVX. Вопросы по сборке — в Issues этого репозитория.

</div>

> [!NOTE]
> **Часть проекта [NoSIGILL](https://github.com/NoSIGILL)** — борьбы с искусственным устареванием процессоров и других комплектующих ПК.
>
> Софт, который по сути мог бы работать на старых машинах, искусственно поднимается в требованиях или пересобирается с флагами оптимизации без расчёта на пользователей слабых и старых устройств — и работоспособное железо объявляется «устаревшим».
>
> Напоминание разработчикам: миллионы людей продолжают работать на компьютерах 2012, 2010, 2008 и даже 2006 годов и не имеют средств на обновление. Замена процессора, как правило, тянет за собой материнскую плату и память — это сотни тысяч рублей или тысячи долларов.
>
> Мы пересобираем популярный софт с честной архитектурной базой x86-64 и проверяем каждый бинарь, чтобы он запускался и на таких машинах.

## Быстрый старт

Скачайте [релиз](https://github.com/NoSIGILL/kilo-nosigill/releases/latest): `kilo-7.11.3-nosigill.1-linux-x64.tar.gz` или `kilo-7.11.3-nosigill.1-windows-x64.zip`, распакуйте и запустите `kilo`.

## Требования

- **CPU** — любой x86-64 (SSE2): Pentium D, Core 2, K8/K10, Phenom и новее.
- **ОС** — Linux x64 или Windows 10+.
- Аккаунт Kilo/LLM-провайдера — как у апстримного CLI.

## Отличия от апстрима

| Компонент | Статус | Детали |
| --- | --- | --- |
| Bun-рантайм (compile-шаблон) | заменён | [bun-nosigill 1.4.4](https://github.com/NoSIGILL/bun-nosigill) (SSE2), собран с того же апстрим-коммита 38afee6c — ревизионный пин Kilo проходит |
| `@opentui/core` 0.5.11 | пересобран | официальный пребилт — 1124 нарушения на SSE2 (AVX/SSSE3/SSE4.1 в zig-ядре); здесь — сборка из исходников, ноль нарушений |
| `bun-pty` 0.4.8 | пересобран | официальный пребилт — TZCNT (кодирование POPCNT) в 40 инструкциях; здесь — ноль |
| `@ff-labs/fff-bun` (file finder) | не встраивается | пребилт — 9809 нарушений (8877 AVX); собственный fallback kilo деградирует поиск на встроенный ripgrep |
| bubblewrap (linux sandbox) | без изменений | musl-static, чист по SSE2 |

Ограничение (как на любом SSE2-CPU): semantic search (LanceDB) — нативный пакет рантайм-загрузки требует AVX2; отключите фичу или задайте `KILO_LANCEDB_PATH` на SSE2-сборку.

## ISA floor

Уровень сборки фиксирован: **x86-64 (SSE2)** — без SSE4.2/AVX/AVX2 и без кодирований POPCNT/TZCNT/LZCNT во встроенных хелперах; параметров сборки нет.

## Проверка выпуска

- ISA-скан каждого хелпера на дизассемблерном уровне с атрибуцией по символам (`isa-*.txt`) — ноль нарушений.
- Floor-transfer: exec-секции собранного CLI побайтно идентичны гейтнутому bun-шаблону (`cmp-*.txt`).
- Smoke `--version` на Linux-раннере и нативно на Windows-раннере (с сетевой изоляцией `KILO_DISABLE_MODELS_FETCH`/`KILO_DISABLE_PROJECT_CONFIG`); отчёты приложены к релизу.

## Работа на целевом железе

![Kilo CLI на Core 2 Duo E8400](.github/assets/kilocode_working_proof_screenshot.jpg)
*Kilo CLI отвечает в TUI на Windows; справа CPU-Z: Core 2 Duo E8400 (SSE4.1, без SSE4.2/POPCNT/AVX).*

<details>
<summary><b>Не входит · Сборка · Структура репозитория</b></summary>

### Не входит

- Semantic search (LanceDB) — см. ограничение выше.
- macOS, 32-бит, ARM.

### Сборка

Actions → **build** → Run workflow: Linux-джоба собирает CLI и хелперы, windows-джоба собирает на нативном windows-раннере (пины `BUN_NOSIGILL_RELEASE`, `KILO_SHA256` — в workflow). Релиз публикуется после смоуков обеих платформ.

### Структура

```
allowlist/  — разрешённые скану рантайм-гейтованные SIMD-семейства
patches/    — патчи kilo (bun.json tarballs, fff-fallback, revision gate) + SSE2-пол opentui
scripts/    — этапы CI-сборки и верификации (включая нативную windows-джобу)
tools/      — ISA-сканеры (ELF capstone; PE)
```

### Лицензия

Сборочные скрипты репозитория — MIT; бинари — под MIT Kilo Code (встроенные сторонние лицензии — в release notes).

</details>
