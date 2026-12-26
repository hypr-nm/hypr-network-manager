#!/usr/bin/env bash
set -euo pipefail

BUILD_MODE="${BUILD_MODE:-prod}"
BUILD_DIR="${BUILD_DIR:-builddir-install}"
BUILD_TYPE="${BUILD_TYPE:-}"
STRIP_BIN="${STRIP_BIN:-}"
INSTALL_PREFIX="${INSTALL_PREFIX:-}"
INSTALL_SCOPE="${INSTALL_SCOPE:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$PROJECT_ROOT/scripts/lib/dependencies.sh"
SCRIPT_DIR="$(nm_script_dir "${BASH_SOURCE[0]}")"
PROJECT_ROOT="$(nm_project_root_from_script "${BASH_SOURCE[0]}")"
SYSTEM_CONFIG_DIR="/etc/xdg/hypr-network-manager"
CONFIG_TARGET_DIR=""
BUILD_DIR_PATH=""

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

log() {
  printf '[install] %s\n' "$*"
}

choose_install_scope() {
  if [[ -n "$INSTALL_SCOPE" ]]; then
    case "$INSTALL_SCOPE" in
      user|system)
        return
        ;;
      *)
        printf '[install] invalid INSTALL_SCOPE: %s (expected: user|system)\n' "$INSTALL_SCOPE" >&2
        exit 1
        ;;
    esac
  fi

  if [[ -t 0 ]]; then
    local answer
    printf '\nSelect install level for binary and defaults:\n'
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
        printf '[install] invalid choice: %s\n' "$answer" >&2
        exit 1
        ;;
    esac
  else
    INSTALL_SCOPE="system"
    log "No TTY detected; defaulting install level to system"
  fi
}

configure_install_targets() {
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

  log "Install scope: $INSTALL_SCOPE"
  log "Install prefix: $INSTALL_PREFIX"
  log "Config/theme target: $CONFIG_TARGET_DIR"
}

run_with_privilege() {
  nm_run_with_privilege "$@"
}

run_as_target_user() {
  local target_user current_user
  target_user="$(resolve_target_user)"
  current_user="$(id -un)"

  if [[ "$target_user" == "$current_user" ]]; then
    "$@"
    return
  fi

  if command -v sudo >/dev/null 2>&1; then
    sudo -u "$target_user" -- "$@"
    return
  fi

  if command -v runuser >/dev/null 2>&1; then
    runuser -u "$target_user" -- "$@"
    return
  fi

  printf '[install] cannot run as target user %s (missing sudo/runuser)\n' "$target_user" >&2
  exit 1
}

validate_build_dir_path() {
  local candidate="$1"
  local resolved_root resolved_candidate
  resolved_root="$(realpath -m "$PROJECT_ROOT")"
  resolved_candidate="$(realpath -m "$candidate")"

  if [[ -z "$resolved_candidate" || "$resolved_candidate" == "/" || "$resolved_candidate" == "$resolved_root" ]]; then
    printf '[install] refusing unsafe BUILD_DIR path: %s\n' "$candidate" >&2
    exit 1
  fi
  if [[ "$resolved_candidate" != "$resolved_root"/* ]]; then
    printf '[install] refusing BUILD_DIR outside project root: %s\n' "$candidate" >&2
    exit 1
  fi
  BUILD_DIR_PATH="$resolved_candidate"
}

configure_build() {
  local target_user current_user
  local extra_meson_args=()

  BUILD_DIR_PATH="$(nm_resolve_path_against_root "$PROJECT_ROOT" "$BUILD_DIR")"
  validate_build_dir_path "$BUILD_DIR_PATH"

  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    if [[ "$INSTALL_PREFIX" == "/usr/local" ]]; then
      # polkitd ignores /usr/local/share/polkit-1; install polkit files where polkitd loads them.
      extra_meson_args+=(-Dpolkit-dir=/usr/share/polkit-1)
    fi
  else
    extra_meson_args+=(-Dinstall-polkit=false)
  fi

  if [[ -d "$BUILD_DIR_PATH" ]]; then
    log "Cleaning existing Meson build dir: $BUILD_DIR_PATH"
    if [[ "$INSTALL_SCOPE" == "system" ]]; then
      run_with_privilege rm -rf -- "$BUILD_DIR_PATH"
    else
      target_user="$(resolve_target_user)"
      current_user="$(id -un)"
      if [[ "$target_user" == "$current_user" ]]; then
        rm -rf -- "$BUILD_DIR_PATH"
      else
        run_with_privilege rm -rf -- "$BUILD_DIR_PATH"
      fi
    fi
  else
    log "Creating Meson build dir: $BUILD_DIR_PATH"
  fi

  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    nm_meson_setup "$PROJECT_ROOT" "$BUILD_DIR_PATH" "$BUILD_TYPE" "$STRIP_BIN" "$INSTALL_PREFIX" \
      "${extra_meson_args[@]}"
    return
  fi

  target_user="$(resolve_target_user)"
  current_user="$(id -un)"
  if [[ "$target_user" == "$current_user" ]]; then
    nm_meson_setup "$PROJECT_ROOT" "$BUILD_DIR_PATH" "$BUILD_TYPE" "$STRIP_BIN" "$INSTALL_PREFIX" \
      "${extra_meson_args[@]}"
  else
    run_as_target_user meson setup "$BUILD_DIR_PATH" "$PROJECT_ROOT" \
      --buildtype="$BUILD_TYPE" -Dstrip="$STRIP_BIN" --prefix "$INSTALL_PREFIX" \
      "${extra_meson_args[@]}"
  fi
}

build_and_install() {
  log "Compiling project"
  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    nm_meson_compile "$BUILD_DIR_PATH"

    log "Installing binary and assets"
    run_with_privilege meson install -C "$BUILD_DIR_PATH"

    if [[ "$INSTALL_PREFIX" != "/usr" ]]; then
      local stale_polkit_dir="$INSTALL_PREFIX/share/polkit-1"
      run_with_privilege rm -f -- \
        "$stale_polkit_dir/actions/org.hypr-network-manager.create-ap.policy" \
        "$stale_polkit_dir/actions/org.hypr-network-manager.create-ap.dev.policy" \
        "$stale_polkit_dir/rules.d/20-hypr-network-manager-create-ap.rules"
    fi

    if command -v restorecon >/dev/null 2>&1; then
      local -a selinux_paths=(
        "/usr/share/polkit-1/actions/org.hypr-network-manager.create-ap.policy"
        "/usr/share/polkit-1/rules.d/20-hypr-network-manager-create-ap.rules"
        "$INSTALL_PREFIX/libexec/hypr-network-manager"
        "$INSTALL_PREFIX/bin/hypr-network-manager"
      )
      local p
      for p in "${selinux_paths[@]}"; do
        if [[ -e "$p" ]]; then
          run_with_privilege restorecon -RF "$p" 2>/dev/null || true
        fi
      done
      if [[ -f "/usr/share/polkit-1/rules.d/20-hypr-network-manager-create-ap.rules" ]]; then
        run_with_privilege touch "/usr/share/polkit-1/rules.d/20-hypr-network-manager-create-ap.rules" 2>/dev/null || true
      fi
    fi
  else
    run_as_target_user meson compile -C "$BUILD_DIR_PATH"

    log "Installing binary and assets"
    run_as_target_user meson install -C "$BUILD_DIR_PATH"
  fi
}

install_theme_tree_system() {
  local dest_themes_dir="$1"

  run_with_privilege install -d -m 755 "$dest_themes_dir"
  run_with_privilege cp -a "$PROJECT_ROOT/dotfiles/hypr-network-manager/themes/." "$dest_themes_dir/"
}

install_theme_tree_user_missing() {
  local dest_themes_dir="$1"
  local src_file rel_path dst_file dst_dir

  install -d -m 755 "$dest_themes_dir"

  while IFS= read -r -d '' src_file; do
    rel_path="${src_file#"$PROJECT_ROOT/dotfiles/hypr-network-manager/themes/"}"
    dst_file="$dest_themes_dir/$rel_path"
    dst_dir="$(dirname "$dst_file")"

    install -d -m 755 "$dst_dir"
    if [[ ! -e "$dst_file" ]]; then
      install -m 644 "$src_file" "$dst_file"
    fi
  done < <(find "$PROJECT_ROOT/dotfiles/hypr-network-manager/themes" -type f -print0)
}

install_defaults() {
  local target_user target_group target_home user_config_dir
  target_user="$(resolve_target_user)"
  target_group="$(id -gn "$target_user")"
  target_home="$(resolve_target_user_home)"
  user_config_dir="$target_home/.config/hypr-network-manager"

  if [[ "$INSTALL_SCOPE" == "system" ]]; then
    log "Installing default config and themes to $CONFIG_TARGET_DIR"
    run_with_privilege install -d -m 755 "$CONFIG_TARGET_DIR"
    run_with_privilege install -m 644 "$PROJECT_ROOT/dotfiles/hypr-network-manager/config.json" "$CONFIG_TARGET_DIR/config.json"
    install_theme_tree_system "$CONFIG_TARGET_DIR/themes"
    return
  fi

  log "Installing user defaults to $user_config_dir"
  install -d -m 755 "$user_config_dir"

  if [[ ! -f "$user_config_dir/config.json" ]]; then
    install -m 644 "$PROJECT_ROOT/dotfiles/hypr-network-manager/config.json" "$user_config_dir/config.json"
  fi

  install_theme_tree_user_missing "$user_config_dir/themes"

  if [[ "$(id -un)" == "root" ]]; then
    chown -R "$target_user":"$target_group" "$user_config_dir"
  fi
}

print_summary() {
  cat <<EOF

Install completed.

Binary:
  $INSTALL_PREFIX/bin/hypr-network-manager

Run:
  hypr-network-manager

Optional build customization:
  BUILD_DIR=builddir-dev BUILD_TYPE=debugoptimized STRIP_BIN=false ./scripts/install.sh

Default configs/themes installed to:
  $CONFIG_TARGET_DIR
EOF
}

main() {
  nm_require_command meson || exit 1
  nm_require_command sh || exit 1

  PROFILE_SETTINGS="$(nm_resolve_build_profile "$BUILD_MODE" "$BUILD_DIR" "$BUILD_TYPE" "$STRIP_BIN")" || exit 1
  IFS=';' read -r BUILD_DIR BUILD_TYPE STRIP_BIN <<<"$PROFILE_SETTINGS"

  choose_install_scope
  configure_install_targets

  cd "$PROJECT_ROOT"
  log "Installing build/runtime dependencies"
  nm_install_dependencies
  configure_build
  build_and_install
  install_defaults
  print_summary
}

main "$@"
