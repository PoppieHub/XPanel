#!/bin/sh
# Профиль анимаций на живом сценарии: шаблон SwiftUI (рывки + где занят главный поток).
# Animation Hitches вместе с отдельным Time Profiler пишет ~1 ГБ/с и не успевает сохраниться.
#   ./Tools/profile.sh          — 25 с, демо-данные
#   ./Tools/profile.sh 40       — 40 с
#   ./Tools/profile.sh 25 live  — с настоящими серверами (спросит Touch ID)
# Результат — build/profile-<время>.trace (открывается в Instruments).
set -e
cd "$(dirname "$0")/.."
SECS=${1:-25}
./build.sh --profile >/dev/null 2>&1 || { echo "Сборка не удалась: ./build.sh --profile" >&2; exit 1; }
OUT="build/profile-$(date +%H%M%S).trace"
ENV="--env XPANEL_DEMO=1"
[ "$2" = "live" ] && ENV=""
echo "Запуск через 3 с. Повторяйте то, что дёргается: перетаскивайте окно между экранами, открывайте панели, листайте."
echo "Запись ${SECS} с, потом приложение закроется само."
sleep 3
# shellcheck disable=SC2086
xcrun xctrace record --template SwiftUI --time-limit "${SECS}s" \
  --output "$OUT" $ENV --launch -- build/XPanel-Profile.app/Contents/MacOS/XPanel
echo "Готово: $OUT"
