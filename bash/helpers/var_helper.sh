#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Generic variable helper

var_name_valid_check() {
    # Check whether a supplied value is a valid shell variable name
    log_context "start"
    local var_name="$1"

    if [[ -z $var_name ]]; then
        log_message 0 "Variable name is empty."
        log_context; return 1
    fi
    if ! [[ $var_name =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]]; then
        log_message 0 "Variable name '$var_name' is not valid."
        log_context; return 1
    fi

    log_message -1 "Variable name '$var_name' is valid."
    log_context; return 0
}

var_env_safety_check() {
    # Check a value against environment-sensitive unsafe values
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local -a prot_vals=(PATH LD_PRELOAD LD_LIBRARY_PATH IFS SHELL)

    local protected
    for protected in "${prot_vals[@]}"; do
        if [[ $var_val == "$protected" ]]; then
            log_message 0 "Variable '$var_name' is protected and cannot be set through this function."
            log_context; return 1
        fi
    done

    log_message -1 "Variable '$var_name' has passed the environment variable safety check."
    log_context; return 0
}

var_metachar_check() {
    # Check whether a value contains shell metacharacters
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local metachar_vals='[&|;<>(){}*?[\]$`~"]'

    # Check if value contains any risky metacharacters
    if [[ $var_val =~ $metachar_vals ]]; then
        log_message 0 "Variable '$var_name' value contains shell metacharacters."
        log_context; return 1
    fi

    log_message -1 "Variable '$var_name' has passed the metacharacter check."
    log_context; return 0
}

var_control_char_check() {
    # Check whether a value contains control characters
    log_context "start"
    local var_name="$1"
    local var_val="$2"

    # Check is value contains control characters
    if [[ $var_val =~ [[:cntrl:]] ]]; then
        log_message 0 "Variable '$var_name' value contains control characters."
        log_context; return 1
    fi

    log_message -1 "Variable '$var_name' has passed the control character check."
    log_context; return 0
}

var_whitespace_check() {
    # Check whether a value contains disallowed whitespace
    log_context "start"
    local var_name="$1"
    local var_val="$2"

    # Only whitespace
    if [[ $var_val =~ ^[[:space:]]*$ ]]; then
        log_message 0 "Variable '$var_name' is only whitespaces."
        log_context; return 1
    fi
    # Leading whitespace
    if [[ $var_val =~ ^[[:space:]]+ ]]; then
        log_message 0 "Variable '$var_name' value starts with a whitespace."
        log_context; return 1
    fi
    # Trailing whitespace
    if [[ $var_val =~ [[:space:]]+$ ]]; then
        log_message 0 "Variable '$var_name' value ends with a whitespace."
        log_context; return 1
    fi

    log_message -1 "Variable '$var_name' passed the whitespace check."
    log_context; return 0
}

var_populated_check_single() {
    # Validate that a single variable is populated and meets the requested checks
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local var_check_type="${3:-val}" # name, val, val_only
    local argc=$#
    shift 3
    local checks_to_skip=()
    local chk_val_white=true
    local chk_val_control=true
    local chk_val_meta=true
    local chk_val_env=true
    local norm_val check

    if (( argc > 3 )); then
        checks_to_skip=( "$@" )
        for check in "${checks_to_skip[@]}"; do
            log_message -1 "Check to skip provided: $check"
            case "$check" in
                name_valid) ;;
                val_white) chk_val_white=false ;;
                val_control) chk_val_control=false ;;
                val_meta) chk_val_meta=false ;;
                val_env) chk_val_env=false ;;
                *)
                    log_message 2 "Invalid skip check '$check' was passed into the populated checker."
                    ;;
            esac
        done
    else
        checks_to_skip+=( name_valid )
    fi

    # Check name and value are valid values
    if [[ $var_check_type != "val_only" ]]; then
        log_message 0 "Checking variable name is valid..."
        var_name_valid_check "$var_name"
        if ! task_rc_check; then
            log_message -1 "Variable name was confirmed invalid: $var_name"
            log_context; return 1
        fi
    fi

    if [[ $var_check_type != "name" ]]; then
        log_message 0 "Checking variable '$var_name' value is populated..."
        if [[ -z $var_val ]]; then
            log_message -1 "Variable '$var_name' value was confirmed empty."
            log_context; return 1
        fi

        if [[ $var_val != true && $var_val != false && $var_val != enable && $var_val != disable && ! $var_val =~ ^[0-9]+$ ]]; then
            if $chk_val_white; then
                var_whitespace_check "$var_name" "$var_val"
                if ! task_rc_check; then
                    log_context; return 1
                fi
            fi

            norm_val="${var_val,,}"
            norm_val="${norm_val#"${norm_val%%[![:space:]]*}"}" # trim leading
            norm_val="${norm_val%"${norm_val##*[![:space:]]}"}" # trim trailing
            if $chk_val_control; then
                var_control_char_check "$var_name" "$norm_val"
                if ! task_rc_check; then
                    log_context; return 1
                fi
            fi
            if $chk_val_meta; then
                var_metachar_check "$var_name" "$var_val"
                if ! task_rc_check; then
                    log_context; return 1
                fi
            fi
            if $chk_val_env; then
                var_env_safety_check "$var_name" "$var_val"
                if ! task_rc_check; then
                    log_context; return 1
                fi
            fi
        fi
    fi

    if [[ $var_check_type == "name" ]]; then
        log_message -1 "Variable name '$var_name' was confirmed as populated and valid."
    else
        log_message -1 "Variable '$var_name' value was confirmed as populated and valid: '$var_val'"
    fi

    log_context; return 0
}
var_populated_check_multiple() {
    # Validate multiple supplied variables in one call
    log_context "start"
    local count=0
    local fail_count=0
    local delimiter="¦"
    local nv_pair var_name var_val skip_name

    if (( $# == 0 )); then
        log_message 2 "No value pairs were provided to check."
        log_context; return 1
    fi

    # For each pair, split and pass to populated single check
    for nv_pair in "$@"; do
        ((count++))
        if [[ $nv_pair != *"$delimiter"* ]]; then
            log_message 2 "Malformed variable pair 'var_${count}' was detected, skipping..."
            log_message -1 "Variable pair¦value: $nv_pair"
            ((fail_count++))
            continue
        fi
        IFS="$delimiter" read -r var_name var_val skip_name <<< "$nv_pair"
        skip_name="${skip_name:-true}"

        case $skip_name in
            true)
                var_populated_check_single "$var_name" "$var_val" "val_only"
                ;;
            false)
                var_populated_check_single "$var_name" "$var_val"
                ;;
            *)
                log_message 3 "An invalid value for skip_name was provided on variable 'var_{$count}'."
                ((fail_count++))
                continue
                ;;
        esac
        if ! task_rc_check; then
            ((fail_count++))
        fi
    done

    if (( fail_count > 0 )); then
        if (( fail_count > 1 )); then
            log_message 0 "Some variables are invalid: $fail_count/$count."
        elif (( fail_count == 1 )); then
            log_message 0 "One variable out of $count is invalid."
        else
            log_message 3 "One or more variables were flagged as invalid but failed to capture the count."
        fi
        log_context; return 1
    fi

    log_message -1 "Variables were all confirmed as valid."
    log_context; return 0
}

var_normalize_value() {
    # Normalize spacing and tab characters in a value
    log_context "start"
    local var_name="$1"
    local raw_val="$2"
    local norm_val
    log_message 0 "Normalizing variable '$var_name' value..."

    var_populated_check_single "$var_name" "$var_name" "name"
    if ! task_rc_check; then
        log_message 2 "Mandatory variable '$var_name' has an invalid name."
        log_context; return 1
    fi

    if [[ -z $raw_val ]]; then
        log_message 0 "Variable '$var_name' is empty, nothing to normalize."
        log_context; return 1
    fi
    norm_val="${raw_val//$'\t'/}" # change tabs to spaces
    norm_val="${norm_val//  / }" # collapse double spacing (run twice)
    norm_val="${norm_val//  / }"
    norm_val="${norm_val#"${norm_val%%[![:space:]]*}"}" # trim leading
    norm_val="${norm_val%"${norm_val##*[![:space:]]}"}" # trim trailing
    if [[ -z $norm_val ]]; then
        log_message 2 "Normalized value for variable '$var_name' is now an empty value."
        log_context; return 1
    fi

    log_message -1 "Returning normalized variable '$var_name' value: $norm_val"
    echo "$norm_val"
    log_context; return 0
}

var_populated_array_check() {
    # Check that an array name is valid and the supplied array has items
    log_context "start"
    local arr_name="$1"
    shift 1
    local arr_items=( "$@" )

    # Check variables are in an expected state
    var_populated_check_single "$arr_name" "$arr_name" "name"
    if ! task_rc_check; then
        log_message 2 "Mandatory array name value is invalid."
        log_context; return 1
    fi

    if (( ${#arr_items[@]} == 0 )); then
        log_message 0 "Variable array '$arr_name' is empty."
        log_context; return 1
    fi

    log_message -1 "Variable array '$arr_name' was confirmed populated"
    log_context; return 0
}

var_populated_array_expected_amount_check() {
    # Check that an array contains the expected number of items
    log_context "start"
    local arr_name="$1"
    local expected_amt="$2"
    shift 2
    local arr_items=( "$@" )

    var_populated_check_single "expected_amt" "$expected_amt" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory expected amount value is invalid."
        log_context; return 1
    fi
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    local actual_amt=${#arr_items[@]}

    if (( actual_amt == expected_amt )); then
        log_message -1 "Array '$arr_name' has the expected '$expected_amt' item(s)."
        log_context; return 0
    fi
    if (( actual_amt > expected_amt )); then
        log_message 0 "Array '$arr_name' has more items than '$expected_amt'."
        log_context; return 1
    fi

    log_message 0 "Array '$arr_name' has less items than '$expected_amt'."
    log_context; return 1
}

var_value_match_check() {
    # Compare a value against one or more conditions using the requested match type
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local match_type="${3:-exact}"
    shift 3
    local conditions=( "$@" )
    local condition_string="${conditions[@]}"

    # Check variables are in an expected state
    var_populated_check_single "$var_name" "$var_val"
    if ! task_rc_check; then
        log_message 0 "Mandatory variable '$var_name' is invalid."
        log_context; return 1
    fi
    var_populated_array_check "conditions" "${conditions[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message -1 "Checking if variable '$var_name' value '$var_val' is an '$match_type' match for the following conditions: ${condition_string}"
    # For each condition, check value against the match type
    local condition
    for condition in "${conditions[@]}"; do
        case $match_type in
            exact)
                if [[ $var_val == "$condition" ]]; then
                    log_message -1 "Variable '$var_name' value '$var_val' was confirmed a match for type '$match_type' to value '$condition'."
                    log_context; return 0
                fi
                ;;
            regex)
                if [[ $var_val =~ $condition ]]; then
                    log_message -1 "Variable '$var_name' value '$var_val' was confirmed a match for type '$match_type' to value '$condition'."
                    log_context; return 0
                fi
                ;;
            func)
                if "$condition" "$var_val"; then
                    log_message -1 "Variable '$var_name' value '$var_val' was confirmed a match for type '$match_type' to value '$condition'."
                    log_context; return 0
                fi
                ;;
            *)
                log_message 3 "Match type '$match_type' is not valid."
                log_context; return 1
                ;;
        esac
    done

    log_message 0 "Variable '$var_name' value was confirmed not a match for type '$match_type'."
    log_context; return 1
}

var_value_match_grep_check() {
    # Compare a normalized value against grep-style patterns
    log_context "start"
    local var_name="$1"
    local var_val_raw="$2"
    local match_type="${3:-exact_i}" # exact, exact_i, contains
    shift 3
    local patterns=( "$@" )
    local norm_var_val pattern pattern_raw

    # Check variables are in an expected state
    var_populated_array_check "patterns" "${patterns[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    norm_var_val=$(var_normalize_value "$var_name" "$var_val_raw")
    if ! task_rc_check; then
        log_context; return 1
    fi

    # For each condition, check value against the grep match type
    for pattern_raw in "${patterns[@]}"; do
        pattern=$(var_normalize_value "pattern_raw" "$pattern_raw")
        if ! task_rc_check; then
            log_message 2 "Skipping pattern value '$pattern' as invalid value."
            continue
        fi

        case $match_type in
            exact)
                if grep -qE "^$pattern$" <<< "$norm_var_val"; then
                    log_message -1 "Variable '$var_name' value '$norm_var_val' was confirmed a match for type '$match_type' to value '$pattern'."
                    log_context; return 0
                fi
                ;;
            exact_i)
                if grep -qiE "^$pattern$" <<< "$norm_var_val"; then
                    log_message -1 "Variable '$var_name' value '$norm_var_val' was confirmed a match for type '$match_type' to value '$pattern'."
                    log_context; return 0
                fi
                ;;
            contains)
                if grep -qiF "$pattern" <<< "$norm_var_val"; then
                    log_message -1 "Variable '$var_name' value '$norm_var_val' was confirmed a match for type '$match_type' to value '$pattern'."
                    log_context; return 0
                fi
                ;;
            *)
                log_message 3 "Invalid grep match type '$match_type'."
                log_context; return 1
                ;;
        esac
    done

    log_message 0 "No grep match was found for variable '$var_name' value using type '$match_type'."
    log_context; return 1
}

var_number_value_check_single() {
    # Compare a numeric value against a threshold
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local compare_type="${3:-equal}" # equal, equal_greater, equal_lesser, greater, lesser
    local threshold_val="$4"

    var_populated_check_multiple "$var_name¦$var_val¦false" "threshold_val¦$threshold_val"
    if ! task_rc_check; then
        log_message 0 "One or more mandatory variables are invalid."
        log_context; return 1
    fi

    case $compare_type in
        equal)
            if ! (( var_val == threshold_val )); then
                log_message 0 "Variable '$var_name' value does not match for comparison type '$compare_type'."
                log_context; return 1
            fi
            ;;
        equal_greater)
            if ! (( var_val >= threshold_val )); then
                log_message 0 "Variable '$var_name' value does not match for comparison type '$compare_type'."
                log_context; return 1
            fi
            ;;
        equal_lesser)
            if ! (( var_val <= threshold_val )); then
                log_message 0 "Variable '$var_name' value does not match for comparison type '$compare_type'."
                log_context; return 1
            fi
            ;;
        greater)
            if ! (( var_val > threshold_val )); then
                log_message 0 "Variable '$var_name' value does not match for comparison type '$compare_type'."
                log_context; return 1
            fi
            ;;
        lesser)
            if ! (( var_val < threshold_val )); then
                log_message 0 "Variable '$var_name' value does not match for comparison type '$compare_type'."
                log_context; return 1
            fi
            ;;
        *)
            log_message 3 "Invalid comparison type '$compare_type'."
            log_context; return 1
            ;;
    esac

    log_message -1 "Variable '$var_name' value '$var_val' matches comparison type '$compare_type' with threshold value '$threshold_val'."
    log_context; return 0
}

var_convert_casing() {
    # Convert a value to upper or lower case
    log_context "start"
    local var_name="$1"
    local var_val="$2"
    local case_type="$3"
    local case_val=""
    log_message 0 "Converting variable '$var_name' value to case type '$case_type'..."

    # Check variables are in an expected state
    var_populated_check_single "$var_name" "$var_val"
    if ! task_rc_check; then
        log_message 2 "Mandatory variable '$var_name' is invalid."
        log_context; return 1
    fi

    var_value_match_check "$var_name" "$case_type" "exact" "upper" "lower"
    if ! task_rc_check; then
        log_message 3 "Case type '$case_type' is invalid."
        log_context; return 1
    fi

    case "$case_type" in
        upper) case_val="${var_val^^}" ;;
        lower) case_val="${var_val,,}" ;;
    esac

    log_message -1 "Converted value to '$case_type' case."
    printf '%s\n' "$case_val"
    log_context; return 0
}

array_modify_items() {
    # Add or remove an item from an array with optional uniqueness handling
    log_context "start"
    local arr_name="$1"
    local item_val="$2"
    local item_action="$3" # add, remove
    local item_unique="$4" # true, false
    shift 4
    local arr_items=( "$@" )
    local arr_out=()
    local exists="false"
    local in_count=0
    local out_count=0
    local item

    # Check variables are in an expected state
    var_populated_check_single "item_val" "$item_val" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory variable value '$item_val' is invalid, returning input array."
        printf '%s\n' "${arr_items[@]}"
        log_context; return 1
    fi

    var_value_match_check "item_action" "$item_action" "exact" "add" "remove"
    if ! task_rc_check; then
        log_message 2 "Returning input array as action '$item_action' is invalid."
        printf '%s\n' "${arr_items[@]}"
        log_context; return 1
    fi

    var_value_match_check "item_unique" "$item_unique" "exact" "true" "false"
    if ! task_rc_check; then
        log_message 2 "Returning input array as unique flag value '$item_unique' is invalid."
        printf '%s\n' "${arr_items[@]}"
        log_context; return 1
    fi

    # Check if array is empty when sending request
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        case "$item_action" in 
            add)
                log_message -1 "Returning a new array with item '$item_val' in it as input array was empty."
                arr_out+=("$item_val")
                printf '%s\n' "${arr_out[@]}"
                log_context; return 0
                ;;
        esac
        log_message -1 "Returning input array as array is already empty."
        printf '%s\n' "${arr_items[@]}"
        log_context; return 0
    fi
    in_count="${#arr_items[@]}"

    # Add block
    case "$item_action" in 
        add)
            if [[ $item_unique == "true" ]]; then
                for item in "${arr_items[@]}"; do
                    if var_value_match_check "item_val" "$item_val" "exact" "$item"; then
                        log_message -1 "Returning input array as item '$item_val' already exists."
                        printf '%s\n' "${arr_items[@]}"
                        log_context; return 0
                    fi
                done
            fi

            out_count=$(( in_count + 1 ))
            arr_out+=( "$item_val" )
            log_message 0 "Added item '$item_val' to the temp array..."
            arr_out+=( "${arr_items[@]}" )

            log_message 0 "Returned $out_count item(s) in array '$arr_name', started with $in_count."
            printf '%s\n' "${arr_out[@]}"
            log_context; return 0
            ;;
    esac

    # Remove block
    for item in "${arr_items[@]}"; do
        if var_value_match_check "item_val" "$item_val" "exact" "$item"; then
            log_message 0 "Item '$item' matched unwanted value, skipping..."
            exists="true"
            continue
        fi
        ((out_count++))
        arr_out+=( "$item" )
    done

    if [[ $exists == "true" ]]; then
        log_message 0 "Removed item '$item_val' from array '$arr_name', returning $out_count item(s), started with $in_count."
    else
        log_message 0 "Returning $out_count item(s) to array '$arr_name', started with $in_count."
    fi

    printf '%s\n' "${arr_out[@]}"
    log_context; return 0
}

var_value_grep_get() {
    # Search multiline input for matching patterns and return lines or values
    log_context "start"
    local var_name="$1"
    local input="$2"
    local match_type="${3:-contains}" # exact, exact_i, contains
    local output_type="${4:-line}" # value or line
    shift 4
    local patterns=( "$@" )
    local arr_out=()
    local line_num=0
    local max_lines=10000
    local line result

    # Check variables are in an expected state
    var_populated_check_single "input" "$input" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory input value is invalid."
        log_context; return 1
    fi

    var_value_match_check "output_type" "$output_type" "exact" "value" "line"
    if ! task_rc_check; then
        log_message 2 "Output type '$output_type' is invalid."
        log_context; return 1
    fi

    # Cycle each line
    while IFS= read -r line || [[ -n $line ]]; do
        ((line_num++))
        # Avoid infinite loop
        if (( line_num > max_lines )); then
            log_message 2 "Line scan is being aborted, line number exceeded the max line limit of '$max_lines'."
            break
        fi

        if var_value_match_grep_check "${var_name}-line" "$line" "$match_type" "${patterns[@]}"; then
            log_message -1 "Matched on line number '$line_num': $line"
            if [[ $output_type == "value" ]]; then
                mapfile -t result < <(array_modify_items "arr_out" "$line" "add" "false")
                if ! task_rc_check; then
                    log_context; return 1
                fi
                arr_out=("${result[@]}")
            else
                mapfile -t result < <(array_modify_items "arr_out" "$line_num" "add" "false")
                if ! task_rc_check; then
                    log_context; return 1
                fi
                arr_out=("${result[@]}")
            fi
        fi
    done <<< "$input"

    var_populated_array_check "arr_out" "${arr_out[@]}"
    if ! task_rc_check; then
        log_message 0 "No matching line found, total lines checked: '$line_num'."
        log_context; return 1
    fi

    log_message -1 "Array '$var_name' has been populated with the output type '$output_type' results."
    printf '%s\n' "${arr_out[@]}"
    log_context; return 0
}

array_contains_check() {
    # Check whether an array contains a supplied value
    log_context "start"
    local arr_name="$1"
    local item_val="$2"
    shift 2
    local arr_items=("$@")
    local item

    # Check variables are in an expected state
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    # For each item in the array, check the item against the defined one
    for item in "${arr_items[@]}"; do
        if var_value_match_check "item_val" "$item_val" "exact" "$item"; then
            log_message -1 "Item '$item_val' is in array '$arr_name'."
            log_context; return 0
        fi
    done

    log_message 0 "Item '$item_val' does not exist in array '$arr_name'."
    log_context; return 1
}

array_filter_by_prefix() {
    # Return array items that start with a supplied prefix
    log_context "start"
    local arr_name="$1"
    local prefix="$2"
    shift 2
    local arr_items=( "$@" )
    local arr_out=()
    local item

    # Check variables are in an expected state
    var_populated_check_single "prefix" "$prefix" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory prefix value is invalid."
        log_context; return 1
    fi
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    # For each item in the array, check the item against the defined one
    for item in "${arr_items[@]}"; do
        if [[ "$item" == "$prefix"* ]]; then
            log_message 0 "Adding item '$item' to a temp array as matches prefix '$prefix'."
            arr_out+=( "$item" )
        fi
    done

    var_populated_array_check "arr_out" "${arr_out[@]}"
    if ! task_rc_check; then
        log_message 0 "Array '$arr_name' has filtered against prefix '$prefix' and has no results."
        log_context; return 1
    fi

    log_message -1 "Array '$arr_name' has been populated with the results from prefix '$prefix'."
    printf '%s\n' "${arr_out[@]}"
    log_context; return 0
}

array_filter_by_suffix () {
    # Return array items that end with a supplied suffix
    log_context "start"
    local arr_name="$1"
    local suffix="$2"
    shift 2
    local arr_items=( "$@" )
    local arr_out=()
    local item

    # Check variables are in an expected state
    var_populated_check_single "suffix" "$suffix" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory suffix value is invalid."
        log_context; return 1
    fi
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    # For each item in the array, check the item against the defined one
    for item in "${arr_items[@]}"; do
        if [[ "$item" == *"$suffix" ]]; then
            log_message 0 "Adding item '$item' to a temp array as matches suffix '$suffix'."
            arr_out+=("$item")
        fi
    done

    var_populated_array_check "arr_out" "${arr_out[@]}"
    if ! task_rc_check; then
        log_message 0 "Array '$arr_name' has filtered against suffix '$suffix' and has no results."
        log_context; return 1
    fi

    log_message -1 "Array '$arr_name' has been populated with the results from suffix '$suffix'."
    printf '%s\n' "${arr_out[@]}"
    log_context; return 0
}

array_index_get() {
    # Return the index of a supplied value within an array
    log_context "start"
    local arr_name="$1"
    local item_val="$2"
    shift 2
    local arr_items=( "$@" )
    local idx

    # Check variables are in an expected state
    var_populated_check_single "item_val" "$item_val" "val_only"
    if ! task_rc_check; then
        log_message 2 "Mandatory item value is invalid."
        log_context; return 1
    fi
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    # For each item in the array, check the item against the defined one
    for idx in "${!arr_items[@]}"; do
        if var_value_match_check "$arr_name" "${arr_items[$idx]}" "exact" "$item_val"; then
            printf '%s\n' "$idx"
            log_message -1 "Item '$item_val' was found with an index '$idx' in array '$arr_name'."
            log_context; return 0
        fi
    done

    log_message 0 "Item '$item_val' was not found in array '$arr_name'."
    log_context; return 1
}

array_number_value_check() {
    # Compare an array item count against a numeric threshold
    log_context "start"
    local arr_name="$1"
    local compare_type="$2"
    local threshold_val="$3"
    shift 3
    local arr_items=("$@")
    local item_count=0

    var_populated_check_multiple "compare_type¦$compare_type" "threshold_val¦$threshold_val"
    if ! task_rc_check; then
        log_message 2 "One or more mandatory variables are invalid."
        log_context; return 1
    fi
    var_populated_array_check "$arr_name" "${arr_items[@]}"
    if ! task_rc_check; then
        log_context; return 1
    fi

    item_count=${#arr_items[@]}
    var_number_value_check_single "$arr_name" "$item_count" "$compare_type" "$threshold_val"
    if ! task_rc_check; then
        log_context; return 1
    fi

    log_message -1 "Array '$arr_name' item count '$item_count' matches comparison type '$compare_type' with threshold value '$threshold_val'."
    log_context; return 0
}

var_generate_random_string() {
    # Generate a random Base64 or hexadecimal string using OpenSSL
    log_context "start"
    local length="${1:-48}"
    local type="${2:-base64}" # hex, base64
    local result=""

    log_message 0 "Generating a random '$type' string..."
    var_number_value_check_single "length" "$length" "greater" "0"
    if ! task_rc_check; then
        log_message 2 "Length '$length' is invalid."
        log_context; return 1
    fi

    var_value_match_check "type" "$type" "exact" "base64" "hex"
    if ! task_rc_check; then
        log_message 3 "Type '$type' is an invalid type."
        log_context; return 1
    fi

    result=$(openssl rand -${type} "$length" | tr -dc 'A-Za-z0-9')
    if ! task_rc_check; then
        log_message 3 "Something went wrong generating a random string using '$type'."
        log_context; return 1
    fi

    log_message -1 "Returning random string '$result'."
    printf '%s\n' "$result"
    log_context; return 0
}

var_build_multiline_value() {
    # Build a multiline value by replacing a configured line-break delimiter
    log_context "start"
    local var_name="$1"
    local var_value_raw="$2"
    local var_line_br_delim="${3:-/nr}"
    local var_mline_value
    log_message 0 "Building multi-line value for variable '$var_name'..."

    var_populated_check_single "var_name" "$var_name" "name"
    if ! task_rc_check; then
        log_message 3 "Mandatory variable name is invalid."
        log_context; return 1
    fi

    if [[ -z "$var_value_raw" ]]; then
        log_message 3 "Mandatory variable value is invalid."
        log_context; return 1
    fi
    log_message -1 "Raw variable '$var_name' value provided: $var_value_raw"

    var_mline_value="${var_value_raw//${var_line_br_delim}/$'\n'}"

    if [[ -z "$var_mline_value" ]]; then
        log_message 3 "Failed to generate a multi-line value for variable '$var_name'."
        log_context; return 1
    fi

    log_message -1 "Built and returning multi-line value: $var_mline_value"
    printf '%s\n' "$var_mline_value"
    log_context; return 0
}
