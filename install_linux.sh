#!/usr/bin/env bash
# =========================================================
#  install_linux.sh — установщик Anime4K Center для Linux
#
#  Что делает:
#    1. проверяет Python 3.8+ и tkinter;
#    2. скачивает актуальные исходники с GitHub (та самая
#       «починенная» версия, что и в релизе) в ~/Anime4K-Center;
#    3. проверяет mpv, yt-dlp, ffmpeg и подсказывает/ставит
#       недостающие пакеты;
#    4. создаёт ярлык «Anime4K Center» в меню приложений
#       и на рабочем столе (если он есть);
#    5. по желанию сразу запускает приложение.
#
#  Запуск:
#      bash install_linux.sh                 # в ~/Anime4K-Center
#      bash install_linux.sh --dir ~/apps/anime4k
#      bash install_linux.sh --yes           # без вопросов
#      bash install_linux.sh --no-deps       # не трогать пакеты
#
#  Ничего в системе не удаляется: обновление просто копирует
#  новые файлы поверх старых, ваши настройки не затираются.
# =========================================================
set -u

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

usage() {
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

ask() {
    # ask "вопрос" → 0 = да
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
        -h|--help)  usage; exit 0 ;;
        *)          err "Неизвестный параметр: $1"; usage; exit 1 ;;
    esac
done

if [ -z "$TARGET" ]; then
    err "Не задан каталог установки."
    exit 1
fi
TARGET="${TARGET%/}"

say ""
say "  ==============================================="
say "   Anime4K Center — установка для Linux"
say "  ==============================================="
say "   Каталог: $TARGET"

# ------------------------------------------------------------------ python
step "1/6  Python и tkinter"

PYTHON=""
for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1; then
        # Отсекаем заглушку Microsoft Store и старые версии: нужен 3.8+.
        if "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
            PYTHON="$candidate"
            break
        fi
    fi
done

if [ -z "$PYTHON" ]; then
    err "Python 3.8+ не найден."
    say "      Ubuntu/Debian: sudo apt install -y python3 python3-tk"
    say "      Arch:          sudo pacman -S --needed python tk"
    say "      Fedora:        sudo dnf install -y python3 python3-tkinter"
    say "      openSUSE:      sudo zypper install python3 python3-tk"
    exit 1
fi
ok "Python: $("$PYTHON" --version 2>&1)"

if ! "$PYTHON" -c 'import tkinter' >/dev/null 2>&1; then
    warn "Нет модуля tkinter (нужен для окна лаунчера)."
    say  "      Ubuntu/Debian: sudo apt install -y python3-tk"
    say  "      Arch:          sudo pacman -S --needed tk"
    say  "      Fedora:        sudo dnf install -y python3-tkinter"
    say  "      openSUSE:      sudo zypper install python3-tk"
    HOLD_TK=1
else
    ok "tkinter: есть"
    HOLD_TK=0
fi

# ------------------------------------------------------------------ download
step "2/6  Исходники с GitHub"

TMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t anime4k) || { err "Не удалось создать временный каталог."; exit 1; }
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

ZIP_FILE="$TMP_DIR/main.zip"
if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --connect-timeout 20 -o "$ZIP_FILE" "$ZIP_URL" || { err "Не удалось скачать $ZIP_URL"; exit 1; }
elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 --timeout=20 -O "$ZIP_FILE" "$ZIP_URL" || { err "Не удалось скачать $ZIP_URL"; exit 1; }
else
    err "Нужен curl или wget."
    say  "      Ubuntu/Debian: sudo apt install -y curl"
    exit 1
fi
ok "Скачано: $(du -h "$ZIP_FILE" 2>/dev/null | cut -f1)"

UNPACK="$TMP_DIR/unpack"
mkdir -p "$UNPACK"

if command -v unzip >/dev/null 2>&1; then
    unzip -q "$ZIP_FILE" -d "$UNPACK" || { err "Ошибка распаковки (unzip)."; exit 1; }
else
    # zipfile из стандартной библиотеки — unzip может быть не установлен.
    "$PYTHON" - "$ZIP_FILE" "$UNPACK" <<'PYEOF' || { err "Ошибка распаковки (python zipfile)."; exit 1; }
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    z.extractall(sys.argv[2])
PYEOF
fi

SRC_DIR=$(find "$UNPACK" -maxdepth 1 -mindepth 1 -type d | head -n 1)
if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/launcher.py" ]; then
    err "В архиве нет launcher.py — скачался не тот файл."
    exit 1
fi
ok "Исходники распакованы"

# ------------------------------------------------------------------ install
step "3/6  Установка файлов"

if [ -f "$TARGET/launcher.py" ]; then
    ok "Каталог уже существует — обновляю файлы поверх (настройки сохраняются)"
else
    mkdir -p "$TARGET" || { err "Нет доступа к $TARGET"; exit 1; }
    ok "Создан каталог $TARGET"
fi

# cp -R -f: копируем содержимое архива поверх установки.
# Пользовательские файлы (cookies.txt, watch_later, кэш) не удаляются.
cp -R -f "$SRC_DIR"/. "$TARGET"/ 2>/dev/null || cp -R "$SRC_DIR"/. "$TARGET"/

chmod +x "$TARGET/Start_Linux.sh" 2>/dev/null || true
chmod +x "$TARGET/portable_config/whisper/ai_subs.sh" 2>/dev/null || true
ok "Файлы на месте: $(find "$TARGET" -type f | wc -l) шт."

# ------------------------------------------------------------------ deps
step "4/6  Зависимости (mpv, yt-dlp, ffmpeg)"

missing=""
command -v mpv    >/dev/null 2>&1 || [ -x "$TARGET/mpv" ]    || missing="$missing mpv"
command -v yt-dlp >/dev/null 2>&1 || [ -x "$TARGET/yt-dlp" ] || missing="$missing yt-dlp"
command -v ffmpeg >/dev/null 2>&1 || missing="$missing ffmpeg"

if [ -z "$missing" ]; then
    ok "mpv, yt-dlp, ffmpeg — есть"
else
    warn "Не найдено:$missing"

    PM=""
    for c in apt-get dnf pacman zypper apk; do
        command -v "$c" >/dev/null 2>&1 && { PM="$c"; break; }
    done

    case "$PM" in
        apt-get) PKGS="mpv yt-dlp ffmpeg";          INST="sudo apt-get install -y" ;;
        dnf)     PKGS="mpv yt-dlp ffmpeg";          INST="sudo dnf install -y" ;;
        pacman)  PKGS="mpv yt-dlp ffmpeg";          INST="sudo pacman -S --needed" ;;
        zypper)  PKGS="mpv yt-dlp ffmpeg";          INST="sudo zypper install -y" ;;
        apk)     PKGS="mpv yt-dlp ffmpeg";          INST="sudo apk add" ;;
        *)       PKGS="";                           INST="" ;;
    esac

    if [ "$INSTALL_DEPS" = "1" ] && [ -n "$PM" ]; then
        say  "      Команда: $INST $PKGS"
        if ask "Установить эти пакеты сейчас?"; then
            # shellcheck disable=SC2086
            $INST $PKGS || warn "Установка пакетов завершилась с ошибкой — поставьте их вручную."
        else
            warn "Пропущено. Можно доустановить позже: $INST $PKGS"
        fi
    else
        say  "      Установите вручную: ${INST:-<пакетный менеджер>} ${PKGS:-mpv yt-dlp ffmpeg}"
    fi
fi

# ------------------------------------------------------------------ shortcut
step "5/6  Ярлыки"

ICON="$TARGET/docs/icon.png"
[ -f "$ICON" ] || ICON="$TARGET/Anime4K_Center.ico"

DESKTOP_FILE="$HOME/.local/share/applications/anime4k-center.desktop"
mkdir -p "$HOME/.local/share/applications" 2>/dev/null || true
cat > "$DESKTOP_FILE" <<DESKTOP
[Desktop Entry]
Type=Application
Version=1.0
Name=Anime4K Center
Comment=Домашний 4K-кинотеатр: аниме, фильмы и сериалы
Exec=$TARGET/Start_Linux.sh
Path=$TARGET
Icon=$ICON
Terminal=false
Categories=AudioVideo;Player;Video;
Keywords=anime;4K;mpv;video;player;
DESKTOP
chmod +x "$DESKTOP_FILE" 2>/dev/null || true
ok "Пункт меню: $DESKTOP_FILE"

if [ -d "$HOME/Desktop" ]; then
    cp -f "$DESKTOP_FILE" "$HOME/Desktop/anime4k-center.desktop" 2>/dev/null && {
        chmod +x "$HOME/Desktop/anime4k-center.desktop" 2>/dev/null || true
        # GNOME/Nautilus считает ярлык «недоверенным» и прячет его — снимаем флаг.
        command -v gio >/dev/null 2>&1 && gio set "$HOME/Desktop/anime4k-center.desktop" metadata::trusted true 2>/dev/null || true
        ok "Ярлык на рабочем столе"
    }
fi

# ------------------------------------------------------------------ check + run
step "6/6  Проверка и запуск"

if [ -f "$TARGET/setup.py" ]; then
    say ""
    ( cd "$TARGET" && "$PYTHON" setup.py --check ) || warn "Проверка сообщила о недостающих компонентах (см. выше)."
fi

say ""
say "  -----------------------------------------------"
say "   Готово: $APP_NAME установлен"
say "   Каталог: $TARGET"
say "   Запуск:  $TARGET/Start_Linux.sh"
say "  -----------------------------------------------"

if [ "$HOLD_TK" = "1" ]; then
    warn "Без tkinter окно не заведётся — сначала доустановите пакет из шага 1."
    exit 0
fi

if ask "Запустить Anime4K Center сейчас?"; then
    cd "$TARGET" || exit 1
    exec ./Start_Linux.sh
fi
