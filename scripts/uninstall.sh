#!/usr/bin/env bash
set -euo pipefail

INSTALL_SCOPE="${INSTALL_SCOPE:-}"
INSTALL_PREFIX="${INSTALL_PREFIX:-}"
SYSTEM_CONFIG_DIR="/etc/xdg/hypr-network-manager"
CONFIG_TARGET_DIR=""
BINARY_PATH=""
LIBEXEC_SCRIPT_PATH=""
LIBEXEC_HELPER_PATH=""
LICENSE_DIR=""
POLKIT_RULES_FILE=""
POLKIT_ACTION_FILE=""
POLKIT_DEV_ACTION_FILE=""
LOCALE_DIR=""
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

log() {
  printf '[uninstall] %s\n' "$*"
}

run_with_privilege() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    printf '[uninstall] need root privileges for: %s\n' "$*" >&2
    printf '[uninstall] re-run as root or install sudo.\n' >&2
    exit 1
  fi
}

resolve_target_user() {
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    printf '%s\n' "$SUDO_USER"
    return
  fi
  id -un
}

resolve_target_user_home() {
  local target_user
  target_user="$(resolve_target_user)"
  getent passwd "$target_user" | cut -d: -f6
}

choose_install_scope() {
  if [[ -n "$INSTALL_SCOPE" ]]; then
    case "$INSTALL_SCOPE" in
      user|system)
        return
        ;;
      *)
        printf '[uninstall] invalid INSTALL_SCOPE: %s (expected: user|system)\n' "$INSTALL_SCOPE" >&2
        exit 1
        ;;
    esac
  fi

  if [[ -t 0 ]]; then
    local answer
    printf '\nSelect uninstall level for binary and defaults:\n'
    printf '  1) system (/usr/local + /etc/xdg/hypr-network-manager)\n'
    printf '  2) user (~/.local + ~/.config/hypr-network-manager)\n'
    printf 'Choice [1/2] (default: 1): '
    read -r answer
    case "${answer:-1}" in
      1|system|System|SYSTEM)
        INSTALL_SCOPE="system"
        ;;
      2|user|User|USER)
        INSTALL_SCOPE="user"
        ;;
      *)
        printf '[uninstall] invalid choice: %s\n' "$answer" >&2
        exit 1
        ;;
    esac
  else
    INSTALL_SCOPE="system"
    log "No TTY detected; defaulting uninstall level to system"
  fi
}

configure_targets() {
  local target_home
  target_home="$(resolve_target_user_home)"

  if [[ "$INSTALL_SCOPE" == "user" ]]; then
    if [[ -z "$INSTALL_PREFIX" ]]; then
      INSTALL_PREFIX="$target_home/.local"
    fi
    CONFIG_TARGET_DIR="$target_home/.config/hypr-network-manager"
  else
    if [[ -z "$INSTALL_PREFIX" ]]; then
      INSTALL_PREFIX="/usr/local"
    fi
    CONFIG_TARGET_DIR="$SYSTEM_CONFIG_DIR"
  fi

  BINARY_PATH="$INSTALL_PREFIX/bin/hypr-network-manager"
  LIBEXEC_SCRIPT_PATH="$INSTALL_PREFIX/libexec/hypr-network-manager/hypr-create-ap"
  LIBEXEC_HELPER_PATH="$INSTALL_PREFIX/libexec/hypr-network-manager/hypr-hotspot-helper"
  LICENSE_DIR="$INSTALL_PREFIX/share/licenses/hypr-network-manager"
  POLKIT_RULES_FILE="$INSTALL_PREFIX/share/polkit-1/rules.d/20-hypr-network-manager-create-ap.rules"
  POLKIT_ACTION_FILE="$INSTALL_PREFIX/share/polkit-1/actions/org.hypr-network-manager.create-ap.policy"
  POLKIT_DEV_ACTION_FILE="$INSTALL_PREFIX/share/polkit-1/actions/org.hypr-network-manager.create-ap.dev.policy"
  LOCALE_DIR="$INSTALL_PREFIX/share/locale"

  log "Uninstall scope: $INSTALL_SCOPE"
  log "Binary target: $BINARY_PATH"
  log "Create-ap script target: $LIBEXEC_SCRIPT_PATH"
  log "Hotspot helper target: $LIBEXEC_HELPER_PATH"
  log "License target: $LICENSE_DIR"
  log "Polkit rules target: $POLKIT_RULES_FILE"
  log "Polkit actions target: $(dirname "$POLKIT_ACTION_FILE")"
  log "Locale target: $LOCALE_DIR"
  log "Config/theme target: $CONFIG_TARGET_DIR"
}

file_exists() {
  local path="$1"
  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    run_with_privilege test -f "$path"
  else
    [[ -f "$path" ]]
  fi
}

rm_file() {
  local path="$1"
  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    run_with_privilege rm -f "$path"
  else
    rm -f "$path"
  fi
}

rmdir_if_empty() {
  local dir="$1"
  if [[ -z "$dir" || "$dir" == "/" ]]; then
    printf '[uninstall] refusing to remove unsafe directory: %s\n' "$dir" >&2
    return
  fi
  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    run_with_privilege rmdir "$dir" 2>/dev/null || true
  else
    rmdir "$dir" 2>/dev/null || true
  fi
}

remove_binary() {
  if file_exists "$BINARY_PATH"; then
    rm_file "$BINARY_PATH"
    log "Removed binary: $BINARY_PATH"
  else
    log "Binary not found: $BINARY_PATH"
  fi
}

remove_libexec_script() {
  local helper_file
  for helper_file in "$LIBEXEC_SCRIPT_PATH" "$LIBEXEC_HELPER_PATH"; do
    if file_exists "$helper_file"; then
      rm_file "$helper_file"
      log "Removed libexec helper: $helper_file"
    else
      log "Libexec helper not found: $helper_file"
    fi
  done
  rmdir_if_empty "$(dirname "$LIBEXEC_SCRIPT_PATH")"
}

remove_polkit_files() {
  local file
  local polkit_files=("$POLKIT_RULES_FILE" "$POLKIT_ACTION_FILE" "$POLKIT_DEV_ACTION_FILE")
  if [[ "$INSTALL_SCOPE" == "system" && "$INSTALL_PREFIX" != "/usr" ]]; then
    polkit_files+=(
      "/usr/share/polkit-1/rules.d/20-hypr-network-manager-create-ap.rules"
      "/usr/share/polkit-1/actions/org.hypr-network-manager.create-ap.policy"
      "/usr/share/polkit-1/actions/org.hypr-network-manager.create-ap.dev.policy"
    )
  fi
  for file in "${polkit_files[@]}"; do
    if file_exists "$file"; then
      rm_file "$file"
      log "Removed polkit file: $file"
    fi
  done
  rmdir_if_empty "$(dirname "$POLKIT_RULES_FILE")"
  rmdir_if_empty "$(dirname "$POLKIT_ACTION_FILE")"
}

remove_licenses() {
  local license license_file removed_any=false
  for license in LICENSE LICENSE.create_ap; do
    license_file="$LICENSE_DIR/$license"
    if file_exists "$license_file"; then
      rm_file "$license_file"
      log "Removed license file: $license_file"
      removed_any=true
    fi
  done
  if [[ "$removed_any" == true ]]; then
    rmdir_if_empty "$LICENSE_DIR"
  fi
}

remove_locales() {
  local mo_file mo_dir locale_dir removed_any=false
  for mo_file in "$LOCALE_DIR"/*/LC_MESSAGES/hypr-network-manager.mo; do
    [[ -f "$mo_file" ]] || continue
    mo_dir="$(dirname "$mo_file")"
    locale_dir="$(dirname "$mo_dir")"
    if file_exists "$mo_file"; then
      rm_file "$mo_file"
      log "Removed locale file: $mo_file"
      removed_any=true
      rmdir_if_empty "$mo_dir"
      rmdir_if_empty "$locale_dir"
    fi
  done
  if [[ "$removed_any" == false ]]; then
    log "No locale files found in: $LOCALE_DIR"
  fi
}

remove_defaults() {
  if [[ "$CONFIG_TARGET_DIR" == "/" || -z "$CONFIG_TARGET_DIR" ]]; then
    printf '[uninstall] refusing to remove unsafe config path: %s\n' "$CONFIG_TARGET_DIR" >&2
    exit 1
  fi

  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    if run_with_privilege test -d "$CONFIG_TARGET_DIR"; then
      run_with_privilege rm -rf "$CONFIG_TARGET_DIR"
      log "Removed config/theme directory: $CONFIG_TARGET_DIR"
    else
      log "Config/theme directory not found: $CONFIG_TARGET_DIR"
    fi
    return
  fi

  if [[ ! -d "$CONFIG_TARGET_DIR" ]]; then
    log "Config/theme directory not found: $CONFIG_TARGET_DIR"
    return
  fi

  local removed_any=false
  local user_themes_dir="$CONFIG_TARGET_DIR/themes"

  if [[ -f "$CONFIG_TARGET_DIR/config.json" ]]; then
    rm -f "$CONFIG_TARGET_DIR/config.json"
    removed_any=true
  fi

  if [[ -d "$user_themes_dir" ]]; then
    if [[ -f "$user_themes_dir/base.css" ]]; then
      rm -f "$user_themes_dir/base.css"
      removed_any=true
    fi

    local src_themes_dir="$PROJECT_ROOT/dotfiles/hypr-network-manager/themes"
    if [[ -d "$src_themes_dir" ]]; then
      local src_file rel_path dst_file dst_dir
      while IFS= read -r -d '' src_file; do
        rel_path="${src_file#"$src_themes_dir/"}"
        dst_file="$user_themes_dir/$rel_path"
        if [[ -f "$dst_file" ]]; then
          rm -f "$dst_file"
          removed_any=true
          dst_dir="$(dirname "$dst_file")"
          if [[ "$dst_dir" != "$user_themes_dir" ]]; then
            rmdir "$dst_dir" 2>/dev/null || true
          fi
        fi
      done < <(find "$src_themes_dir" -type f -print0)
    fi

    rmdir "$user_themes_dir" 2>/dev/null || true
  fi

  rmdir "$CONFIG_TARGET_DIR" 2>/dev/null || true

  if [[ "$removed_any" == true ]]; then
    log "Removed installer-managed defaults from: $CONFIG_TARGET_DIR"
  else
    log "No installer-managed defaults found in: $CONFIG_TARGET_DIR"
  fi
}

print_summary() {
  cat <<EOF

Uninstall completed.

Removed targets:
  Binary: $BINARY_PATH
  Create-ap script: $LIBEXEC_SCRIPT_PATH
  Hotspot helper: $LIBEXEC_HELPER_PATH
  Polkit rules: $POLKIT_RULES_FILE
  Polkit actions: $(dirname "$POLKIT_ACTION_FILE")
  Licenses: $LICENSE_DIR
  Locale files: $LOCALE_DIR
  Config/themes: $CONFIG_TARGET_DIR
EOF
}

main() {
  choose_install_scope
  configure_targets
  remove_binary
  remove_libexec_script
  remove_polkit_files
  remove_licenses
  remove_locales
  remove_defaults
  print_summary
}

main "$@"
