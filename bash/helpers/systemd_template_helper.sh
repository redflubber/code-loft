#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic systemd template management helper

serv_timer_copy_template_to_local() {
    # Create and enable a timer unit from a template when one is available
    log_context "start"
    local timer_path="$1"
    stcttl_serv_name="$2"
    local trg_dest_path="$3"
    local serv_name_base="${stcttl_serv_name%.*}"
    local timer_name_base="${serv_name_base%-service}-timer"
    local timer_name="${timer_name_base}.timer"
    shift 3
    local extra_vars=("$@")
    local rc
    log_message 1 "Checking for associated timer to service '$stcttl_serv_name'..."

    var_populated_check_multiple "trg_dest_path¦$trg_dest_path" "timer_name¦$timer_name"
    if ! task_rc_check; then
        task_run_cmd -1 false unset stcttl_serv_name
        log_message 2 "One or more mandatory timer variables are invalid."
        log_context; return 1
    fi

    pi_check_target_exists "${timer_path}/${timer_name_base}.template"
    if ! task_rc_check; then
        log_message 1 "No associated timer was found for service '$stcttl_serv_name'."
        task_run_cmd -1 false unset stcttl_serv_name
        log_context; return 2
    fi

    file_copy_to_with_vars "${timer_path}" "${timer_name}" "${trg_dest_path}" "true" "stcttl_serv_name" "${extra_vars[@]}"
    rc=$?
    task_run_cmd -1 false unset stcttl_serv_name
    if ! task_rc_check $rc; then
        log_message 3 "Failed to copy the service timer '$timer_name'."
        log_context; return 1
    fi

    log_message 1 "Copied timer '$timer_name' successfully."
    echo "${timer_name}"
    log_context; return 0
}

serv_copy_template_to_local() {
    # Create a local service unit from a template by replacing its variables
    log_context "start"
    local template_service_path="$1"
    local service_name="$2"
    local trg_dest_path="$3"
    local timer_path="$4"
    local timer_created="false"
    local rc timer_file
    shift 4
    local extra_vars=("$@")
    log_message 1 "Copying service '$service_name' to local device from the template and updating values..."

    var_populated_check_single "trg_dest_path" "$trg_dest_path" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory target destination value is invalid."
        log_context; return 1
    fi

    file_copy_to_with_vars "${template_service_path}" "${service_name}" "${trg_dest_path}" "true" "${extra_vars[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    timer_file=$(serv_timer_copy_template_to_local "$timer_path" "$service_name" "$trg_dest_path" "${extra_vars[@]}")
    rc=$?
    if ! task_rc_check $rc; then
        log_context; return 1
    elif [[ $rc -eq 0 ]]; then
        timer_created="true"
    fi

    service_verify_file "${service_name}" "${trg_dest_path}"
    if ! task_rc_check; then
        log_message 1 "Removing failed service file..."
        task_run_cmd -1 false sudo rm "${trg_dest_path}/${service_name}"
        log_context; return 1
    fi

    if [[ "$timer_created" == "false" ]]; then
        service_toggle_file "${service_name}"
        if ! task_rc_check; then
            log_context; return 1
        fi
    elif [[ "$timer_created" == "true" ]]; then
        var_populated_check_single "timer_file" "$timer_file" "val_only"
        if ! task_rc_check; then
            log_message 3 "Failed to capture timer details after creation."
            log_context; return 1
        fi
        log_message 1 "Enabling the timer for service '$service_name' to run on boot..."
        service_toggle_file "${timer_file}" "timer"
        if ! task_rc_check; then
            log_context; return 1
        fi
        log_message 1 "Starting the timer for service '$service_name'..."
        service_start_file "${timer_file}" "timer"
        if ! task_rc_check; then
            log_context; return 1
        fi
    else
        log_message 3 "Invalid value for timer created: '$timer_created'."
        log_context; return 1
    fi

    log_message 1 "Copied service '$service_name' successfully."
    log_context; return 0
}
