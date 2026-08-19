## Loading the helpers

Source all helpers:

```bash
source "/path/to/code-loft/bash/load_helpers.sh"
```

Or source only the files you require. If loading individual files, ensure their dependencies are also sourced before the functions are called.

The supplied loader uses this order:

```text
log -> task -> var -> dir -> file -> permission -> systemd -> apt -> systemd template
```

There are historical cross-dependencies between some helpers, particularly `task`, `var`, `file`, and `dir`. Bash resolves function calls at runtime, so sourcing all required files before calling the functions is sufficient.

## Requirements

The helpers target Linux and Bash. Some functions require additional utilities:

| Utility / package | Used for |
|---|---|
| Bash with nameref support (`local -n`) | Async PID arrays and several array helpers |
| GNU coreutils / common shell tools | File, directory, logging and permission operations |
| `flock` (`util-linux`) | File and log locking |
| `rsync` | `dir_sync` |
| ACL tools (`getfacl`, `setfacl`) | Permission helper ACL functions |
| `gettext-base` / `envsubst` | Template substitution |
| `gpg` | File encryption/decryption |
| `7z` | File compression |
| `dos2unix` | File line-ending conversion |
| `openssl` | Random string generation |
| `systemd` tools | Service helpers and journal checks |
| `apt`, `apt-mark`, `apt-cache`, `dpkg-query` | APT helper; Debian-family systems only |
| `sudo` | Optional privileged operations where requested |
| UTF-8 locale | Recommended because several retained call formats use the original multibyte delimiters `¦` and `¬`; a strict `C`/`POSIX` locale may split those incorrectly when used through `IFS`. |

## Global variables

Most functions take their data as arguments. The globals below are the remaining shared configuration/state values.

| Variable | Helper | Required | Default / behaviour |
|---|---|---:|---|
| `LOG_FILE` | log/task | No | Primary log path. Falls back to `LOGH_FILE_FALLBACK`. Strongly recommended when using async tasks. |
| `LOGGING_LEVEL` | log/task | No | Falls back to `LOGH_LOGGING_LEVEL` (`1`). Levels retain the original convention: dev `-1`, debug `0`, info `1`, warning `2`, error `3`, critical `4`. |
| `DEBUG_MODE` | log/task | No | Falls back to `LOGH_DEBUG_MODE` (`false`). |
| `LOG_CUST_DELIM` | log | No | Falls back to `LOGH_CUST_DELIM` (`¬`). |
| `LOG_TRANSIT_DIR` | log/task | No | Optional directory for temporary/async logs. Falls back to `LOGH_TRANSIT_DIR`; if unavailable, the primary log directory is used. |
| `LOG_REDACT_PATTERNS` | log | No | Optional comma-separated extra variable-name fragments to redact from extended variable/environment dumps. |
| `BACKUP_DIR` | file | No | Optional backup directory. Falls back to `FILEH_BACKUP_DIR`; if that is absent/not a directory, the source file directory is used. |
| `TASK_ASYNC_MAINTENANCE_MODE` | task | No | `false`. When set to a recognised true value, retains the original higher-resource async thresholds without depending on an application maintenance-mode global. |
| `TASK_ASYNC_SPRINT_MODE` | task | Internal state | Set by `task_process_load_balancer`. |
| `TASK_ASYNC_PID` | task | Output state | PID returned by the most recent `task_launch_async`. |
| `TASK_ASYNC_PPID` | task | Output state | Parent PID recorded by the most recent `task_launch_async`. |
| `TASK_ASYNC_LID` | task | Output state | Generated log/task ID from the most recent `task_launch_async`. |
| `stcttl_serv_name` | systemd template | Intentional temporary global | Set by `serv_timer_copy_template_to_local`, made visible to dynamic template substitution, then unset before the function returns. Do not convert this to a local without reviewing the template export flow. |

### Internal defaults

The logging/file helpers also define internal defaults that may be set **before sourcing** the corresponding helper:

| Variable | Default |
|---|---|
| `LOGH_FILE_FALLBACK` | `/tmp/bash_helper_fallback.log` |
| `LOGH_TRANSIT_DIR` | empty |
| `LOGH_LOGGING_LEVEL` | `1` |
| `LOGH_DEBUG_MODE` | `false` |
| `LOGH_SECTION_SPLIT_FLAG` | `~~~~~` |
| `LOGH_DEV_LABEL` | `DEV` |
| `LOGH_DEBUG_LABEL` | `DEBUG` |
| `LOGH_CUST_DELIM` | `¬` |
| `FILEH_BACKUP_DIR` | empty |

These defaults are marked `readonly` after the helper is sourced.

## Helper dependencies

| Helper | Other helper files used |
|---|---|
| `log_helper.sh` | none |
| `task_helper.sh` | log, var, file (for async log merge/search) |
| `var_helper.sh` | log, task |
| `dir_helper.sh` | log, task, var, permission |
| `file_helper.sh` | log, task, var, dir, permission |
| `permission_helper.sh` | log, task, var, dir |
| `systemd_helper.sh` | log, task, var, permission |
| `apt_helper.sh` | log, task, var, dir, file |
| `systemd_template_helper.sh` | log, task, var, file, permission, systemd |

## Logging helper

File: `helpers/log_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `log_timestamp` | `log_timestamp` | Prints the current timestamp. |
| `log_debug_enabled` | `log_debug_enabled [debug_value]` | Returns success when the supplied/default debug value is enabled. |
| `log_level_enabled` | `log_level_enabled <level> [debug_value]` | Checks the configured log threshold. |
| `log_lock_cleanup` | `log_lock_cleanup [log_file]` | Removes an unused `.lock` file when it can obtain the lock. |
| `log_line_cleaner` | `log_line_cleaner [log_file] [remove_trailing=false]` | Removes blank lines, trailing whitespace, ANSI sequences and consecutive duplicate lines. |
| `log_line_return` | `log_line_return [log_file]` | Retains the original end-of-file newline handling. |
| `log_rotate` | `log_rotate [log_file] [force_rotate=false]` | Rotates at the original ~512 MiB threshold or when forced. |
| `log_var_guard` | `log_var_guard <level> <message> [log_file]` | Internal guard against missing logger arguments and recursive logger failure. |
| `log_level_value` | `log_level_value <level> [debug_value] [log_file]` | Prints the text label for a numeric log level. |
| `log_message` | `log_message <level> <message> [log_file] [debug_value]` | Writes a formatted log record. |
| `log_context` | `log_context [point=end] [debug] [log_file] [extended=false] [trace_type=pt]` | Logs caller/function context. |
| `log_context_extended` | `log_context_extended [debug] [log_file] [trace_type=pt] [point=end] <body>` | Extended process/stack/global/environment tracing. |
| `log_merger` | `log_merger <from_log> <to_log> [cleanup=true] [ignore_head_foot=false]` | Merges logs and optionally removes the source. |
| `exlog_journal_available` | `exlog_journal_available` | Checks that `journalctl` and `systemd-journald` are usable. |

Extended variable/environment dumps redact the default fragments `PASSWORD`, `PASS`, `SECRET`, `TOKEN`, `KEY`, `API_KEY`, `AUTH`, `SSH_CLIENT`, and `SSH_CONNECTION`. Add more with `LOG_REDACT_PATTERNS="CUSTOM1,CUSTOM2"`.

## Task / command helper

File: `helpers/task_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `task_gen_random_id` | `task_gen_random_id` | Prints a six-digit random task ID. |
| `task_read_cpu_usage` | `task_read_cpu_usage` | Samples `/proc/stat` over one second and prints estimated CPU use. |
| `task_process_load_balancer` | `task_process_load_balancer <pid_array_name> <maintenance_mode>` | Applies the retained local async concurrency/CPU thresholds. First argument is a nameref array name. |
| `task_action_with_lock` | `task_action_with_lock <lock_file> <command> [args...]` | Runs a command after obtaining an exclusive lock. |
| `task_launch_async` | `task_launch_async <task_name> <pid_array_name> <function> [args...]` | Launches a function asynchronously and creates a per-task log. Outputs task metadata through `TASK_ASYNC_*`. |
| `task_wait_async` | `task_wait_async <pid_array> <label_array> <lid_array> <rc_array> [merge_logs=true]` | Waits for a batch of async functions and optionally merges their logs. Array arguments are nameref variable names. |
| `task_run_cmd` | `task_run_cmd <log_level> <echo_back> <command> [args...]` | Runs/logs commands. |
| `task_run_bscript` | `task_run_bscript <script_dir> <script_name> [args...]` | Runs a Bash script with arbitrary arguments. |
| `task_rc_check` | `task_rc_check [return_code]` | Generic success check. `0` succeeds; `2` remains the original recoverable value; other values fail. |

## Variable / array helper

File: `helpers/var_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `var_name_valid_check` | `var_name_valid_check <name>` | Validates a shell-style variable name. |
| `var_env_safety_check` | `var_env_safety_check <name> <value>` | Checks against protected environment-variable values. |
| `var_metachar_check` | `var_metachar_check <name> <value>` | Rejects the original set of risky metacharacters. |
| `var_control_char_check` | `var_control_char_check <name> <value>` | Rejects control characters. |
| `var_whitespace_check` | `var_whitespace_check <name> <value>` | Rejects whitespace-only, leading/trailing or tab/newline values. |
| `var_populated_check_single` | `var_populated_check_single <name> <value> [name|val|val_only] [checks_to_skip...]` | Population/validation entry point. Supported skip tokens remain `name_valid`, `val_white`, `val_control`, `val_meta`, `val_env`. |
| `var_populated_check_multiple` | `var_populated_check_multiple "name¦value[¦skip_name]" [...]` | Checks multiple name/value pairs. |
| `var_normalize_value` | `var_normalize_value <name> <value>` | Normalises whitespace/tabbing and prints the result. |
| `var_populated_array_check` | `var_populated_array_check <array_name> [items...]` | Checks that an array has one or more populated items. |
| `var_populated_array_expected_amount_check` | `var_populated_array_expected_amount_check <array_name> <count> [items...]` | Checks the supplied item count. |
| `var_value_match_check` | `var_value_match_check <name> <value> [match_type=exact] <conditions...>` | Compares against one or more conditions using the helper's match modes. |
| `var_value_match_grep_check` | `var_value_match_grep_check <name> <value> [match_type=exact_i] <patterns...>` | Grep-style exact/case-insensitive/contains matching. |
| `var_number_value_check_single` | `var_number_value_check_single <name> <value> [compare_type=equal] <threshold> [extra_thresholds...]` | Numeric threshold comparison. |
| `var_convert_casing` | `var_convert_casing <name> <value> <case_type>` | Prints the value converted using the existing case modes. |
| `array_modify_items` | `array_modify_items <array_name> <item> <add|remove> <unique> [items...]` | Prints the modified array contents. |
| `var_value_grep_get` | `var_value_grep_get <name> <input> [match_type=contains] [output_type=line] <patterns...>` | Searches multiline input and prints matching values/lines. |
| `array_contains_check` | `array_contains_check <array_name> <item> [items...]` | Returns success when an item is present. |
| `array_filter_by_prefix` | `array_filter_by_prefix <array_name> <prefix> [items...]` | Prints items matching a prefix. |
| `array_index_get` | `array_index_get <array_name> <item> [items...]` | Prints the matching array index. |
| `array_number_value_check` | `array_number_value_check <array_name> <compare_type> <threshold> [items...]` | Compares array length against a numeric threshold. |
| `var_generate_random_string` | `var_generate_random_string [length=48] [hex|base64]` | Generates a random string with OpenSSL. |
| `var_build_multiline_value` | `var_build_multiline_value <name> <raw_value> [line_delimiter=/nr]` | Builds and prints a multiline value using the supplied delimiter. |

## Directory helper

File: `helpers/dir_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `dir_validate_dir` | `dir_validate_dir <path> [use_sudo=false]` | Validates and prints a directory path. |
| `dir_create` | `dir_create <dir> [use_sudo=false]` | Creates a missing directory. |
| `dir_copy` | `dir_copy <source> <target> [use_sudo=false]` | Copies a directory and contents. |
| `dir_delete` | `dir_delete <dir> [use_sudo=false]` | Recursively removes a directory after validation. |
| `dir_sync` | `dir_sync <source> <target> [use_sudo=false] [delete_source=true] [sub_dirs] [include|exclude]` | Synchronises directory contents with `rsync`. |

## File helper

File: `helpers/file_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `file_check_normal` | `file_check_normal <file> [use_sudo=false] [skip_validation=false]` | Checks for a normal file. |
| `file_get_all_fuzzy_search` | `file_get_all_fuzzy_search <dir> <value> [use_sudo=false]` | Prints all fuzzy filename matches. |
| `file_get_single_fuzzy_search` | `file_get_single_fuzzy_search <dir> <value> [use_sudo=false]` | Prints one fuzzy filename match and fails on ambiguous results. |
| `file_get_contents` | `file_get_contents <file> [use_sudo=false] [regular_file=true]` | Prints file contents. |
| `file_update_general_config` | `file_update_general_config <path> <file> <key> <source_content> [separator='='] [only_add=false] [sudo=false] [backup=false] [file_content]` | Updates a key/value style configuration file. |
| `lcl_file_update_project_config_locked` | internal | Locked implementation used by `file_update_project_config`; not intended as the normal entry point. |
| `file_update_project_config` | `file_update_project_config <path> <file> <key> <source_content> [only_add=false] [backup=true] [sudo=false] [file_content]` | Locked project/config-file updater. |
| `file_copy_to` | `file_copy_to <src_dir> <file> <dest_dir> [new_name] [sudo=false] [regular=true] [preserve=false]` | Copies a file and validates the result. |
| `file_copy_to_with_vars` | `file_copy_to_with_vars <template_dir> <dest_file> <dest_dir> <sudo> [variable_names...]` | Uses `<dest-base>.template`, exports the named variables in a subshell, runs `envsubst`, then writes the destination. |
| `file_move_to` | `file_move_to <src_dir> <file> <dest_dir> [new_name] [sudo=false] [skip_check=false]` | Moves/renames a file. |
| `file_create_blank` | `file_create_blank <file> <path> [sudo=false]` | Creates an empty file. |
| `file_validate_contents_match` | `file_validate_contents_match <file> <expected_content> [sudo=false]` | Compares SHA-256 checksums. |
| `file_replace_contents` | `file_replace_contents <file> <new_content> [sudo=false] [skip_check=false]` | Replaces the file contents. |
| `file_remove` | `file_remove <file> [sudo=false]` | Removes a file. |
| `file_convert_to_unix` | `file_convert_to_unix <dir> <extension> [extensions...]` | Runs `dos2unix` over matching extensions. |
| `file_manage_backup` | `file_manage_backup [take|restore|remove] <dir> <file> [sudo=false]` | Uses `BACKUP_DIR`/`FILEH_BACKUP_DIR` when available, otherwise the source directory. |
| `file_encrypt` | `file_encrypt <path> <file> [sudo=false]` | Encrypts to `<file>.gpg`. |
| `file_decrypt` | `file_decrypt <path> <file.gpg> <secure> [sudo=false]` | Decrypts a GPG file using the retained secure-mode handling. |
| `file_compress` | `file_compress <file> [sudo=false]` | Compresses to `<file>.7z`. |

## Permission helper

File: `helpers/permission_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `pi_check_target_exists` | `pi_check_target_exists <path> [sudo=false] [exclude_invalid=false]` | Checks that a target exists. |
| `pi_get_target_owner` | `pi_get_target_owner <path> [sudo=false]` | Prints the owner. |
| `pi_update_target_acl_perms` | `pi_update_target_acl_perms <path> <principal> <perms> [group|user] [default=false] [sudo=false]` | Adds/updates ACL permissions. |
| `pi_remove_target_acl_perms` | `pi_remove_target_acl_perms <path> <principal> [group|user] [sudo=false]` | Removes a principal ACL. |
| `pi_clear_target_acl_perms` | `pi_clear_target_acl_perms <path> [sudo=false] [recursive=false]` | Clears ACL permissions while retaining owner permissions. |
| `pi_set_target_owner` | `pi_set_target_owner <path> <owner> [sudo=false]` | Changes owner after validation. |
| `pi_bits_to_rwx` | `pi_bits_to_rwx <octal_digit>` | Converts an octal permission digit to `rwx` form. |
| `pi_resolve_effective_perms` | `pi_resolve_effective_perms <path> <entity> [minimum_check=false] [sudo=false]` | Resolves effective permissions from ACL/mode information. |
| `pi_user_has_perm` | `pi_user_has_perm <path> <user> <perm> [minimum_check=false] [sudo=false]` | Checks a user's effective permission. |
| `pi_wg_has_perm` | `pi_wg_has_perm <path> <group> <perm> [sudo=false]` | Checks group ACL permission. |
| `pi_check_tree_search_perms` | `pi_check_tree_search_perms <target> <user> [sudo=false]` | Checks search/execute permission through the path tree. |
| `pi_get_current_user` | `pi_get_current_user` | Prints the effective current user. |
| `pi_check_user_access` | `pi_check_user_access <target> <user> <read|write|execute> [sudo=false]` | High-level access check for a specified user. |
| `pi_check_current_user_access` | `pi_check_current_user_access <target> <read|write|execute> [sudo=false]` | High-level access check for the current user. |

## systemd helper

File: `helpers/systemd_helper.sh`

These are systemd-specific rather than a portable service abstraction.

| Function | Usage | Notes |
|---|---|---|
| `service_file_is_active_check` | `service_file_is_active_check <name> [service|timer]` | Checks `systemctl is-active`. |
| `service_verify_file` | `service_verify_file <name> <path>` | Validates a unit with `systemd-analyze verify`. |
| `service_toggle_file` | `service_toggle_file <name> [service|timer] [enable|disable]` | Enables/disables a unit. |
| `service_reload` | `service_reload <service> [grace_seconds=5]` | Reloads a service, starting it first if inactive. |
| `service_start_file` | `service_start_file <name> [service|timer] [grace_seconds=5] [skip_running_validation=false]` | Starts a unit if required and optionally validates it became active. |

## APT helper

File: `helpers/apt_helper.sh`

This helper is intentionally Debian/APT-specific.

| Function | Usage | Notes |
|---|---|---|
| `software_rc_check` | `software_rc_check [return_code]` | Handles APT-helper-specific status codes: `20` not installed, `21` wrong version, `22` installed. |
| `software_freeze_check` | `software_freeze_check <package> <display_name>` | Checks `apt-mark showhold`. |
| `software_installed_check` | `software_installed_check <package> <display_name> [installed_packages] [version]` | Checks installation and optional version. Returns status `20`/`21` where applicable. |
| `software_freeze_toggle` | `software_freeze_toggle <package> <display_name> <true|false> [installed_packages]` | Holds/unholds the package version. |
| `software_get_latest_ver` | `software_get_latest_ver <package> <display_name> <version_prefix>` | Prints latest matching APT version. |
| `software_install` | `software_install <package> <display_name> [installed_packages] [freeze=false] [version_prefix]` | Installs through APT and optionally holds the result. |
| `software_install_modules` | `software_install_modules <package> <display_name> [installed_packages] <module...>` | Installs additional packages/modules after checking the parent software. |
| `software_auto_cleanup` | `software_auto_cleanup` | Runs `apt autoremove -y`. |
| `software_remove` | `software_remove <package> [display_name] [installed_packages] [related_dirs] [related_files] [sudo=true] [purge_name]` | Unholds, purges and optionally removes related files/directories. Related path lists retain the original `¬` delimiter. |
| `software_refresh_repo` | `software_refresh_repo` | Runs `apt update -y`. |

## systemd template helper

File: `helpers/systemd_template_helper.sh`

| Function | Usage | Notes |
|---|---|---|
| `serv_timer_copy_template_to_local` | `serv_timer_copy_template_to_local <timer_template_dir> <service_name> <dest_dir> [extra_variable_names...]` | Looks for the associated timer template, substitutes values and prints the timer filename when created. `stcttl_serv_name` is intentionally global during this operation. |
| `serv_copy_template_to_local` | `serv_copy_template_to_local <service_template_dir> <service_name> <dest_dir> <timer_template_dir> [extra_variable_names...]` | Installs a service template, optionally installs its timer, verifies and enables/starts the appropriate unit. |

## Return-code convention

Most helpers use normal shell return semantics (`0` success, non-zero failure) and commonly call `task_rc_check` immediately after another helper.

## License

Unless stated otherwise, code in this repository is licensed under the **GNU General Public License v3.0 only** (`GPL-3.0-only`). See `LICENSE` for the full licence text.

Commercial use, modification and redistribution are welcome under the terms of GPLv3. Please retain the licence and source attribution when reusing code from `code-loft`; distributed modified versions remain subject to the GPLv3 source and licensing requirements.
