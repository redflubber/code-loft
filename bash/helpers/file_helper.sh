#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic file helper
: "${FILEH_BACKUP_DIR:=}"
readonly FILEH_BACKUP_DIR

file_check_normal() {
    # Check that a path exists and is a regular file
    log_context "start"
    local file="$1"
    local use_sudo="${2:-false}"
    local skip_val="${3:-false}"

    pi_check_target_exists "$file" "$use_sudo" "$skip_val"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message 0 "Checking file '$file' is a normal type..."
    if [[ ! -f "$file" ]]; then
        log_message 2 "File '$file' is not a recognised regular file."
        log_context; return 1
    fi

    log_message -1 "File '$file' was confirmed as normal file."
    log_context; return 0
}

file_get_all_fuzzy_search() {
    # Return all files in a directory matching a partial filename
    log_context "start"
    local target_dir="$1"
    local value="$2"
    local use_sudo="${3:-false}"
    local cmd=("find")
    local matches=()
    local file tmp
    log_message 1 "Searching for a file containing value '$value' in the name..."

    if [[ ! -e "$target_dir" ]]; then
        log_message 2 "Target directory '$target_dir' does not exist."
        log_context; return 1
    fi
    var_populated_check_single "value" "$value" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory value is invalid."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Removing file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    while IFS= read -r -d '' file; do
        mapfile -t tmp < <(array_modify_items "matches" "$file" "add" "true")
        if ! task_rc_check; then
            continue;
        fi
        matches=("${tmp[@]}")
    done < <("${cmd[@]}" "$target_dir" -type f -name "*$value*" -print0)

    var_populated_array_check "matches" "${matches[@]}"
    if ! task_rc_check; then
        log_message 2 "No files containing '$value' were found."
        log_context; return 2
    fi

    log_message -1 "File results found: '${matches[@]}'"
    printf '%s\n' "${matches[@]}"
    log_context; return 0
}

file_get_single_fuzzy_search() {
    # Return a single file in a directory matching a filename suffix
    log_context "start"
    local dir="$1"
    local value="$2"
    local use_sudo="${3:-false}"
    local matches=()
    local cmd=("find")
    local file tmp result
    log_message 1 "Fuzzy searching for a file like '$value'..."

    dir=$(dir_validate_dir "$dir" "$use_sudo")
    if ! task_rc_check; then
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Fuzzy searching using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    value="*${value}*"
    while IFS= read -r -d '' file; do
        log_message -1 "File '$file' was found."
        mapfile -t tmp < <(array_modify_items "matches" "$file" "add" "true" "${matches[@]}")
        if ! task_rc_check ${PIPESTATUS[0]}; then
            log_message 0 "File '$file' was not added to the array."
            continue
        fi
        matches=("${tmp[@]}")
    done < <("${cmd[@]}" "$dir" -type f -name "$value" -print0)

    var_populated_array_check "matches" "${matches[@]}"
    if task_rc_check; then
        array_number_value_check "matches" "equal" "1" "${matches[@]}"
        if ! task_rc_check; then
            log_message 2 "Multiple files like '$value' found."
            log_context; return 1
        fi
    else
        log_message 2 "No file like '$value' was found."
        log_context; return 1
    fi

    result="${matches[@]}"
    log_message -1 "Individual file '${result[@]}' found."
    printf '%s\n' "$result"
    log_context; return 0
}

file_get_contents() {
    # Read and return the contents of a file
    log_context "start"
    local file="$1"
    local use_sudo="${2:-false}"
    local reg="${3:-true}"
    local contents
    log_message 1 "Getting file '$file' contents..."

    case "$reg" in
        true)
            file_check_normal "$file" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
        *)
            var_populated_check_single "file" "$file" "val_only"
            if ! task_rc_check; then
                log_message 2 "File '$file' is an invalid value."
                log_context; return 1
            fi
            ;;
    esac

    case "$use_sudo" in
        true)
            log_message -1 "Assigning file contents to the variable using sudo."
            contents=$(sudo cat "$file")
            ;;
        *)
            pi_check_current_user_access "$file" "read"
            if ! task_rc_check; then
                log_context; return 1
            fi
            contents=$(<"$file")
            ;;
    esac
    if ! task_rc_check; then
        log_message 3 "Failed to get content from file '$file'."
        log_context; return 1
    fi

    var_populated_check_single "contents" "$contents" "val_only"
    if ! task_rc_check; then
        log_message 1 "File '$file' has no content."
        log_context; return 2
    fi

    log_message -1 "Contents retrieved successfully: ${contents}"
    printf '%s\n' "$contents"
    log_context; return 0
}

file_update_general_config() {
    # Add or update a key and value within a general config file
    log_context "start"
    local path="$1"
    local file="$2"
    local key="$3"
    local source_content="$4"
    local value_eq="${5:-=}"
    local only_add="${6:-false}" # true, false
    local use_sudo="${7:-false}"
    local take_backup="${8:-false}"
    local file_content="$9" # Optional
    local new_line="false"
    local cmd_sed=("sed")
    local cmd_tee=("tee")
    local file_line_content
    log_message 1 "Updating config file '$file'..."

    if [[ -z "$file_content" ]]; then
        file_content=$(file_get_contents "${path}/${file}" "$use_sudo")
        if ! task_rc_check; then
            log_context; return 1
        fi
    fi
    var_populated_check_single "file_content" "$file_content" "val_only"
    if ! task_rc_check; then
        log_message 0 "Config file '$file' is empty"
        new_line="true"
    else
        case "$take_backup" in
            true)
                file_manage_backup "take" "${global_jnl_dir}" "${global_jnl_file}" "$use_sudo"
                if ! task_rc_check; then
                    log_context; return 1
                fi
                ;;
        esac
        file_line_content=$(var_value_grep_get "file_content" "$file_content" "contains" "value" "${key}${value_eq}")
        if ! task_rc_check; then
            log_message 0 "Key '$key' not found in config file '$file'."
            new_line="true"
        fi
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Updating file contents using sudo."
            cmd_sed=(sudo "${cmd_sed[@]}")
            cmd_tee=(sudo "${cmd_tee[@]}")
            ;;
    esac

    case "$new_line" in
        true)
            log_message 1 "Adding key '$key' to the config file..."
            log_message -1 "Adding key '$key' to config file '$file' with value: '$source_content'"

            task_run_cmd -1 false echo "${key}${value_eq}\"$source_content\"" "|" "${cmd_tee[@]}" -a "${path}/${file}"
            if ! task_rc_check; then
                log_message 3 "Failed to update config file with a new line."
                log_context; return 1
            fi
            ;;
        *)
            if var_value_match_check "only_add" "$only_add" "exact" "true"; then
                log_message 1 "Key '$key' already exists in config."
                log_context; return 0
            fi
            log_message 1 "Key '$key' found in config, updating value..."
            log_message -1 "Key '$key' in file '$file', updating from old value: ${file_line_content}"
            log_message -1 "Key '$key' new value: ${source_content}"

            task_run_cmd -1 false "${cmd_sed[@]}" -i "s|^${key}${value_eq}\".*\"|${key}${value_eq}\"${source_content}\"|" "${path}/${file}"
            if ! task_rc_check; then
                log_message 3 "Failed to update key '$key' in the config file."
                log_context; return 1
            fi
            ;;
    esac

    log_context; return 0
}

lcl_file_update_project_config_locked() {
    # Internal locked worker for updating a quoted key and value in a config file
    log_context "start"
    local path="$1"
    local file="$2"
    local key="$3"
    local source_content="$4"
    local only_add="${5:-false}" # true, false
    local use_sudo="${6:-false}"
    local file_content="$7" # Optional
    local new_line="false"
    local cmd_sed=("sed")
    local cmd_tee=("tee")
    local file_line_content
    log_message 1 "Updating config file '$file'..."

    if [[ -z "$file_content" ]]; then
        file_content=$(file_get_contents "${path}/${file}" "$use_sudo")
        if ! task_rc_check; then
            log_context; return 1
        fi
    fi
    var_populated_check_single "file_content" "$file_content" "val_only"
    if ! task_rc_check; then
        log_message 0 "Config file '$file' is empty"
        new_line="true"
    else
        file_line_content=$(var_value_grep_get "file_content" "$file_content" "contains" "value" "${key}${value_eq}")
        if ! task_rc_check; then
            log_message 0 "Key '$key' not found in config file '$file'."
            new_line="true"
        fi
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Updating file contents using sudo."
            cmd_sed=(sudo "${cmd_sed[@]}")
            cmd_tee=(sudo "${cmd_tee[@]}")
            ;;
    esac

    case "$new_line" in
        true)
            log_message 1 "Adding key '$key' to the config file..."
            log_message -1 "Adding key '$key' to config file '$file' with value: '$source_content'"

            task_run_cmd -1 false echo "$key=\"$source_content\"" "|" "${cmd_tee[@]}" -a "${path}/${file}"
            if ! task_rc_check; then
                log_message 3 "Failed to update config file with a new line."
                log_context; return 1
            fi
            ;;
        *)
            case "$only_add" in
                true)
                    log_message 1 "Key '$key' already exists in config."
                    log_context; return 0
                    ;;
            esac
            log_message 1 "Key '$key' found in config, updating value..."
            log_message -1 "Key '$key' in file '$file', updating from old value: ${file_line_content}"
            log_message -1 "Key '$key' new value: ${source_content}"

            task_run_cmd -1 false "${cmd_sed[@]}" -i "s|^$key=\".*\"|$key=\"${source_content}\"|" "${path}/${file}"
            if ! task_rc_check; then
                log_message 3 "Failed to update key '$key' in the config file."
                log_context; return 1
            fi
            ;;
    esac

    log_context; return 0
}

file_update_project_config() {
    # Update a quoted key and value in a config file with locking and optional backup
    log_context "start"
    local path="$1"
    local file="$2"
    local key="$3"
    local source_content="$4"
    local only_add="${5:-false}" # true, false
    local take_bkup="${6:-true}"
    local use_sudo="${7:-false}"
    local file_content="$8" # Optional
    log_message 1 "Reviewing project file '$file' for updating..."

    var_populated_check_single "key" "${key}" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory key value is invalid."
        log_context; return 1
    fi

    # Validate file
    file_check_normal "${path}/${file}" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi
    case "$use_sudo" in
        true)
            log_message 0 "Skipping user access check as using sudo."
            ;;
        *)
            pi_check_current_user_access "${path}/${file}" "write" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    case "$take_bkup" in
        true)
            log_message 1 "Taking a backup of '$file'..."
            file_manage_backup "take" "${path}" "${file}" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    task_action_with_lock "${path}/${file}.lock" lcl_file_update_project_config_locked "$path" "$file" "$key" "${source_content}" "$only_add" "$use_sudo" "$file_content"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message 1 "Config key '$key' has been updated successfully."
    log_context; return 0
}

file_copy_to() {
    # Copy a file to a destination with optional rename and overwrite handling
    log_context "start"
    local src="$1"
    local file="$2"
    local dest="$3"
    local new_file="${4:-$file}"
    local use_sudo="${5:-false}"
    local reg="${6:-true}"
    local preserve="${7:-false}"
    local pi_flag="--no-preserve=all"
    local cmd=("cp")
    log_message 1 "Copying file '$file'..."

    case "$use_sudo" in
        true)
            file_check_normal "${src}/${file}" "$use_sudo" "$reg"
            if ! task_rc_check; then
                log_context; return 1
            fi
            log_message -1 "Copying file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            pi_check_current_user_access "${src}/${file}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            pi_check_current_user_access "${dest}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    case "$preserve" in
        true)
            log_message -1 "Preserving permissions using -a flag."
            pi_flag="-a"
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" "${pi_flag}" "${src}/${file}" "${dest}/${new_file}"
    if ! task_rc_check; then
        log_message 3 "File '$src' failed to copy."
        log_context; return 1
    fi

    case "$reg" in
        true)
            file_check_normal "${dest}/${new_file}" "$use_sudo"
            if ! task_rc_check; then
                log_message 2 "Failed to validate normal file '$file' copied after attempting to copy."
                log_context; return 1
            fi
            ;;
        *)
            pi_check_target_exists "${dest}/${new_file}" "$use_sudo"
            if ! task_rc_check; then
                log_message 2 "Failed to validate file '$file' copied after attempting to copy."
                log_context; return 1
            fi
            ;;
    esac

    log_message 1 "File '$file' was copied successfully."
    log_context; return 0
}

file_copy_to_with_vars() {
    # Copy a file and replace template variables with supplied values
    log_context "start"
    local template_src_dir="$1"
    local fctwv_dest_file="$2"
    local fctwv_dest_dir="$3"
    local use_sudo="$4"
    shift 4
    local extra_vars=("$@")
    local fctwv_file_base="${fctwv_dest_file%.*}"
    local template_file="${fctwv_file_base}.template"
    local cmd=("tee")
    local var
    log_message 1 "Copying file '$fctwv_file_base' using a template with variable values..."

    pi_check_target_exists "${template_src_dir}/${template_file}"
    if ! task_rc_check; then
        log_message 3 "Related template file '${template_src_dir}/${template_file}' cannot be found."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Writing the new file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    (
        # Export required vars in sub-shell
        task_run_cmd 0 false export fctwv_dest_file
        for var in "${extra_vars[@]}"; do
            task_run_cmd 0 false export "$var"
        done
        envsubst < "${template_src_dir}/${template_file}"
    ) | "${cmd[@]}" "${fctwv_dest_dir}/${fctwv_dest_file}" > /dev/null
    if ! task_rc_check; then
        log_message 3 "Something went wrong copying template file '${template_file}' to it's destination."
        log_context; return 1
    fi

    pi_check_target_exists "${fctwv_dest_dir}/${fctwv_dest_file}" "$use_sudo"
    if ! task_rc_check; then
        log_message 2 "Failed to validate that file '$fctwv_file_base' copied."
        log_context; return 1
    fi

    log_message 1 "Copied the file '$fctwv_file_base' successfully using it's template."
    log_context; return 0
}

file_move_to() {
    # Move a file to a destination with optional rename and overwrite handling
    log_context "start"
    local src="$1"
    local file="$2"
    local dest="$3"
    local new_file="${4:-$file}"
    local use_sudo="${5:-false}"
    local skip_file_check="${6:-false}"
    local cmd=("mv")

    log_message 1 "Moving file '$file'..."

    case "$use_sudo" in
        true)
            case "$skip_file_check" in
                true)
                    pi_check_target_exists "${src}/${file}" "$use_sudo"
                    if ! task_rc_check; then
                        log_context; return 1
                    fi
                    ;;
                *)
                    file_check_normal "${src}/${file}" "$use_sudo"
                    if ! task_rc_check; then
                        log_context; return 1
                    fi
                    ;;
            esac
            pi_check_target_exists "${dest}" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            log_message -1 "Moving the file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            pi_check_current_user_access "${src}/${file}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            pi_check_current_user_access "${dest}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" "${src}/${file}" "${dest}/${new_file}"
    if ! task_rc_check; then
        log_message 3 "Move command failed to move file '${file}' to '${dest}' with name '${new_file}'."
        log_context; return 1
    fi

    case "$skip_file_check" in
        true)
            pi_check_target_exists "${dest}/${new_file}" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
        *)
            file_check_normal "${dest}/${new_file}" "$use_sudo"
            if ! task_rc_check; then
                log_message 2 "Failed to validate file '$file' has been moved after attempting to move."
                log_context; return 1
            fi
            ;;
    esac

    log_message 1 "Successfully moved file '$file'."
    log_context; return 0
}

file_create_blank() {
    # Create a blank file if it does not already exist
    log_context "start"
    local file="$1"
    local path="$2"
    local use_sudo="${3:-false}"
    local cmd=("touch")
    log_message 1 "Creating blank file '$file'..."

    pi_check_target_exists "$path" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi
    pi_check_target_exists "${path}/${file}" "$use_sudo"
    if task_rc_check; then
        log_message 1 "File '$file' already exists in path '$path'."
        log_context; return 2
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Creating file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" "${path}/${file}"
    if ! task_rc_check; then
        log_message 3 "Failed to create file '$file' at path '$path'."
        log_context; return 1
    fi

    pi_check_target_exists "${path}/${file}" "$use_sudo"
    if ! task_rc_check; then
        log_message 2 "Failed to validate file '$file' exists after creating in '$path'."
        log_context; return 1
    fi

    log_message 1 "File '$file' was created successfully."
    log_context; return 0
}

file_validate_contents_match() {
    # Compare file contents against expected content using SHA-256 checksums
    log_context "start"
    local file="$1"
    local expected_content="$2"
    local use_sudo="${3:-false}"
    local cmd=("sha256sum")
    local new_checksum actual_checksum
    log_message 0 "Validating file '$file' contents..."

    var_populated_check_single "expected_content" "$expected_content" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory expected content value is invalid."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            pi_check_target_exists "$file" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            log_message -1 "Generating checksum using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            pi_check_current_user_access "${file}" "read" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac


    new_checksum="$(task_run_cmd 0 true "echo \"$expected_content\" | sha256sum | awk '{print \$1}'")"
    if ! task_rc_check; then
        log_message 3 "Failed to generate expected checksum."
        log_context; return 1
    fi

    local actual_cmd_pref="$(printf "%q " "${cmd[@]}")"
    local actual_pipeline="${actual_cmd_pref}\"$file\" | awk '{print \$1}'"
    actual_checksum="$(task_run_cmd 0 true "$actual_pipeline")"
    if ! task_rc_check; then
        log_message 3 "Failed to generate actual checksum."
        log_context; return 1
    fi

    var_value_match_check "new_checksum" "$new_checksum" "exact" "$actual_checksum"
    if ! task_rc_check; then
        log_message 2 "Failed to validate file content checksum matches the expected one."
        log_context; return 1
    fi

    log_message -1 "Validated file contents are as expected."
    log_context; return 0
}

file_replace_contents() {
    # Replace the complete contents of a file and validate the result
    log_context "start"
    local file="$1"
    local new_content="$2"
    local use_sudo="${3:-false}"
    local skip_content_check="${4:-false}"
    log_message 1 "Replacing file '$file' contents..."

    case "$skip_content_check" in
        true)
            if [[ -z "$new_content" ]]; then
                log_message 2 "Mandatory new content value is empty."
                log_context; return 1
            fi
            ;;
        *)
            var_populated_check_single "new_content" "$new_content" "val_only"
            if ! task_rc_check; then
                log_message 2 "Mandatory new content value is invalid."
                log_context; return 1
            fi
            ;;
    esac

    case "$use_sudo" in
        true)
            pi_check_target_exists "$file" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            log_message -1 "Replacing file contents using sudo."
            task_run_cmd -1 false "sudo sh -c \"echo '$new_content' > '$file'\""
            ;;
        *)
            pi_check_current_user_access "${file}" "write" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            task_run_cmd -1 false "echo \"$new_content\" > \"$file\""
            ;;
    esac
    #task_run_cmd -1 false "printf '%s\n' \"$new_content\" | ${cmd[@]} \"$file\""
    if ! task_rc_check; then
        log_message 3 "Failed to replace file contents."
        log_context; return 1
    fi

    file_validate_contents_match "$file" "$new_content" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message 1 "Replaced file contents successfully."
    log_context; return 0
}

file_remove() {
    # Remove a file if it exists
    log_context "start"
    local file="$1"
    local use_sudo="${2:-false}"
    local cmd=("rm")
    log_message 1 "Removing file '$file'..."

    case "$use_sudo" in
        true)
            pi_check_target_exists "$file" "$use_sudo"
            if ! task_rc_check; then
                log_message 1 "File '$file' does not exist."
                log_context; return 0
            fi
            log_message -1 "Removing file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            pi_check_current_user_access "${file}" "execute" "$use_sudo"
            if ! task_rc_check; then
                log_context; return 1
            fi
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" -f "$file"
    if ! task_rc_check; then
        log_message 3 "File removal command on '$file' failed."
        log_context; return 1
    fi
    pi_check_target_exists "$file" "$use_sudo"
    if task_rc_check; then
        log_message 2 "Failed to validate the file '$file' has been removed after removing it."
        log_context; return 1
    fi

    log_message 1 "File '$file' was removed successfully."
    log_context; return 0
}

file_convert_to_unix() {
    # Convert selected file types in a directory to Unix line endings
    log_context "start"
    local dir="$1"
    shift 1
    local file_types=("$@")
    local type
    log_message 1 "Within directory '$dir', Converting the following file types to unix: '${file_types[*]}'"

    dir=$(dir_validate_dir "$dir")
    if ! task_rc_check; then
        log_context; return 1
    fi

    var_populated_array_check "file_types" "${file_types[@]}"
    if ! task_rc_check; then
        log_message 3 "No file types were provided."
        log_context; return 1
    fi

    for type in "${file_types[@]}"; do
        task_run_cmd 0 false "bash -c 'find \"$dir\" -type f \( -name \"*.${type}\" \) -exec dos2unix {} +'"
        if ! task_rc_check; then
            log_message 2 "Failed to convert one or more files with tyoe '$type' to unix."
            log_context; return 1
        fi
    done

    log_message 1 "Successfully converted files within directory '$dir' to unix."
    log_context; return 0
}

file_manage_backup() {
    # Take, restore, or remove a simple backup copy of a file
    log_context "start"
    local action="${1:-take}" # take, restore, remove
    local dir="$2"
    local file="$3"
    local use_sudo="${4:-false}"
    local new_file="bkup_${file}"
    local backup_dir="${BACKUP_DIR:-${FILEH_BACKUP_DIR}}"
    log_message 1 "Reviewing request to $action backup for '$file'..."

    if [[ ! -d "$backup_dir" && "$backup_dir" != "/" ]]; then
        backup_dir="$dir"
    fi

    case "$action" in
        take)
            file_copy_to "$dir" "$file" "$backup_dir" "$new_file" "$use_sudo" "false" "true"
            if ! task_rc_check; then
                log_message 2 "Failed to take backup of file '$file'."
                log_context; return 1
            fi
            ;;
        restore)
            file_move_to "$backup_dir" "$new_file" "$dir" "$file" "$use_sudo" "false"
            if ! task_rc_check; then
                log_message 2 "Failed to restore backup of file '$file'."
                log_context; return 1
            fi
            ;;
        remove)
            file_remove "${backup_dir}/${new_file}" "$use_sudo"
            if ! task_rc_check; then
                log_message 2 "Failed to remove backup of file '$file'."
                log_context; return 1
            fi
            ;;
        *)
            log_message 3 "Action '$action' is not valid."
            log_context; return 1
            ;;
    esac

    log_message 1 "Successfully $action backup for '$file'."
    log_context; return 0
}

file_encrypt() {
    # Encrypt a file symmetrically with GPG and return the generated secret
    log_context "start"
    local input_path="$1"
    local input_file="$2"
    local use_sudo="${3:-false}"
    local output_path="${input_path}"
    local output_file="${input_file}.gpg"
    local secure=""
    local cmd=("gpg")
    log_message 1 "Encrypting file '$input_file'..."

    pi_check_target_exists "${input_path}/${input_file}" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    secure=$(var_generate_random_string)
    if ! task_rc_check; then
        log_context; return 1
    fi
    if [[ -z "$secure" ]]; then
        log_message 3 "Failed to capture generated secret."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Encrypting '$input_file' using sudo with secret: $secure"
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            log_message -1 "Encrypting using secret: $secure"
            ;;
    esac

    task_run_cmd -1 false "${cmd[@]}" --symmetric \
        --cipher-algo AES256 \
        --batch --yes \
        --passphrase "$secure" \
        --output "${output_path}/${output_file}" "${input_path}/${input_file}"
    if ! task_rc_check; then
        log_message 3 "Failed to encrypt file '$output_file'."
        log_context; return 1
    fi

    pi_check_target_exists "${output_path}/${output_file}" "$use_sudo"
    if ! task_rc_check; then
        log_message 2 "Failed to validate the encrypted file exists."
        log_context; return 1
    fi

    log_message 1 "Encrypted file '$input_file' successfully."
    printf '%s\n' "$secure"
    log_context; return 0
}

file_decrypt() {
    # Decrypt a GPG-encrypted file using the supplied secret
    log_context "start"
    local input_path="$1"
    local input_file="$2"
    local output_path="${input_path}"
    local output_file="${input_file%.gpg}"
    local secure="$3"
    local use_sudo="${4:-false}"
    local cmd=("gpg")
    log_message 1 "Attempting to decrypt file '$input_file'..."

    pi_check_target_exists "${input_path}/${input_file}" "$use_sudo"
    if ! task_rc_check; then
        log_context; return 1
    fi

    var_populated_check_single "secure" "$secure" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory secure value is invalid."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Decrypting '$input_file' using sudo with secret: $secure"
            cmd=(sudo "${cmd[@]}")
            ;;
        *)
            log_message -1 "Decrypting using secret: $secure"
            ;;
    esac

    task_run_cmd -1 false "${cmd[@]}" --decrypt \
        --cipher-algo AES256 \
        --batch --yes \
        --passphrase "$secure" \
        --output "${output_path}/${output_file}" "${input_path}/${input_file}"
    if ! task_rc_check; then
        log_message 3 "Failed to decrypt file '$input_file'."
        log_context; return 1
    fi

    pi_check_target_exists "${output_path}/${output_file}" "$use_sudo"
    if ! task_rc_check; then
        log_message 2 "Failed to validate the decrypted file exists."
        log_context; return 1
    fi

    log_message 1 "Decrypted file '$input_file' successfully."
    log_context; return 0
}

file_compress() {
    # Compress a file into a 7z archive
    log_context "start"
    local file="$1"
    local use_sudo="${2:-false}"
    local cmd=("7z")
    local output_file="${file}.7z"

    log_message 1 "Compressing file '$file'..."

    pi_check_target_exists "$file" "$use_sudo"
    if ! task_rc_check; then
        log_message 2 "File '$file' does not exist."
        log_context; return 1
    fi

    case "$use_sudo" in
        true)
            log_message -1 "Compressing file using sudo."
            cmd=(sudo "${cmd[@]}")
            ;;
    esac

    task_run_cmd 0 false "${cmd[@]}" a -t7z "${output_file}" "$file"
    if ! task_rc_check; then
        log_message 3 "File compression command on '$file' failed."
        log_context; return 1
    fi
    pi_check_target_exists "${output_file}" "$use_sudo"
    if task_rc_check; then
        log_message 2 "Failed to validate the file '${output_file}' has been compressed."
        log_context; return 1
    fi

    log_message 1 "File '${output_file}' was compressed successfully."
    log_context; return 0
}
