#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

label=com.mathiasasberg.disk-relief
menu_label="$label.menu"
domain="gui/$(id -u)"
source="$PWD/Disk Relief.app"
app="$HOME/Applications/Disk Relief.app"
agents="$HOME/Library/LaunchAgents"

if [[ "$(id -u)" == 0 ]] || ! launchctl print "$domain" >/dev/null; then
    printf '%s\n' 'Run this installer from the macOS account that will use Disk Relief.' >&2
    exit 1
fi
codesign --verify --strict "$source"
if [[ "$(plutil -extract CFBundleIdentifier raw -o - "$source/Contents/Info.plist")" != "$label" ]]; then
    printf '%s\n' 'The app bundle has an unexpected identifier.' >&2
    exit 1
fi
upgrade=false
if [[ -e "$app" || -L "$app" ]]; then
    if [[ ! -d "$app" || -L "$app" ]] || ! codesign --verify --strict "$app" ||
        [[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" != "$label" ]]; then
        printf '%s\n' 'Cannot verify the existing app.' >&2
        exit 1
    fi
    if ! cmp -s "$source/Contents/MacOS/DiskRelief" "$app/Contents/MacOS/DiskRelief"; then
        installed_version="$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")"
        package_version="$(plutil -extract CFBundleVersion raw -o - "$source/Contents/Info.plist")"
        if [[ ! "$installed_version" =~ ^[0-9]+$ || ! "$package_version" =~ ^[0-9]+$ ]] ||
            (( installed_version >= package_version )); then
            printf '%s\n' 'The installed build differs and is not older. Leaving it in place.' >&2
            exit 1
        fi
        upgrade=true
    fi
fi

mkdir -p "$HOME/Applications" "$agents"
stage="$(mktemp -d "$HOME/Applications/.disk-relief.XXXXXX")"
trap 'rm -r -- "$stage"' EXIT

cp "$source/Contents/Resources/LaunchAgent.plist" "$stage/$label.plist"
cp "$PWD/MenuLaunchAgent.plist" "$stage/$menu_label.plist"
plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/DiskRelief" "$stage/$label.plist"
plutil -insert ProgramArguments.2 -string "$app" "$stage/$menu_label.plist"

for job in "$label" "$menu_label"; do
    pending="$stage/$job.plist"
    installed="$agents/$job.plist"
    plutil -lint "$pending"
    [[ "$(plutil -extract Label raw -o - "$pending")" == "$job" ]]
    [[ "$(plutil -extract RunAtLoad raw -o - "$pending")" == true ]]
    if [[ -e "$installed" || -L "$installed" ]]; then
        if [[ ! -f "$installed" || -L "$installed" ]] || ! cmp -s "$pending" "$installed"; then
            printf 'Existing startup settings differ at %s\n' "$installed" >&2
            exit 1
        fi
    fi
done

if [[ ! -d "$app" || "$upgrade" == true ]]; then
    ditto "$source" "$stage/Disk Relief.app"
    codesign --verify --strict "$stage/Disk Relief.app"
    if [[ "$upgrade" == true ]]; then
        if launchctl print "$domain/$label" 2>/dev/null | grep -q 'state = running'; then
            printf '%s\n' 'A cleanup is running. Retry after it finishes.' >&2
            exit 1
        fi
        backup="$(mktemp -d "$HOME/Applications/.disk-relief-previous.XXXXXX")"
        mv "$app" "$backup/Disk Relief.app"
        if ! mv "$stage/Disk Relief.app" "$app"; then
            mv "$backup/Disk Relief.app" "$app"
            exit 1
        fi
        printf 'Previous app saved in %s\n' "$backup"
        # Only restart the menu process. Never interrupt a cleanup subprocess.
        for pid in $(pgrep -x -u "$(id -u)" DiskRelief || true); do
            if [[ "$(ps -p "$pid" -o command=)" == "$app/Contents/MacOS/DiskRelief" ]]; then
                kill -TERM "$pid" || true
            fi
        done
        open -g "$app"
    else
        mv "$stage/Disk Relief.app" "$app"
    fi
fi

for job in "$label" "$menu_label"; do
    installed="$agents/$job.plist"
    if [[ ! -f "$installed" ]]; then mv "$stage/$job.plist" "$installed"; fi
    launchctl enable "$domain/$job"
    if ! launchctl print "$domain/$job" >/dev/null 2>&1; then
        launchctl bootstrap "$domain" "$installed"
    fi
done

printf '%s\n' 'Disk Relief opens at login. Background checks run at login and every 15 minutes while you are signed in.'
