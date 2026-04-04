#!/usr/bin/env bash
set -euo pipefail

REPO="skw398/scap"
RELEASE_TAG="1.0.0"
DEFAULT_BIN_DIR="${HOME}/.local/bin"

BIN_DIR="${SCAP_INSTALL_DIR:-$DEFAULT_BIN_DIR}"
MODIFY_PATH=1
LOCAL=0

usage() {
  cat <<EOF
Usage: ./install.sh [--bin-dir <path>] [--no-modify-path] [--local]

Installs a prebuilt scap zip archive from GitHub Releases.

Options:
  --bin-dir <path>   Install scap into the given directory.
  --no-modify-path   Do not modify shell configuration files.
  --local            Install from .build/release/scap instead of GitHub Releases.
  -h, --help         Show this help message.
EOF
}

print_manual_path_instructions() {
  local shell_name="$1"
  local rc_file="$2"

  echo "Could not update your shell config automatically."
  if [[ -n "$rc_file" ]]; then
    echo "Add this to ${rc_file/#$HOME/~}:"
  else
    echo "Add this to your shell configuration file:"
  fi
  echo

  local display_path="${BIN_DIR/#$HOME/\$HOME}"

  case "$shell_name" in
    fish)
      printf "  ${DIM}if not contains \"${display_path}\" \$PATH\n"
      printf "      set -gx PATH \"${display_path}\" \$PATH\n"
      printf "  end${RESET}\n"
      ;;
    *)
      printf "  ${DIM}export PATH=\"${display_path}:\$PATH\"${RESET}\n"
      ;;
  esac
}

path_contains_dir() {
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}

resolve_absolute_dir() {
  local input_dir="$1"
  local expanded_dir absolute_dir

  expanded_dir="${input_dir/#\~/$HOME}"

  if [[ "$expanded_dir" != /* ]]; then
    expanded_dir="$PWD/$expanded_dir"
  fi

  absolute_dir="$(mkdir -p "$expanded_dir" && cd "$expanded_dir" && pwd -P)" || return 1
  printf '%s\n' "$absolute_dir"
}

rc_file_has_bin_dir() {
  local rc_file="$1"

  if [[ ! -f "$rc_file" ]]; then
    return 1
  fi

  local home_relative_dir="${BIN_DIR/#$HOME/\$HOME}"

  case "$(basename "$rc_file")" in
    config.fish)
      grep -Fq "set -gx PATH \"$BIN_DIR\" \$PATH" "$rc_file" ||
      grep -Fq "set -gx PATH \"$home_relative_dir\" \$PATH" "$rc_file"
      ;;
    *)
      grep -Fq "export PATH=\"$BIN_DIR:\$PATH\"" "$rc_file" ||
      grep -Fq "export PATH=\"$home_relative_dir:\$PATH\"" "$rc_file"
      ;;
  esac
}

shell_name_from_env() {
  if [[ -z "${SHELL:-}" ]]; then
    return 1
  fi

  basename "$SHELL"
}

rc_file_for_shell() {
  case "$1" in
    zsh) echo "${HOME}/.zshrc" ;;
    bash)
      if [[ "$(uname)" == "Darwin" ]]; then
        echo "${HOME}/.bash_profile"
      else
        echo "${HOME}/.bashrc"
      fi
      ;;
    fish) echo "${HOME}/.config/fish/config.fish" ;;
    *) return 1 ;;
  esac
}

path_line_for_shell() {
  case "$1" in
    fish) printf 'set -gx PATH "%s" $PATH\n' "${BIN_DIR/#$HOME/\$HOME}" ;;
    *)    printf 'export PATH="%s:$PATH"\n' "${BIN_DIR/#$HOME/\$HOME}" ;;
  esac
}

append_path_block() {
  local shell_name="$1"
  local rc_file="$2"

  if rc_file_has_bin_dir "$rc_file"; then
    return 0
  fi

  mkdir -p "$(dirname "$rc_file")" || return 1

  {
    if [[ -f "$rc_file" ]] && [[ -s "$rc_file" ]]; then
      printf '\n'
    fi
    path_line_for_shell "$shell_name"
    printf '\n'
  } >>"$rc_file"
}

reload_instructions_for_shell() {
  case "$1" in
    fish) echo "Open a new shell." ;;
    *) echo "Restart your shell or run:" ;;
  esac
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bin-dir)
      if [[ $# -lt 2 ]]; then
        echo "error: --bin-dir requires a value" >&2
        usage
        exit 1
      fi
      BIN_DIR="$2"
      shift 2
      ;;
    --no-modify-path)
      MODIFY_PATH=0
      shift
      ;;
    --local)
      LOCAL=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if ! BIN_DIR="$(resolve_absolute_dir "$BIN_DIR")"; then
  echo "error: failed to resolve install directory at ${BIN_DIR}" >&2
  exit 1
fi

GREEN="\033[32m"
DIM="\033[2m"
RESET="\033[0m"

_spinner_pid=""
TMP_DIR=""

_kill_spinner() {
  if [[ -n "$_spinner_pid" ]]; then
    kill "$_spinner_pid" 2>/dev/null || true
    wait "$_spinner_pid" 2>/dev/null || true
    _spinner_pid=""
  fi
}

cleanup() {
  _kill_spinner
  if [[ -n "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

start_spinner() {
  local label="$1"
  printf "%s " "$label"
  (
    local frames=('-' '\' '|' '/')
    local i=0
    while true; do
      printf "\b%s" "${frames[$((i % 4))]}"
      i=$((i + 1))
      sleep 0.05
    done
  ) &
  _spinner_pid=$!
}

stop_spinner() {
  _kill_spinner
  printf "\b \n"
}

# --- Acquire binary ---

EXTRACTED_BINARY_PATH=""

if [[ "$LOCAL" -eq 1 ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  EXTRACTED_BINARY_PATH="$SCRIPT_DIR/.build/release/scap"

  if [[ ! -f "$EXTRACTED_BINARY_PATH" || ! -x "$EXTRACTED_BINARY_PATH" ]]; then
    echo "error: .build/release/scap not found or not executable — run 'swift build -c release' first" >&2
    exit 1
  fi
else
  ASSET_NAME="scap.zip"
  DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${RELEASE_TAG}/${ASSET_NAME}"
  TMP_DIR="$(mktemp -d)"
  ARCHIVE_PATH="$TMP_DIR/$ASSET_NAME"

  if ! command -v curl >/dev/null 2>&1; then
    echo "error: curl is required to download releases" >&2
    exit 1
  fi

  curl --fail --location --silent --show-error \
    --output "$ARCHIVE_PATH" \
    "$DOWNLOAD_URL"

  if ! ditto -x -k "$ARCHIVE_PATH" "$TMP_DIR" >/dev/null 2>&1; then
    echo "error: failed to extract ${ASSET_NAME}" >&2
    exit 1
  fi

  extracted_binaries=()
  while IFS= read -r candidate_path; do
    if [[ -x "$candidate_path" ]]; then
      extracted_binaries+=("$candidate_path")
    fi
  done < <(find "$TMP_DIR" -type f -name scap)

  if [[ "${#extracted_binaries[@]}" -eq 0 ]]; then
    echo "error: extracted archive did not contain an executable scap binary" >&2
    exit 1
  fi

  if [[ "${#extracted_binaries[@]}" -gt 1 ]]; then
    echo "error: extracted archive contained multiple executable scap binaries" >&2
    exit 1
  fi

  EXTRACTED_BINARY_PATH="${extracted_binaries[0]}"
fi

# --- Install ---

echo

already_on_path=0
if path_contains_dir "$BIN_DIR"; then
  already_on_path=1
fi

start_spinner "Installing scap ..."
[[ "$LOCAL" -eq 1 ]] && sleep 0.5
mkdir -p "$BIN_DIR"
install "$EXTRACTED_BINARY_PATH" "$BIN_DIR/scap"
stop_spinner

printf "  ${GREEN}✓ Installed to ${RESET}${DIM}${BIN_DIR/#$HOME/~}/scap${RESET}\n"
echo

if [[ "$MODIFY_PATH" -eq 0 ]]; then
  echo "Verify:"
  printf "  ${DIM}${BIN_DIR/#$HOME/~}/scap --version${RESET}\n"
  exit 0
fi

if [[ "$already_on_path" -eq 0 ]]; then
  if shell_name="$(shell_name_from_env)" && \
     rc_file="$(rc_file_for_shell "$shell_name")" && \
     append_path_block "$shell_name" "$rc_file"
  then
    echo "$(reload_instructions_for_shell "$shell_name")"
    if [[ "$shell_name" != "fish" ]]; then
      printf "  ${DIM}source ${rc_file/#$HOME/~}${RESET}\n"
    fi
    echo
  else
    shell_name="${shell_name:-}"
    rc_file="${rc_file:-}"
    print_manual_path_instructions "$shell_name" "$rc_file"
    echo
  fi
fi

echo "Verify:"
printf "  ${DIM}scap --version${RESET}\n"
