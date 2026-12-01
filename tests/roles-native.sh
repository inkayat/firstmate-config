#!/usr/bin/env bash
# Bypass emulated builtins and inherited shell customizations. The role fixture
# restricts PATH to its stubs and system tools, so macOS uses /usr/bin/sed.
exec /bin/bash -p "$(dirname "${BASH_SOURCE[0]}")/roles.sh"
