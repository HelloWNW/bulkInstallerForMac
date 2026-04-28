#!/usr/bin/env bash
#
# bulkInstaller.sh - macOS counterpart to bulkInstaller.ps1
#
# Folders next to this script:
#   ./wireguard - place WireGuard *.conf files here BEFORE running
#   ./RDP       - place *.rdp files here BEFORE running
#
# Run:
#   chmod +x bulkInstaller.sh
#   ./bulkInstaller.sh
#
# To modify behaviour, edit:
#   - the CONFIGURATION block below
#   - the step_* functions
#   - the step list in main()

set -uo pipefail

# ============================================================
# CONFIGURATION  -- edit values here, do not touch logic below
# ============================================================

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
WIREGUARD_DIR="$SCRIPT_DIR/wireguard"
RDP_DIR="$SCRIPT_DIR/RDP"

# Homebrew casks (GUI apps)
CASK_CHROME="google-chrome"
CASK_TAILSCALE="tailscale"
CASK_DOCKER="docker"
CASK_VSCODE="visual-studio-code"
CASK_APPCLEANER="appcleaner"
CASK_SUBLIME="sublime-text"
CASK_KEKA="keka"
CASK_VLC="vlc"

# Homebrew formulae (CLI tools)
BREW_AWSCLI="awscli"
BREW_DUTI="duti"
BREW_MAS="mas"
BREW_DEFAULTBROWSER="defaultbrowser"

# Mac App Store IDs (apps that are App Store only)
MAS_WIREGUARD="1451685025"
MAS_WINDOWS_APP="1295203466"   # Windows App (formerly Microsoft Remote Desktop)

# Bundle IDs (used by duti for default-app association)
BUNDLE_CHROME="com.google.Chrome"
BUNDLE_KEKA="com.aone.keka"
BUNDLE_VLC="org.videolan.vlc"

# Chrome default-app extensions
CHROME_EXTS=(html htm shtml xhtml xht svg pdf)

# Keka default-app extensions (NOT zip - leave .zip with macOS Archive Utility)
KEKA_EXTS=(rar 7z tar gz bz2 xz iso)

# ============================================================
# OUTPUT HELPERS
# ============================================================

c_reset=$'\033[0m'
c_cyan=$'\033[1;36m'
c_gray=$'\033[0;90m'
c_green=$'\033[0;32m'
c_yellow=$'\033[0;33m'
c_red=$'\033[0;31m'

write_section() {
    local bar
    bar=$(printf '%*s' 70 '' | tr ' ' '=')
    echo
    printf '%s%s%s\n' "$c_cyan" "$bar" "$c_reset"
    printf '%s %s%s\n'  "$c_cyan" "$1" "$c_reset"
    printf '%s%s%s\n' "$c_cyan" "$bar" "$c_reset"
}
write_info() { printf '%s[INFO] %s%s\n' "$c_gray"   "$1" "$c_reset"; }
write_ok()   { printf '%s[OK]   %s%s\n' "$c_green"  "$1" "$c_reset"; }
write_warn() { printf '%s[WARN] %s%s\n' "$c_yellow" "$1" "$c_reset"; }
write_err()  { printf '%s[FAIL] %s%s\n' "$c_red"    "$1" "$c_reset"; }

read_yes_no() {
    local prompt="$1" default="${2:-Y}" suffix answer
    if [[ "$default" == "Y" ]]; then suffix="[Y/n]"; else suffix="[y/N]"; fi
    while true; do
        read -r -p "$prompt $suffix: " answer
        answer="${answer:-$default}"
        case "$(echo "$answer" | tr '[:lower:]' '[:upper:]')" in
            Y|YES) return 0 ;;
            N|NO)  return 1 ;;
            *)     write_warn "Please answer Y or N." ;;
        esac
    done
}

# ============================================================
# STEP RUNNER  (asks before each step, retry / skip on error)
# ============================================================

invoke_step() {
    local name="$1" action="$2"
    write_section "$name"
    if ! read_yes_no "Run this step?" "Y"; then
        write_info "Skipped: $name"
        return 0
    fi
    while true; do
        if "$action"; then
            write_ok "Completed: $name"
            return 0
        else
            write_err "Error in '$name'"
            if ! read_yes_no "Retry this step?" "N"; then
                write_warn "Continuing to next step."
                return 0
            fi
        fi
    done
}

# ============================================================
# BREW HELPERS
# ============================================================

ensure_brew() {
    if command -v brew >/dev/null 2>&1; then
        write_info "Homebrew already installed"
        return 0
    fi
    write_info "Installing Homebrew"
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
        || return 1

    # Make brew available in current shell
    if   [[ -x /opt/homebrew/bin/brew ]]; then eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x /usr/local/bin/brew    ]]; then eval "$(/usr/local/bin/brew shellenv)"
    fi
}

brew_install_formula() {
    local pkg="$1"
    if brew list --formula "$pkg" >/dev/null 2>&1; then
        write_info "Already installed: $pkg"; return 0
    fi
    write_info "brew install $pkg"
    brew install "$pkg"
}

brew_install_cask() {
    local pkg="$1"
    if brew list --cask "$pkg" >/dev/null 2>&1; then
        write_info "Already installed: $pkg"; return 0
    fi
    write_info "brew install --cask $pkg"
    brew install --cask "$pkg"
}

# ============================================================
# MAC APP STORE HELPERS
# ============================================================

ensure_mas() {
    command -v mas >/dev/null 2>&1 || brew_install_formula "$BREW_MAS"
}

mas_install_or_open() {
    # Try mas first; if Apple won't let mas install free apps in our state,
    # fall back to opening the App Store page so user clicks Get.
    local id="$1" name="$2"
    ensure_mas || return 1

    if mas list 2>/dev/null | grep -q "^$id "; then
        write_info "Already installed via App Store: $name"
        return 0
    fi

    write_info "mas install $id  ($name)"
    if mas install "$id"; then
        return 0
    fi

    write_warn "mas install failed - opening App Store page for manual install"
    open "macappstore://apps.apple.com/app/id$id"
    read -r -p "Press Enter once '$name' has finished installing: " _
}

# ============================================================
# DEFAULT-APP HELPERS  (duti)
# ============================================================

ensure_duti() {
    command -v duti >/dev/null 2>&1 || brew_install_formula "$BREW_DUTI"
}

set_default_for_extension() {
    local bundle="$1" ext="$2"
    if duti -s "$bundle" ".$ext" all 2>/dev/null; then
        write_info "  default for .$ext -> $bundle"
    else
        write_warn "  could not set default for .$ext"
    fi
}

# ============================================================
# AUTO-START HELPER  (login items via AppleScript)
# ============================================================

add_login_item() {
    local app_path="$1"
    local app_name
    app_name="$(basename "$app_path" .app)"

    osascript >/dev/null <<EOF
tell application "System Events"
    if not (exists login item "$app_name") then
        make login item at end with properties {path:"$app_path", hidden:false}
    end if
end tell
EOF
    write_info "Login item: $app_name"
}

# ============================================================
# STEP 2.1 -- CHROME (install + set as default browser)
# ============================================================

step_chrome() {
    brew_install_cask "$CASK_CHROME" || return 1

    ensure_duti
    write_info "Setting Chrome as default for: ${CHROME_EXTS[*]}"
    for ext in "${CHROME_EXTS[@]}"; do
        set_default_for_extension "$BUNDLE_CHROME" "$ext"
    done

    # defaultbrowser CLI is the cleanest way to set the default browser on macOS
    command -v defaultbrowser >/dev/null 2>&1 || brew_install_formula "$BREW_DEFAULTBROWSER"
    write_info "Setting Chrome as default browser"
    write_warn "macOS will pop up a confirmation dialog - click 'Use Chrome'"
    defaultbrowser chrome || true
}

# ============================================================
# STEP 2.2 -- CHROME SIGN-IN
# ============================================================

step_chrome_signin() {
    open -a "Google Chrome" "https://accounts.google.com/"
    read -r -p "Press Enter once you are signed in to Chrome: " _
}

# ============================================================
# STEP 3 -- WIREGUARD (install via App Store + load configs + auto-start)
# ============================================================

step_wireguard() {
    if [[ ! -d "$WIREGUARD_DIR" ]]; then
        write_err "WireGuard config folder not found: $WIREGUARD_DIR"
        return 1
    fi
    shopt -s nullglob
    local confs=("$WIREGUARD_DIR"/*.conf)
    shopt -u nullglob
    if [[ ${#confs[@]} -eq 0 ]]; then
        write_err "No .conf files in $WIREGUARD_DIR. Place configs there and rerun."
        return 1
    fi
    write_info "Found ${#confs[@]} WireGuard config file(s)"

    mas_install_or_open "$MAS_WIREGUARD" "WireGuard" || return 1

    # Launch once so the helper service initialises
    open -a WireGuard
    sleep 3

    # Each .conf passed to `open -a WireGuard` triggers the import dialog
    for conf in "${confs[@]}"; do
        write_info "Opening import dialog: $(basename "$conf")"
        open -a WireGuard "$conf"
        sleep 1
    done

    echo
    write_warn "ACTION REQUIRED in the WireGuard window:"
    write_warn "  1. Click Allow / confirm each tunnel import"
    write_warn "  2. Activate any tunnel you want connected now"
    write_warn "  3. WireGuard menu bar icon -> 'Launch at Login' (or System Settings > Login Items)"
    echo
    read -r -p "Press Enter when done: " _

    # Best-effort: also add to login items (backup auto-start mechanism)
    [[ -d "/Applications/WireGuard.app" ]] && add_login_item "/Applications/WireGuard.app"
}

# ============================================================
# STEP 3.3 -- TAILSCALE (install + login + auto-start)
# ============================================================

step_tailscale() {
    brew_install_cask "$CASK_TAILSCALE" || return 1

    open -a Tailscale
    sleep 3
    write_info "Sign in via the Tailscale menu bar icon"
    read -r -p "Press Enter once you are signed in: " _

    add_login_item "/Applications/Tailscale.app"
}

# ============================================================
# STEP 4.1 -- WINDOWS APP (install)
# ============================================================

step_windows_app() {
    mas_install_or_open "$MAS_WINDOWS_APP" "Windows App"
}

# ============================================================
# STEP 4.2 -- RDP FILES (copy to desktop, fill empty username, import)
# ============================================================

read_rdp_username() {
    # Prints the value after 'username:s:' (may be empty).
    # Prints nothing if no such line exists.
    grep -E '^username:s:' "$1" | head -1 | sed 's/^username:s://'
}

set_rdp_username() {
    local file="$1" username="$2"
    if grep -qE '^username:s:' "$file"; then
        # BSD sed on macOS requires '' after -i
        sed -i '' -E "s|^username:s:.*|username:s:$username|" "$file"
    else
        printf 'username:s:%s\n' "$username" >> "$file"
    fi
}

windows_app_path() {
    # Returns the path to the Windows App (or its predecessor) if present
    if   [[ -d "/Applications/Windows App.app"               ]]; then echo "/Applications/Windows App.app"
    elif [[ -d "/Applications/Microsoft Remote Desktop.app"  ]]; then echo "/Applications/Microsoft Remote Desktop.app"
    fi
}

step_rdp_files() {
    if [[ ! -d "$RDP_DIR" ]]; then
        write_err "RDP source folder not found: $RDP_DIR"
        return 1
    fi
    shopt -s nullglob
    local rdps=("$RDP_DIR"/*.rdp)
    shopt -u nullglob
    if [[ ${#rdps[@]} -eq 0 ]]; then
        write_warn "No .rdp files in $RDP_DIR. Nothing to do."
        return 0
    fi

    local desktop="$HOME/Desktop"
    local prev_username=""
    local app_path
    app_path="$(windows_app_path)"

    for rdp in "${rdps[@]}"; do
        local name dest user_in_file username
        name="$(basename "$rdp")"
        dest="$desktop/$name"
        write_info "Processing: $name"
        cp "$rdp" "$dest"

        user_in_file="$(read_rdp_username "$dest")"

        if [[ -n "$user_in_file" ]]; then
            username="$user_in_file"
            write_info "Username from file: $username"
        else
            local use_same=1
            if [[ -n "$prev_username" ]]; then
                if read_yes_no "Use same username as previous file ($prev_username)?" Y; then
                    use_same=0
                fi
            fi
            if [[ $use_same -eq 0 ]]; then
                username="$prev_username"
            else
                read -r -p "Enter username for '$name': " username
            fi
            set_rdp_username "$dest" "$username"
            write_info "Username set: $username"
        fi

        # Import into Windows App so it appears in the app
        if [[ -n "$app_path" ]]; then
            open -a "$app_path" "$dest"
            sleep 1
        else
            write_warn "Windows App not installed - $dest stays on the desktop"
        fi

        prev_username="$username"
    done

    write_info "Note: Windows App stores passwords in macOS Keychain on first connect."
    write_info "      Each connection will prompt for the password the first time."
}

# ============================================================
# STEP 5 -- DOCKER DESKTOP (install + login + auto-start)
# ============================================================

step_docker() {
    brew_install_cask "$CASK_DOCKER" || return 1

    open -a Docker
    write_info "Wait for the Docker whale icon in the menu bar to stop animating"
    read -r -p "Press Enter once Docker Desktop is fully running: " _

    if read_yes_no "Run 'docker login' now?" Y; then
        docker login || return 1
    fi

    # Docker Desktop also has its own "Start Docker Desktop when you sign in"
    # toggle in Preferences -> General.  Adding to login items is a backup.
    add_login_item "/Applications/Docker.app"
}

# ============================================================
# STEP 6 -- VS CODE (install + sign-in)
# ============================================================

step_vscode() {
    brew_install_cask "$CASK_VSCODE" || return 1

    open -a "Visual Studio Code"
    read -r -p "Press Enter once you have signed in (Settings Sync): " _
}

# ============================================================
# STEP 7 -- AWS CLI (install + configure)
# ============================================================

step_awscli() {
    brew_install_formula "$BREW_AWSCLI" || return 1
    aws configure
}

# ============================================================
# STEP 8 -- APPCLEANER
# ============================================================

step_appcleaner() {
    brew_install_cask "$CASK_APPCLEANER"
}

# ============================================================
# STEP 9 -- SUBLIME TEXT
# ============================================================

step_sublime() {
    brew_install_cask "$CASK_SUBLIME"
}

# ============================================================
# STEP 10 -- KEKA (default for archives, NOT .zip)
# ============================================================

step_keka() {
    brew_install_cask "$CASK_KEKA" || return 1

    ensure_duti
    write_info "Setting Keka as default for: ${KEKA_EXTS[*]}"
    for ext in "${KEKA_EXTS[@]}"; do
        set_default_for_extension "$BUNDLE_KEKA" "$ext"
    done
    write_warn ".zip stays with macOS Archive Utility (intentional)"
}

# ============================================================
# STEP 11 -- VLC
# ============================================================

step_vlc() {
    brew_install_cask "$CASK_VLC" || return 1
    write_info "If you want VLC as default for media files, set per-extension in Finder: Get Info -> Open with -> VLC -> Change All"
}

# ============================================================
# MAIN
# ============================================================

main() {
    write_section "bulkInstaller.sh"
    write_info "Script directory: $SCRIPT_DIR"

    if [[ "$(uname -s)" != "Darwin" ]]; then
        write_err "This script is for macOS only."
        exit 1
    fi

    ensure_brew || { write_err "Homebrew install failed"; exit 1; }

    # Each entry: display name + function name.  Add / remove / reorder freely.
    local steps_names=(
        "Step 2.1  - Chrome (install + set as default browser)"
        "Step 2.2  - Chrome sign-in"
        "Step 3    - WireGuard (install + load configs + auto-start)"
        "Step 3.3  - Tailscale (install + login + auto-start)"
        "Step 4.1  - Windows App (install)"
        "Step 4.2  - RDP files (copy to desktop + username + import)"
        "Step 5    - Docker Desktop (install + login + auto-start)"
        "Step 6    - VS Code (install + sign-in)"
        "Step 7    - AWS CLI (install + configure)"
        "Step 8    - AppCleaner"
        "Step 9    - Sublime Text"
        "Step 10   - Keka (default for archives, NOT .zip)"
        "Step 11   - VLC"
    )
    local steps_funcs=(
        step_chrome
        step_chrome_signin
        step_wireguard
        step_tailscale
        step_windows_app
        step_rdp_files
        step_docker
        step_vscode
        step_awscli
        step_appcleaner
        step_sublime
        step_keka
        step_vlc
    )

    local i
    for i in "${!steps_names[@]}"; do
        invoke_step "${steps_names[$i]}" "${steps_funcs[$i]}"
    done

    write_section "All steps complete"
}

main "$@"
