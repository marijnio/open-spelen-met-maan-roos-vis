#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ASSETS_DIR="${SMRV_ASSETS_DIR:-${REPO_ROOT}/assets}"
INCLUDE_ASSETS=true
OUTPUT_PATH="${REPO_ROOT}/build/game.love"
LOVE_ANDROID_DIR="${LOVE_ANDROID_DIR:-}"
BUILD_APK=true
APP_NAME="Maan Roos Vis"
APK_NAME=""
ICON_PATH="${REPO_ROOT}/logo.png"

usage() {
  cat <<'EOF'
Usage: scripts/build_android.sh [options]

Packages the LÖVE Lua code (and optionally local converted assets) into a .love
bundle, embeds it into love-android, and builds the Android debug APK by default,
without modifying or tracking anything in Git.

Options:
  --assets-dir <path>    Directory containing manifest.lua and converted media
                         (default: $SMRV_ASSETS_DIR or <repo>/assets)
  --no-assets            Build a code-only .love (side-load assets to Android save dir)
  --output <path>        Output .love path (default: <repo>/build/game.love)
  --love-android <path>  Path to local love-android checkout (auto-detected from
                         $LOVE_ANDROID_DIR, <repo>/love-android, or ../love-android)
  --app-name <name>      Android app title (default: Maan Roos Vis)
  --apk-name <name>      Output APK filename in build dir (default: derived from --app-name, e.g. maan-roos-vis-debug.apk)
  --icon <path>          App icon PNG path (default: <repo>/logo.png)
  --build-apk            Run Gradle in --love-android and copy APK into build/ (default)
  --love-only            Only build the .love bundle (skip embedding and APK compilation)
  -h, --help             Show this help text
EOF
}

slugify_name() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

resize_icon() {
  local src="$1"
  local dst="$2"
  local size="$3"
  mkdir -p "$(dirname "${dst}")"
  if command -v magick >/dev/null 2>&1; then
    magick "${src}" -resize "${size}x${size}!" "PNG32:${dst}"
  elif command -v convert >/dev/null 2>&1; then
    convert "${src}" -resize "${size}x${size}!" "PNG32:${dst}"
  elif command -v sips >/dev/null 2>&1; then
    sips -z "${size}" "${size}" "${src}" --out "${dst}" >/dev/null
  elif command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
    python3 -c '
import sys
from PIL import Image
src, dst, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
Image.open(src).convert("RGBA").resize((size, size), Image.LANCZOS).save(dst, "PNG")
' "${src}" "${dst}" "${size}"
  else
    echo "Error: Cannot resize icon; install ImageMagick (magick/convert), sips, or Python Pillow." >&2
    exit 1
  fi
}

resize_adaptive_foreground() {
  local src="$1"
  local dst="$2"
  local size="$3"
  mkdir -p "$(dirname "${dst}")"
  if command -v python3 >/dev/null 2>&1 && python3 -c "import PIL" >/dev/null 2>&1; then
    python3 -c '
import sys
from PIL import Image

src, dst, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
im = Image.open(src).convert("RGBA")
w, h = im.size

bg = None
sample_y = max(0, min(h - 1, h // 10))
px = im.getpixel((w // 2, sample_y))
if px[3] >= 250:
    bg = px
else:
    for y in range(h):
        p = im.getpixel((w // 2, y))
        if p[3] >= 250:
            bg = p
            break
if bg is None:
    bg = (39, 45, 111, 255)

canvas = Image.new("RGBA", (size, size), bg)
inner = max(1, int(round(size * 0.65)))
scaled = im.resize((inner, inner), Image.LANCZOS)
offset = (size - inner) // 2
canvas.alpha_composite(scaled, (offset, offset))
canvas.save(dst, "PNG")
' "${src}" "${dst}" "${size}"
  elif command -v magick >/dev/null 2>&1; then
    local inner=$(( (size * 65 + 50) / 100 ))
    magick "${src}" -resize "${inner}x${inner}!" -gravity center -background "rgb(39,45,111)" -extent "${size}x${size}" "PNG32:${dst}"
  elif command -v convert >/dev/null 2>&1; then
    local inner=$(( (size * 65 + 50) / 100 ))
    convert "${src}" -resize "${inner}x${inner}!" -gravity center -background "rgb(39,45,111)" -extent "${size}x${size}" "PNG32:${dst}"
  else
    resize_icon "${src}" "${dst}" "${size}"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --assets-dir)
      [[ $# -ge 2 ]] || { echo "Error: --assets-dir requires a path" >&2; exit 1; }
      ASSETS_DIR="$2"
      shift 2
      ;;
    --no-assets)
      INCLUDE_ASSETS=false
      shift
      ;;
    --output)
      [[ $# -ge 2 ]] || { echo "Error: --output requires a path" >&2; exit 1; }
      OUTPUT_PATH="$2"
      shift 2
      ;;
    --love-android)
      [[ $# -ge 2 ]] || { echo "Error: --love-android requires a path" >&2; exit 1; }
      LOVE_ANDROID_DIR="$2"
      shift 2
      ;;
    --app-name)
      [[ $# -ge 2 ]] || { echo "Error: --app-name requires a value" >&2; exit 1; }
      APP_NAME="$2"
      shift 2
      ;;
    --apk-name)
      [[ $# -ge 2 ]] || { echo "Error: --apk-name requires a filename" >&2; exit 1; }
      APK_NAME="$2"
      shift 2
      ;;
    --icon)
      [[ $# -ge 2 ]] || { echo "Error: --icon requires a path" >&2; exit 1; }
      ICON_PATH="$2"
      shift 2
      ;;
    --build-apk)
      BUILD_APK=true
      shift
      ;;
    --love-only)
      BUILD_APK=false
      LOVE_ANDROID_DIR=""
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! command -v zip >/dev/null 2>&1; then
  echo "Error: 'zip' command not found." >&2
  exit 1
fi

if [[ "${BUILD_APK}" == true && -z "${LOVE_ANDROID_DIR}" ]]; then
  if [[ -d "${REPO_ROOT}/love-android" ]]; then
    LOVE_ANDROID_DIR="${REPO_ROOT}/love-android"
  elif [[ -d "${REPO_ROOT}/../love-android" ]]; then
    LOVE_ANDROID_DIR="${REPO_ROOT}/../love-android"
  fi
fi

if [[ "${BUILD_APK}" == true && -z "${LOVE_ANDROID_DIR}" ]]; then
  echo "Error: Could not find a love-android checkout." >&2
  echo "Checked: \$LOVE_ANDROID_DIR, ${REPO_ROOT}/love-android, ${REPO_ROOT}/../love-android" >&2
  echo "Pass --love-android <path> to build an APK, or --love-only to only build game.love." >&2
  exit 1
fi

if [[ -n "${LOVE_ANDROID_DIR}" && ! -d "${LOVE_ANDROID_DIR}" ]]; then
  echo "Error: love-android directory not found: ${LOVE_ANDROID_DIR}" >&2
  exit 1
fi

if [[ "${INCLUDE_ASSETS}" == true ]]; then
  if [[ ! -f "${ASSETS_DIR}/manifest.lua" ]]; then
    echo "Error: Missing '${ASSETS_DIR}/manifest.lua'." >&2
    echo "Run 'python3 tools/convert_assets.py --source /path/to/SYS --output assets' first," >&2
    echo "pass --assets-dir <path>, or pass --no-assets for a code-only bundle." >&2
    exit 1
  fi
fi

# Resolve output path to absolute before changing directory.
OUT_DIR="$(dirname "${OUTPUT_PATH}")"
OUT_FILE="$(basename "${OUTPUT_PATH}")"
mkdir -p "${OUT_DIR}"
ABS_OUTPUT="$(cd "${OUT_DIR}" && pwd)/${OUT_FILE}"

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/smrv-love-stage.XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

cp "${REPO_ROOT}/main.lua" "${STAGE_DIR}/main.lua"
cp "${REPO_ROOT}/conf.lua" "${STAGE_DIR}/conf.lua"
cp -R "${REPO_ROOT}/src" "${STAGE_DIR}/src"

if [[ -f "${ICON_PATH}" ]]; then
  cp "${ICON_PATH}" "${STAGE_DIR}/logo.png"
fi

if [[ "${INCLUDE_ASSETS}" == true ]]; then
  mkdir -p "${STAGE_DIR}/assets"
  cp -R "${ASSETS_DIR}/." "${STAGE_DIR}/assets/"
  rm -rf "${STAGE_DIR}/assets/raw" "${STAGE_DIR}/assets/converted"
fi

# Strip OS/editor/developer-only clutter from staged tree.
rm -f "${STAGE_DIR}/local_config.lua"
find "${STAGE_DIR}" -name '.DS_Store' -delete
find "${STAGE_DIR}" -name '__pycache__' -type d -exec rm -rf {} +

rm -f "${ABS_OUTPUT}"
(
  cd "${STAGE_DIR}"
  zip -r -9 -q "${ABS_OUTPUT}" .
)

BUNDLE_SIZE="$(du -h "${ABS_OUTPUT}" | cut -f1)"
echo "Created ${ABS_OUTPUT} (${BUNDLE_SIZE})"

if [[ -n "${LOVE_ANDROID_DIR}" ]]; then
  if [[ ! -d "${LOVE_ANDROID_DIR}" ]]; then
    echo "Error: love-android directory not found: ${LOVE_ANDROID_DIR}" >&2
    exit 1
  fi

  if [[ -d "${LOVE_ANDROID_DIR}/app/src/embed" ]]; then
    DEST_ASSETS_DIR="${LOVE_ANDROID_DIR}/app/src/embed/assets"
    DEST_RES_DIR="${LOVE_ANDROID_DIR}/app/src/embed/res"
  elif [[ -d "${LOVE_ANDROID_DIR}/app/src/main" ]]; then
    DEST_ASSETS_DIR="${LOVE_ANDROID_DIR}/app/src/main/assets"
    DEST_RES_DIR="${LOVE_ANDROID_DIR}/app/src/main/res"
  else
    echo "Error: Could not find app/src/embed or app/src/main inside ${LOVE_ANDROID_DIR}." >&2
    exit 1
  fi

  mkdir -p "${DEST_ASSETS_DIR}"
  cp "${ABS_OUTPUT}" "${DEST_ASSETS_DIR}/game.love"
  echo "Copied bundle to ${DEST_ASSETS_DIR}/game.love"

  if [[ -f "${ICON_PATH}" ]]; then
    for spec in "mdpi:48:108" "hdpi:72:162" "xhdpi:96:216" "xxhdpi:144:324" "xxxhdpi:192:432"; do
      IFS=':' read -r density legacy_size fg_size <<< "${spec}"
      resize_icon "${ICON_PATH}" "${DEST_RES_DIR}/drawable-${density}/love.png" "${legacy_size}"
      resize_icon "${ICON_PATH}" "${DEST_RES_DIR}/mipmap-${density}/ic_launcher.png" "${legacy_size}"
      resize_icon "${ICON_PATH}" "${DEST_RES_DIR}/mipmap-${density}/ic_launcher_round.png" "${legacy_size}"
      resize_adaptive_foreground "${ICON_PATH}" "${DEST_RES_DIR}/mipmap-${density}/ic_launcher_foreground.png" "${fg_size}"
    done

    mkdir -p "${DEST_RES_DIR}/mipmap-anydpi-v26"
    for xml_name in "ic_launcher.xml" "ic_launcher_round.xml"; do
      cat <<'EOF' > "${DEST_RES_DIR}/mipmap-anydpi-v26/${xml_name}"
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_foreground" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
EOF
    done
    echo "Updated launcher icons in ${DEST_RES_DIR}/drawable-*/love.png and ${DEST_RES_DIR}/mipmap-*/ic_launcher* from ${ICON_PATH}"
  fi

  if command -v python3 >/dev/null 2>&1; then
    python3 - "${LOVE_ANDROID_DIR}" "${APP_NAME}" <<'PY'
import pathlib
import re
import sys
from xml.sax.saxutils import escape

love_dir = pathlib.Path(sys.argv[1])
app_name = sys.argv[2]

attr_escaped = escape(app_name, {'"': "&quot;", "'": "&apos;"})
text_escaped = escape(app_name)

manifest_paths = [
    love_dir / "app" / "src" / "main" / "AndroidManifest.xml",
    love_dir / "app" / "src" / "embed" / "AndroidManifest.xml",
]

for manifest in manifest_paths:
    if not manifest.is_file():
        continue
    orig = manifest.read_text(encoding="utf-8")
    updated = orig

    updated = re.sub(
        r"<application\b[^>]*>",
        lambda m: re.sub(r'android:label="[^"]*"', f'android:label="{attr_escaped}"', m.group(0)),
        updated,
    )

    def patch_activity_tag(match):
        tag = match.group(0)
        if "GameActivity" in tag or "LÖVE" in tag:
            tag = re.sub(r'android:label="[^"]*"', f'android:label="{attr_escaped}"', tag)
        if "GameActivity" in tag:
            if re.search(r'\bandroid:screenOrientation="[^"]*"', tag):
                tag = re.sub(
                    r'\bandroid:screenOrientation="[^"]*"',
                    'android:screenOrientation="sensorLandscape"',
                    tag,
                )
            else:
                tag = re.sub(
                    r'(\s*/?>)$',
                    '\n            android:screenOrientation="sensorLandscape"\\1',
                    tag,
                )
        return tag

    updated = re.sub(r"<activity\b[^>]*>", patch_activity_tag, updated)
    updated = updated.replace('android:label="LÖVE for Android"', f'android:label="{attr_escaped}"')

    if updated != orig:
        manifest.write_text(updated, encoding="utf-8")
        print(f"Updated app title ('{app_name}') and sensorLandscape orientation in {manifest}")

strings_paths = [
    love_dir / "app" / "src" / "main" / "res" / "values" / "strings.xml",
    love_dir / "app" / "src" / "embed" / "res" / "values" / "strings.xml",
]

for strings_xml in strings_paths:
    if not strings_xml.is_file():
        continue
    orig = strings_xml.read_text(encoding="utf-8")
    updated = re.sub(
        r'(<string\b[^>]*\bname="app_name"[^>]*>)(.*?)(</string>)',
        lambda m: f"{m.group(1)}{text_escaped}{m.group(3)}",
        orig,
        flags=re.DOTALL,
    )
    if updated != orig:
        strings_xml.write_text(updated, encoding="utf-8")
        print(f"Updated app_name to '{app_name}' in {strings_xml}")
PY
  else
    echo "Warning: python3 not found; skipping AndroidManifest.xml / strings.xml title update." >&2
  fi

  if [[ "${BUILD_APK}" == true ]]; then
    if [[ ! -x "${LOVE_ANDROID_DIR}/gradlew" ]]; then
      echo "Error: Executable gradlew not found in ${LOVE_ANDROID_DIR}." >&2
      exit 1
    fi

    GRADLE_TASK="assembleDebug"
    APK_SEARCH_DIR="${LOVE_ANDROID_DIR}/app/build/outputs/apk/debug"
    APK_NAME_GLOB="*debug*.apk"
    if [[ -d "${LOVE_ANDROID_DIR}/app/src/embed" ]]; then
      GRADLE_TASK="assembleEmbedNoRecordDebug"
      APK_SEARCH_DIR="${LOVE_ANDROID_DIR}/app/build/outputs/apk/embedNoRecord/debug"
      APK_NAME_GLOB="*embed*noRecord*debug*.apk"
    fi

    echo "Running ./gradlew ${GRADLE_TASK} in ${LOVE_ANDROID_DIR}..."
    (
      cd "${LOVE_ANDROID_DIR}"
      ./gradlew "${GRADLE_TASK}"
    )

    BUILT_APK=""
    if [[ -d "${APK_SEARCH_DIR}" ]]; then
      while IFS= read -r -d '' candidate; do
        if [[ -z "${BUILT_APK}" || "${candidate}" -nt "${BUILT_APK}" ]]; then
          BUILT_APK="${candidate}"
        fi
      done < <(find "${APK_SEARCH_DIR}" -maxdepth 1 -type f -name '*.apk' -print0 2>/dev/null)
    fi
    if [[ -z "${BUILT_APK}" && -d "${LOVE_ANDROID_DIR}/app/build/outputs/apk" ]]; then
      while IFS= read -r -d '' candidate; do
        if [[ -z "${BUILT_APK}" || "${candidate}" -nt "${BUILT_APK}" ]]; then
          BUILT_APK="${candidate}"
        fi
      done < <(find "${LOVE_ANDROID_DIR}/app/build/outputs/apk" -type f -iname "${APK_NAME_GLOB}" -print0 2>/dev/null)
    fi

    if [[ -n "${BUILT_APK}" ]]; then
      if command -v python3 >/dev/null 2>&1; then
        python3 - "${ABS_OUTPUT}" "${BUILT_APK}" "${DEST_ASSETS_DIR}" <<'PY'
import hashlib
import pathlib
import sys
import zipfile

expected_path = pathlib.Path(sys.argv[1])
apk_path = pathlib.Path(sys.argv[2])
dest_assets_dir = sys.argv[3]

expected_bytes = expected_path.read_bytes()
expected_hash = hashlib.sha256(expected_bytes).hexdigest()

with zipfile.ZipFile(apk_path, "r") as zf:
    if "assets/game.love" not in zf.namelist():
        print(
            f"Error: Built APK {apk_path} does not contain assets/game.love.",
            file=sys.stderr,
        )
        sys.exit(1)
    actual_bytes = zf.read("assets/game.love")

actual_hash = hashlib.sha256(actual_bytes).hexdigest()
if actual_hash != expected_hash or len(actual_bytes) != len(expected_bytes):
    print(
        f"Error: APK {apk_path} contains a different assets/game.love "
        f"({len(actual_bytes)} bytes, sha256={actual_hash[:12]}) than {expected_path} "
        f"({len(expected_bytes)} bytes, sha256={expected_hash[:12]}).",
        file=sys.stderr,
    )
    print(
        f"Check if another flavor source set (e.g. app/src/embedNoRecord/assets/game.love "
        f"or app/src/main/assets/game.love) is shadowing {dest_assets_dir}/game.love.",
        file=sys.stderr,
    )
    sys.exit(1)
PY
      fi

      if [[ -n "${APK_NAME}" ]]; then
        APK_FILENAME="$(basename "${APK_NAME}")"
        if [[ "${APK_FILENAME}" != *.apk ]]; then
          APK_FILENAME="${APK_FILENAME}.apk"
        fi
      else
        APK_SLUG="$(slugify_name "${APP_NAME}")"
        if [[ -z "${APK_SLUG}" ]]; then
          APK_SLUG="opensmrv"
        fi
        APK_FILENAME="${APK_SLUG}-debug.apk"
      fi
      cp "${BUILT_APK}" "${OUT_DIR}/${APK_FILENAME}"
      echo "Copied APK (${BUILT_APK}) to ${OUT_DIR}/${APK_FILENAME}"
    else
      echo "Warning: Gradle succeeded but no matching APK was found in ${APK_SEARCH_DIR}." >&2
      exit 1
    fi
  fi
else
  echo "Next: copy ${ABS_OUTPUT} to <love-android>/app/src/embed/assets/game.love and run ./gradlew assembleEmbedNoRecordDebug"
fi
