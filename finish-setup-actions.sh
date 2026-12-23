# A step's actions, one after another: the body of the run script that
# nix/command.nix makes for a step with `actions`, after PATH, `label` and
# one `action` call each (all_actions). It runs as the step's user, as one
# process, so what the person answers stays in its environment: never in a
# file, on a command line, or in finish-setup itself.
#
# Arguments: 1 for colours. Exit status: 0 went through every action; 100+n
# left for later at action n (finish-setup says so in its summary).
# shellcheck shell=bash
# shellcheck disable=SC2016,SC2329 # backticks meant literally, action called by all_actions

if [ "${1:-}" = 1 ]; then
  bold=$'\e[1m' dim=$'\e[2m' red=$'\e[31m' green=$'\e[32m' yellow=$'\e[33m' cyan=$'\e[36m' off=$'\e[0m'
else
  bold='' dim='' red='' green='' yellow='' cyan='' off=''
fi

# Each action's fields, as A["<number>.<field>"]: title, kind (run, ask or
# instructions), details, when, otherwise, check, run, instructions, name,
# secret, optional, default, choices, choicesFrom, validate; and, as it
# goes, status (todo, done, already, skipped) and note.
declare -A A
total=0 cur=1
action() {
  local kv
  total=$((total + 1))
  A[$total.status]=todo
  for kv; do A[$total.${kv%%=*}]=${kv#*=}; done
}
all_actions

# Ctrl-C leaves the step here (finish-setup, which gets it too, asks whether
# to go on); a hidden prompt must not leave the terminal without echo.
tty=$(stty -g 2> /dev/null) || tty=''
trap '[ -z "$tty" ] || stty "$tty" 2> /dev/null' EXIT
trap 'exit $((100 + cur))' INT

field() { printf '%s' "${A[$cur.$1]:-}"; }
indent() { sed 's/^/      /'; }

# Every action and where it stands.
plan() {
  local i mark
  for ((i = 1; i <= total; i++)); do
    case ${A[$i.status]} in
      done | already) mark="${green}✓" ;;
      skipped) mark="${dim}-" ;;
      *) if [ "$i" = "$cur" ] && [ "${1:-}" = here ]; then mark="${yellow}▶"; else mark="${dim}○"; fi ;;
    esac
    printf '  %s%s %d. %s%s\n' "$mark" "$off" "$i" "${A[$i.title]}" "${A[$i.note]:+  $dim${A[$i.note]}$off}"
  done
}

# settle <status> <note>: the current action's outcome, and on to the next.
settle() {
  local mark="${green}✓"
  [ "$1" != skipped ] || mark="${dim}-"
  A[$cur.status]=$1 A[$cur.note]=$2
  printf '  %s%s %s%s\n' "$mark" "$off" "$(field title)" "${2:+  $dim$2$off}"
  cur=$((cur + 1))
}

later() {
  printf '\n%sLeft here:%s\n' "$yellow" "$off"
  plan here
  exit $((100 + cur))
}

# Runs one of the action's quiet snippets (when, check, validate,
# choicesFrom), without a terminal to ask on, as finish-setup's `probe`; sets
# out.
quiet() {
  out=$(setsid -w timeout 60 "${A[$cur.$1]}" 2>&1 < /dev/null)
  local code=$?
  [ "$code" != 124 ] || out="It took over 60 seconds.${out:+
$out}"
  return "$code"
}

# trouble <what happened>: where things stand, and what to do about it.
trouble() {
  local back='' answer i
  [ "$cur" = 1 ] || back=" · ${bold}1${off}$([ "$cur" = 2 ] || echo "-$bold$((cur - 1))$off") back to that one"
  printf '\n  %s✗ %s%s\n' "$red" "$1" "$off"
  [ -z "${2:-}" ] || printf '%s\n' "$2" | indent
  [ "$total" = 1 ] || plan here
  while :; do
    answer=''
    read -r -p "  ${bold}r${off} try again${back} · ${bold}s${off} skip it · ${bold}l${off} leave the step for later: " answer || later
    case $answer in
      r*) return ;;
      [1-9] | [1-9][0-9])
        [ "$answer" -lt "$cur" ] || continue
        for ((i = answer; i <= cur; i++)); do A[$i.status]=todo A[$i.note]=''; done
        # Even if its check passes: the person wants it done again.
        cur=$answer again=1
        return
        ;;
      s*)
        settle skipped 'skipped'
        return
        ;;
      l*) later ;;
    esac
  done
}

# Waits for something done by hand.
by_hand() {
  local answer=''
  printf '%s\n' "$1" | indent
  read -r -p "  Press Enter once it is done (${bold}l${off}: leave the step for later) " answer || later
  case $answer in l*) later ;; esac
}

# Asks until there is a valid answer; it is exported for the next actions.
ask() {
  local name value choices pos note
  name=$(field name)
  choices=$(field choices)
  if [ -n "$(field choicesFrom)" ]; then
    if ! quiet choicesFrom; then
      trouble 'The choices could not be listed.' "$out"
      return
    fi
    choices+="${choices:+
}$out"
    if [ -z "$choices" ]; then
      trouble 'There is nothing to choose from.'
      return
    fi
  fi
  while :; do
    value=''
    if [ -n "$choices" ]; then
      pos=$(printf '%s\n' "$choices" | grep -nxF -- "$(field default)" | head -n 1 | cut -d: -f1)
      local color=()
      [ -n "$bold" ] || color=(--no-color)
      value=$(printf '%s\n' "$choices" | fzf "${color[@]}" --layout=reverse --height='~50%' \
        --no-sort --info=hidden --pointer='▶' --header='↑/↓ moves · typing filters · Enter chooses · Esc: later' \
        --bind="start:pos(${pos:-1})") || later
    elif [ "$(field secret)" = 1 ]; then
      IFS= read -r -s -p '  (hidden) > ' value || { echo; later; }
      echo
    else
      # Readline: the arrows work, and the default is there to be edited.
      read -r -e -i "$(field default)" -p '  > ' value || later
    fi
    if [ -z "$value" ] && [ "$(field optional)" != 1 ]; then
      printf '  %sAn answer is needed (Ctrl-C leaves the step).%s\n' "$yellow" "$off"
      continue
    fi
    export "$name=$value"
    if [ -n "$value" ] && [ -n "$(field validate)" ] && ! quiet validate; then
      printf '%s\n' "${out:-That is not a valid answer.}" | sed "s/^/  $yellow/; s/\$/$off/"
      continue
    fi
    break
  done
  if [ -z "$value" ]; then
    note='left empty'
  elif [ "$(field secret)" = 1 ]; then
    note="${#value} characters, not shown"
  else
    note=$value
  fi
  settle 'done' "$note"
}

if [ "$total" -gt 1 ]; then
  plan
fi

again=0
while [ "$cur" -le "$total" ]; do
  printf '\n%s▶ %d/%d  %s%s\n' "$bold$cyan" "$cur" "$total" "$(field title)" "$off"
  forced=$again again=0

  # Does it apply here, and is it done already?
  here=1
  if [ -n "$(field when)" ]; then
    quiet when
    case $? in
      0) ;;
      1) here=0 ;;
      *)
        trouble 'Whether it applies here could not be told: its `when` failed.' "$out"
        continue
        ;;
    esac
  fi
  if [ -n "$(field check)" ] && [ "$forced" = 0 ]; then
    quiet check
    code=$?
    if [ "$code" = 0 ]; then
      settle already 'done already'
      continue
    elif [ "$here" = 1 ] && [ "$code" != 1 ]; then
      trouble "Its check failed (exit $code) and needs fixing." "$out"
      continue
    fi
    [ -z "$out" ] || printf '%s\n' "$out" | indent
  fi
  if [ "$here" = 0 ]; then
    if [ -z "$(field otherwise)" ]; then
      settle skipped 'not needed here'
    else
      printf '  %sNot on this machine:%s\n' "$yellow" "$off"
      by_hand "$(field otherwise)"
      settle 'done' 'done elsewhere, as you said'
    fi
    continue
  fi

  [ -z "$(field details)" ] || field details | indent
  case $(field kind) in
    ask)
      ask
      continue
      ;;
    instructions) by_hand "$(field instructions)" ;;
    run)
      "${A[$cur.run]}"
      code=$?
      if [ "$code" != 0 ]; then
        trouble "It failed (exit $code)."
        continue
      fi
      ;;
  esac
  # Its own check, if it has one, has the last word. It is told that the
  # action just succeeded, for what it cannot see itself.
  if [ -n "$(field check)" ] && ! FINISH_SETUP_AFTER=1 quiet check; then
    trouble 'It is not done yet:' "$out"
    continue
  fi
  settle 'done' ''
done
exit 0
