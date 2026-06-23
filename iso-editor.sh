#!/usr/bin/env bash
#
# iso-editor.sh - Interactive TUI for editing live Linux ISO images
#
# Workflow: Extract -> Unsquash -> Chroot -> Modify -> Rebuild squashfs -> Rebuild ISO
#
set -euo pipefail

# --- Config ------------------------------------------------------------------
CACHE_DIR="${HOME}/.cache/iso-editor"
CONFIG_FILE="${CACHE_DIR}/config"
LOG_FILE="${CACHE_DIR}/iso-editor.log"
ISO_MOUNT_POINT="/tmp/iso_editor_mount"
WORK_DIR=""
ISO_PATH=""
VOLUME_LABEL=""
SQUASHFS_FILE="filesystem.squashfs"
SQUASHFS_ROOT="squashfs-root"
MANIFEST_FILE="filesystem.manifest"
SIZE_FILE="filesystem.size"
HAVE_DIALOG=false
HAVE_WHIPTAIL=false
# Track the full path to the extracted squashfs root so cleanup_all works
SQUASHFS_TARGET=""

# --- Helpers -----------------------------------------------------------------
mkdir -p "${CACHE_DIR}"
touch "${LOG_FILE}"

log()  { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "${LOG_FILE}"; }
die()  { log "FATAL: $*"; echo "$*" >&2; exit 1; }
clean_exit() { echo; exit 0; }

cleanup_all() {
    # Unmount squashfs bind mounts if we know the target path
    if [ -n "$SQUASHFS_TARGET" ] && [ -d "$SQUASHFS_TARGET" ]; then
        log "Cleanup: unmounting bind mounts from ${SQUASHFS_TARGET}"
        for dir in /run /sys /proc /dev/pts /dev; do
            mountpoint -q "${SQUASHFS_TARGET}${dir}" 2>/dev/null &&
                sudo umount -f -l "${SQUASHFS_TARGET}${dir}" 2>/dev/null || true
        done
    fi
    # Also try relative path as fallback
    if mountpoint -q "${SQUASHFS_ROOT}/proc" 2>/dev/null; then
        for dir in /run /sys /proc /dev/pts /dev; do
            mountpoint -q "${SQUASHFS_ROOT}${dir}" 2>/dev/null &&
                sudo umount -f -l "${SQUASHFS_ROOT}${dir}" 2>/dev/null || true
        done
    fi
    # Unmount ISO
    mountpoint -q "$ISO_MOUNT_POINT" 2>/dev/null &&
        sudo umount -f -l "$ISO_MOUNT_POINT" 2>/dev/null || true
    sudo rm -rf "$ISO_MOUNT_POINT" 2>/dev/null || true
}
trap cleanup_all EXIT

# --- TUI backend detection ---------------------------------------------------
detect_tui() {
    if command -v dialog &>/dev/null; then
        HAVE_DIALOG=true
    elif command -v whiptail &>/dev/null; then
        HAVE_WHIPTAIL=true
    else
        die "Neither 'dialog' nor 'whiptail' found.\nInstall one:  sudo apt install dialog"
    fi
}

# --- TUI wrappers ------------------------------------------------------------
TTY_REDIR=""
[ -c /dev/tty ] 2>/dev/null && TTY_REDIR="</dev/tty >/dev/tty"

msgbox()    { local t="$1" m="$2"; $HAVE_DIALOG && eval "dialog --title \"\$t\" --msgbox \"\$m\" 12 60 $TTY_REDIR" ||
              eval "whiptail --title \"\$t\" --msgbox \"\$m\" 12 60 $TTY_REDIR"; }
infobox()   { local t="$1" m="$2"; $HAVE_DIALOG && eval "dialog --title \"\$t\" --infobox \"\$m\" 5 60 $TTY_REDIR" ||
              eval "whiptail --title \"\$t\" --infobox \"\$m\" 5 60 $TTY_REDIR"; }
yesno()     { local t="$1" m="$2"; $HAVE_DIALOG && eval "dialog --title \"\$t\" --yesno \"\$m\" 10 60 $TTY_REDIR" ||
              eval "whiptail --title \"\$t\" --yesno \"\$m\" 10 60 $TTY_REDIR"; }

inputbox()  { local t="$1" m="$2" i="$3" r
              $HAVE_DIALOG && r=$(eval "dialog --title \"\$t\" --inputbox \"\$m\" 10 60 \"\$i\" $TTY_REDIR 3>&1 1>&2 2>&3") ||
              r=$(eval "whiptail --title \"\$t\" --inputbox \"\$m\" 10 60 \"\$i\" $TTY_REDIR 3>&1 1>&2 2>&3")
              echo "$r"; }

fselect_file() { local t="$1" s="${2:-$HOME}" r
                 $HAVE_DIALOG && r=$(eval "dialog --title \"\$t\" --fselect \"\$s\" 15 70 $TTY_REDIR 3>&1 1>&2 2>&3") ||
                 r=$(eval "whiptail --title \"\$t\" --inputbox \"Enter full path:\" 10 60 \"\$s\" $TTY_REDIR 3>&1 1>&2 2>&3")
                 echo "$r"; }

fselect_dir()  { local t="$1" s="${2:-$HOME}" r
                 $HAVE_DIALOG && r=$(eval "dialog --title \"\$t\" --dselect \"\$s\" 15 70 $TTY_REDIR 3>&1 1>&2 2>&3") ||
                 r=$(eval "whiptail --title \"\$t\" --inputbox \"Enter full path:\" 10 60 \"\$s\" $TTY_REDIR 3>&1 1>&2 2>&3")
                 echo "$r"; }

menu() { local t="$1" tx="$2" h="$3" w="$4" mh="$5"; shift 5
         local r
         $HAVE_DIALOG && r=$(eval "dialog --title \"\$t\" --menu \"\$tx\" \"\$h\" \"\$w\" \"\$mh\" \"\$@\" $TTY_REDIR 3>&1 1>&2 2>&3") ||
         r=$(eval "whiptail --title \"\$t\" --menu \"\$tx\" \"\$h\" \"\$w\" \"\$mh\" \"\$@\" $TTY_REDIR 3>&1 1>&2 2>&3")
         echo "$r"; }

# --- Run a command showing its live output in a dialog box --------------------
run_cmd_output() {
    local title="$1" text="$2" cmd="$3"
    log "Running: $cmd"
    if $HAVE_DIALOG; then
        eval "dialog --title \"\$title\" --prgbox \"\$text\" \"\$cmd\" 20 75 $TTY_REDIR"
        return $?
    else
        infobox "$title" "$text (see log for output)"
        eval "$cmd" 2>&1 | tee -a "${LOG_FILE}"
        return ${PIPESTATUS[0]}
    fi
}

# --- Pretty-bytes helper -----------------------------------------------------
pretty_bytes() {
    local bytes=$1
    if [ "$bytes" -lt 1024 ]; then echo "${bytes}B"
    elif [ "$bytes" -lt 1048576 ]; then echo "$(( bytes / 1024 ))KiB"
    elif [ "$bytes" -lt 1073741824 ]; then echo "$(( bytes / 1048576 ))MiB"
    else echo "$(( bytes / 1073741824 ))GiB"
    fi
}

# --- Dependency checks -------------------------------------------------------
check_deps() {
    local missing=()
    command -v sudo        &>/dev/null || missing+=("sudo")
    command -v rsync       &>/dev/null || missing+=("rsync")
    command -v mount       &>/dev/null || missing+=("mount")
    command -v unsquashfs  &>/dev/null || missing+=("unsquashfs (squashfs-tools)")
    command -v mksquashfs  &>/dev/null || missing+=("mksquashfs (squashfs-tools)")

    local iso_tool=""
    for t in xorriso genisoimage mkisofs; do
        command -v "$t" &>/dev/null && { iso_tool="$t"; break; }
    done
    [ -n "$iso_tool" ] || missing+=("xorriso or genisoimage or mkisofs")

    if [ ${#missing[@]} -gt 0 ]; then
        local msg="Missing required tools:\n"
        for m in "${missing[@]}"; do msg+="  - $m\n"; done
        msg+="\nInstall them and re-run."
        msgbox "Dependency Error" "$msg"
        return 1
    fi

    if ! sudo -n true 2>/dev/null; then
        if ! yesno "Sudo Required" "This script needs sudo access for mounting and chroot.\n\nDo you have sudo access? If not, exit now."; then
            return 1
        fi
        msgbox "Sudo Notice" "You will be prompted for your sudo password when needed."
    fi
    return 0
}

# --- Load / Save config -------------------------------------------------------
load_config() { [ -f "$CONFIG_FILE" ] && source "$CONFIG_FILE" || true; }

save_config() {
    cat > "$CONFIG_FILE" <<-EOF
WORK_DIR="$WORK_DIR"
ISO_PATH="$ISO_PATH"
VOLUME_LABEL="$VOLUME_LABEL"
EOF
}

# --- Detect volume label from ISO --------------------------------------------
detect_volume_label() {
    local iso="$1" label
    label=$(blkid -o value -s LABEL "$iso" 2>/dev/null || true)
    if [ -z "$label" ]; then
        label=$(isoinfo -d -i "$iso" 2>/dev/null | grep -i "Volume id:" | sed 's/.*: *//' || true)
    fi
    echo "${label:-LINUX_LIVE}"
}

# --- Inspect ISO --------------------------------------------------------------
step_inspect() {
    local iso="$1"
    local work="$2"
    local label="${3:-}"
    local info=""

    if [ -n "$iso" ] && [ -f "$iso" ]; then
        local iso_size
        iso_size=$(stat -c%s "$iso" 2>/dev/null || echo "0")
        info+="ISO Image:  $iso\n"
        info+="ISO Size:   $(pretty_bytes "$iso_size")\n"
        [ -n "$label" ] && info+="Volume Label: $label\n"

        # Check if it looks like a live Linux ISO
        info+="\n--- Live ISO checks ---\n"
        # Mount temporarily to inspect
        local tmpmnt
        tmpmnt=$(mktemp -d)
        if sudo mount -o loop,ro "$iso" "$tmpmnt" 2>/dev/null; then
            local squash="${tmpmnt}/${SQUASHFS_FILE}"
            if [ -f "$squash" ]; then
                local sqsize
                sqsize=$(stat -c%s "$squash" 2>/dev/null || echo "0")
                info+="  filesystem.squashfs: $(pretty_bytes "$sqsize")\n"
            else
                info+="  No filesystem.squashfs found (not a live ISO?)\n"
            fi
            if [ -d "${tmpmnt}/isolinux" ]; then
                local cfg
                for cfg in isolinux.cfg txt.cfg; do
                    [ -f "${tmpmnt}/isolinux/${cfg}" ] && info+="  isolinux/${cfg}: present\n"
                done
            fi
            if [ -d "${tmpmnt}/boot/grub" ]; then
                info+="  boot/grub: present\n"
            fi
            if [ -d "${tmpmnt}/EFI" ]; then
                info+="  EFI directory: present\n"
            fi
            # Kernel version from vmlinuz
            local vmlinuz
            vmlinuz=$(find "${tmpmnt}" -maxdepth 3 -name 'vmlinuz*' 2>/dev/null | head -1)
            if [ -n "$vmlinuz" ]; then
                # Try to extract version string from kernel binary
                local kver
                kver=$(strings "$vmlinuz" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+' | head -1)
                [ -n "$kver" ] && info+="  Kernel: ${kver}\n"
            fi
            sudo umount "$tmpmnt"
        else
            info+="  Could not mount ISO for inspection.\n"
        fi
        rm -rf "$tmpmnt"
    else
        info+="No ISO configured.\n"
    fi

    info+="\n--- Working Directory ---\n"
    if [ -n "$work" ] && [ -d "$work" ]; then
        local wkusage
        wkusage=$(du -sh "$work" 2>/dev/null | cut -f1)
        info+="  Path: $work\n  Size: ${wkusage:-unknown}\n"
        local sq="${work}/${SQUASHFS_FILE}"
        [ -f "$sq" ] && info+="  ${SQUASHFS_FILE}: present\n"
        local sr="${work}/${SQUASHFS_ROOT}"
        [ -d "$sr" ] && info+="  ${SQUASHFS_ROOT}: extracted\n"
    else
        info+="  Not configured or does not exist.\n"
    fi

    msgbox "Inspect ISO" "$info"
}

# --- Step 1: Extract ISO ------------------------------------------------------
step_extract_iso() {
    local iso="$1" dest="$2"

    [ -f "$iso" ] || { msgbox "Error" "ISO file not found:\n$iso"; return 1; }

    if [ -d "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then
        if ! yesno "Directory not empty" "Working directory '$dest' is not empty.\n\nExtract into it anyway?"; then
            return 1
        fi
    fi

    log "=== Step: Extract ISO ==="
    log "ISO: $iso  ->  $dest"

    sudo mkdir -p "$ISO_MOUNT_POINT"
    sudo mount -o loop,ro "$iso" "$ISO_MOUNT_POINT" || {
        msgbox "Mount Error" "Failed to mount ISO.\nCheck that the file is a valid ISO image."
        return 1
    }

    mkdir -p "$dest"
    local rsync_cmd="sudo rsync -av --info=progress2 '$ISO_MOUNT_POINT/' '$dest/'"
    run_cmd_output "Extracting ISO" "Copying ISO contents to working directory..." "$rsync_cmd" || {
        local rc=$?
        sudo umount "$ISO_MOUNT_POINT" 2>/dev/null || true
        msgbox "rsync Error" "Failed to copy ISO contents (exit $rc).\nCheck log: ${LOG_FILE}"
        return 1
    }

    sudo umount "$ISO_MOUNT_POINT"
    sudo rmdir "$ISO_MOUNT_POINT" 2>/dev/null || true

    msgbox "ISO Extracted" "ISO contents extracted to:\n$dest"
    log "Extraction complete."
    return 0
}

# --- Step 2: Unsquash ---------------------------------------------------------
step_unsquash() {
    local dest="$1"
    local squash="${dest}/${SQUASHFS_FILE}"

    [ -f "$squash" ] || { msgbox "Not Found" "No ${SQUASHFS_FILE} found in:\n${dest}"; return 1; }

    log "=== Step: Unsquash ==="
    log "File: $squash"

    local target="${dest}/${SQUASHFS_ROOT}"
    if [ -d "$target" ]; then
        if ! yesno "Overwrite?" "Directory '${SQUASHFS_ROOT}' already exists.\nRemove and re-extract?"; then
            return 1
        fi
        sudo rm -rf "$target"
    fi

    local unsquash_cmd="unsquashfs -f -progress '$squash'"
    cd "$dest" || { msgbox "Error" "Cannot access directory:\n$dest"; return 1; }

    if run_cmd_output "Unsquashing" "Extracting filesystem.squashfs..." "$unsquash_cmd"; then
        SQUASHFS_TARGET="$target"
        msgbox "Unsquash Complete" "Filesystem extracted to:\n${target}"
        log "Unsquash complete."
        return 0
    else
        msgbox "Unsquash Error" "Failed to unsquash filesystem.\nCheck log: ${LOG_FILE}"
        return 1
    fi
}

# --- Step 3: Chroot -----------------------------------------------------------
step_chroot() {
    local target="$1"

    [ -d "$target" ] || { msgbox "Not Found" "Squashfs root not found:\n$target"; return 1; }
    SQUASHFS_TARGET="$target"

    if mountpoint -q "${target}/proc" 2>/dev/null; then
        if ! yesno "Resume?" "Bind mounts appear to already exist.\nUnmount and re-mount?"; then
            return 1
        fi
        cleanup_chroot "$target"
    fi

    infobox "Setting up chroot" "Binding /dev /proc /sys /run..."
    log "=== Step: Chroot setup ==="
    log "Target: $target"

    sudo mount --bind /dev     "${target}/dev"     || { msgbox "Error" "Failed to bind /dev";     return 1; }
    sudo mount --bind /dev/pts "${target}/dev/pts" || true
    sudo mount --bind /proc    "${target}/proc"    || { msgbox "Error" "Failed to bind /proc";    cleanup_chroot "$target"; return 1; }
    sudo mount --bind /sys     "${target}/sys"     || { msgbox "Error" "Failed to bind /sys";     cleanup_chroot "$target"; return 1; }
    sudo mount --bind /run     "${target}/run"     || true

    msgbox "Chroot Ready" "\
Chroot environment is ready at: ${target}

Type the following command to enter:

  sudo chroot \"${target}\" /usr/bin/env -i \
PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\" \
/bin/bash

Make your changes inside the chroot, then type 'exit'.

The script will wait here until you exit the chroot."

    log "Entering chroot (user session)..."
    echo
    echo "=============================================="
    echo "  Entering chroot. Type 'exit' when done."
    echo "=============================================="
    echo
    sudo chroot "$target" /usr/bin/env -i \
        PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
        /bin/bash || log "chroot exited with code $?"
    echo
    echo "=============================================="
    echo "  Exited chroot."
    echo "=============================================="
    log "Exited chroot."

    return 0
}

# --- Cleanup chroot bind mounts -----------------------------------------------
cleanup_chroot() {
    local target="$1"
    log "=== Cleanup chroot: $target ==="
    for dir in run sys proc dev/pts dev; do
        mountpoint -q "${target}/${dir}" 2>/dev/null &&
            sudo umount -f -l "${target}/${dir}" 2>/dev/null &&
            log "  Unmounted ${target}/${dir}" || true
    done
    # If SQUASHFS_TARGET matches, clear it
    [ "$SQUASHFS_TARGET" = "$target" ] && SQUASHFS_TARGET=""
}

# --- Step 4: Rebuild squashfs -------------------------------------------------
step_rebuild_squashfs() {
    local dest="$1"
    local target="${dest}/${SQUASHFS_ROOT}"
    local squash="${dest}/${SQUASHFS_FILE}"

    [ -d "$target" ] || { msgbox "Not Found" "Squashfs root not found:\n$target"; return 1; }
    [ -d "${target}/etc" ] || {
        if ! yesno "Warning" "'${target}/etc' not found. Is this a valid squashfs-root?"; then
            return 1
        fi
    }

    if mountpoint -q "${target}/proc" 2>/dev/null; then
        if ! yesno "Unmount?" "Bind mounts are still active.\nUnmount them before rebuilding?"; then
            return 1
        fi
        cleanup_chroot "$target"
    fi

    log "=== Step: Rebuild squashfs ==="
    sudo rm -f "$squash"

    local mksq_cmd="sudo mksquashfs '$target' '$squash' -comp xz -b 1M -progress -e proc sys dev run"
    if ! run_cmd_output "Rebuilding Squashfs" "Creating new filesystem.squashfs..." "$mksq_cmd"; then
        msgbox "Error" "Failed to rebuild squashfs.\nCheck log: ${LOG_FILE}"
        return 1
    fi

    sync

    # Update size + manifest in parallel
    log "Updating filesystem.size and manifest..."
    local pid_size pid_manifest
    (sudo du -sx --block-size=1 "$target" 2>/dev/null | cut -f1 | tr -d '\n' | sudo tee "${dest}/${SIZE_FILE}" > /dev/null) &
    pid_size=$!

    if [ -x "${target}/usr/bin/dpkg-query" ]; then
        (sudo chroot "$target" dpkg-query -W --showformat='${Package} ${Version}\n' | sudo tee "${dest}/${MANIFEST_FILE}" > /dev/null 2>&1) &
        pid_manifest=$!
    fi

    wait $pid_size 2>/dev/null || true
    [ -n "${pid_manifest:-}" ] && wait $pid_manifest 2>/dev/null || true

    local final_size
    final_size=$(stat -c%s "$squash" 2>/dev/null || echo "0")
    log "Rebuild complete. New squashfs: $(pretty_bytes "$final_size")"
    msgbox "Squashfs Rebuilt" "New filesystem.squashfs created ($(pretty_bytes "$final_size")).\n\nRemember to rebuild the ISO image."
    return 0
}

# --- Step 5: Rebuild ISO ------------------------------------------------------
step_rebuild_iso() {
    local dest="$1"
    local label="$2"

    local parent
    parent=$(dirname "$dest" 2>/dev/null || echo "$HOME")
    local default_out="${parent}/new_image.iso"
    local out_iso
    out_iso=$(inputbox "Output ISO" "Enter path for the new ISO image:" "$default_out")
    [ -z "$out_iso" ] && return 1

    local iso_tool=""
    for t in xorriso genisoimage mkisofs; do
        command -v "$t" &>/dev/null && { iso_tool="$t"; break; }
    done
    [ -n "$iso_tool" ] || { msgbox "Error" "No ISO creation tool found."; return 1; }

    log "=== Step: Rebuild ISO ==="
    log "Tool: $iso_tool  Output: $out_iso  Label: $label"

    local cmd
    case "$iso_tool" in
        xorriso)
            cmd="xorriso -as mkisofs -o '$out_iso' -R -J -v -V '$label' '$dest'"
            ;;
        genisoimage|mkisofs)
            cmd="$iso_tool -o '$out_iso' -R -J -v -V '$label' '$dest'"
            ;;
    esac

    if run_cmd_output "Rebuilding ISO" "Creating ISO image with ${iso_tool}..." "$cmd"; then
        local iso_size
        iso_size=$(stat -c%s "$out_iso" 2>/dev/null || echo "0")
        msgbox "ISO Rebuilt" "New ISO created:\n$out_iso\nSize: $(pretty_bytes "$iso_size")"
        log "ISO rebuild complete: $out_iso ($(pretty_bytes "$iso_size"))"
    else
        msgbox "Error" "Failed to rebuild ISO.\nCheck log: ${LOG_FILE}"
        return 1
    fi
}

# --- Edit boot files ----------------------------------------------------------
step_edit_boot() {
    local dest="$1"
    [ -d "$dest" ] || { msgbox "Not Found" "Working directory does not exist:\n$dest"; return 1; }

    # Discover boot config files
    local candidates=()
    local paths=()

    local c
    for c in isolinux/isolinux.cfg isolinux/txt.cfg isolinux/grub.cfg \
             boot/grub/grub.cfg boot/grub2/grub.cfg EFI/BOOT/grub.cfg \
             boot/isolinux/isolinux.cfg boot/isolinux/txt.cfg; do
        if [ -f "${dest}/${c}" ]; then
            candidates+=("$c")
            paths+=("${dest}/${c}")
        fi
    done

    if [ ${#candidates[@]} -eq 0 ]; then
        msgbox "No Boot Files" "No common boot configuration files found in:\n${dest}\n\nYou can still use 'open shell' or the log viewer."
        return 1
    fi

    # Build menu
    local menu_items=()
    for c in "${candidates[@]}"; do
        local size
        size=$(stat -c%s "${dest}/${c}" 2>/dev/null || echo "0")
        menu_items+=("$c" "$(pretty_bytes $size)")
    done
    menu_items+=("CUSTOM" "Enter a custom path to edit")
    menu_items+=("CANCEL" "Return to main menu")

    local choice
    choice=$(menu "Edit Boot Files" "Select a file to edit:" 16 65 8 "${menu_items[@]}")
    [ -z "$choice" ] || [ "$choice" = "CANCEL" ] && return 0

    local edit_path=""
    if [ "$choice" = "CUSTOM" ]; then
        local custom
        custom=$(inputbox "Custom Path" "Enter path relative to ${dest}:" "")
        [ -z "$custom" ] && return 0
        edit_path="${dest}/${custom}"
        [ ! -f "$edit_path" ] && { msgbox "Not Found" "File not found:\n$edit_path"; return 1; }
    else
        # Find the full path from the selected menu item
        for i in "${!candidates[@]}"; do
            if [ "${candidates[$i]}" = "$choice" ]; then
                edit_path="${paths[$i]}"
                break
            fi
        done
    fi

    [ -z "$edit_path" ] && { msgbox "Error" "Could not resolve file path."; return 1; }

    # Pick an editor
    local editor=""
    for e in "${EDITOR}" "${VISUAL}" nano vim vi; do
        command -v "$e" &>/dev/null && { editor="$e"; break; }
    done

    if [ -z "$editor" ]; then
        msgbox "No Editor" "No text editor found. Install nano or vim."
        return 1
    fi

    # Need to handle sudo — these files might be owned by root after rsync
    # Use sudoedit if available, or sudo + editor
    local run_editor
    if command -v sudoedit &>/dev/null && [ "$(stat -c%u "$edit_path")" = "0" ]; then
        run_editor="sudoedit '$edit_path'"
    else
        run_editor="sudo $editor '$edit_path'"
    fi

    log "Editing: $edit_path (via $run_editor)"
    # Temporarily close the TUI to let the editor take over
    if $HAVE_DIALOG; then
        dialog --clear --title "Editing" --prgbox "Opening $choice in $editor..." "$run_editor" 20 75
    else
        clear
        echo "Opening: $edit_path"
        echo "Editor: $editor"
        echo "When finished, save and exit the editor."
        echo "----------------------------------------"
        eval "$run_editor"
    fi

    msgbox "File Saved" "$choice has been edited.\n\nRemember to rebuild the ISO if needed."
    return 0
}

# --- Open shell in working directory ------------------------------------------
step_shell() {
    local dest="$1"
    [ -d "$dest" ] || { msgbox "Not Found" "Working directory does not exist:\n$dest"; return 1; }
    log "=== Opening shell in $dest ==="
    clear
    cat <<-EOF

==============================================
  Shell session in: $dest
  Type 'exit' to return to the menu.
==============================================

EOF
    cd "$dest"
    ${SHELL:-/bin/bash} -i || true
    echo
    echo "Returning to ISO Editor menu..."
    return 0
}

# --- Clean working directory --------------------------------------------------
step_clean() {
    local dest="$1"
    [ -d "$dest" ] || { msgbox "Not Found" "Working directory does not exist:\n$dest"; return 1; }

    local sqroot="${dest}/${SQUASHFS_ROOT}"
    local sqfile="${dest}/${SQUASHFS_FILE}"
    local can_clean_sq=false can_clean_all=false

    if [ -d "$sqroot" ]; then
        local sqroot_size
        sqroot_size=$(du -sh "$sqroot" 2>/dev/null | cut -f1)
        if yesno "Remove squashfs-root?" "Remove extracted filesystem?\n  $sqroot  ($sqroot_size)"; then
            # Check bind mounts first
            if mountpoint -q "${sqroot}/proc" 2>/dev/null; then
                msgbox "Bind Mounts Active" "Unmount bind mounts first via the CHROOT menu option."
            else
                sudo rm -rf "$sqroot"
                msgbox "Removed" "Deleted: $sqroot"
            fi
        fi
    fi

    if [ -f "$sqfile" ] && yesno "Remove squashfs file?" "Remove $sqfile ?"; then
        sudo rm -f "$sqfile"
        msgbox "Removed" "Deleted: $sqfile"
    fi

    # Remove extracted ISO contents (everything except squashfs-root)
    if yesno "Remove all extracted ISO contents?" "This will delete everything in:\n  $dest\n(except the squashfs-root directory if it still exists)"; then
        # Remove everything except squashfs-root
        for item in "$dest"/* "$dest"/.*; do
            [ "$item" = "$dest/." ] || [ "$item" = "$dest/.." ] && continue
            [ "$item" = "$sqroot" ] && [ -d "$sqroot" ] && continue
            sudo rm -rf "$item"
        done
        msgbox "Cleaned" "Working directory cleaned.\nOnly the squashfs-root remains (if it existed)."
    fi
}

# --- Full workflow ------------------------------------------------------------
full_workflow() {
    local iso="$1" dest="$2" label="$3"

    [ -f "$iso" ] || { msgbox "Error" "No valid ISO file selected."; return 1; }
    [ -n "$dest" ] || { msgbox "Error" "No working directory selected."; return 1; }

    step_extract_iso "$iso" "$dest" || return 1
    step_unsquash "$dest" || return 1

    local target="${dest}/${SQUASHFS_ROOT}"
    if step_chroot "$target"; then
        cleanup_chroot "$target"
    fi

    if yesno "Rebuild?" "Do you want to rebuild the squashfs now?"; then
        step_rebuild_squashfs "$dest" || return 1
        if yesno "Rebuild ISO?" "Do you want to rebuild the ISO image now?"; then
            step_rebuild_iso "$dest" "$label"
        fi
    fi
}

# --- Main menu ----------------------------------------------------------------
main_menu() {
    while true; do
        load_config

        local config_info
        config_info="ISO: ${ISO_PATH:-<not set>}"
        config_info+="\nWorkdir: ${WORK_DIR:-<not set>}"
        if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
            local wsize
            wsize=$(du -sh "$WORK_DIR" 2>/dev/null | cut -f1)
            config_info+="  ($wsize)"
        fi

        local menu_items=()
        menu_items+=("EXTRACT"     "Mount ISO and copy contents to working directory")
        menu_items+=("UNSQUASH"    "Extract filesystem.squashfs")
        menu_items+=("CHROOT"      "Bind-mount and enter chroot environment")
        menu_items+=("REBUILD_SQ"  "Rebuild filesystem.squashfs from modified root")
        menu_items+=("REBUILD_ISO" "Build new ISO image from working directory")
        menu_items+=("CONFIG"      "Set ISO path and working directory")
        menu_items+=("---"         "")
        menu_items+=("EDIT_BOOT"   "Edit boot configuration files (grub/isolinux)")
        menu_items+=("SHELL"       "Open a shell in the working directory")
        menu_items+=("INSPECT"     "Show ISO and working directory info")
        menu_items+=("CLEAN"       "Remove extracted files to reclaim space")
        menu_items+=("---"         "")
        menu_items+=("LOG"         "View the log file")
        menu_items+=("QUIT"        "Exit")

        local choice
        choice=$(menu "ISO Editor" \
            "$config_info\n\nSelect an action:" \
            22 72 13 \
            "${menu_items[@]}")

        [ -z "$choice" ] && clean_exit

        case "$choice" in

            CONFIG)
                local new_iso new_dir
                new_iso=$(fselect_file "Select ISO file" "${ISO_PATH:-/}")
                [ -n "$new_iso" ] && ISO_PATH="$new_iso"
                new_dir=$(fselect_dir "Select working directory" "${WORK_DIR:-$HOME}")
                [ -n "$new_dir" ] && WORK_DIR="$new_dir"
                if [ -n "$ISO_PATH" ]; then
                    VOLUME_LABEL=$(detect_volume_label "$ISO_PATH")
                fi
                save_config
                msgbox "Config Saved" "ISO: ${ISO_PATH}\nWorkdir: ${WORK_DIR}"
                ;;

            EXTRACT)
                [ -z "$ISO_PATH" ] || [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set ISO and working directory first (CONFIG)."; continue; }
                step_extract_iso "$ISO_PATH" "$WORK_DIR"
                ;;

            UNSQUASH)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_unsquash "$WORK_DIR"
                ;;

            CHROOT)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_chroot "${WORK_DIR}/${SQUASHFS_ROOT}"
                if yesno "Cleanup?" "Unmount bind mounts now?"; then
                    cleanup_chroot "${WORK_DIR}/${SQUASHFS_ROOT}"
                    msgbox "Cleaned Up" "Bind mounts have been unmounted."
                fi
                ;;

            REBUILD_SQ)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_rebuild_squashfs "$WORK_DIR"
                ;;

            REBUILD_ISO)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                [ -z "$VOLUME_LABEL" ] && [ -n "$ISO_PATH" ] && VOLUME_LABEL=$(detect_volume_label "$ISO_PATH")
                [ -z "$VOLUME_LABEL" ] && VOLUME_LABEL="LINUX_LIVE"
                step_rebuild_iso "$WORK_DIR" "$VOLUME_LABEL"
                ;;

            EDIT_BOOT)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_edit_boot "$WORK_DIR"
                ;;

            SHELL)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_shell "$WORK_DIR"
                ;;

            INSPECT)
                step_inspect "$ISO_PATH" "$WORK_DIR" "$VOLUME_LABEL"
                ;;

            CLEAN)
                [ -z "$WORK_DIR" ] && { msgbox "Config Needed" "Set working directory first (CONFIG)."; continue; }
                step_clean "$WORK_DIR"
                ;;

            LOG)
                if [ -s "$LOG_FILE" ]; then
                    if command -v less &>/dev/null; then
                        less "$LOG_FILE"
                    else
                        ${PAGER:-more} "$LOG_FILE"
                    fi
                else
                    msgbox "Log" "Log file is empty."
                fi
                ;;

            ---)
                # Separator — do nothing
                ;;

            QUIT)
                clean_exit
                ;;
        esac
    done
}

# --- Entry point --------------------------------------------------------------
echo "=== ISO Editor ==="
detect_tui
check_deps || exit 1
load_config
main_menu
