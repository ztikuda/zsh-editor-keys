#!/usr/bin/env zsh
# Sends real key sequences to an interactive zsh and checks the resulting command line.
#   tests/keys.zsh                 a bare zsh (-f)
#   tests/keys.zsh --user          with your own startup files, to find clashes with other plugins
# PLUGIN=/path/to/other.plugin.zsh tests a different copy. LOAD='zsh code' loads it some other way
# (LOAD=: if your startup files already do). The real clipboard is never touched.
emulate zsh; setopt no_monitor
load=${LOAD-source ${PLUGIN:-${0:A:h:h}/zsh-editor-keys.plugin.zsh}}
export LC_ALL=en_US.UTF-8
zmodload zsh/zpty zsh/datetime
W=$(mktemp -d) || exit 1; trap 'rm -rf -- $W' EXIT
integer pass fail
flags=-f; [[ $1 == --user ]] && flags=-i

mkdir $W/bin; print -r -- "#!/bin/sh
cat > $W/clip" > $W/bin/pbcopy; chmod +x $W/bin/pbcopy
cat > $W/setup.zsh <<X
path=($W/bin \$path); rehash; unset TMUX HISTFILE
ZSH_EDITOR_KEYS_KITTY_PROTOCOL=always
[[ $flags == -f ]] && setopt extended_glob   # a # in an unquoted word is a pattern then
$load
_probe() { print -r -- "\$BUFFER|\$CURSOR|\$REGION_ACTIVE|\$KEYMAP" >| $W/res; BUFFER= }
zle -N _probe; bindkey '^[[34~' _probe
_which() { BUFFER+="<\$1>" }
_alt_k() { _which alt-k }; zle -N _alt_k; bindkey '^[k' _alt_k
_f5() { _which f5 }; zle -N _f5; bindkey '^[[15~' _f5
_star() { LBUFFER+='<star>' }; zle -N _star; bindkey '*' _star
: >| $W/ready
X
drain() { local j; while zpty -r -t p j; do print -rn -- "$j" >> $W/log; done }
await() { local -F end=$(( EPOCHREALTIME + $2 )); until [[ -e $1 ]] || (( EPOCHREALTIME > end )); do drain; sleep .02; done }
send() { zpty -w -n p "$1"; sleep .12; drain }
start() {
  zpty -b p "TERM=xterm-256color zsh $flags"
  local -F end=$(( EPOCHREALTIME + 20 )) quiet=$EPOCHREALTIME; local j
  # Ready once it has printed something and then been quiet for a second.
  while (( EPOCHREALTIME < end )); do
    if zpty -r -t p j; then print -rn -- "$j" >> $W/log; quiet=$EPOCHREALTIME
    elif [[ -s $W/log ]] && (( EPOCHREALTIME - quiet > 1 )); then break; fi
    sleep .02
  done
  zpty -w p " source $W/setup.zsh"; await $W/ready 10; sleep .5; drain
}
key() {   # key LABEL "BUFFER|CURSOR" KEYS...   from: echo one two three
  local label=$1 want="$2|0|main" got x; shift 2; rm -f $W/res
  send 'echo one two three'; for x; do send "$x"; done
  send $'\e[34~'; await $W/res 1.5
  got=$(<$W/res) 2>/dev/null
  if [[ $got == "$want" ]]; then (( ++pass )); else (( ++fail )); print -r -- "FAIL $label: got [$got] want [$want]"; fi
}
clip() { local got; got=$(<$W/clip) 2>/dev/null
  if [[ $got == "$2" ]]; then (( ++pass )); else (( ++fail )); print -r -- "FAIL $1: clipboard [$got] want [$2]"; fi; : >| $W/clip }

W4=$'\e[1;4D' R4=$'\e[1;4C' L2=$'\e[1;2D' BS=$'\x7f' SO=$'\e[200~' SC=$'\e[201~'
start
key "delete a word"            "echo one two |13" $W4 $BS
key "shrink the selection"     "echo one two |13" $W4 $W4 $R4 $BS
key "delete characters"        "echo one two thr|16" $L2 $L2 $BS
key "typing replaces"          "echo one two X|14" $W4 X
key "typing é replaces"        "echo one two é|14" $W4 é
key "typing runs the key's own binding" "echo one two <star>|19" $W4 '*'
key "Alt+C copies"             "echo one two three|13" $W4 $'\ec';  clip "Alt+C" three
key "Alt+X cuts"               "echo one two |13" $W4 $'\ex';       clip "Alt+X" three
key "paste replaces"           "echo one two PP|15" $W4 "${SO}PP$SC"
key "a pasted newline is text, not Enter" $'echo one two true\nPP|20' $W4 "${SO}true"$'\n'"PP$SC"
key "Escape deselects"         "echo one two three|13" $W4 $'\e'
key "Left deselects and moves" "echo one two three|12" $W4 $'\e[D'
key "Ctrl+Space, then Shift+arrow selects" "echo one two |13" $'\0' $W4 $BS
key "Ctrl+Shift+Home stays on this line"   "|0" $'\e[1;6H' $'\e[1;6H' $BS
# keys with no binding while selecting must reach the normal keymap whole
key "Alt+K while selected"     "echo one two three<alt-k>|13" $W4 $'\ek'
key "F5 while selected"        "echo one two three<f5>|13" $W4 $'\e[15~'
# With the Kitty protocol on, the terminal sends Ctrl and Alt keys in the form CSI code;modifiers u
key "protocol: Cmd+C"          "echo one two three|13" $W4 $'\e[99;9u';   clip "Cmd+C" three
key "protocol: Cmd+C, Caps Lock on" "echo one two three|13" $W4 $'\e[99;73u'; clip "Cmd+C, Caps Lock" three
key "protocol: Cmd+X"          "echo one two |13" $W4 $'\e[120;9u';       clip "Cmd+X" three
key "protocol: Alt+C"          "echo one two three|13" $W4 $'\e[99;3u';   clip "protocol Alt+C" three
key "protocol: Ctrl+A"         "echo one two three|0" $W4 $'\e[97;5u'
key "protocol: Ctrl+E"         "echo one two three|18" $W4 $'\e[101;5u'
key "protocol: Ctrl+W deletes" "echo one two |13" $W4 $'\e[119;5u'
key "protocol: Alt+K"          "echo one two three<alt-k>|13" $W4 $'\e[107;3u'
key "protocol: Alt+Backspace"  "echo one two |13" $W4 $'\e[127;3u'
key "protocol: unknown Cmd key is ignored" "echo one two |13" $W4 $'\e[107;9u' $BS
key "protocol: Ctrl+C abandons the line"   "|0" $W4 $'\e[99;5u'
zpty -d p
print "$pass passed, $fail failed ($flags)"; (( fail == 0 ))
