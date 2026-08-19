#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic apt software helper


software_rc_check() {
    # Interpret the apt helper context-sensitive return codes
    local code="${1:-$?}"
    case "$code" in
        0)
            printf '%s\n' "$code"
            return 0
            ;;
        20) log_message -1 "Return code '$code' matched software not installed value." ;;
        21) log_message -1 "Return code '$code' matched software installed but wrong version value." ;;
        22) log_message -1 "Return code '$code' matched software installed value." ;;
        *)
            printf '%s\n' "$code"
            return 1
            ;;
    esac

    printf '%s\n' "$code"
    return 0
}

software_freeze_check() {
    # Check whether an apt package is held at its current version
    log_context "start"
    local program="$1"
    local program_name="$2"
    local held_pkgs
    log_message 1 "Checking if software '$program_name' is currently frozen..."

    # Check variables are in an expected state
    var_populated_check_multiple "program¦$program" "program_name¦$program_name"
    if ! task_rc_check; then
        log_message 2 "One or more mandatory software variables are invalid."
        log_context; return 1
    fi

    held_pkgs="$(task_run_cmd -1 true apt-mark showhold)"

    if var_value_match_grep_check "held_pkgs" "$held_pkgs" "contains" "$program"; then
        log_message 0 "Software '$program_name' is currently frozen."
        log_context; return 1
    fi

    log_message 0 "Software '$program_name' is not currently frozen."
    log_context; return 0
}

software_installed_check() {
    # Check whether an apt package is installed and optionally matches a version
    log_context "start"
    local program="$1"
    local program_name="$2"
    local installed_pkgs="$3" # Optional
    local version="$4" # Optional
    local method="apt"
    local installed_version="$(task_run_cmd -1 true dpkg-query -W -f='${Version}' "$program")"
    local ver_msg installed_program
    log_message 1 "Reviewing install state of software '$program_name' through '$method'..."

    # Check variables are in an expected state
    var_populated_check_multiple "program¦$program" "program_name¦$program_name"
    if ! task_rc_check; then
        log_message 2 "One or more mandatory software variables are invalid."
        log_context; return 1
    fi

    if [[ -z "$installed_pkgs" ]]; then
        log_message 0 "No installed packages were provided, fetching and filtering..."
        installed_program="$(task_run_cmd -1 true dpkg-query -W -f='${Status}' "$program")"
    else
        log_message 0 "Installed packages were provided, filtering..."
        installed_program="$(task_run_cmd -1 true "printf \"%s\" \"$installed_pkgs\" | grep \"^$program/\"")"
    fi

    var_populated_check_single "installed_program" "$installed_program" "val_only"
    if ! task_rc_check; then
        log_message 1 "Verified '$program_name' is not currently installed through '$method'."
        log_context; return 20
    fi

    var_populated_check_single "version" "$version" "val_only"
    if task_rc_check; then
        var_value_match_check "version" "$version" "exact" "$installed_version"
        if ! task_rc_check; then
            log_message 2 "Verified '$program_name' version '$installed_version' is installed through '$method', but the expected version was '$version'. "
            log_context; return 21
        fi
    fi
    ver_msg="version '$installed_version' "

    log_message -1 "Verified '$program_name' ${ver_msg}is currently installed through '$method'."
    log_context; return 0
}

software_freeze_toggle() {
    # Hold or unhold an installed apt package version
    log_context "start"
    local program="$1"
    local program_name="$2"
    local toggle="$3" # true, false
    local installed_pkgs="$4"
    local rc

    software_installed_check "$program" "$program_name" "$installed_pkgs"
    case "$(software_rc_check)" in
        20) log_context; return 20 ;;
        1) log_context; return 1 ;;
    esac

    case "$toggle" in
        true)
            software_freeze_check "$program" "$program_name"
            if ! task_rc_check; then
                log_message 0 "No freeze toggle was needed."
                log_context; return 0
            fi

            log_message 1 "Freezing software '$program_name'..."
            task_run_cmd 0 false sudo apt-mark hold "$program"
            software_freeze_check "$program" "$program_name"
            if task_rc_check; then
                log_message 3 "There was an issue freezing '$program_name'."
                log_context; return 1
            fi
            ;;
        *)
            software_freeze_check "$program" "$program_name"
            if task_rc_check; then
                log_message 0 "No freeze toggle was needed."
                log_context; return 0
            fi

            log_message 1 "Un-freezing software '$program_name'..."
            task_run_cmd 0 false sudo apt-mark unhold "$program"
            software_freeze_check "$program" "$program_name"
            if ! task_rc_check; then
                log_message 3 "There was an issue un-freezing '$program_name'."
                log_context; return 1
            fi
            ;;
    esac

    log_context; return 0
}

software_get_latest_ver() {
    # Get the latest apt package version matching a version prefix
    log_context "start"
    local program="$1"
    local program_name="$2"
    local version_check="$3"
    local method="apt"
    local latest_version
    log_message 1 "Checking for latest version using version prefix '$version_check' of '$program_name'..."

    var_populated_check_single "version_check" "$version_check" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory variable version check is not valid."
        log_context; return 1
    fi
    latest_version="$(task_run_cmd -1 true "sudo apt-cache madison \"$program\" | awk '{print \$3}' | grep -E \"^([0-9]+:)?${version_check}\" | sort -V | tail -n 1")"
    if ! task_rc_check; then
        log_message 3 "Something went wrong getting the latest version using prefix '$version_check'."
        log_context; return 1
    fi

    var_populated_check_single "latest_version" "$latest_version" "val_only"
    if ! task_rc_check; then
        log_message 2 "No versions were found with prefix '$version_check'."
        log_context; return 1
    fi

    log_message -1 "Latest version found, returning value: $latest_version."
    printf '%s\n' "$latest_version"
    log_context; return 0
}

software_install() {
    # Install an apt package, optionally selecting a version and holding it
    log_context "start"
    local program="$1"
    local program_name="$2"
    local installed_pkgs="$3" # optional
    local freeze="${4:-false}" # optional
    local version="$5" # optional
    local method="apt"
    local aver

    var_populated_check_single "version" "$version" "val_only"
    if task_rc_check; then
        aver=$(software_get_latest_ver "$program" "$program_name" "$version")
    fi
    software_installed_check "$program" "$program_name" "$installed_pkgs" "$aver"
    case "$(software_rc_check)" in
        21)
            log_message 2 "Manual review of version '$aver' on program '$program_name' required."
            log_context; return 0
            ;;
        22)
            log_context; return 0
            ;;
        1)
            log_context; return 1
            ;;
    esac
    installed_pkgs=""

    var_populated_check_single "aver" "$aver" "val_only"
    if task_rc_check; then
        log_message 1 "Installing software: '$program_name', version '${aver}'..."
        task_run_cmd 1 false sudo apt install "${program}=${aver}" -y
    else
        log_message 1 "Installing software: '$program_name'..."
        task_run_cmd 1 false sudo apt install "${program}" -y
        
    fi

    # Verify install
    software_installed_check "$program" "$program_name" "$installed_pkgs" "$aver"
    case "$(software_rc_check)" in
        20)
            log_message 3 "Failed to install software '$program_name' through ${method}."
            log_context; return 1
            ;;
        21)
            log_message 2 "Installed '$program_name' but the version does not match the expected value: '$aver'."
            ;;
        1)
            log_context; return 1
            ;;
    esac

    log_message 1 "Software '$program_name' is now installed through ${method}."
    software_freeze_toggle "$program" "$program_name" "$freeze" "$installed_pkgs"
    if ! software_rc_check >/dev/null; then
        log_message 3 "Failed to toggle the version freeze to '$freeze' for software '$program_name'."
        log_context; return 2
    fi

    log_context; return 0
}

software_install_modules() {
    # Install a list of related apt packages or modules
    log_context "start"
    local program="$1"
    local program_name="$2"
    local installed_pkgs="$3"
    shift 3
    local modules=("$@")
    local method="apt"
    local total_cnt=0
    local fl_cnt=0
    local rc module
    log_message 1 "Installing modules for '$program_name'..."

    software_installed_check "$program" "$program_name" "$installed_pkgs"
    rc=$(software_rc_check)
    if var_number_value_check_single "rc" "$rc" "equal" "1" "20"; then
        log_message 2 "Software '$program_name' is not installed."
        log_context; return 1
    fi

    var_populated_array_check "modules" "${modules[@]}"
    if ! task_rc_check; then
        log_message 2 "No modules were provided to install."
        log_context; return 1
    fi

    for module in "${modules[@]}"; do
        log_message -1 "Installing module: $module"
        ((total_cnt++))
        task_run_cmd 1 false sudo apt install "$module" -y
        rc=$?
        if [[ "$rc" -ne 0 ]]; then
            log_message 3 "Module '$module' failed to install."
            ((fl_cnt++))
        fi
    done

    if var_number_value_check_single "fl_cnt" "$fl_cnt" "greater" "0"; then
        if var_number_value_check_single "fl_cnt" "$fl_cnt" "lesser" "$total_cnt"; then
            log_message 2 "Some ($fl_cnt) modules failed to install for '$program_name'."
            log_context; return 2
        else
            log_message 3 "All ($fl_cnt) modules failed to install for '$program_name'."
            log_context; return 1
        fi
    else
        log_message 1 "Modules ($total_cnt) successfully installed for '$program_name'."
    fi
    log_context; return 0
}

software_auto_cleanup() {
    # Remove unused apt packages through autoremove
    log_context "start"
    log_message 1 "Checking for eligable redundant software to auto-remove through apt..."

    task_run_cmd 1 false sudo apt autoremove -y
    if ! task_rc_check; then
        log_message 2 "There was an issue automatically removing redundant software through apt."
        log_context; return 1
    fi

    log_context; return 0
}

software_remove() {
    # Purge an apt package and optionally remove related files and directories
    log_context "start"
    local program="$1"
    local program_name="${2:-${program}}"
    local installed_pkgs="$3" # optional
    local rel_dirs="$4" # optional
    local rel_files="$5" # optional
    local use_sudo="${6:-true}" # optional
    local alt_purge_name="${7:-${program}}"
    local delimiter="¬"
    local method="apt"
    local fl_cnt=0
    local ttl_cnt=0
    local rel_fail="false"
    local rc records record
    log_message 0 "Reviewing software '$program_name' purge request..."

    software_freeze_toggle "$program" "$program_name" "false" "$installed_pkgs"
    case "$(software_rc_check)" in
        20)
            log_message 0 "Software '$program_name' is not installed."
            log_context; return 2
            ;;
        1)
            log_context; return 1
            ;;
    esac

    log_message 1 "Removing software '$program_name'..."
    log_message -1 "Removing software with program name '${alt_purge_name}'."
    task_run_cmd 1 false sudo apt purge "${alt_purge_name}" -y
    if ! task_rc_check; then
        log_message 3 "Failed to remove software '$program_name'."
        log_context; return 1
    fi

    var_populated_check_single "rel_dirs" "$rel_dirs" "val_only"
    if task_rc_check; then
        IFS="$delimiter" read -ra records <<< "$rel_dirs"
        for record in "${records[@]}"; do
            ((ttl_cnt++))
            dir_delete "$record" "$use_sudo"
            if ! task_rc_check; then
                ((fl_cnt++))
                continue
            fi
        done
        if var_number_value_check_single "fl_cnt" "$fl_cnt" "greater" "0"; then
            if var_number_value_check_single "fl_cnt" "$fl_cnt" "equal_greater" "$ttl_cnt"; then
                log_message 2 "All related directories ($ttl_cnt) failed to be removed."
            else
                log_message 2 "Some related directories ($fl_cnt/$ttl_cnt) failed to be removed."
            fi
            rel_fail="true"
        else
            log_message 1 "All related directories ($ttl_cnt) were removed successfully."
        fi
        records=()
        ttl_cnt=0
        fl_cnt=0
    fi

    var_populated_check_single "rel_files" "$rel_files" "val_only"
    if task_rc_check; then
        IFS="$delimiter" read -ra records <<< "$rel_files"
        for record in "${records[@]}"; do
            ((ttl_cnt++))
            file_remove "$record" "$use_sudo"
            if ! task_rc_check; then
                ((fl_cnt++))
                continue
            fi
        done
        if var_number_value_check_single "fl_cnt" "$fl_cnt" "greater" "0"; then
            if var_number_value_check_single "fl_cnt" "$fl_cnt" "equal_greater" "$ttl_cnt"; then
                log_message 2 "All related files ($ttl_cnt) failed to be removed."
            else
                log_message 2 "Some related files ($fl_cnt/$ttl_cnt) failed to be removed."
            fi
            rel_fail="true"
        else
            log_message 1 "All related files ($ttl_cnt) were removed successfully."
        fi
    fi

    software_auto_cleanup
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message 1 "Successfully removed software '$program_name'."
    log_context; return 0
}

software_refresh_repo() {
    # Refresh the apt package repository list
    log_context "start"
    log_message 1 "Updating operating system repository list..."
    task_run_cmd 1 false sudo apt update -y # Refreshes list
    if ! task_rc_check; then
        log_message 3 "Something went wrong when updating the repository list."
        log_context; return 1
    fi

    log_message 1 "Operating system repository list updated successfully."
    log_context; return 0
}
