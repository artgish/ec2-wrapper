# Description

Wrapper script on [aws cli](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) and [mssh(c2instanceconnectcli)](https://pypi.org/project/ec2instanceconnectcli/) to easily manage EC2 instances using IAM permissions with configuration preset.

## Requirements

- [bash](https://www.gnu.org/software/bash/) as shell
- [GNU grep](https://www.gnu.org/software/grep/manual/grep.html)
- [mikefarah/yq](https://github.com/mikefarah/yq)
- [aws cli](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) with a configured profile (instance commands and `ssm` connect)
- Per connection method, checked only when `connect` uses it:
  - `mssh`: [mssh (ec2instanceconnectcli)](https://pypi.org/project/ec2instanceconnectcli/)
  - `ssm`: [session-manager-plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)
- [fzf](https://github.com/junegunn/fzf) (optional): interactive AWS profile picker in `add` (type to filter, arrows to select). Without it, `add` lists profiles matching the typed prefix

## Installation

Clone the repo

```bash
git clone https://github.com/gishyanart/ec2-wrapper
cd ec2-wrapper
```

Make `ec2` executable and put somewhere in the `$PATH`

```bash
export SCRIPT_NAME=ec2.sh # Or any name you prefer
cp ec2.sh ~/.local/bin/"${SCRIPT_NAME}"
chmod +x ~/.local/bin/"${SCRIPT_NAME}"
exec bash --login
```

### To enable autocompletion, run

#### With `~/.bashrc`

```bash
echo "source <(${SCRIPT_NAME} completion)" >> ~/.bashrc
exec bash
```

#### With `bash-completion`

```bash
${SCRIPT_NAME} completion | sudo tee /usr/share/bash-completion/completions/"${SCRIPT_NAME}"
```

## Usage

```text
  Usage: ec2.sh command [INSTANCE_NAME] [ARGS]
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
    init:                             Create config file '~/.config/ec2.sh.yaml' and check requirements: grep, mikefarah/yq.
                                      Connection tools are checked on 'connect', only for the method in use:
                                          mssh: mssh (ec2instanceconnectcli)
                                          ssm:  aws, session-manager-plugin
  Arguments:
    INSTANCE_NAME: preset name defined in the '~/.config/ec2.sh.yaml' file.
                   Letters, digits, '.', '_', '-'; must start with a letter or digit
  Options:
    -h, --help:   Print this message and exit
```
