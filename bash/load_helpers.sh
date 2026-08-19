#!/bin/bash
# Part of redflubber/code-loft
# SPDX-License-Identifier: GPL-3.0-only
# Load all generic helper functions

_bash_helpers_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${_bash_helpers_dir}/helpers/log_helper.sh"
source "${_bash_helpers_dir}/helpers/task_helper.sh"
source "${_bash_helpers_dir}/helpers/var_helper.sh"
source "${_bash_helpers_dir}/helpers/dir_helper.sh"
source "${_bash_helpers_dir}/helpers/file_helper.sh"
source "${_bash_helpers_dir}/helpers/permission_helper.sh"
source "${_bash_helpers_dir}/helpers/systemd_helper.sh"
source "${_bash_helpers_dir}/helpers/apt_helper.sh"
source "${_bash_helpers_dir}/helpers/systemd_template_helper.sh"

unset _bash_helpers_dir
