#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic logging tools
: "${LOGH_FILE_FALLBACK:=/tmp/bash_helper_fallback.log}"
readonly LOGH_FILE_FALLBACK
: "${LOGH_TRANSIT_DIR:=}"
readonly LOGH_TRANSIT_DIR
: "${LOGH_LOGGING_LEVEL:=1}"
readonly LOGH_LOGGING_LEVEL
: "${LOGH_DEBUG_MODE:=false}"
readonly LOGH_DEBUG_MODE
: "${LOGH_SECTION_SPLIT_FLAG:=~~~~~}"
readonly LOGH_SECTION_SPLIT_FLAG
: "${LOGH_DEV_LABEL:=DEV}"
readonly LOGH_DEV_LABEL
: "${LOGH_DEBUG_LABEL:=DEBUG}"
readonly LOGH_DEBUG_LABEL
: "${LOGH_CUST_DELIM:=¬}"
readonly LOGH_CUST_DELIM

log_timestamp() {
    # Generate a timestamp for log entries
    date '+%Y-%m-%d %H:%M:%S'
    return 0
}

log_debug_enabled() {
    # Check whether debug logging is enabled
    local debug_value="${1:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}" # true / yes / aye / on / 1, with 1 being true because this was developed by a normal sane human being
    local is_enabled="${debug_value,,}" # normalize value

    case "$is_enabled" in
        true|yes|aye|on|1|enable|active)
            return 0 ;;
        *)
            return 1 ;;
    esac
}

log_level_enabled() {
    # Check whether a requested log level is enabled
    local log_level="$1"
    local debug_value="${2:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}"
    local log_global_level="${LOGGING_LEVEL:-${LOGH_LOGGING_LEVEL}}"

    # If debug level, check if debug is enabled
    if (( log_level == 0 )) && ! log_debug_enabled "$debug_value"; then
        return 1
    fi

    if (( log_level < log_global_level )); then
        return 1
    fi

    return 0
}

log_lock_cleanup() {
    # Remove an unused log lock file when it is safe to do so
    local log_file="${1:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local lock_file="${log_file}.lock"

    [[ -e "$lock_file" ]] || return 0
    (
        flock -n 200 || return 1
        rm -f "$lock_file"
    ) 200<"$lock_file"

    return 0
}

log_line_cleaner() {
    # Clean empty lines and general clutter from a log file
    local log_file="${1:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local remove_trailing="${2:-false}"
    local log_temp_dir="${LOG_TRANSIT_DIR:-${LOGH_TRANSIT_DIR}}"
    local cleanup_req=0
    local rc tempfile

    if [[ ! -d "$log_temp_dir" ]]; then
        log_temp_dir="$(dirname "$log_file")/"
    fi

    # If file doesn't exist, ignore
    [[ -e "$log_file" ]] || return 0

    # If whitspace only lines, contains trailing whitespaces, contains ansi escape codes, contains consecutive duplicate lines
    if ! sed -n '/^[[:space:]]*$/q1' "$log_file"; then
        cleanup_req=1
    elif grep -q '[[:space:]]$' "$log_file"; then
        cleanup_req=1
    elif grep -q $'\x1B[' "$log_file"; then
        cleanup_req=1
    elif awk 'prev==$0{found=1} {prev=$0} END{exit !found}' "$log_file"; then
        cleanup_req=1
    fi

    (( cleanup_req == 0 )) && return 0

    (
        flock 200
        tempfile="$(mktemp "${log_temp_dir}XXXXXXXXXXXXXXX")"
        # Clean the file
        sed '
            /^[[:space:]]*$/d;
            s/[[:space:]]\+$//;
        ' "$log_file" |
        sed -r 's/\x1B\[[0-9;]*[mK]//g' |
        awk 'prev != $0 { print } { prev =$0 }' > "$tempfile"

        # Remove trailing newline
        if [[ "$remove_trailing" == "true" ]]; then
            if [[ -s "$tempfile" ]] && [[ "$(tail -c1 "$tempfile" | od -An -t u1)" == "10" ]]; then
                truncate -s -1 "$tempfile"
            fi
        fi

        if ! cmp -s "$tempfile" "$log_file"; then
            mv "$tempfile" "$log_file"
        else
            rm "$tempfile"
        fi
    ) 200>"$log_file.lock"
    rc=$?
    log_lock_cleanup "$log_file"
    (( rc != 0 )) && return 1
    return 0
}

log_line_return() {
    # Ensure a log file ends with a newline
    local log_file="${1:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"

    [[ -s "$log_file" ]] && return 0
    local last_char
    last_char=$(tail -c1 -- "$log_file" 2>/dev/null)
    if [[ $last_char != $'\n' ]]; then
        printf '\n' >> "$log_file"
    fi

    return 0
}

log_rotate() {
    # Rotate a log file when it exceeds the size limit or rotation is forced
    local log_file="${1:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local force_rotate="${2:-false}"
    local max_size=$((1024 * 1024 * 512)) # 500mb
    local size tstamp log_dir log_file_base rotated_log_file

    [[ -f "$log_file" ]] || return 0

    if [[ "$force_rotate" == "false" ]]; then
        size=$(stat -c%s "$log_file")
        (( size < max_size )) && return 2
    fi
    tstamp=$(date +"%Y-%m-%d-%H%M%S")
    log_dir=$(dirname "$log_file")
    log_file_base=$(basename "$log_file")
    rotated_log_file="${log_dir}/${tstamp}_${log_file_base}"
    mv "$log_file" "$rotated_log_file" || return 1

    log_line_cleaner "$rotated_log_file" "true" || return 2
    return 0
}

log_var_guard() {
    # Validate log inputs and guard against recursive logging failures
    local log_level="$1"
    local msg="$2"
    local log_file="${3:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local debug_value="${DEBUG_MODE:-${LOGH_DEBUG_MODE}}"
    local log_delimiter="${LOG_CUST_DELIM:-${LOGH_CUST_DELIM}}"
    local self_func="${FUNCNAME[0]}"
    local calr_func="${FUNCNAME[2]}"
    local max_depth=30
    local count=0
    local i level_label

    # Stop log looping
    if (( ${#FUNCNAME[@]} > $max_depth )) && [[ "${FUNCNAME[$max_depth]}" == "$self_func" ]]; then
        if log_level_enabled 4; then
            log_rotate "$log_file" || return 1
            level_label=$(log_level_value 4)
            (
                flock 200
                log_line_return "$log_file"
                echo "${log_delimiter}[$(log_timestamp)]${log_delimiter}[$level_label]${log_delimiter}Function call depth is unusually high, exiting in case of infinite looping..." >> "${log_file}"
            ) 200>"$log_file.lock"
            log_lock_cleanup "$log_file"
        fi
        log_context "end" "$debug_value" "$log_file" "true" "all"; exit 1
    fi

    # Check function stack count
    for ((i = 0; i < ${#FUNCNAME[@]}; i++)); do
        [[ "${FUNCNAME[$i]}" == "$self_func" ]] && ((count++))
    done

    # Self recursion identification
    if (( count == 3 )); then
        if log_level_enabled 4; then
            log_rotate "$log_file" || return 1
            level_label=$(log_level_value 4)
            (
                flock 200
                log_line_return "$log_file"
                echo "${log_delimiter}[$(log_timestamp)]${log_delimiter}[$level_label]${log_delimiter}Infinite loop detected within the logger, soft breaking..." >> "${log_file}"
            ) 200>"$log_file.lock"
            log_lock_cleanup "$log_file"
        fi
        log_context "end" "$debug_value" "$log_file" "true" "st"; return 1
    elif (( count > 3 )); then
        if log_level_enabled 4; then
            log_rotate "$log_file" || return 1
            level_label=$(log_level_value 4)
            (
                flock 200
                log_line_return "$log_file"
                echo "${log_delimiter}[$(log_timestamp)]${log_delimiter}[$level_label]${log_delimiter}Infinite loop detected within the logger and soft break failed, exiting..." >> "${log_file}"
            ) 200>"$log_file.lock"
            log_lock_cleanup "$log_file"
        fi
        exit 1 # Intended to not use log_context
    fi


    # Detects which is empty and logs it
    if [[ -z "$log_level" ]]; then
        if [[ -z "$msg" ]]; then
            log_message 0 "Function '$calr_func' called the logger but did not supply a level and message."
        else
            log_message 0 "Function '$calr_func' called the logger but did not supply a level."
        fi
    elif [[ -z "$msg" ]]; then
        log_message 0 "Function '$calr_func' called the logger but did not supply a message."
    fi

    return 0
}

log_level_value() {
    # Return the text label associated with a numeric log level
    local log_level="$1"
    local debug_value="${2:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}"
    local log_file="${3:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local log_delimiter="${LOG_CUST_DELIM:-${LOGH_CUST_DELIM}}"
    local log_label
    local log_label_warn="WARNING"
    local log_label_unk="UNKNOWN"

    case "$log_level" in
        -1) log_label="$LOGH_DEV_LABEL" ;;
        0) log_label="$LOGH_DEBUG_LABEL" ;;
        1) log_label="INFO" ;;
        2) log_label="$log_label_warn" ;;
        3) log_label="ERROR" ;;
        4) log_label="CRITICAL" ;;
        *) log_label="$log_label_unk" ;;
    esac

    # Flag if unknown and try resolve
    if [[ "$log_label" == "$log_label_unk" ]]; then
        if log_level_enabled 0 "$debug_value"; then
            log_rotate "$log_file" || return 1
            (
                flock 200
                log_line_return "$log_file"
                echo "${log_delimiter}[$(log_timestamp)]${log_delimiter}[$log_label_warn]${log_delimiter}Log level captured was '$log_level' which is an unknown level." >> "${log_file}"
            ) 200>"$log_file.lock"
            log_lock_cleanup "$log_file"
            log_context "end" "$debug_value" "$log_file" "true" "st"
        fi
    fi

    echo "$log_label"
    return 0
}

log_message() {
    # Write a message to the configured log when its level is enabled
    local log_level="$1"
    local msg="$2"
    local log_file="${3:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local debug_value="${4:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}"
    local log_delimiter="${LOG_CUST_DELIM:-${LOGH_CUST_DELIM}}"
    local level_label

    # Check if the log level is enabled
    if ! log_level_enabled "$log_level" "$debug_value"; then
        return 0
    fi

    # Check mandatory variables
    log_var_guard "$log_level" "$msg" "$log_file" || return 1
    log_rotate "$log_file"
    (( $? == 0 || $? == 2 )) || return 1

    level_label=$(log_level_value "$log_level" "$debug_value" "$log_file")
    (
        flock 200
        log_line_return "$log_file"
        echo "${log_delimiter}[$(log_timestamp)]${log_delimiter}[$level_label]${log_delimiter}$msg" >> "${log_file}"
    ) 200>"$log_file.lock"
    log_lock_cleanup "$log_file"
    return 0
}

log_context() {
    # Log basic function entry and exit context
    local point="${1:-end}" # start, mid, end
    local debug_value="${2:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}"
    local log_file="${3:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local extended_trace="${4:-false}" # Optional
    local extended_trace_type="${5:-pt}" # Optional - inf, pt, st, pst, gvs, evs, all
    local cur_idx=1
    local calr_idx=2
    local standard_body cur_func cur_src calr_func calr_src calr_line

    if [[ "$extended_trace" == "false" ]]; then
        log_level_enabled 0 "$debug_value" || return 2
    elif [[ "$extended_trace" != "true" ]]; then
        log_message 3 "Extended trace request value '$extended_trace' is invalid."
        return 1
    fi

    # Set context sensitive vars
    cur_func="${FUNCNAME[$cur_idx]}"
    cur_src="$(basename "${BASH_SOURCE[$cur_idx]}")"
    calr_func="${FUNCNAME[$calr_idx]}"
    calr_src="$(basename "${BASH_SOURCE[$calr_idx]}")"
    calr_line="${BASH_LINENO[$calr_idx-1]}"
    if [[ "$cur_func" == "main" && -z "$calr_func" ]]; then
        standard_body="script ['$cur_src']."
    elif [[ "$cur_src" == "environment" ]]; then
        if [[ "$cur_src" == "environment" && "$calr_src" == "environment" ]]; then
            standard_body="sub-script [function '$cur_func'] Called by sub-script [function '$calr_func']."
        else
            standard_body="sub-script [function '$cur_func'] Called by ['$calr_src' (line $calr_line) - function '$calr_func']."
        fi
    else
        standard_body="script ['$cur_src' - function '$cur_func'] Called by ['$calr_src' (line $calr_line) - function '$calr_func']."
    fi

    # Log the context
    if [[ "$extended_trace" == "false" ]]; then
        case "$point" in
            start)
                log_message 0 "Start of $standard_body" "$log_file" "$debug_value"
                ;;
            mid)
                log_message 0 "Delayed logging, start of $standard_body" "$log_file" "$debug_value"
                ;;
            end)
                log_message 0 "End of $standard_body" "$log_file" "$debug_value"
                ;;
            *)
                log_message 3 "Invalid point value provided by '$cur_func' (line ${BASH_LINENO[0]}) to '${FUNCNAME[0]}', point value: '$point'." "$log_file" "$debug_value"
                return 1
                ;;
        esac
    else
        log_context_extended "$debug_value" "$log_file" "$extended_trace_type" "$point" "$standard_body"
        (( $? == 1 )) && return 1
    fi

    return 0
}

log_context_extended() {
    # Log extended call stack and process context for debugging
    local debug_value="${1:-${DEBUG_MODE:-${LOGH_DEBUG_MODE}}}"
    local log_file="${2:-${LOG_FILE:-${LOGH_FILE_FALLBACK}}}"
    local trace_type="${3:-pt}" # inf, pt, st, pst, gvs, evs, all
    local point="${4:-end}"
    local bs_body="$5"
    local depth_max="50"
    local redact_vars=("PASSWORD" "PASS" "SECRET" "TOKEN" "KEY" "API_KEY" "AUTH" "SSH_CLIENT" "SSH_CONNECTION")
    local redact_extra=()
    if [[ -n "${LOG_REDACT_PATTERNS:-}" ]]; then
        IFS=',' read -ra redact_extra <<< "$LOG_REDACT_PATTERNS"
        redact_vars+=("${redact_extra[@]}")
    fi
    local tt_msg redacted

    log_debug_enabled "$debug_value" || return 2
    case "$point" in
        start) ;;
        mid) point="start (delayed logging)" ;;
        end) ;;
        *)
            log_message 3 "Invalid point value provided to extended context, point value: '$point'." "$log_file" "$debug_value"
            return 1
            ;;
    esac
    case "$trace_type" in
        inf) tt_msg="Information" ;;
        pt) tt_msg="Process trace" ;;
        st) tt_msg="Stack trace" ;;
        pst) tt_msg="Process and stack trace" ;;
        gvs) tt_msg="Global variable details" ;;
        evs) tt_msg="Environment variable details" ;;
        all) tt_msg="All details" ;;
        *)
            log_message 3 "Invalid trace type '$trace_type' provided." "$log_file" "$debug_value"
            return 1
            ;;
    esac
    log_message 1 "$tt_msg requested on the current process at the $point, getting details... " "$log_file" "$debug_value"

    if [[ "$trace_type" == "inf" || "$trace_type" == "all" ]]; then
        local pid="$$"
        local proc_rtime proc_args
        proc_rtime=$(ps -p "$pid" -o etime=)
        proc_args=$(ps -p "$pid" -o args=)
        log_message 1 "Process information: PID=${pid:-Unknown}, Runtime=${proc_rtime:-Unknown}, Arguments passed: '${proc_args:-Unknown}'" "$log_file" "$debug_value"
        [[ "$trace_type" == "inf" ]] && return 0
    fi

    # Dump process trace
    if [[ "$trace_type" == "pt" || "$trace_type" == "pst" || "$trace_type" == "all" ]]; then
        local async_body=""

        if [[ -n "${TASK_ASYNC_PID:-}" ]]; then
            async_body="An async task was launched: PID=$TASK_ASYNC_PID (parent shell PID=${TASK_ASYNC_PPID:-null}), LID=${TASK_ASYNC_LID:-null}. "
        fi
        log_message 1 "The current $bs_body ${async_body}Printing current process tree..." "$log_file" "$debug_value"
        ps -ww -o pid,ppid,etime,%cpu,%mem,args --forest | column -t >> "${log_file}" || log_message 2 "Something went wrong providing the current process tree." "$log_file" "$debug_value"
    fi

    # Dump full trace and exit context
    if [[ "$trace_type" == "st" || "$trace_type" == "pst" || "$trace_type" == "all" ]]; then
        log_message 1 "Dumping stack trace up to depth level '$depth_max'." "$log_file" "$debug_value"
        (
            flock 200
            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}START STACK TRACE${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
            local cur_dpth stack_body sd_func sd_src sd_line
            for ((cur_dpth=1; cur_dpth<=depth_max; cur_dpth++)); do
                sd_func="${FUNCNAME[$cur_dpth]}"
                [[ -z "$sd_func" ]] && continue
                sd_src="$(basename "${BASH_SOURCE[$cur_dpth]}")"
                sd_line="${BASH_LINENO[$cur_dpth-1]:-NONE}"
                [[ "$sd_func" == "main" ]] && sd_func="Main script"
                [[ "$sd_src" == "environment" ]] && sd_src="Sub-script"

                log_line_return "$log_file"
                if [[ "$sd_line" == "NONE" ]]; then
                    echo "Stack[$cur_dpth] Detail ['$sd_src' - function '$sd_func']." >> "${log_file}"
                else
                    echo "Stack[$cur_dpth] Detail ['$sd_src' (line $sd_line) - function '$sd_func']." >> "${log_file}"
                fi
            done
            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}END STACK TRACE${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
        ) 200>"$log_file.lock"
        log_lock_cleanup "$log_file"
    fi

    if [[ "$trace_type" == "gvs" || "$trace_type" == "all" ]]; then
        log_message 1 "Dumping global variable details..." "$log_file" "$debug_value"
        (
            flock 200
            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}START GLOBAL VARIABLE DUMP${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
            local declaration gvar rvar
            for gvar in $(compgen -A variable | sort); do
                # Ignore specific vars completely
                case "$gvar" in
                    BASH*|EUID|PPID|UID|PWD|OLDPWD|SHELLOPTS|SHLVL|_|IFS|PS4|LS_*|COLORTERM|TERM|TEXTDOMAIN|MAIL|XDG_*|GROUPS|FUNCNAME|SSH_TTY|PIPESTATUS|tt_msg|redact_vars|log_file_bkup_1|debug_value|lcon_*|lconx_*|depth_max|bs_body|standard_body|extended_*|point )
                        continue ;;
                esac

                # Skip function bodies
                declare -F "$gvar" >/dev/null && continue
                # Skip locals
                declare -p "$gvar" 2>/dev/null | grep -q "declare \-.* local" && continue
                # Pick up globals
                declaration=$(declare -p "$gvar" 2>/dev/null)
                [[ $? -ne 0 ]] && continue

                # Sensitive check
                redacted="false"
                for rvar in "${redact_vars[@]}"; do
                    if [[ "$gvar" == *"$rvar"* ]]; then
                        log_line_return "$log_file"
                        echo "$gvar=*REDACTED*" >> "${log_file}"
                        redacted="true"
                        break
                    fi
                done
                [[ "$redacted" == "true" ]] && continue

                # Scalar variable
                if [[ "$declaration" =~ "declare --" ]]; then
                    log_line_return "$log_file"
                    printf "%s=%q\n" "$gvar" "${!gvar}" >> "${log_file}"
                # Indexed array
                elif [[ "$declaration" =~ "declare -a" ]]; then
                    echo "$gvar (indexed array):" >> "${log_file}"
                    eval "for i in \"\${!$gvar[@]}\"; do
                        log_line_return \"$log_file\"
                        printf \"  [%s]=%q\n\" \"\$i\" \"\${$gvar[\$i]}\" >> \"$log_file\"
                    done"
                # Associative array
                elif [[ "$declaration" =~ "declare -A" ]]; then
                    echo "$gvar (associative array):" >> "${log_file}"
                    eval "for i in \"\${!$gvar[@]}\"; do
                        log_line_return \"$log_file\"
                        printf \"  [%s]=%q\n\" \"\$i\" \"\${$gvar[\$i]}\" >> \"$log_file\"
                    done"
                fi
            done
            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}END GLOBAL VARIABLE DUMP${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
        ) 200>"$log_file.lock"
        log_lock_cleanup "$log_file"
    fi

    if [[ "$trace_type" == "evs" || "$trace_type" == "all" ]]; then
        log_message 1 "Dumping environment variables..." "$log_file" "$debug_value"
        (
            flock 200
            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}START ENVIRONMENT VARIABLE DUMP${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
            local evar_name evar_value rvar
            while IFS='=' read -r evar_name evar_value; do
                # Ignore specific vars completely
                case "$evar_name" in
                    BASH*|EUID|PPID|UID|PWD|OLDPWD|SHELLOPTS|SHLVL|_|IFS|PS4|LS_*|COLORTERM|TERM|TEXTDOMAIN|MAIL|XDG_*|GROUPS|FUNCNAME|SSH_TTY )
                        continue ;;
                esac

                # Skip function bodies
                declare -F "$evar_name" >/dev/null && continue

                redacted="false"
                # Sensitive check
                for rvar in "${redact_vars[@]}"; do
                    if [[ "$evar_name" == *"$rvar"* ]]; then
                        log_line_return "$log_file"
                        echo "$evar_name=*REDACTED*" >> "${log_file}"
                        redacted="true"
                        break
                    fi
                done
                [[ "$redacted" == "true" ]] && continue

                log_line_return "$log_file"
                printf "%s=%q\n" "$evar_name" "$evar_value" >> "${log_file}"
            done < <(printenv | sort)

            log_line_return "$log_file"
            echo "${LOGH_SECTION_SPLIT_FLAG}END ENVIRONMENT VARIABLE DUMP${LOGH_SECTION_SPLIT_FLAG}" >> "${log_file}"
        ) 200>"$log_file.lock"
        log_lock_cleanup "$log_file"
    fi

    log_rotate "$log_file" || return 1
    log_message 1 "$tt_msg provided successfully." "$log_file" "$debug_value"
    return 0
}

log_merger() {
    # Merge one log file into another and optionally remove the source
    local from_log_file="$1"
    local to_log_file="$2"
    local cleanup="${3:-true}"
    local ignore_head_foot="${4:-false}"
    local rc

    if [[ ! -e "$from_log_file" ]]; then
        log_message -1 "No source log file was found: $from_log_file"
        return 3
    fi
    if [[ ! -e "${to_log_file}" ]]; then
        log_message -1 "No target file was found, moving from file to to file..."
        mv "${from_log_file}" "${to_log_file}" 2>/dev/null || sudo mv "${from_log_file}" "${to_log_file}" 2>/dev/null
        [[ -e "${to_log_file}" ]] || return 1
        return 0
    fi

    (
        # Locking file to this process
        flock 200
        case "$ignore_head_foot" in
            false)
                log_line_return "$to_log_file"
                echo "${LOGH_SECTION_SPLIT_FLAG}START LOGS FROM ${from_log_file}${LOGH_SECTION_SPLIT_FLAG}" >> "${to_log_file}"
                ;;
        esac
        log_line_return "$to_log_file"
        cat "$from_log_file" >> "$to_log_file"
        rc=$?
        log_line_return "$to_log_file"
        case "$ignore_head_foot" in
            false)
                echo "${LOGH_SECTION_SPLIT_FLAG}END LOGS FROM ${from_log_file}${LOGH_SECTION_SPLIT_FLAG}" >> "${to_log_file}"
                ;;
        esac
    ) 200>"$to_log_file.lock"

    log_lock_cleanup "$to_log_file" || return 1
    (( rc != 0 )) && return $rc
    log_rotate "$to_log_file"
    (( rc == 1 )) && return $rc

    case "$cleanup" in
        true)
            rm "$from_log_file" 2>/dev/null || sudo rm "$from_log_file" || return 2
            ;;
    esac
    return 0
}

exlog_journal_available() {
    # Check that systemd journal logging is available and usable
    log_context "start"
    local err_redir
    local log_opt=false
    local log_level="${LOGGING_LEVEL:-${LOGH_LOGGING_LEVEL}}"
    local log_file="${LOG_FILE:-${LOGH_FILE_FALLBACK}}"
    log_message 0 "Checking if journalctl is enabled for logging..."
    
    (( log_level <= 0 )) && log_opt=true

    if $log_opt; then
        exec 9>>"$log_file"
    else
        exec 9>/dev/null
    fi
    
    command -v journalctl >/dev/null 2>&9
    if (( $? != 0 )); then
        log_message 0 "Journal failed the command check."
        log_context; return 1
    fi
    systemctl is-active systemd-journald >/dev/null 2>&9
    if (( $? != 0 )); then
        log_message 0 "Journal failed the active check."
        log_context; return 1
    fi
    journalctl --quiet --no-pager -n 1 >/dev/null 2>&9
    if (( $? != 0 )); then
        log_message 0 "Journal failed the logged anything check."
        log_context; return 1
    fi
    log_message -1 "Journalctl is enabled."
    log_context; return 0
}
