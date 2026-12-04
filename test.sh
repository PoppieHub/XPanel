#!/bin/sh
# Все тесты: модульные + снимки интерфейса.
#   ./test.sh            — всё
#   ./test.sh --fast     — без сборки приложения и снимков
#   XPANEL_TEST_FILTER=ссылк ./test.sh --fast   — только тесты с подстрокой в названии
#   XPANEL_IT_URL=... XPANEL_IT_USER=... XPANEL_IT_PASS=... ./test.sh --fast — плюс проверка настоящей панели
set -e
cd "$(dirname "$0")"
# Формат кода: swift-format из Xcode (.swift-format).
if ! xcrun swift-format lint --strict --recursive --configuration .swift-format Package.swift Sources Tests Tools 2>/tmp/xpanel-format.txt; then
  head -20 /tmp/xpanel-format.txt
  echo "Код не отформатирован: xcrun swift-format format -i -r --configuration .swift-format Package.swift Sources Tests Tools" >&2
  exit 1
fi
# Карта кода для людей и агентов — всегда по текущему коду
swift Tools/make_map.swift > docs/MAP.md
# Тесты проверяют русские тексты: переводы из каталога, язык — русский
mkdir -p .build/l10n
xcrun xcstringstool compile Resources/Localizable.xcstrings -o .build/l10n >/dev/null
export XPANEL_L10N="$(pwd)/.build/l10n/ru.lproj"
if [ "$1" != "--fast" ]; then
  ./build.sh >/dev/null
  export XPANEL_APP_BINARY="$(pwd)/build/XPanel.app/Contents/MacOS/XPanel"
fi
# Без этой проверки при ошибке компиляции запустился бы старый бинарник и показал «упало: 0»
log="$(mktemp -t xpanel-tests-build)"
if ! swift build --product xpanel-tests >"$log" 2>&1; then
  if grep -qE "\.swift:[0-9]+:[0-9]+: .*error:" "$log"; then
    grep -E "\.swift:[0-9]+:[0-9]+: .*error:" -A3 "$log" | sed 's/\x1b\[[0-9;]*m//g'
  else
    tail -30 "$log" | sed 's/\x1b\[[0-9;]*m//g'
  fi
  rm -f "$log"
  echo "Тесты не собрались." >&2
  exit 1
fi
grep -E "warning: unre" "$log" || true
rm -f "$log"
exec "$(swift build --product xpanel-tests --show-bin-path)/xpanel-tests" -AppleLanguages '(ru)' -AppleLocale ru_RU
