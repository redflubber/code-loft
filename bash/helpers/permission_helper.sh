#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic permission helper

pi_check_target_exists() {
    # Check whether a target path exists and can be inspected
    log_context "start"
    local target_path="$1"
    local use_sudo="${2:-false}"
    local exclude_inval="${3:-false}"
    log_message 1 "Checking target path '$target_path' exists..."

    # Mandatory pre-checks
    case "$exclude_inval" in
        true)
            var_populated_check_single "target_path" "$target_path" "val_only" "name_valid" "val_inval"
            if ! task_rc_check; then
                log_message 2 "Mandatory target path value is invalid."
                log_context; return 1
            fi
            ;;
        *)
            var_populated_check_single "target_path" "$target_path" "val_only"
            if ! task_rc_check; then
                log_message 2 "Mandatory target path value is invalid."
                log_context; return 1
            fi
            ;;
    esac

    case "$use_sudo" in
        true)
            log_message -1 "Checking target path using sudo."
            if ! sudo test -e  "$target_path"; then
                log_message 0 "Target path '$target_path' does not exist."
                log_context; return 1
            fi
            ;;
        *)
            if [[ ! -e "$target_path" ]]; then
                log_message 0 "Target path '$target_path' does not exist."
                log_context; return 1
            fi
            ;;
    esac

    log_message 1 "Target path '$target_path' has been verified as existing."
    log_context; return 0
}

pi_get_target_owner() {
    # Return the owner of a target path
    log_context "start"
    local path="$1"
    local use_sudo="${2:-false}"
    local cmd=("stat")
    local owner norm_owner
    log_message 0 "Getting owner of '$path'..."

    # Mandatory pre-checks
    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Getting owner using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    owner="$(task_run_cmd -1 true "${cmd[@]}" -c '%U' "$path")"
    if ! task_rc_check; then
        log_message 3 "Failed to get the owner of '$path'."
        log_context; return 1
    fi

    norm_owner=$(var_normalize_value "owner" "$owner")
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message -1 "Returning owner '$norm_owner' of '$path'."
    printf '%s\n' "$norm_owner"
    log_context; return 0
}

pi_update_target_acl_perms() {
    # Add or update ACL permissions for a user or group on a target
    log_context "start"
    local path="$1"
    local principal="$2" # name of wheel group / user
    local perms="$3" # rwx, rw, rx, r, xw, w, x
    local type="${4:-group}" # group, user
    local default="${5:-false}" # Optional for directories
    local use_sudo="${6:-false}"
    local cmd=("setfacl")
    local file_fail_cnt=0
    local file_ttl_cnt=0
    local acl_spec setfacl_opts dir file
    log_message 1 "Updating permissions on '$path' for '$type' '$principal'..."

    # Mandatory pre-checks
    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi
    var_populated_check_single "principal" "$principal" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory principal value is invalid."
        log_context; return 1
    fi
    var_value_match_check "type" "$type" "exact" "group" "user"
    if ! task_rc_check; then
        log_message 2 "Invalid ACL Type '$type'."
        log_context; return 1
    fi

    # Validate permission string is valid
    if [[ ! "$perms" =~ ^[rwx]{1,3}$ ]]; then
        log_message 3 "Invalid permission string '$perms' was provided."
        log_context; return 1
    fi

    acl_spec="$type:$principal:$perms"
    setfacl_opts="-m"

    case "$use_sudo" in
        true)
            log_message -1 "Updating ACL permissions using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    log_message 0 "Permissions being set to '$perms'."
    task_run_cmd -1 false "${cmd[@]}" $setfacl_opts "$acl_spec" "$path"
    if ! task_rc_check; then
        log_message 3 "Failed to update permissions on '$path' for '$type' '$principal'."
        log_context; return 1
    fi

    case "$default" in
        true)
            log_message -1 "Default flag has been set to '$default'."
            setfacl_opts="-d -m"
            dir=$(dir_validate_dir "$path" "$use_sudo")
            if ! task_rc_check; then
                log_context; return 1
            fi
            log_message 1 "Updating default permissions on '$dir' for '$type' '$principal'..."
            task_run_cmd -1 false "${cmd[@]}" $setfacl_opts "$acl_spec" "$dir"
            if ! task_rc_check; then
                log_message 3 "Failed to update default permissions on '$dir' for '$type' '$principal'."
                log_context; return 1
            fi

            log_message 1 "Default permissions updated on '$dir' for '$type' '$principal'."
            log_message 0 "Checking for existing files in '$dir'..."
            while IFS= read -r file; do
                ((file_ttl_cnt++))
                setfacl_opts="-m"
                log_message 1 "Updating permissions on file '$file' to match default permissions."
                task_run_cmd -1 false "${cmd[@]}" $setfacl_opts "$acl_spec" "$file"
                if ! task_rc_check; then
                    ((file_fail_cnt++))
                    log_message 2 "Failed to update permissions on file '$file' in directory '$dir' for '$type' '$principal'."
                fi
            done < <(find "$path" -maxdepth 1 -type f)
            if var_number_value_check_single "file_fail_cnt" "$file_fail_cnt" "greater" "0"; then
                if var_number_value_check_single "file_fail_cnt" "$file_fail_cnt" "equal_greater" "$file_ttl_cnt"; then
                    log_message 3 "All existing files ($file_fail_cnt) in '$dir' failed to be updated for '$type' '$principal'."
                    log_context; return 1
                else
                    log_message 2 "Some existing files ($file_fail_cnt/$file_ttl_cnt) in '$dir' failed to be updated for '$type' '$principal'."
                    log_context; return 2
                fi
            elif var_number_value_check_single "file_ttl_cnt" "$file_ttl_cnt" "greater" "0"; then
                log_message 1 "Existing files ($file_ttl_cnt) in '$dir' have been updated for '$type' '$principal'."
            fi
            ;;
    esac

    log_message 1 "Permissions updated on '$path' for '$type' '$principal'."
    log_context; return 0
}

pi_remove_target_acl_perms() {
    # Remove ACL permissions for a user or group from a target
    log_context "start"
    local path="$1"
    local principal="$2" # name of wheel group / user
    local type="${3:-group}" # group, user
    local use_sudo="${4:-false}"
    local cmd=("setfacl")
    log_message 1 "Removing permissions for '$type' '$principal' on '$path'..."

    # Mandatory pre-checks
    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi
    var_populated_check_single "principal" "$principal" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory principal value is invalid."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Removing ACL permissions using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    task_run_cmd -1 false "${cmd[@]}" -x "$type:$principal" "$path"
    if ! task_rc_check; then
        log_message 3 "Failed to remove permissions for '$type' '$principal' on '$path'."
        log_context; return 1
    fi

    log_message 1 "Permissions removed on '$path' for '$type' '$principal'."
    log_context; return 0
}

pi_clear_target_acl_perms() {
    # Clear access and default ACL entries from a target
    log_context "start"
    local path="$1"
    local use_sudo="${2:-false}"
    local recursive="${3:-false}"
    local cmd=(setfacl)
    log_message 1 "Clearing existing permissions from '$path'..."

    # Mandatory pre-checks
    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Clearing existing permissions using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac
    case "$recursive" in
        true)
            log_message -1 "Recursive flag is being enabled."
            cmd+=(-R)
            ;;
    esac
    task_run_cmd -1 false "${cmd[@]}" -b "$path"
    if ! task_rc_check; then
        log_message 3 "Failed to clear all permissions from '$path'."
        log_context; return 1
    fi
    task_run_cmd -1 false "${cmd[@]}" -k "$path"
    if ! task_rc_check; then
        log_message 3 "Failed to clear all default permissions from '$path'."
        log_context; return 1
    fi

    log_message 1 "Permissions on '$path' have been cleared."
    log_context; return 0
}

pi_set_target_owner() {
    # Set the owner and group of a target path to the supplied owner
    log_context "start"
    local path="$1"
    local owner="$2"
    local use_sudo="${3:-false}"
    local cmd=("chown")
    local cur_owner
    log_message 1 "Reviewing current owner of path '$path'..."

    cur_owner=$(pi_get_target_owner "$path" "$use_sudo")
    if ! task_rc_check; then
        log_context; return 1
    fi
    if var_value_match_check "owner" "$owner" "exact" "$cur_owner"; then
        log_message 1 "Current owner '$cur_owner' already matches the desired owner."
        log_context; return 0
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Setting owner using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    log_message 1 "Setting owner to '$owner'..."
    task_run_cmd -1 false "${cmd[@]}" $owner:$owner "$path"
    if ! task_rc_check; then
        log_message 3 "Failed to update owner to '$owner'."
        log_context; return 1
    fi

    cur_owner=""
    cur_owner=$(pi_get_target_owner "$path" "$use_sudo")
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message -1 "Owner after update: '$cur_owner', Owner desired: '$owner'."
    if ! var_value_match_check "owner" "$owner" "exact" "$cur_owner"; then
        log_message 3 "Current owner '$cur_owner' does not match desired owner even after update."
        log_context; return 1
    fi

    log_message 1 "Owner was set to '$owner' successfully."
    log_context; return 0
}

pi_bits_to_rwx() {
    # Convert a numeric permission bit value to rwx notation
    case "$1" in
        0) printf '%s\n' "" ;;
        1) printf '%s\n' "x" ;;
        2) printf '%s\n' "w" ;;
        3) printf '%s\n' "wx" ;;
        4) printf '%s\n' "r" ;;
        5) printf '%s\n' "rx" ;;
        6) printf '%s\n' "rw" ;;
        7) printf '%s\n' "rwx" ;;
    esac
}

pi_resolve_effective_perms() {
    # Resolve the effective rwx permissions a user has on a target
    log_context "start"
    local path="$1"
    local entity="$2"
    local min_check="${3:-false}"
    local use_sudo="${4:-false}"
    local cmd_acl=("getfacl")
    local cmd_mode=("stat")
    local uid groups acl mode perms group_name group_union has_read has_write has_exec g owner_bits group_bits other_bits file_uid file_gid
    log_message 0 "Checking entity '$entity' permissions..."

    var_populated_check_single "entity" "$entity" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory entity value is invalid."
        log_context; return 1
    fi

    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Getting ACL and Mode using sudo."
            cmd_acl=(sudo "${cmd_acl[@]}")
            cmd_mode=(sudo "${cmd_mode[@]}")
            ;;
    esac

    uid=$(task_run_cmd -1 true id -u "$entity")
    if ! task_rc_check; then
        log_message 0 "Failed to get UID for entity '$entity', continuing..."
    fi
    groups=$(task_run_cmd -1 true id -G "$entity")
    if ! task_rc_check; then
        log_message 0 "Failed to get GID for entity '$entity', continuing..."
    fi

    acl="$(task_run_cmd -1 true "${cmd_acl[@]}" -cp "$path")"
    if ! task_rc_check; then
        log_message 3 "Failed to retrieve ACL for '$path'."
        log_context; return 1
    fi
    mode="$(task_run_cmd -1 true "${cmd_mode[@]}" -c "%a" "$path")"
    if ! task_rc_check; then
        log_message 3 "Failed to retrieve Mode bits for '$path'."
        log_context; return 1
    fi

    log_message 0 "Getting group permissions..."
    for g in $groups; do
        group_name="$(task_run_cmd -1 true "getent group \"$g\" | cut -d: -f1")"
        if ! task_rc_check || [[ -z "$group_name" ]]; then
            continue
        fi
        perms="$(task_run_cmd -1 true "grep -E \"^group:$group_name:\" <<< \"$acl\" | awk -F: '{print \$3}'")"
        [[ -z "$perms" ]] && continue

        log_message 0 "Found group '$group_name' permissions to return: '$perms'"

        [[ "$perms" == *r* ]] && [[ "$group_union" != *r* ]] && group_union="${group_union}r"
        [[ "$perms" == *w* ]] && [[ "$group_union" != *w* ]] && group_union="${group_union}rw"
        if [[ "$perms" == *x* ]]; then
            case "$min_check" in
                true)
                    log_message 0 "Minimum permission x was found, returning."
                    printf '%s\n' "$perms"
                    log_context; return 0
                    ;;
            esac
            [[ "$group_union" != *x* ]] && group_union="${group_union}x"
        fi

        if [[ "$group_union" == *r* && "$group_union" == *w* && "$group_union" == *x* ]]; then
            log_message 0 "All possible permissions were found, returning."
            printf '%s\n' "$group_union"
            log_context; return 0
        fi
    done


    if [[ -n "$group_union" ]]; then
        log_message 0 "Returning merged group ACL permissions: '$group_union'."
        printf '%s\n' "$group_union"
        log_context; return 0
    fi

    owner_bits="${mode:0:1}"
    group_bits="${mode:1:1}"
    other_bits="${mode:2:1}"

    file_uid="$(task_run_cmd -1 true stat -c "%u" "$path")"
    if ! task_rc_check; then
        log_message 0 "Failed to get file UID for entity '$entity', continuing..."
    fi
    file_gid="$(task_run_cmd -1 true stat -c "%g" "$path")"
    if ! task_rc_check; then
        log_message 0 "Failed to get file GID for entity '$entity', continuing..."
    fi

    if [[ "$uid" -eq "$file_uid" ]]; then
        log_message 0 "Returning owner bits: $(pi_bits_to_rwx "$owner_bits")"
        printf '%s\n' "$(pi_bits_to_rwx "$owner_bits")"
    elif printf '%s\n' $groups | grep -qx "$file_gid"; then
        log_message 0 "Returning group bits: $(pi_bits_to_rwx "$group_bits")"
        printf '%s\n' "$(pi_bits_to_rwx "$group_bits")"
    else
        log_message 0 "Returning other bits: $(pi_bits_to_rwx "$other_bits")"
        printf '%s\n' "$(pi_bits_to_rwx "$other_bits")"
    fi

    log_context; return 0
}

pi_user_has_perm() {
    # Check whether a user has the requested effective permissions on a target
    log_context "start"
    local path="$1"
    local user="$2"
    local perm="$3"
    local minimum_check="${4:-false}"
    local use_sudo="${5:-false}"
    local pi_miss=""
    local eff pi

    var_populated_check_single "user" "$user" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory user value is invalid."
        log_context; return 1
    fi

    if [[ ! "$perm" =~ ^[rwx]{0,3}$ ]]; then
        log_message 2 "Invalid permissions were provided: $perm"
        log_context; return 1
    fi

    eff=$(pi_resolve_effective_perms "$path" "$user" "$minimum_check" "$use_sudo")
    if ! task_rc_check; then
        log_message 3 "Failed to resolve effective permissions for '$user' on '$path'."
        log_context; return 1
    fi

    for pi in $(printf '%s' "$perm" | grep -o .); do
        [[ "$eff" != *"$pi"* ]] && pi_miss="${pi_miss}${pi}"
    done

    if [[ -z "$pi_miss" ]]; then
        log_message -1 "User has '$perm' permissions."
        log_context; return 0
    fi

    log_message 2 "User lacks '$pi_miss' permissions, '$perm' was expected."
    log_context; return 1
}

pi_wg_has_perm() {
    # Check whether a group ACL contains the requested permissions on a target
    log_context "start"
    local path="$1"
    local wg="$2"
    local perm="$3"
    local use_sudo="${4:-false}"
    local cmd=("getfacl")
    local acl found_perms
    log_message 0 "Checking if group '$wg' has '$perm' permissions on path '$path'."

    var_populated_check_multiple "path¦$path" "wg¦$wg" "perm¦$perm"
    if ! task_rc_check; then
        log_message 3 "One or more mandatory variables are invalid."
        log_context; return 1
    fi

    if [[ ! "$perm" =~ ^[rwx]{1,3}$ ]]; then
        log_message 2 "Invalid permission string '$perm'."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Using sudo to get acl group permissions."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    acl="$(task_run_cmd -1 true "${cmd[@]} -p \"$path\" | grep \"^group:$wg:\" || true")"
    if ! task_rc_check; then
        log_message 3 "Failed to fetch permissions on path '$path'."
        log_context; return 1
    fi

    var_populated_check_single "acl" "$acl" "val_only"
    if ! task_rc_check; then
        log_message 2 "No permissions were found for group '$wg' on path '$path'."
        log_context; return 1
    fi
    found_perms="${acl##*:}"

    if ! [[ "$found_perms" == *"$perm"* ]]; then
        log_message 2 "The permissions '$perm' could not be found for group '$wg' on path '$path'."
        log_context; return 1
    fi

    log_message 0 "Successfully validated group '$perm' has the permissions."
    log_context; return 0
}

pi_check_tree_search_perms() {
    # Check that a user has search permission through each path component
    log_context "start"
    local target="$1"
    local user="$2"
    local use_sudo="${3:-false}"
    local path part parts
    log_message 0 "Checking user '$user' has minimum access in tree..."

    var_populated_check_single "target" "$target" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory target value is invalid."
        log_context; return 1
    fi

    IFS='/' read -ra parts <<< "$target"

    for part in "${parts[@]}"; do
        [[ -z "$part" ]] && continue
        path="$path/$part"

        pi_user_has_perm "$path" "$user" "x" "true" "$use_sudo"
        if ! task_rc_check; then
            log_context; return 1
        fi
    done

    log_message -1 "User '$user' has search permissions on all required paths."
    log_context; return 0
}

pi_get_current_user() {
    # Return the name of the current user
    log_context "start"
    local cur_usr
    log_message 0 "Getting current user..."

    cur_usr="$(task_run_cmd -1 true id -un)"
    if ! task_rc_check; then
        log_message 3 "Failed to get current user."
        log_context; return 1
    fi
    var_populated_check_single "cur_usr" "$cur_usr" "val_only"
    if ! task_rc_check; then
        log_message 3 "Failed to capture current user value."
        log_context; return 1
    fi

    log_message -1 "Returning user '$cur_usr'."
    printf '%s\n' "$cur_usr"
    log_context; return 0
}

pi_check_user_access() {
    # Check that a user can traverse to and perform a requested action on a target
    log_context "start"
    local target="$1"
    local user="$2"
    local req_perm="$3"
    local use_sudo="${4:-false}"
    log_message 0 "Checking user '$user' has the required access to '$target'..."

    pi_check_tree_search_perms "$target" "$user" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    local p=""
    case "$req_perm" in
        read) p="r" ;;
        write) p="w" ;;
        execute) p="x" ;;
        *) log_message 3 "Invalid permission '$req_perm'."; log_context; return 1 ;;
    esac

    pi_user_has_perm "$target" "$user" "$p" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message -1 "Permission '$req_perm' on '$target' for user '$user' validated."
    log_context; return 0
}

pi_check_current_user_access() {
    # Check access to a target for the current user
    log_context "start"
    local target="$1"
    local req_perm="$2" # read, write, execute
    local use_sudo="${3:-false}"
    local cur_user

    cur_user=$(pi_get_current_user)
    if ! task_rc_check; then
        log_context; return 1
    fi

    pi_check_user_access "$target" "$cur_user" "$req_perm" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_context; return 0
}
