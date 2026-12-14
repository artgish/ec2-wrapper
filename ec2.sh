#!/usr/bin/env bash

set -uo pipefail

SCRIPT_NAME="${0##*/}"
CONFIG="$HOME/.config/${SCRIPT_NAME}.yaml"
NAME_PATTERN='^[A-Za-z0-9][A-Za-z0-9._-]*$'
ID_PATTERN='^i-([0-9a-f]{8}|[0-9a-f]{17})$'
USER_PATTERN='^[a-z_][a-z0-9_-]*$'
SSM_DEFAULT_USER='ssm-user'
INSTANCE_ARGUMENT='--instance-ids'

# Filled by __load_preset
_id=''
_profile=''
_region=''

usage() {
    echo "
  Usage: ${SCRIPT_NAME} command [INSTANCE_NAME] [ARGS]
  Commands:
    add     [INSTANCE_NAME]:          Add (or overwrite) a configuration preset
    connect   INSTANCE_NAME [METHOD]: Connect to the EC2 instance attached to INSTANCE_NAME.
                                      METHOD: 'mssh' (EC2 Instance Connect) or 'ssm' (AWS SSM Session Manager).
                                      Overrides the preset's 'connect_method'. Default: mssh
                                      With 'ssm', a preset user other than 'ssm-user' is switched to via
                                      'sudo -iu USER' (AWS-StartInteractiveCommand); 'ssm-user' needs sudo
    delete  [INSTANCE_NAME]:          Delete the configuration preset INSTANCE_NAME
    start     INSTANCE_NAME:          Start the EC2 instance attached to INSTANCE_NAME using 'aws'
    stop      INSTANCE_NAME:          Stop the EC2 instance attached to INSTANCE_NAME using 'aws'
    reboot    INSTANCE_NAME:          Reboot the EC2 instance attached to INSTANCE_NAME using 'aws'
    terminate INSTANCE_NAME [--yes]:  Terminate the EC2 instance attached to INSTANCE_NAME using 'aws'.
                                      Asks to type INSTANCE_NAME to confirm, unless --yes (-y) is passed
    state     INSTANCE_NAME:          Return the EC2 instance state attached to INSTANCE_NAME using 'aws'
    set-type  INSTANCE_NAME TYPE:     Set the EC2 instance type attached to INSTANCE_NAME using 'aws'.
                                      The instance must be stopped
    get-type  INSTANCE_NAME:          Return the EC2 instance type attached to INSTANCE_NAME using 'aws'
    show    [INSTANCE_NAME]:          Show preset configuration
    list:                             List preset names
    completion:                       Output bash completion script
    init:                             Create config file '~/.config/${SCRIPT_NAME}.yaml' and check requirements: grep, mikefarah/yq.
                                      Connection tools are checked on 'connect', only for the method in use:
                                          mssh: mssh (ec2instanceconnectcli)
                                          ssm:  aws, session-manager-plugin
  Arguments:
    INSTANCE_NAME: preset name defined in the '~/.config/${SCRIPT_NAME}.yaml' file.
                   Letters, digits, '.', '_', '-'; must start with a letter or digit
  Options:
    -h, --help:   Print this message and exit
"
    if ! ( command -v fzf &>/dev/null )
    then
        echo -e "  \033[01;33mNote:\033[00m 'fzf' is not installed. 'add' falls back to a prefix-filtered AWS profile prompt.
        Install fzf for an interactive picker (type to filter, arrows to select): https://github.com/junegunn/fzf
"
    fi

}

completion() {

echo "
__complete_mssh_c() {
  local instance_names prev
  declare -A command_names=(
	[add]=1
	[connect]=1
	[delete]=1
	[start]=1
	[stop]=1
	[reboot]=1
	[terminate]=1
	[state]=1
	[set-type]=1
	[get-type]=1
	[completion]=1
	[show]=1
	[list]=1
	[init]=1
  )
  prev=\"\${COMP_WORDS[COMP_CWORD-1]}\"
  if [[ \${COMP_CWORD} -eq 1 ]]
  then
     mapfile -t COMPREPLY <<< \"\$(compgen -W \"\${!command_names[*]}\" -- \"\${COMP_WORDS[1]}\")\"
     return
  elif [[ \${COMP_CWORD} -eq 2 ]]
  then
    if ! [ \${command_names[\${prev}]} ] || [ \"\${prev}\" == 'add' ] || [ \"\${prev}\" == 'completion' ] || [ \"\${prev}\" == 'init' ] || [ \"\${prev}\" == 'list' ]
    then
        return
    fi
    mapfile -t instance_names <<<\"\$(yq '.configs | keys | .[]' \"${CONFIG}\" 2>/dev/null)\"
    mapfile -t COMPREPLY <<<\"\$(compgen -W \"\${instance_names[*]}\" -- \"\${COMP_WORDS[2]}\")\"
    return
  elif [[ \${COMP_CWORD} -eq 3 ]] && [ \"\${COMP_WORDS[1]}\" == 'connect' ]
  then
    mapfile -t COMPREPLY <<<\"\$(compgen -W 'mssh ssm' -- \"\${COMP_WORDS[3]}\")\"
    return
  elif [[ \${COMP_CWORD} -eq 3 ]] && [ \"\${COMP_WORDS[1]}\" == 'terminate' ]
  then
    mapfile -t COMPREPLY <<<\"\$(compgen -W '--yes' -- \"\${COMP_WORDS[3]}\")\"
    return
  else
    return
  fi
}

if [[ \$(type -t compopt) = \"builtin\" ]]; then
    complete  -F __complete_mssh_c ${SCRIPT_NAME}
else
    complete  -o nospace -F __complete_mssh_c ${SCRIPT_NAME}
fi
"

}

# $1: message, $2: optional hint line. Prints to stderr.
__err() {
    echo -e "\033[01;31m  Error. ${1}\033[00m" >&2
    if [ -n "${2:-}" ]
    then
        echo -e "  ${2}" >&2
    fi
}

__warn() {
    echo -e "\033[01;33m  Warning. ${1}\033[00m" >&2
}

__require_yq() {
    if ! ( command -v yq &>/dev/null ) || ! ( yq --version 2>/dev/null | grep -F 'https://github.com/mikefarah/yq/' &>/dev/null )
    then
        __err "Requirement 'mikefarah/yq' is not available" "Install from: https://github.com/mikefarah/yq"
        exit 1
    fi
}

__require_config() {
    if ! [ -f "${CONFIG}" ] || ! ( grep '^configs:' "${CONFIG}" &>/dev/null )
    then
        __err "Configuration file '${CONFIG}' is missing or invalid" "Run '${SCRIPT_NAME} init' first"
        exit 1
    fi
}

__require_aws() {
    if ! ( command -v aws &>/dev/null )
    then
        __err "Executable 'aws' not found" "Install from: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
        exit 1
    fi
}

__require_mssh() {
    local _mssh
    _mssh="$(command -v mssh)"
    if [ -z "${_mssh}" ] || ! [ -x "${_mssh}" ]
    then
        __err "Executable 'mssh' not found" "Install with: python3 -m pip install --user ec2instanceconnectcli"
        exit 1
    fi
    if ! ( grep -F 'from ec2instanceconnectcli' "${_mssh}" &>/dev/null )
    then
        __err "'${_mssh}' is not the 'mssh' from the 'ec2instanceconnectcli' package"
        exit 1
    fi
}

__require_ssm() {
    __require_aws
    if ! ( command -v session-manager-plugin &>/dev/null )
    then
        __err "Executable 'session-manager-plugin' not found" "Install from: https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html"
        exit 1
    fi
}

__validate_name() {
    if ! [[ "${1}" =~ ${NAME_PATTERN} ]]
    then
        __err "Invalid preset name '${1}'" "Use letters, digits, '.', '_', '-'; start with a letter or digit"
        exit 1
    fi
}

# Ask for an AWS profile and store it in the caller's _profile.
# fzf (optional) on a terminal: type to filter (substring), arrows to move, Enter to select.
# Without fzf: type a prefix, matching profiles are listed until one is picked.
__select_profile() {
    local _profiles _out _query _matches
    _profiles=''
    if ( command -v aws &>/dev/null )
    then
        _profiles="$(aws configure list-profiles 2>/dev/null)"
    fi
    if [ -z "${_profiles}" ] || ! [ -t 0 ]
    then
        read -r -p "Input AWS_PROFILE (required): " _profile
        return
    fi

    if ( command -v fzf &>/dev/null ) && [ -t 2 ]
    then
        _out="$(fzf --height=40% --reverse --no-multi --exact --print-query \
            --prompt='AWS_PROFILE> ' \
            --header='Type to filter, arrows to move, Enter to select, Esc to cancel' <<< "${_profiles}")"
        case "$?" in
            0) _profile="$(sed -n 2p <<< "${_out}")" ;;
            1) _profile="$(sed -n 1p <<< "${_out}")" ;;  # no match: use the typed text
            *) echo "Aborted" >&2; exit 1 ;;
        esac
        echo "AWS_PROFILE: ${_profile}"
        return
    fi

    while true
    do
        read -r -p "Input AWS_PROFILE (required, prefix lists matches): " _query
        if [ -z "${_query}" ] || ( grep -Fx -- "${_query}" <<< "${_profiles}" &>/dev/null )
        then
            _profile="${_query}"
            return
        fi
        mapfile -t _matches < <(awk -v p="${_query}" 'index($0, p) == 1' <<< "${_profiles}")
        case "${#_matches[@]}" in
            0)
                _profile="${_query}"
                return
            ;;
            1)
                _profile="${_matches[0]}"
                echo "AWS_PROFILE: ${_profile}"
                return
            ;;
            *)
                printf '  %s\n' "${_matches[@]}"
            ;;
        esac
    done
}

__validate_user() {
    if ! [[ "${1}" =~ ${USER_PATTERN} ]]
    then
        __err "Invalid OS username '${1}'" "Must match '${USER_PATTERN}'"
        exit 1
    fi
}

__preset_exists() {
    [ "$(NAME="${1}" yq '.configs | has(env(NAME))' "${CONFIG}")" == 'true' ]
}

# Print a preset field for $NAME, or an empty string if it is missing (yq prints 'null' otherwise)
__cfg() {
    yq ".configs.[env(NAME)].${1} // \"\"" "${CONFIG}"
}

# Load preset $1 into _id, _profile, _region and export AWS_PROFILE. Exits on invalid/incomplete preset.
__load_preset() {
    if [ -z "${1}" ]
    then
        __err "No instance name specified"
        exit 1
    fi
    __validate_name "${1}"
    if ! __preset_exists "${1}"
    then
        __err "Configuration preset for ${1} is missing" "Try '${SCRIPT_NAME} add ${1}' to configure"
        exit 1
    fi
    export NAME="${1}"
    _id="$(__cfg instance_id)"
    _profile="$(__cfg profile)"
    _region="$(__cfg region)"
    if [ -z "${_profile}" ]
    then
        __err "Preset ${NAME} has no AWS profile. Only AWS profiles are supported" "Re-create it: '${SCRIPT_NAME} add ${NAME}'"
        exit 1
    fi
    if [ -z "${_id}" ] || [ -z "${_region}" ]
    then
        __err "Preset ${NAME} is incomplete: 'instance_id' and 'region' are required" "Re-create it: '${SCRIPT_NAME} add ${NAME}'"
        exit 1
    fi
    export AWS_PROFILE="${_profile}"
}

init() {
    if ! ( command -v grep &>/dev/null )
    then
        __err "Requirement 'grep (GNU grep)' is not available"
        exit 1
    fi
    __require_yq

    if ! [ -f "${CONFIG}" ] || ! ( grep '^configs:' "${CONFIG}" &>/dev/null )
    then
        mkdir -p "$HOME/.config/"
        echo 'configs: {}' > "${CONFIG}"
        chmod 600 "${CONFIG}"
        echo "Configuration file '${CONFIG}' created."
    else
        echo "Valid configuration file '${CONFIG}' exists"
        chmod 600 "${CONFIG}"
    fi

}

show() {
    local answer
    if [ -n "${1}" ]
    then
        __validate_name "${1}"
        answer="$(NAME="${1}" yq '.configs.[env(NAME)]' "${CONFIG}")"
    else
        answer="$(yq '.configs' "${CONFIG}")"
    fi

    if [ "${answer}" == 'null' ]
    then
        __err "Configuration for ${1} does not exist"
        exit 1
    fi
    echo "${answer}" | yq

}

add() {
    local _name _id _profile _region _method _user _answer
    _name="${1}"
    _user=''
    if [ -z "${_name}" ]
    then
        read -r -p "Input preset name: " _name
    fi
    __validate_name "${_name}"
    if __preset_exists "${_name}"
    then
        read -r -p "Preset '${_name}' already exists. Overwrite it? [y/N]: " _answer
        if ! [[ "${_answer}" =~ ^[Yy]$ ]]
        then
            echo "Aborted"
            exit 1
        fi
    fi

    read -r -p 'Input EC2 InstanceID (required): ' _id
    if [ -z "${_id}" ]
    then
        __err "InstanceID is not passed"
        exit 1
    elif ! [[ "${_id}" =~ ${ID_PATTERN} ]]
    then
        __err "${_id} does not match pattern '${ID_PATTERN}'" "Example: i-0cc2f0c02f0ae1f34"
        exit 1
    fi

    __select_profile
    if [ -z "${_profile}" ]
    then
        __err "AWS_PROFILE is not passed"
        exit 1
    fi
    if ( command -v aws &>/dev/null ) && ! ( aws configure list-profiles 2>/dev/null | grep -Fx "${_profile}" &>/dev/null )
    then
        __warn "Profile ${_profile} is not configured ('aws configure list-profiles')"
    fi

    read -r -p "Input AWS_REGION (optional). Default is us-east-1: " _region
    _region="${_region:-us-east-1}"

    read -r -p "Connection method, 'mssh' or 'ssm' (default: mssh): " _method
    _method="${_method:-mssh}"
    if [ "${_method}" != 'mssh' ] && [ "${_method}" != 'ssm' ]
    then
        __err "Connection method must be 'mssh' or 'ssm', got '${_method}'"
        exit 1
    fi
    if [ "${_method}" == 'mssh' ]
    then
        read -r -p "OS username (default: 'ec2-user'): " _user
        _user="${_user:-ec2-user}"
    else
        read -r -p "OS username (default: '${SSM_DEFAULT_USER}', others are switched to with 'sudo -iu'): " _user
        _user="${_user:-${SSM_DEFAULT_USER}}"
    fi
    __validate_user "${_user}"

    # Replace the whole preset in one write: no stale fields, no partial preset on failure
    NAME="${_name}" ID="${_id}" PROFILE="${_profile}" REGION="${_region}" I_USER="${_user}" METHOD="${_method}" \
        yq eval -i '.configs.[env(NAME)] = {
            "instance_id": strenv(ID),
            "profile": strenv(PROFILE),
            "region": strenv(REGION),
            "user": strenv(I_USER),
            "connect_method": strenv(METHOD)
        }' "${CONFIG}"
    echo "Preset '${_name}' saved"

}

delete() {
    local _name
    _name="${1}"
    if [ -z "${_name}" ]
    then
        read -r -p 'Input preset name: ' _name
    fi
    __validate_name "${_name}"
    if ! __preset_exists "${_name}"
    then
        __err "Preset '${_name}' does not exist"
        exit 1
    fi
    NAME="${_name}" yq eval -i 'del(.configs.[env(NAME)])' "${CONFIG}"
    echo "Preset '${_name}' deleted"

}

# $1: preset name, rest: 'aws ec2' subcommand and its arguments
__do_work() {
    __require_aws
    __load_preset "${1}"
    shift
    aws ec2 "$@" "${INSTANCE_ARGUMENT}" "${_id}" --region "${_region}"
}

# $1: preset name, $2: optional --yes/-y. Needs __load_preset to have run.
__confirm_terminate() {
    local _answer
    if [ "${2}" == '--yes' ] || [ "${2}" == '-y' ]
    then
        return
    fi
    if ! [ -t 0 ]
    then
        __err "Refusing to terminate without an interactive terminal" "Pass --yes to confirm"
        exit 1
    fi
    read -r -p "Terminate '${1}' (${_id}, ${_region})? This cannot be undone. Type the preset name to confirm: " _answer
    if [ "${_answer}" != "${1}" ]
    then
        echo "Aborted"
        exit 1
    fi
}

list() {
    yq '.configs | keys | .[]' "${CONFIG}"
}

connect() {
    local _method _user
    _method="${2}"
    __load_preset "${1}"
    _user="$(__cfg user)"
    if [ -z "${_method}" ]
    then
        _method="$(__cfg connect_method)"
    fi
    _method="${_method:-mssh}"
    if [ "${_method}" == 'mssh' ]
    then
        _user="${_user:-ec2-user}"
    else
        _user="${_user:-${SSM_DEFAULT_USER}}"
    fi
    __validate_user "${_user}"

    case "${_method}" in
        mssh)
            __require_mssh
            mssh "${_user}@${_id}" -r "${_region}"
        ;;
        ssm)
            __require_ssm
            if [ "${_user}" == "${SSM_DEFAULT_USER}" ]
            then
                aws ssm start-session --target "${_id}" --region "${_region}"
            else
                # _user is validated against USER_PATTERN, safe to embed in JSON and the remote command
                aws ssm start-session --target "${_id}" --region "${_region}" \
                    --document-name AWS-StartInteractiveCommand \
                    --parameters "{\"command\":[\"sudo -iu ${_user}\"]}"
            fi
        ;;
        *)
            __err "Unknown connection method '${_method}'. Use 'mssh' or 'ssm'"
            exit 1
        ;;
    esac
}

# Environment credentials take precedence over AWS_PROFILE in the AWS CLI: clear them
__unset_aws() {
    unset AWS_PROFILE
    unset AWS_ACCESS_KEY_ID
    unset AWS_SECRET_ACCESS_KEY
    unset AWS_SESSION_TOKEN

}


for i in "$@"
do
    case "${i}" in
        -h|--help|-help)
            usage
            exit
        ;;
    esac
done

COMMAND="${1:-}"
ARG1="${2:-}"
ARG2="${3:-}"

case "${COMMAND}" in
    add|delete|show|list|connect|start|stop|reboot|terminate|state|set-type|get-type)
        __require_yq
        __require_config
    ;;
esac

case "${COMMAND}" in
    add)
        add "${ARG1}"
    ;;
    delete)
        delete "${ARG1}"
    ;;
    start)
        __unset_aws
        __do_work "${ARG1}" start-instances
    ;;
    stop)
        __unset_aws
        __do_work "${ARG1}" stop-instances
    ;;
    reboot)
        __unset_aws
        __do_work "${ARG1}" reboot-instances
    ;;
    terminate)
        __unset_aws
        __require_aws
        __load_preset "${ARG1}"
        __confirm_terminate "${ARG1}" "${ARG2}"
        __do_work "${ARG1}" terminate-instances
    ;;
    get-type)
        __unset_aws
        __do_work "${ARG1}" describe-instances --query "Reservations[*].Instances[*].InstanceType" --output text
    ;;
    set-type)
        __unset_aws
        if [ -z "${ARG2}" ]
        then
            __err "Instance type is not specified" "Usage: ${SCRIPT_NAME} set-type INSTANCE_NAME TYPE"
            exit 1
        fi
        _state="$(__do_work "${ARG1}" describe-instances --query "Reservations[0].Instances[0].State.Name" --output text)" || exit 1
        if [ "${_state}" != 'stopped' ]
        then
            __err "Instance must be stopped to change its type (current state: ${_state})" "Run '${SCRIPT_NAME} stop ${ARG1}' first"
            exit 1
        fi
        INSTANCE_ARGUMENT='--instance-id'
        __do_work "${ARG1}" modify-instance-attribute --instance-type "${ARG2}"
    ;;
    state)
        __unset_aws
        __do_work "${ARG1}" describe-instances --query "Reservations[*].Instances[*].[State.Name]" --output text
    ;;
    completion)
        completion
    ;;
    connect)
        __unset_aws
        connect "${ARG1}" "${ARG2}"
    ;;
    show)
        show "${ARG1}"
    ;;
    list)
        list
    ;;
    init)
        init
    ;;
    *)
        usage
        exit 1
    ;;
esac
