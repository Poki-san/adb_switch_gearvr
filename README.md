# Gear VR Switch

Скрипты для Windows (`.bat`) и Linux (`.sh`), которые через ADB **отключают**
службу Samsung Gear VR на телефоне и так же легко **включают** её обратно.

| Режим | Что получаете |
|-------|---------------|
| Выключено (`disable`) | Телефон, вставленный в очки Gear VR, остаётся обычным Android. Очки можно использовать как держатель/док (например, с NOLO и Cardboard-приложениями). VR не запускается. |
| Включено (`enable`) | Обычный Gear VR: при стыковке запускается Oculus Home. |

Корень не нужен. APK не удаляются: служба убирается только из профиля
пользователя 0 (`pm uninstall -k --user 0`), файл в `/system`, данные и кеш
остаются на месте. Разрешения, доступ к уведомлениям и признак «настройка
завершена» скрипт сохраняет перед выключением и возвращает при включении.

Проверено на **Samsung Galaxy S9+ (SM-G965F), Android 10**, с живой стыковкой
очков Gear VR — см. [«Что проверено»](#что-проверено).

---

## Быстрый старт

Требования:

- Samsung, совместимый с Gear VR, Android 5.1+;
- включённая отладка по USB (**Настройки → О телефоне → 7 раз «Номер сборки»**,
  затем **Параметры разработчика → Отладка по USB**);
- ADB: скрипты сначала ищут его рядом с собой (`platform-tools-windows\adb.exe`
  или `platform-tools-linux/adb` — они уже лежат в папке), иначе берут из `PATH`.

### Linux

```bash
chmod +x gearvr_switch.sh

./gearvr_switch.sh disable   # очки как док, VR не запускается
./gearvr_switch.sh enable    # вернуть Gear VR
./gearvr_switch.sh status    # текущее состояние
./gearvr_switch.sh wizard    # убрать мастер после первой стыковки (см. ниже)
./gearvr_switch.sh help      # справка
```

### Windows

```bat
gearvr_switch.bat            :: интерактивное меню (1-4, 0 - выход)
gearvr_switch.bat disable
gearvr_switch.bat enable
gearvr_switch.bat status
gearvr_switch.bat wizard
```

Двойной клик по `gearvr_switch.bat` открывает меню, в конце окно остаётся
открытым, чтобы можно было прочитать результат.

### Несколько подключённых устройств

```bash
ANDROID_SERIAL=22540aa87d0d7ece ./gearvr_switch.sh disable    # Linux
set ANDROID_SERIAL=22540aa87d0d7ece && gearvr_switch.bat disable   :: Windows
```

Список устройств: `adb devices`.

---

## Что делают команды

| Команда | Действия |
|---------|----------|
| `disable` | Снимает снимок настроек в `.gearvr_state`, убирает службу `com.samsung.android.hmt.vrsvc` из профиля пользователя 0, выключает пакеты из `gearvr_packages.txt`, возвращает заводские версии приложений Meta, отправляет `HOME` (если VR запущен прямо сейчас — выходит из него). |
| `enable` | Возвращает службу (`install-existing`), восстанавливает снимок (разрешения, слушатель уведомлений, флаг мастера), возвращает заводские версии Meta, включает `com.oculus.horizon` и мастер, выставляет `vr_setupwizard_completed=1`. |
| `status` | Показывает состояние пакетов, версии приложений Meta, состояние Oculus и флаг мастера. |
| `wizard` | Только «долечивает» флаг мастера: Meta к заводским, Oculus и мастер включены, `vr_setupwizard_completed=1`. Службу **не** переустанавливает. |

### Списки пакетов

Формат всех файлов: один пакет в строке, пустые строки и `#` игнорируются.
Отсутствующие на телефоне пакеты пропускаются (`[skip]`).

| Файл | Назначение | `disable` | `enable` |
|------|-----------|-----------|----------|
| [gearvr_strong_packages.txt](./gearvr_strong_packages.txt) | пакеты, которые система включает сама при стыковке | `pm uninstall -k --user 0` | `pm install-existing --user 0` |
| [gearvr_packages.txt](./gearvr_packages.txt) | необязательные пакеты | `pm disable-user --user 0` | `pm enable --user 0` |
| [gearvr_quirk_packages.txt](./gearvr_quirk_packages.txt) | держать установленными, но выключенными (сейчас пуст) | `disable` | `disable` |
| [gearvr_meta_fix.txt](./gearvr_meta_fix.txt) | приложения Meta, обновления которых ломают Oculus | `pm uninstall` (снять обновление) | то же |

Сейчас в `gearvr_strong_packages.txt` один пакет — `com.samsung.android.hmt.vrsvc`,
этого достаточно.

---

## Как это работает

### 1. Почему `pm disable-user` не помогает

В `system_server` живёт `GearVrManagerService`. Как только он видит стыковку
`04e8:a500` (Gear VR), он принудительно включает службу и запускает VR-экран:

```
GearVrManagerService: notifyDockEventChanged event=1(1) ids=04e8:a500
GearVrManagerService: vr service now force enabled!
PackageManager: setEnabledSetting : packageName = com.samsung.android.hmt.vrsvc ... newState = 1 (ENABLED)
START u0 {cmp=com.samsung.android.hmt.vrsvc/...MetaScreenActivity} from uid 1000
```

Поэтому выключенная через `disable-user` служба «оживает» при каждой стыковке.

### 2. Что используется вместо этого

| Вариант | Результат |
|---------|-----------|
| `pm disable-user` | система обходит при стыковке (см. выше) |
| `pm suspend` | VR блокирует, но Android показывает системное окно «приложение приостановлено», которое мешает другим приложениям (NOLO) |
| `pm hide`, отключение компонент | требуют системных разрешений (`SecurityException`) |
| **`pm uninstall -k --user 0`** | пакета нет в профиле пользователя 0 → `GearVrManagerService` не может его включить. APK остаётся в `/system`, данные и кеш сохраняются. **Это и использует скрипт.** |

Проверено: при выключенной службе стыковка видна в логах, но не происходит
ничего — ни `force enabled`, ни `MetaScreenActivity`.

### 3. Что сохраняется и восстанавливается

`pm uninstall --user 0` убирает не только «доступность» пакета, но и
зарегистрированные компоненты и значения по умолчанию. Поэтому `disable`
пишет снимок в `.gearvr_state`, а `enable` его применяет:

- слушатель уведомлений Gear VR (после `install-existing` пакет в состоянии
  `stopped`, поэтому приложение один раз запускается, потом отправляется `HOME`,
  регистрация проверяется и при необходимости повторяется);
- включённые сервисы доступности;
- выданные runtime-разрешения;
- значение `vr_setupwizard_completed` (записывается **последним** — запуск
  приложения может его сбросить).

Файл `.gearvr_state` существует только пока служба выключена и удаляется после
успешного `enable`.

### 4. Приложения Meta ломают Oculus (чёрный экран, «Oculus требует установки»)

Отдельная причина, не связанная с отключением службы. Oculus при старте читает
first-party настройки через preload-приложения Meta. Обновлённые сборки Meta
проверяют подпись вызывающего и не признают ключ Oculus:

```
SecurityException: Access denied. Caller is not trusted:
TrustedCallerInfo{isTrusted=false, signature=..., packageNames=[com.oculus.horizon, com.oculus.home]}
```

Oculus падает, VR-экран гибнет вместе с его провайдером (`am_kill ...
depends on provider ... GatekeeperContentProvider`) — получается чёрный экран.

| Пакет | Работает | Ломает |
|-------|----------|--------|
| `com.facebook.system` (Meta App Installer) | заводская **55.1.0** | 108.x, 141.x и новее |
| `com.facebook.appmanager` (Meta App Manager) | заводская **55.1.0** | 108.x, 141.x и новее |

Лечение — снять обновление, вернув заводскую версию (данные не затрагиваются):

```bash
adb shell pm uninstall com.facebook.system
adb shell pm uninstall com.facebook.appmanager
```

Скрипт делает это сам в `disable`, `enable` и `wizard` и печатает:

```
[ok]   com.facebook.system at factory version (55.1.0)
```

или, если обновление реально снималось:

```
[fix]  com.facebook.system: 141.0.76 -> 55.1.0 (factory version)
```

> ⚠️ **Не давайте Play Store обновлять эти два приложения.** После обновления
> Oculus снова перестанет запускаться. Отключите для них автообновление, а если
> обновились — повторите `enable` (или `pm uninstall` выше).

### 5. Мастер настройки после `enable`

Мастер показывается, когда `vr_setupwizard_completed` = 0. Флаг лежит в
`Settings.Global` (значение по модулю 3): `0` и `2` — мастер, `1` — VR.

Почему выставленная `1` иногда слетает:

1. Служба держит свой `vr_platform_mode` не в `Settings`, а в приватном
   провайдере `content://com.samsung.android.hmt.vrsvc.vr/global`, закрытом
   signature-разрешением — из shell его не прочитать и не записать.
2. При стыковке `SetupWizardEvent` сначала вызывает `checkSetupWizard()`: если
   `vr_platform_mode` = 0, флаг **сбрасывается** в 0, и только потом ставится
   `vr_platform_mode` = 1:

   ```
   SetupWizardEvent: checkSetupWizard...
   SetupChecker: gearvr setupwizard state changed! 1 => 0
   ```

3. Наш способ отключения — переустановка службы, а она **стирает данные
   провайдера**. Поэтому первая стыковка после `enable` снова видит 0.

Без root это не обойти, поэтому в скрипте есть команда `wizard`. Рабочий порядок:

```bash
./gearvr_switch.sh enable     # 1. включили службу
# 2. вставили телефон в очки; если появился мастер — вынуть телефон
./gearvr_switch.sh wizard     # 3. выставить флаг заново (провайдер уже «прогрет»)
# 4. вставили телефон — VR запускается без мастера
```

Дальше VR работает без `wizard`, пока вы снова не сделаете `disable` → `enable`.
Если мастер не появляется — `wizard` не нужен.

---

## Вывод `status`

```
Device: 22540aa87d0d7ece

  PACKAGE                                       STATE
  --------------------------------------------- ---------------
  com.samsung.android.hmt.vrshell               not installed
  com.samsung.android.hmt.vrsvc                 enabled

  META APPS                                     VERSION
  --------------------------------------------- ---------------
  com.facebook.system                           55.1.0  [factory]
  com.facebook.appmanager                       55.1.0  [factory]

  OCULUS                                        STATE
  --------------------------------------------- ---------------
  com.oculus.horizon                            enabled
  com.samsung.android.app.vrsetupwizard         enabled

  VR SETTINGS                                   VALUE
  --------------------------------------------- ---------------
  vr_setupwizard_completed                      1

  Installed: 1, off: 0
  Gear VR services are ON.
```

- состояние пакетов: `enabled`, `DISABLED`, `SUSPENDED`, `REMOVED (off)`
  (удалён для пользователя 0, данные сохранены), `not installed`;
- `META APPS`: `[factory]` — всё хорошо; `[UPDATED (breaks Oculus!)]` — снова
  приехало обновление Meta, нужен `enable`;
- `VR SETTINGS`: `0` — при стыковке появится мастер, нужен `wizard`.

---

## Что проверено

Прогнано на живом телефоне, логи снимались до и после каждой стыковки
(событие `04e8:a500`), крэши проверялись по буферу `crash`.

| Шаг | Действие | Экран | Логи |
|-----|----------|-------|------|
| 1 | `disable` → стыковка | обычный Android | стыковка есть, но `force enabled` = 0, `setEnabledSetting` = 0, `MetaScreenActivity` = 0, стартов VR-активити = 0, `vrsvc` для user 0 = 0 |
| 2 | `enable` → стыковка | мастер настройки (один раз) | `gearvr setupwizard state changed! 1 => 0` → `reason=setup_wizard setupWizardComplete=0`; крэшей 0 |
| 3 | `wizard` → стыковка | Oculus Home / VR | сброса флага 0, мастер не запускался, `checkOculusSetup oculusState=1`, стартовали `com.oculus.home/.HomeActivity` и `com.oculus.vrshell/.MainActivity`; крэшей 0 |

Не проверялось (нужно руками с железом): работа NOLO, картинка и трекинг в самих
очках, `.bat` на настоящем `cmd.exe` (тестировался под Wine).

---

## Ручные команды

```bash
adb shell pm list packages -u | grep hmt              # какие VR-пакеты есть
adb shell cmd package list packages --user 0          # что доступно пользователю 0
adb shell settings get global vr_setupwizard_completed # 1 — мастер не появится
adb shell dumpsys package com.facebook.system | grep versionName
```

Вернуть службу, если скрипта нет под рукой:

```bash
adb shell pm install-existing --user 0 com.samsung.android.hmt.vrsvc
```

Выключить, если скрипта нет под рукой:

```bash
adb shell pm uninstall -k --user 0 com.samsung.android.hmt.vrsvc
```

Следить за стыковкой в реальном времени:

```bash
adb logcat | grep -E "GearVrManager|MetaScreenActivity|SetupChecker|oculus|am_crash"
```

---

## Возможные проблемы

| Симптом | Что делать |
|---------|------------|
| `adb: no devices/emulators found` | Включите отладку по USB, примите RSA-запрос, проверьте кабель/драйверы. |
| `device unauthorized` | На телефоне нажмите «Разрешить»; при необходимости отзовите авторизации в параметрах разработчика. |
| `more than one device/emulator` | Укажите `ANDROID_SERIAL`. |
| `adb not found` | Оставьте рядом `platform-tools-windows` / `platform-tools-linux` или добавьте `adb` в `PATH`. |
| `[fail] <пакет>` | Остальные пакеты обрабатываются дальше, система не ломается. Для «сильного» пакета скрипт сам пробует `disable-user`, если `uninstall` не удался. |
| После `enable` появился мастер | Ожидаемо для первой стыковки: вынуть телефон, выполнить `wizard`, вставить снова. |
| Мастер появляется каждый раз | Проверьте `status`: `vr_setupwizard_completed` должен быть `1`, Meta — `[factory]`, `com.oculus.horizon` — `enabled`. |
| Oculus вылетает, чёрный экран, «требует установки» | Обновились приложения Meta → `enable` (или `adb shell pm uninstall com.facebook.system` и `adb shell pm uninstall com.facebook.appmanager`). |
| После `enable` VR не грузится | Интернет нужен только для первой настройки Oculus; проверьте, что `com.oculus.horizon` включён. |
| Слушатель уведомлений Gear VR пропал | `adb shell cmd notification allow_listener com.samsung.android.hmt.vrsvc/com.samsung.android.hmt.vrsvc.service.NotificationListener` |

---

## Ограничения

- Root не требуется, но скрипт меняет состояние системного приложения Samsung.
  Действия выполняются на ваш риск.
- Полностью «выключить» Gear VR на уровне системы без root нельзя: событие
  стыковки обрабатывает `system_server`. Скрипт делает так, что запустить
  VR-службу он уже не может.
- Скрипт не удаляет данные приложений и не чистит кеш (это и не нужно).
- Пакеты `com.oculus.*` и NOLO (`com.nolovr.*`) не трогаются. Приложения Meta
  не выключаются, а возвращаются к заводской версии.
- Первая стыковка после `disable` → `enable` может один раз показать мастер —
  это следствие переустановки службы, лечится командой `wizard`.

## Файлы проекта

| Файл | Что это |
|------|---------|
| `gearvr_switch.sh` | основной скрипт для Linux |
| `gearvr_switch.bat` | основной скрипт для Windows |
| `gearvr_strong_packages.txt` | служба Gear VR (снимается/возвращается) |
| `gearvr_packages.txt` | необязательные пакеты (`disable-user`) |
| `gearvr_quirk_packages.txt` | пакеты, которые держим выключенными (пуст) |
| `gearvr_meta_fix.txt` | приложения Meta, обновления которых ломают Oculus |
| `check_apk.sh` | утилита: пакет/версия/подпись любого APK (на случай ручной установки) |
| `platform-tools-linux/`, `platform-tools-windows/` | комплект ADB |
| `.gearvr_state` | снимок настроек, существует только пока служба выключена |
