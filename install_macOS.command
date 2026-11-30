#!/bin/bash
# =========================================================
#  install_macOS.command — установщик Anime4K Center для macOS
#
#  Двойной клик в Finder или:
#      chmod +x install_macOS.command && ./install_macOS.command
#
#  Что делает:
#    1. проверяет Python 3.8+ и tkinter (Homebrew: /opt/homebrew —
#       Apple Silicon M1–M4, /usr/local — Intel);
#    2. скачивает актуальные исходники с GitHub (та же версия,
#       что в релизе) в ~/Anime4K-Center;
#    3. проверяет/ставит mpv, yt-dlp, ffmpeg, python-tk через brew;
#    4. делает ярлык «Anime4K Center.command» на рабочем столе;
#    5. по желанию сразу запускает приложение.
#
#  Параметры:  --dir КАТАЛОГ | --yes | --no-deps
# =========================================================
set -u

# Homebrew: Apple Silicon (M1–M4) — /opt/homebrew/bin, Intel — /usr/local/bin.
# Finder запускает .command с урезанным PATH, поэтому добавляем оба пути.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

REPO="iks5liv/Anime4K-Center"
ZIP_URL="https://codeload.github.com/${REPO}/zip/refs/heads/main"
APP_NAME="Anime4K Center"

TARGET="${ANIME4K_DIR:-$HOME/Anime4K-Center}"
ASSUME_YES=0
INSTALL_DEPS=1

# ------------------------------------------------------------------ helpers
say()  { printf '%s\n' "$*"; }
ok()   { printf '  \033[32m[+] %s\033[0m\n' "$*"; }
warn() { printf '  \033[33m[!] %s\033[0m\n' "$*"; }
err()  { printf '  \033[31m[x] %s\033[0m\n' "$*"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

pause() {
    # Окно Terminal закроется сразу после выхода — даём прочитать сообщение.
    [ -t 0 ] && { printf '\n  Нажмите Enter, чтобы закрыть… '; read -r _ || true; }
}

ask() {
    [ "$ASSUME_YES" = "1" ] && return 0
    printf '  ? %s [y/N] ' "$1"
    read -r _ans || _ans=""
    case "$_ans" in y|Y|yes|YES|д|Д|да|ДА) return 0 ;; *) return 1 ;; esac
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dir)      TARGET="${2:-}"; shift 2 ;;
        --dir=*)    TARGET="${1#*=}"; shift ;;
        -y|--yes)   ASSUME_YES=1; shift ;;
        --no-deps)  INSTALL_DEPS=0; shift ;;
        -h|--help)  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)          err "Неизвестный параметр: $1"; exit 1 ;;
    esac
done

if [ -z "$TARGET" ]; then
    err "Не задан каталог установки."
    pause; exit 1
fi
TARGET="${TARGET%/}"

say ""
say "  ==============================================="
say "   Anime4K Center — установка для macOS"
say "   $(sw_vers -productVersion 2>/dev/null || echo 'macOS')  ·  $(uname -m)"
say "  ==============================================="
say "   Каталог: $TARGET"

# ------------------------------------------------------------------ brew
step "1/6  Homebrew"

HAVE_BREW=0
if command -v brew >/dev/null 2>&1; then
    HAVE_BREW=1
    ok "Homebrew: $(command -v brew)"
else
    warn "Homebrew не найден — им удобнее всего поставить mpv и yt-dlp."
    say  '      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
fi

# ------------------------------------------------------------------ python
step "2/6  Python и tkinter"

PYTHON=""
for candidate in python3 /opt/homebrew/bin/python3 /usr/local/bin/python3 python; do
    if command -v "$candidate" >/dev/null 2>&1 || [ -x "$candidate" ]; then
        if "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
            PYTHON="$candidate"
            break
        fi
    fi
done

if [ -z "$PYTHON" ]; then
    err "Python 3.8+ не найден."
    if [ "$HAVE_BREW" = "1" ] && ask "Установить Python через brew?"; then
        brew install python || { err "brew install python не удался."; pause; exit 1; }
        PYTHON="$(command -v python3)"
    else
        say "      Установите вручную: brew install python"
        pause; exit 1
    fi
fi
ok "Python: $("$PYTHON" --version 2>&1)  ($PYTHON)"

HOLD_TK=0
if ! "$PYTHON" -c 'import tkinter' >/dev/null 2>&1; then
    warn "Нет модуля tkinter (нужен для окна лаунчера)."
    if [ "$HAVE_BREW" = "1" ] && [ "$INSTALL_DEPS" = "1" ] && ask "Установить python-tk через brew?"; then
        brew install python-tk || warn "brew install python-tk не удался."
    else
        say "      Установите вручную: brew install python-tk"
    fi
    "$PYTHON" -c 'import tkinter' >/dev/null 2>&1 || HOLD_TK=1
fi
[ "$HOLD_TK" = "0" ] && ok "tkinter: есть"

# ------------------------------------------------------------------ download
step "3/6  Исходники с GitHub"

TMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t anime4k) || { err "Не удалось создать временный каталог."; pause; exit 1; }
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

ZIP_FILE="$TMP_DIR/main.zip"
curl -fL --retry 3 --connect-timeout 20 -o "$ZIP_FILE" "$ZIP_URL" || { err "Не удалось скачать $ZIP_URL"; pause; exit 1; }
ok "Скачано: $(du -h "$ZIP_FILE" 2>/dev/null | cut -f1)"

UNPACK="$TMP_DIR/unpack"
mkdir -p "$UNPACK"
if command -v unzip >/dev/null 2>&1; then
    unzip -q "$ZIP_FILE" -d "$UNPACK" || { err "Ошибка распаковки (unzip)."; pause; exit 1; }
else
    "$PYTHON" - "$ZIP_FILE" "$UNPACK" <<'PYEOF' || { err "Ошибка распаковки (python zipfile)."; pause; exit 1; }
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    z.extractall(sys.argv[2])
PYEOF
fi

SRC_DIR=$(find "$UNPACK" -maxdepth 1 -mindepth 1 -type d | head -n 1)
if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/launcher.py" ]; then
    err "В архиве нет launcher.py — скачался не тот файл."
    pause; exit 1
fi
ok "Исходники распакованы"

# ------------------------------------------------------------------ install
step "4/6  Установка файлов"

if [ -f "$TARGET/launcher.py" ]; then
    ok "Каталог уже существует — обновляю файлы поверх (настройки сохраняются)"
else
    mkdir -p "$TARGET" || { err "Нет доступа к $TARGET"; pause; exit 1; }
    ok "Создан каталог $TARGET"
fi

cp -R -f "$SRC_DIR"/. "$TARGET"/ 2>/dev/null || cp -R "$SRC_DIR"/. "$TARGET"/

chmod +x "$TARGET/Start_macOS.command" 2>/dev/null || true
chmod +x "$TARGET/Start_Linux.sh" 2>/dev/null || true
chmod +x "$TARGET/portable_config/whisper/ai_subs.sh" 2>/dev/null || true
# Файлы скачаны из интернета — снимаем карантин, иначе macOS их блокирует.
xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
ok "Файлы на месте: $(find "$TARGET" -type f | wc -l | tr -d ' ') шт."

# ------------------------------------------------------------------ deps
step "5/6  Зависимости (mpv, yt-dlp, ffmpeg)"

missing=""
command -v mpv    >/dev/null 2>&1 || [ -x "$TARGET/mpv" ]    || missing="$missing mpv"
command -v yt-dlp >/dev/null 2>&1 || [ -x "$TARGET/yt-dlp" ] || missing="$missing yt-dlp"
command -v ffmpeg >/dev/null 2>&1 || missing="$missing ffmpeg"

if [ -z "$missing" ]; then
    ok "mpv, yt-dlp, ffmpeg — есть"
else
    warn "Не найдено:$missing"
    if [ "$HAVE_BREW" = "1" ] && [ "$INSTALL_DEPS" = "1" ]; then
        say "      Команда: brew install$missing"
        if ask "Установить эти пакеты сейчас?"; then
            # shellcheck disable=SC2086
            brew install $missing || warn "brew завершился с ошибкой — поставьте пакеты вручную."
        else
            warn "Пропущено. Позже: brew install$missing"
        fi
    else
        say "      Установите вручную: brew install$missing"
    fi
fi

# ------------------------------------------------------------------ shortcut
step "6/6  Ярлык и запуск"

if [ -d "$HOME/Desktop" ]; then
    DESKTOP_CMD="$HOME/Desktop/Anime4K Center.command"
    cat > "$DESKTOP_CMD" <<DESKTOP
#!/bin/bash
# Ярлык Anime4K Center — запускает установленную копию.
exec "$TARGET/Start_macOS.command" "\$@"
DESKTOP
    chmod +x "$DESKTOP_CMD"
    xattr -dr com.apple.quarantine "$DESKTOP_CMD" 2>/dev/null || true
    ok "Ярлык на рабочем столе: $DESKTOP_CMD"
else
    warn "Рабочий стол не найден — ярлык не создан."
fi

if [ -f "$TARGET/setup.py" ]; then
    say ""
    ( cd "$TARGET" && "$PYTHON" setup.py --check ) || warn "Проверка сообщила о недостающих компонентах (см. выше)."
fi

say ""
say "  -----------------------------------------------"
say "   Готово: $APP_NAME установлен"
say "   Каталог: $TARGET"
say "   Запуск:  $TARGET/Start_macOS.command"
say "  -----------------------------------------------"

if [ "$HOLD_TK" = "1" ]; then
    warn "Без tkinter окно не заведётся — установите: brew install python-tk"
    pause
    exit 0
fi

if ask "Запустить Anime4K Center сейчас?"; then
    cd "$TARGET" || exit 1
    exec ./Start_macOS.command
fi

pause
