#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic task / command tools

task_gen_random_id() {
    # Generate a six-digit identifier for an asynchronous task
    local n
    while :; do
        n=$(od -An -N3 -tu4 /dev/urandom | tr -d ' ')
        (( n < 1000000 )) && printf "%06d\n" "$n" && return 0
    done
}

task_read_cpu_usage() {
    # Return a short CPU usage estimate from /proc/stat
    local cpu user nice system idle iowait irq softirq steal guest total1 idle1 total2 idle2 total_diff idle_diff usage
    read cpu user nice system idle iowait irq softirq steal guest < /proc/stat
    total1=$((user + nice + system + idle + iowait + irq + softirq + steal))
    idle1=$idle

    sleep 1

    read cpu user nice system idle iowait irq softirq steal guest < /proc/stat
    total2=$((user + nice + system + idle + iowait + irq + softirq + steal))
    idle2=$idle

    total_diff=$((total2 - total1))
    idle_diff=$((idle2 - idle1))
    if (( total_diff == 0 )); then
        usage=0
    else
        usage=$((100 * (total_diff - idle_diff ) / total_diff))
    fi
    log_message -1 "CPU Usage Estimation: $usage"
    echo "$usage"
}

task_process_load_balancer() {
    # Delay asynchronous work until local CPU and task limits allow it
    TASK_ASYNC_SPRINT_MODE="false"
    log_context "start"
    local -n _all_pids="$1"
    local maintenance_mode="$2"
    local pstart_time
    local cpu_threshold=75 # percentage ceiling
    local job_threshold=7 # number of async tasks
    local poll_interval=3 # seconds
    local wait_timeout=300 # seconds
    local sprint_threshold=15 # percentage floor
    local sprint_jobs=3

    pstart_time=$(date +%s)
    log_message 0 "Local load balancer is checking available resources..."

    if [[ "$maintenance_mode" == "true" ]]; then
        log_message -1 "Maintenance mode is enabled, raising task allowance."
        cpu_threshold=85
        job_threshold=10
        poll_interval=1
        sprint_threshold=30
        sprint_jobs=10
    fi

    while true; do
        local running_jobs=0
        local cpu_usage time_now elapsed pid
        for pid in "${_all_pids[@]}"; do
            kill -0 "$pid" 2>/dev/null && ((running_jobs++))
        done

        # Start immediately if job is below threshold
        if (( running_jobs < job_threshold )); then
            log_message 0 "Starting, job threshold is '$job_threshold', current running jobs: $running_jobs."
            break
        fi

        # Sprint mode
        cpu_usage=$(task_read_cpu_usage)
        if (( cpu_usage < sprint_threshold )); then
            if (( running_jobs < job_threshold + sprint_jobs )); then
                log_message 0 "Sprint mode active, allowing additional jobs with higher resource allowance: CPU=$cpu_usage%"
                TASK_ASYNC_SPRINT_MODE="true"
                break
            fi
        fi

        # Normal cpu threshold
        if (( cpu_usage < cpu_threshold )); then
            log_message 0 "CPU still has headroom, allowing job: CPU=$cpu_usage%"
            break
        fi

        # Timeout
        time_now=$(date +%s)
        elapsed=$(( time_now - pstart_time ))
        if (( elapsed > wait_timeout )); then
            log_message 0 "Load balancer is releasing the task after waiting ($wait_timeout seconds)..."
            break
        fi

        sleep "$poll_interval"
    done

    log_context; return 0
}

task_action_with_lock() {
    # Run an action while holding an exclusive file lock
    log_context "start"
    local lockfile="$1"
    local lockwait=120
    shift 1
    local cmd=( "$@" )
    local rc

    if log_debug_enabled || (( ${LOGGING_LEVEL:-${LOGH_LOGGING_LEVEL}} <= 0 )); then
        lockwait=1200
        log_message -1 "Increasing wait to debug lock wait time: $lockwait seconds."
    fi

    exec 9>"$lockfile"
    if ! flock -n 9; then
        log_message 0 "Waiting for lock: $lockfile"

        if ! flock -x -w "$lockwait" 9; then
            log_message 2 "Timed out waiting for lock: $lockfile"
            log_context; return 1
        fi
    fi

    "${cmd[@]}"
    rc=$?

    [[ -e "$lockfile" ]] && rm -f "$lockfile"
    exec 9>&-

    log_context; return $rc
}

task_launch_async() {
    # Launch a function asynchronously with separate logging and task metadata
    log_context "start"
    local task_name="$1"
    local -n _current_apids="$2"
    local func="$3"
    shift 3
    local func_args=("$@")
    local log_id log_file_ext log_dir global_log_file_name pcpu_priority pio_priority

    # Log logic
    log_id=$(task_gen_random_id)
    local global_log_transit_dir="${LOG_TRANSIT_DIR:-${LOGH_TRANSIT_DIR:-}}"
    local global_log_file="${LOG_FILE:-${LOGH_FILE_FALLBACK}}"
    global_log_file_name="$(task_run_cmd -1 true basename "${global_log_file}")"
    local log_file_prefix="${global_log_file_name%.*}"
    if [[ "$global_log_file_name" == *.* ]]; then
        log_file_ext=".${global_log_file_name##*.}"
    else
        log_file_ext=".log"
    fi
    if [[ -d "$global_log_transit_dir" ]]; then
        log_dir="$global_log_transit_dir"
    else
        log_dir="$(task_run_cmd -1 true dirname "${global_log_file}")"
    fi
    local log_file_async="${log_dir}/${log_file_prefix}_${task_name}_${log_id}${log_file_ext}"


    local maintenance_mode="${TASK_ASYNC_MAINTENANCE_MODE:-false}"
    local pcpu_max=15
    local pio_class=2 # 2 = best effort
    case "${maintenance_mode,,}" in
        true|yes|aye|on|1|enable|active)
        log_message -1 "Maintenance mode is enabled, raising async task specs."
        maintenance_mode="true"
        pcpu_priority=10
        pio_priority=4
        ;;
    *)
        maintenance_mode="false"
        pcpu_priority=19 # 19 = lowest priority
        pio_priority=7 # 7 = lowest priority for class 2
        ;;
    esac

    log_message 0 "Async launcher is starting subshell for task '$task_name'..."

    {
        LOG_FILE="$log_file_async"
        log_message 0 "Async sub-shell started (Task=$task_name, LID=$log_id, Assigned to PID=$$)."

        task_process_load_balancer _current_apids "$maintenance_mode"
        if [[ "$TASK_ASYNC_SPRINT_MODE" == "true" ]]; then
            pcpu_max=30
        fi
        "$func" "${func_args[@]}"
    } &

    TASK_ASYNC_PID=$!
    TASK_ASYNC_PPID=$$
    TASK_ASYNC_LID="$log_id"
    log_context "end" "${DEBUG_MODE:-${LOGH_DEBUG_MODE}}" "${LOG_FILE:-${LOGH_FILE_FALLBACK}}" "true" "pt"; return 0
}

task_wait_async() {
    # Wait for asynchronous tasks, collect return codes, and optionally merge their logs
    log_context "start"
    local -n _pids="$1"
    local -n _task_labels="$2"
    local -n _task_lids="$3"
    local -n _rcs="$4"
    local merge_logs="${5:-true}"
    local failures=0
    local target_log_file="${LOG_FILE:-${LOGH_FILE_FALLBACK}}"
    local rc i pid task lid task_log_file task_log_file_id log_dir

    log_message 1 "Checking on asynchronous tasks..."

    for i in "${!_pids[@]}"; do
        pid="${_pids[$i]}"
        task="${_task_labels[$i]}"

        log_message 0 "Checking if pid '$pid' async task '$task' is finished."
        wait "$pid"
        rc=$?
        if ! task_rc_check "$rc"; then
            ((failures++))
            log_message 0 "Async task '$task' failed with rc '$rc'."
        else
            log_message -1 "Async task '$task' has completed with rc '$rc'."
        fi

        case "$merge_logs" in
            true)
                log_message 0 "Reviewing async task '$task' log for merging..."
                lid="${_task_lids[$i]}"
                task_log_file_id="${task}_${lid}"
                log_dir="${LOG_TRANSIT_DIR:-${LOGH_TRANSIT_DIR:-}}"
                [[ -d "$log_dir" ]] || log_dir="$(task_run_cmd -1 true dirname "${target_log_file}")"
                task_log_file=$(file_get_single_fuzzy_search "${log_dir}" "${task_log_file_id}.")
                if ! task_rc_check; then
                    log_message 0 "Log '$task_log_file_id' is not in the transit directory, checking the global logs directory..."
                    log_dir="$(task_run_cmd -1 true dirname "${target_log_file}")"
                    task_log_file=$(file_get_single_fuzzy_search "${log_dir}" "${task_log_file_id}." "true")
                fi
                log_merger "${task_log_file}" "$target_log_file"
                case $? in
                    1) log_message 2 "Something went wrong merging '${task_log_file}' into '$target_log_file'." ;;
                    2) log_message 2 "The log file '${task_log_file}' was merged but failed to be removed." ;;
                    3) log_message 0 "The async log file '${task_log_file}' does not exist." ;;
                esac
                ;;
            *)
                log_message -1 "Log merging process for '$task' is skipped."
                ;;
        esac

        _rcs[$i]="$rc"
    done

    if (( failures > 0 )); then
        log_message 0 "Total async tasks failed from this batch: '$failures'."
    else
        log_message -1 "No async tasks failed from this batch."
    fi

    task_run_cmd -1 false unset TASK_ASYNC_PID TASK_ASYNC_PPID TASK_ASYNC_LID
    log_context; return 0
}

task_run_cmd() {
    # Run a command while handling logging, output capture, and complex command strings
    local log_level="$1"
    local echo_back="$2" # true, false
    shift 2
    local cmd_raw="$*" # Raw string
    local cmd=("$@") # Array form
    local is_complex="false"
    local log_it="true"
    local log_debugger="${DEBUG_MODE:-${LOGH_DEBUG_MODE}}"
    local trc_log_file="${LOG_FILE:-${LOGH_FILE_FALLBACK}}"
    local rc log_label msg_level output init_cmd stripped msg_lvar msg_lsim msg_lcomp msg_lstd

    # Decide what level the notification should log against
    log_label=$(log_level_value "$log_level" "$log_debugger" "$trc_log_file")
    if [[ "$log_label" == "$LOGH_DEBUG_LABEL" ]]; then
        msg_level="0"
    elif [[ "$log_label" == "$LOGH_DEV_LABEL" ]]; then
        msg_level="-1"
    else
        msg_level="1"
    fi

    if [[ "${LOGGING_LEVEL:-${LOGH_LOGGING_LEVEL}}" -lt 0 ]]; then
        msg_lvar="variable "
        msg_lsim="simple "
        msg_lcomp="complex "
        msg_lstd="standard "
    fi

    if ! log_level_enabled "$log_level" "$log_debugger"; then
        log_it="false"
    fi

    # Environment commands
    if [[ "${cmd[0]}" == "export" && "${#cmd[@]}" -eq 2 ]] || [[ "${cmd[0]}" == "unset" && "${#cmd[@]}" -eq 2 ]]; then
        log_message "$msg_level" "Running ${msg_lvar}command: ${cmd[*]}"
        "${cmd[@]}" >/dev/null 2>&1
        rc=$?
        return "$rc"
    fi

    # Pull initial command
    init_cmd="${cmd[0]}"
    if [[ "$init_cmd" == "sudo" ]]; then
        init_cmd="${cmd[1]}"
    fi

    # Simple commands
    case "$init_cmd" in
        sed|awk|grep)
            log_message "$msg_level" "Running ${msg_lsim}command: ${cmd[*]}"
            if [[ "$echo_back" == "true" || "$log_it" == "true" ]]; then
                output="$("${cmd[@]}" 2>&1)"
            else
                "${cmd[@]}" >/dev/null 2>&1
            fi
            rc=$?
            [[ "$log_it" == "true" && -n "$output" ]] && printf "%s\n" "$output" >> "$trc_log_file"
            [[ "$echo_back" == "true" && -n "$output" ]] && printf "%s\n" "$output"
            return "$rc"
            ;;
    esac

    # Complex commands
    stripped="$cmd_raw"
    # Pipelines
    [[ "$stripped" == *"|"* ]] && is_complex="true"

    # Redirects
    [[ "$stripped" == *">"* ]] && is_complex="true"
    [[ "$stripped" == *"<"* ]] && is_complex="true"

    # Subshells
    [[ "$stripped" == *"\$("* ]] && is_complex="true"
    [[ "$stripped" == *"\`"* ]] && is_complex="true"

    # Multi-command separators
    [[ "$stripped" == *";"* ]] && is_complex="true"
    [[ "$stripped" == *"&"* ]] && is_complex="true"
    [[ "$stripped" == *"&&"* ]] && is_complex="true"
    [[ "$stripped" == *"||"* ]] && is_complex="true"

    # Placeholder detection
    [[ "$stripped" == *"-exec"* ]] && is_complex="true"
    [[ "$stripped" == *"{}"* ]] && is_complex="true"
    [[ "$stripped" == *"\;"* ]] && is_complex="true"


    if [[ "$is_complex" == "true" ]]; then
        log_message "$msg_level" "Running ${msg_lcomp}command: $cmd_raw"
        if [[ "$echo_back" == "true" || "$log_it" == "true" ]]; then
            output="$(bash -c "$cmd_raw" 2>&1)"
        else
            bash -c "$cmd_raw" >/dev/null 2>&1
        fi
        rc=$?
    else
        log_message "$msg_level" "Running ${msg_lstd}command: $cmd_raw"
        if [[ "$echo_back" == "true" || "$log_it" == "true" ]]; then
            output="$("${cmd[@]}" 2>&1)"
        else
            "${cmd[@]}" >/dev/null 2>&1
        fi
        rc=$?
    fi

    [[ "$log_it" == "true" && -n "$output" ]] && printf "%s\n" "$output" >> "$trc_log_file"
    [[ "$echo_back" == "true" && -n "$output" ]] && printf "%s\n" "$output"
    return "$rc"
}

task_run_bscript() {
    # Run a Bash script with the supplied arguments
    log_context "start"
    local script_path="$1/$2"
    local script_name="$2"
    shift 2
    local additional_params=( "$@" )
    local cmd=("bash")
    local rc
    log_message 1 "Reviewing request to run $script_name..."

    # Check mandatory variables
    var_populated_check_multiple "script_path¦$script_path" "script_name¦$script_name"
    if ! task_rc_check; then
        log_message 2 "One or more mandatory bash script variables are invalid."
        log_context; return 1
    fi

    log_message 1 "Running $script_name..."
    task_run_cmd 0 false "${cmd[@]}" "$script_path" "${additional_params[@]}"
    rc=$?

    if task_rc_check $rc; then
        log_message 1 "Script $script_name completed successfully."
    else
        log_message 3 "Script $script_name failed."
        log_context; return 1
    fi

    log_context; return 0
}
task_rc_check() {
    # Check whether a return code is treated as successful
    local code="${1:-$?}"
    case "$code" in
        0)
            return 0
            ;;
        2)
            log_message 0 "Return code '$code' matched a recoverable value."
            return 0
            ;;
        *)
            log_message 0 "Return code '$code' did not match a passable value."
            return 1
            ;;
    esac
}


