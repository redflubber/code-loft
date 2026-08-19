#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic systemd service helper

service_file_is_active_check() {
    # Check whether a systemd service or timer is currently active
    log_context "start"
    local syst_name="$1"
    local syst_type="${2:-service}"
    local syst_type_msg syst_action_msg

    case "$syst_type" in
        service)
            log_message 1 "Checking if service '$syst_name' is running..."
            syst_type_msg="Service"
            syst_action_msg="running"
            ;;
        timer)
            log_message 1 "Checking if timer '$syst_name' is active..."
            syst_type_msg="Timer"
            syst_action_msg="active"
            ;;
        *)
            log_message 3 "Invalid systemctl type was provided."
            log_context; return 1
            ;;
    esac

    var_populated_check_single "syst_name" "$syst_name" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory systemctl name value is invalid."
        log_context; return 1
    fi

    task_run_cmd 0 false sudo systemctl is-active --quiet "${syst_name}"
    if ! task_rc_check; then
        log_message 0 "$syst_type_msg '$syst_name' is not currently $syst_action_msg."
        log_context; return 1
    fi

    log_message 1 "$syst_type_msg '$syst_name' is currently $syst_action_msg."
    log_context; return 0
}

service_verify_file() {
    # Check that a systemd unit file exists and can be resolved
    log_context "start"
    local serv_name="$1"
    local serv_path="$2"
    log_message 1 "Verifying service '${serv_name}' file..."

    pi_check_target_exists "${serv_path}/${serv_name}"
    if ! task_rc_check; then
        log_context; return 1
    fi
    task_run_cmd 1 false sudo systemd-analyze verify "${serv_path}/${serv_name}"
    if ! task_rc_check; then
        log_message 3 "Failed to validate service '$serv_name'."
        log_context; return 1
    fi

    log_message 1 "Verified service '${serv_name}' file successfully."
    log_context; return 0
}

service_toggle_file() {
    # Enable or disable a systemd service or timer
    log_context "start"
    local syst_name="$1"
    local syst_type="${2:-service}" # service, timer
    local syst_action="${3:-enable}" # enable, disable

    case "$syst_action" in
        enable)
            log_message 1 "Enabling $syst_type '${syst_name}'..."
            ;;
        disable)
            log_message 1 "Disabling $syst_type '${syst_name}'..."
            ;;
        *)
            log_message 3 "Invalid file action was provided."
            log_context; return 1
            ;;
    esac

    var_populated_check_single "syst_name" "$syst_name" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory file name value is invalid."
        log_context; return 1
    fi

    task_run_cmd 1 false sudo systemctl "${syst_action}" "${syst_name}"
    if ! task_rc_check; then
        log_message 3 "Failed to $syst_action $syst_type '$syst_name'."
        log_context; return 1
    fi

    log_message 1 "Action to $syst_action $syst_type '$syst_name' was successfull."
    log_context; return 0
}

service_reload() {
    # Reload a systemd service after configuration changes
    log_context "start"
    local serv_name="$1"
    local grace_period="${2:-5}"
    log_message 1 "Reloading service '${serv_name}'..."

    service_file_is_active_check "$serv_name"
    if ! task_rc_check; then
        service_start_file "$serv_name"
        if ! task_rc_check; then
            log_context; return 1
        fi
        log_context; return 0
    fi

    task_run_cmd 1 false sudo systemctl -n 30 reload "$serv_name"

    sleep "${grace_period}"

    service_file_is_active_check "$serv_name"
    if ! task_rc_check; then
        log_message 3 "Failed to reload service '$serv_name' in '${grace_period}' seconds."
        log_context; return 1
    fi

    log_message 1 "Reloaded service '$serv_name' successfully."
    log_context; return 0
}

service_start_file() {
    # Start a systemd service or timer if it is not already active
    log_context "start"
    local syst_name="$1"
    local syst_type="${2:-service}"
    local grace_period="${3:-5}"
    local skip_running_val="${4:-false}"
    log_message 1 "Starting $syst_type '${syst_name}'..."

    service_file_is_active_check "$syst_name" "$syst_type"
    if task_rc_check; then
        log_context; return 0
    fi

    task_run_cmd 1 false sudo systemctl start "${syst_name}"
    if ! task_rc_check; then
        log_message 3 "Failed to start $syst_type '$syst_name'."
        log_context; return 1
    fi

    case "$skip_running_val" in
        true)
            log_message 0 "Skipping systemctl file running validation."
            ;;
        *)
            sleep "${grace_period}"

            service_file_is_active_check "$syst_name" "$syst_type"
            if ! task_rc_check; then
                log_message 3 "Failed to start $syst_type '$syst_name' in '${grace_period}' seconds."
                log_context; return 1
            fi
            ;;
    esac

    log_message 1 "The $syst_type '${syst_name}' started successfully."
    log_context; return 0
}
