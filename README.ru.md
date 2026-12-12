# MacInfo

[English](README.md) | **Русский**

![macOS](https://shields.io15.6%2B-blue)
![Architecture](https://shields.io)
![Swift](https://shields.io)
[![License: MIT](https://shields.io)](LICENSE)
[![Build Status](https://github.comMacInfo/actions/workflows/build.yml/badge.svg)](https://github.comMacInfo/actions/workflows/build.yml)

**Ваш Mac. С первого взгляда. Все данные остаются на вашем Mac.**
Комплексный нативный центр мониторинга оборудования, системной телеметрии, управления охлаждением и обслуживания macOS с полупрозрачным стеклянным интерфейсом и настраиваемыми виджетами в строке меню.

---

## Обзор системы

Полная сводка об оборудовании и ОС вашего Mac: версия и сборка macOS, идентификатор модели, архитектура, количество ядер CPU, тип памяти, графика с версией Metal, переключатель серийного номера и быстрые системные действия.

<p align="center">
  <img src="screenshots/overview.png" alt="Обзор системы MacInfo" width="820">
</p>

---

## Живой мониторинг и виджеты строки меню

Отслеживайте загрузку CPU, распределение RAM, нагрузку GPU, пропускную способность SSD, скорость сети, состояние аккумулятора и термодатчики на настраиваемых карточках или закрепите живые индикаторы прямо в строке меню macOS.

<table>
  <tr>
    <td width="50%"><img src="screenshots/monitoring.png" alt="Панель живого мониторинга"></td>
    <td width="50%"><img src="screenshots/menubar.png" alt="Поповер телеметрии в строке меню"></td>
  </tr>
</table>

---

## Накопители и состояние S.M.A.R.T.

Просмотр физических дисков и смонтированных томов с определением ОС, живыми бейджами **температуры SSD/NVMe (`°C`)** и **остатка ресурса (`%`)**, нативной термо-телеметрией IOKit / IOHID NAND, тестом скорости дисков и управлением разделами EFI.

<p align="center">
  <img src="screenshots/storage.png" alt="Накопители и S.M.A.R.T." width="820">
</p>

---

## Графика и дисплеи

Просмотр количества ядер GPU, версии Metal, текущей загрузки графики и подробных параметров каждого подключённого монитора: разрешения, частоты обновления, запаса HDR и физических размеров.

<p align="center">
  <img src="screenshots/graphics.png" alt="Графика и дисплеи" width="820">
</p>

---

## Аудио и звуковые устройства

Переключение активных устройств вывода и ввода, регулировка громкости и баланса, смена частоты дискретизации, просмотр аудиокодеков и живой индикатор уровня микрофона.

<table>
  <tr>
    <td width="50%"><img src="screenshots/audio-output.png" alt="Устройства вывода звука"></td>
    <td width="50%"><img src="screenshots/audio-input.png" alt="Устройства ввода и уровень микрофона"></td>
  </tr>
</table>

---

## Сеть и Bluetooth

Мониторинг скорости сети в реальном времени, диагностика Ping/Jitter до шлюза и `1.1.1.1`, быстрое переключение DNS, читаемые названия чипсетов Wi-Fi и подробная информация о контроллере и устройствах Bluetooth.

<table>
  <tr>
    <td width="50%"><img src="screenshots/network.png" alt="Сетевая диагностика и интерфейсы"></td>
    <td width="50%"><img src="screenshots/bluetooth.png" alt="Контроллер и устройства Bluetooth"></td>
  </tr>
</table>

---

## Удаление программ, настройки и о программе

Полное удаление приложений вместе с остаточными кэшами и настройками, настройка интервала опроса и индикаторов в строке меню, а также проверка обновлений на GitHub.

<table>
  <tr>
    <td width="50%"><img src="screenshots/apps.png" alt="Деинсталлятор приложений"></td>
    <td width="50%"><img src="screenshots/settings.png" alt="Настройки и строка меню"></td>
  </tr>
</table>

<p align="center">
  <img src="screenshots/about.png" alt="О программе MacInfo" width="440">
</p>

---

## Системные требования

* **ОС:** macOS 15.6 (Sequoia) или новее
* **Архитектура:** Apple Silicon (M1 / M2 / M3 / M4 и новее) или процессоры Intel (включая OpenCore Hackintosh)

## Установка

1. Перейдите на страницу **[Releases](../../releases)** и скачайте нужный установщик `.dmg`:
   * `MacInfo-vX.X.X-arm64.dmg` — для Mac на **Apple Silicon**
   * `MacInfo-vX.X.X-x86_64.dmg` — для Mac на базе **Intel**
   * `MacInfo-vX.X.X-universal.dmg` — **универсальная** сборка (подходит для всех Mac)
2. Откройте скачанный `.dmg` и перетащите **MacInfo** в папку **Программы (Applications)**.

<p align="center">
  <img src="screenshots/dmg-installer.png" alt="Установщик DMG MacInfo" width="640">
</p>

### Первый запуск (Gatekeeper)

```bash
xattr -cr "/Applications/MacInfo.app"
```

### Индикатор уровня микрофона на Hackintosh (с отключённым AMFI)

```bash
BUNDLE_ID=\$(defaults read "/Applications/MacInfo.app/Contents/Info" CFBundleIdentifier 2>/dev/null || echo "com.opusit.MacInfo")
sqlite3 ~/Library/Application\ Support/com.apple.TCC/TCC.db "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceMicrophone', '\$BUNDLE_ID', 0, 2, 4, 1, 0);"
```

## Лицензия

Проект распространяется под лицензией MIT — подробности в файле [LICENSE](LICENSE).

## Автор

**Made by opusiT** ([@iTGower](https://github.com))
