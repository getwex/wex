# Based on Ghostty's zsh/.zshenv, itself based on Kitty's zsh integration.
# Kitty is distributed under GPLv3, so this file is too.
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <http://www.gnu.org/licenses/>.

# Lostty: zsh startup for panes on Lostty's private tmux. `+tmux-launch`
# points ZDOTDIR here. This restores the user's ZDOTDIR and runs their
# .zshenv; in interactive shells it then loads Ghostty's own zsh integration
# (titles, cursor shape, sudo/ssh helpers; its OSC 7/133 stop at tmux) and
# lostty-tmux.zsh, which re-sends what Lostty needs through tmux.
#
# Sourced with aliases possibly enabled, so builtins are quoted.

# Panes carry WEX_ZDOTDIR; ones from before the rename only LOSTTY_ZDOTDIR.
if [[ -n "${WEX_ZDOTDIR+X}" ]]; then
    'builtin' 'export' ZDOTDIR="$WEX_ZDOTDIR"
elif [[ -n "${LOSTTY_ZDOTDIR+X}" ]]; then
    'builtin' 'export' ZDOTDIR="$LOSTTY_ZDOTDIR"
else
    'builtin' 'unset' 'ZDOTDIR'
fi
'builtin' 'unset' 'WEX_ZDOTDIR' 'LOSTTY_ZDOTDIR'

{
    'builtin' 'typeset' _lostty_file=${ZDOTDIR-$HOME}"/.zshenv"
    [[ ! -r "$_lostty_file" ]] || 'builtin' 'source' '--' "$_lostty_file"
} always {
    if [[ -o 'interactive' ]]; then
        _lostty_file="$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
        if [[ -r "$_lostty_file" ]]; then
            'builtin' 'autoload' '-Uz' '--' "$_lostty_file"
            "${_lostty_file:t}"
            'builtin' 'unfunction' '--' "${_lostty_file:t}"
        fi
        _lostty_file="${${(%):-%x}:A:h}/lostty-tmux.zsh"
        [[ ! -r "$_lostty_file" ]] || 'builtin' 'source' '--' "$_lostty_file"
    fi
    'builtin' 'unset' '_lostty_file'
}

# A new pane's agent starts here, ahead of the user's slower startup files.
if [[ -o 'interactive' ]] && (( ${+functions[_lostty_start_early]} )); then
    _lostty_start_early
fi
