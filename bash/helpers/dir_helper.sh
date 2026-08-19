#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic directory helper

dir_validate_dir() {
    # Validate a directory path, or return its existing parent directory
    log_context "start"
    local path="$1"
    local use_sudo="${2:-false}"
    local parent_dir
    log_message 0 "Validating path '$path' is a directory..."

    # Check mandatory variables
    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    if [[ -d "$path" ]]; then
        log_message -1 "Path '$path' is a directory."
        printf '%s\n' "$path"
        log_context; return 0
    fi

    log_message 2 "Path '$path' is not a directory, returning directory relative to the path."
    parent_dir="$(task_run_cmd -1 true dirname "$path")"
    pi_check_target_exists "$parent_dir" "$use_sudo"
    if ! task_rc_check; then
        log_message 3 "Parent directory '$parent_dir' is not a valid directory."
        log_context; return 1
    fi

    printf '%s\n' "$parent_dir"
    log_context; return 2

}

dir_create() {
    # Create a directory if it does not already exist
    log_context "start"
    local dir="$1"
    local use_sudo="${2:-false}"
    local cmd=("mkdir")
    log_message 1 "Creating directory '$dir'..."

    # Check mandatory variables
    dir_validate_dir "$dir" "$use_sudo"
    if task_rc_check; then
        log_message 1 "Directory '$dir' already exists."
        log_context; return 2
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Creating directory using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac


    # Create the directory
    task_run_cmd 0 false "${cmd[@]}" -p "$dir"
    if ! task_rc_check; then
        log_message 3 "Failed to create directory '$dir'."
        log_context; return 1
    fi

    dir_validate_dir "$dir" "$use_sudo"
    if ! task_rc_check; then
        log_message 3 "Failed to validate directory '$dir' exists after creating."
        log_context; return 1
    fi

    log_message 1 "Successfully created directory '$dir'."
    log_context; return 0
}

dir_copy() {
    # Copy a directory and all of its contents
    log_context "start"
    local dir="$1"
    local target_dir="$2"
    local use_sudo="${3:-false}"
    local cmd=("cp")
    log_message 1 "Copying entire directory '$dir'..."

    # Check mandatory variables
    dir_validate_dir "$dir" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Copying directory recursively using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    # Copy directory and contents
    task_run_cmd 0 false "${cmd[@]}" -r --no-preserve=all "${dir}" "${target_dir}"
    if ! task_rc_check; then
        log_message 3 "Something went wrong copying the directory recursively."
        log_context; return 1
    fi

    dir_validate_dir "$target_dir" "$use_sudo"
    if ! task_rc_check; then
        log_message 3 "Failed to validate the directory '$dir' was copied to '$target_dir' after running the command."
        log_context; return 1
    fi

    log_message 1 "Successfully copied directory '$dir' and contents."
    log_context; return 0
}

dir_delete() {
    # Delete a directory and its contents recursively
    log_context "start"
    local dir="$1"
    local use_sudo="${2:-false}"
    local cmd=("rm")
    log_message 1 "Deleting directory '$dir' recursively..."

    # Check mandatory variables
    dir_validate_dir "$dir" "$use_sudo"
    if (( $? == 1 )); then
        log_message 1 "Directory '$dir' does not exist."
        log_context; return 2
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Deleting directory recursively using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            pi_check_current_user_access "${dir}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    # Delete the directory, recursively
    task_run_cmd 0 false "${cmd[@]}" -rf "$dir"
    if ! task_rc_check; then
        log_message 3 "Failed to delete directory '$dir' recursively."
        log_context; return 1
    fi

    pi_check_target_exists "$dir" "$use_sudo"
    if task_rc_check; then
        log_message 3 "Failed to validate directory '$dir' was deleted."
        log_context; return 1
    fi

    log_message 1 "Successfully deleted directory '$dir' recursively."
    log_context; return 0
}

dir_sync() {
    # Synchronize contents from one directory to another using rsync
    log_context "start"
    local src_dir="$1"
    local dest_dir="$2"
    local use_sudo="${3:-false}"
    local del_src="${4:-true}"
    local sub_dirs="$5" # Optional, additional sub directories
    local sub_dir_handle="$6" # include, exclude
    local rsync_opts="-rltimDOhvv"
    local cmd=("rsync")
    local dirs dir
    log_message 1 "Syncronizing directory '$src_dir' to '$dest_dir'..."

    dir_validate_dir "${src_dir}" "${use_sudo}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$del_src" in
        true)
            log_message -1 "Delete source flag is being added..."
            rsync_opts="${rsync_opts} --delete"
            ;;
    esac

    var_populated_check_multiple "sub_dirs¦$sub_dirs" "sub_dir_handle¦$sub_dir_handle"
    if task_rc_check; then
        IFS=',' read -ra dirs <<< "$sub_dirs"
        for dir in "${dirs[@]}"; do
            dir="${dir%/}"
            log_message -1 "Adding sub directory '$dir'..."
            rsync_opts="${rsync_opts} --${sub_dir_handle}=${dir}"
        done
        if var_value_match_check "sub_dir_handle" "$sub_dir_handle" "exact" "include"; then
            log_message -1 "Exclude source flag is being added..."
            rsync_opts="${rsync_opts} --exclude=*"
        fi
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Synchronizing directory using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" $rsync_opts "$src_dir"/ "$dest_dir"/
    if ! task_rc_check; then
        log_message 3 "Failed to synchronize directory '$src_dir' to '$dest_dir'."
        log_context; return 1
    fi

    log_message 1 "Syncronized to directory '$dest_dir' successfully."
    log_context; return 0
}
