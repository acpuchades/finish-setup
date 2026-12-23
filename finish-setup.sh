# finish-setup's body (./default.nix puts PATH, as_user and all_steps, one
# `step` call per declared step, in front of it).
# shellcheck shell=bash
# shellcheck disable=SC2034,SC2016,SC2329 # colours via printf arguments, backticks meant literally, functions called by all_steps

usage() {
  cat <<'EOF'
usage: finish-setup [--all] [--list | --json] [step...]

Checks every setup step, then shows the needed ones in a checklist, each
with the module or file that defines it, all marked: Space marks or unmarks
the highlighted one, the arrows move, Enter does the marked ones, Esc or q
does none. The pane below says what the highlighted step does, why it is
needed and where it is defined. Steps whose check failed are listed above,
never offered. --all puts the done ones in the checklist too (unmarked;
marked, a done step runs again). Steps named on the command line are done
without the checklist, a done one again.
--list only lists the needed ones and the failed checks, each with what its
check printed (--all: every step, [x] done, [ ] needed, [!] check failed).
As root: the system's and every user's steps; as a user, your own.

Each marked step then runs in turn, after what it does and why it is
needed. A step in several parts shows them all first, then each with its
place among them and what came of it; when one fails you may try it again, go
back, skip it or leave the step for later. A step that comes after another
still needed one offers to do that first. Ctrl-C while one runs stops that
step, then asks whether to go on; elsewhere it stops the walk.

--json prints every step as JSON for programs: {"host", "steps": [{"name",
"user", "state" (ok, needed or broken), "description", "details", "source",
"output" (what the check printed), "after", "actions" ([{"kind" (run, ask or
instructions), "title"}], for a step in several parts)}]}.

Exit status: 0 nothing left; 1 a step still needed (or the walk stopped
before the end); 3 none needed, but a check failed (it timed out or broke:
the check needs fixing); 2 a usage error. NO_COLOR turns colours off.
EOF
}

mode=run all=0 named=()
while [ $# -gt 0 ]; do
  case $1 in
    --list) mode=list ;;
    --json) mode=json ;;
    --all) all=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      usage >&2
      exit 2
      ;;
    *) named+=("$1") ;;
  esac
  shift
done
# No terminal to ask on (a switch's activation, a script): list.
[ "$mode" = run ] && ! [ -t 0 ] && mode=list
# Run by a step (one that rebuilds, on darwin): list, never a walk in a walk.
[ "$mode" = run ] && [ -n "${FINISH_SETUP_RUNNING:-}" ] && [ ${#named[@]} = 0 ] && mode=list
export FINISH_SETUP_RUNNING=1
# JSON is for programs: no colours or progress line.
[ "$mode" != json ] || NO_COLOR=1

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
  bold=$'\e[1m' dim=$'\e[2m' red=$'\e[31m' green=$'\e[32m' yellow=$'\e[33m' cyan=$'\e[36m' off=$'\e[0m'
else
  bold='' dim='' red='' green='' yellow='' cyan='' off=''
fi
# The progress line, on a terminal only (stderr: --list's stdout stays clean).
if [ -t 2 ] && [ "${TERM:-dumb}" != dumb ]; then
  progress() { printf '\r\e[K%s' "$*" >&2; }
else
  progress() { :; }
fi

me=$(id -un)
others=0 interrupted=0 quit=0 ran=0
# Ctrl-C: a running step's child dies of it, and the walk goes on; at a
# prompt or during a check, the walk stops.
trap 'interrupted=1' INT

as() {
  local u=$1
  shift
  if [ "$u" = root ] || [ "$u" = "$me" ]; then
    "$@"
  else
    as_user "$u" "$@"
  fi
}

# Indents its input by six spaces (or $2); with a number, keeps that many
# lines and says how many more there were.
indent() {
  awk -v max="${1:-0}" -v pre="${2:-      }" '
    max == 0 || NR <= max { print pre $0 }
    END { if (max > 0 && NR > max) printf "%s(%d more lines: `finish-setup`, then ? at its prompt)\n", pre, NR - max }'
}

# Sets state (ok, needed or broken) and out (what the check printed). The
# check gets a session of its own, so no terminal: what would ask on
# /dev/tty (for a passphrase) fails at once, rather than wait unseen while
# the terminal shows what is typed.
probe() {
  local u=$1 check=$2 code
  out=$(as "$u" setsid -w timeout 60 "$check" 2>&1 < /dev/null)
  code=$?
  case $code in
    0) state=ok ;;
    1) state=needed ;;
    124)
      state=broken
      out="The check took over 60 seconds.${out:+
$out}"
      ;;
    *)
      state=broken
      out="The check failed (exit $code).${out:+
$out}"
      ;;
  esac
}

mine() { [ "$me" = root ] || [ "$1" = "$me" ]; }
label() { if [ "$1" = root ] || [ "$1" = "$me" ]; then printf '%s' "$2"; else printf '%s (%s)' "$2" "$1"; fi; }
join() {
  local all='' x
  for x; do all+="${all:+, }$x"; done
  printf '%s' "$all"
}

# 1. Every step of this account's, 1..total.
total=0
step() {
  if mine "$1"; then
    total=$((total + 1))
    S_user[total]=$1 S_name[total]=$2 S_desc[total]=$3 S_details[total]=$4
    S_src[total]=$5 S_after[total]=$6 S_actions[total]=$7 S_check[total]=$8 S_run[total]=$9
    S_label[total]=$(label "$1" "$2")
  elif [ "$1" = root ]; then
    others=$((others + 1))
  fi
}
all_steps

# Names on the command line must be steps.
for n in "${named[@]}"; do
  found=0
  for ((i = 1; i <= total; i++)); do [ "${S_name[i]}" = "$n" ] && found=1; done
  if [ "$found" = 0 ]; then
    echo "finish-setup: no step named $n here (\`finish-setup --list --all\` lists them)." >&2
    exit 2
  fi
done

# 2. Every check, with a progress line.
width=0
for ((i = 1; i <= total; i++)); do
  progress "${dim}Checking ($i/$total) ${S_label[i]}…${off}"
  probe "${S_user[i]}" "${S_check[i]}"
  S_state[i]=$state S_out[i]=$out
  [ ${#S_label[i]} -le "$width" ] || width=${#S_label[i]}
  if [ "$interrupted" = 1 ]; then
    progress ''
    echo "Interrupted while checking ${S_label[i]}." >&2
    exit 1
  fi
done
progress ''

# The steps step $1 comes after that are still needed (or broken), by label.
waits_for() {
  local i=$1 n j out=''
  for n in ${S_after[i]}; do
    for ((j = 1; j <= total; j++)); do
      [ "${S_name[j]}" = "$n" ] && [ "${S_user[j]}" = "${S_user[i]}" ] || continue
      [ "${S_state[j]}" = ok ] || out+="${out:+, }${S_label[j]}"
    done
  done
  printf '%s' "$out"
}

count() {
  local i c=0
  for ((i = 1; i <= total; i++)); do [ "${S_state[i]}" != "$1" ] || c=$((c + 1)); done
  echo "$c"
}
needed=$(count needed)
broken=$(count broken)

# A step's line, in columns: mark, name, state, where it is defined.
row() {
  local i=$1 mark=$2 st pad
  case ${S_state[i]} in
    ok) st="${green}done${off}" ;;
    needed) st="${yellow}needed${off}" ;;
    broken) st="${red}check failed${off}" ;;
  esac
  # The state's text is 4, 6 or 12 columns wide, its colour none.
  case ${S_state[i]} in ok) pad=8 ;; needed) pad=6 ;; broken) pad=0 ;; esac
  printf '%s%-*s  %s%*s  %s%s%s' "$mark" "$width" "${S_label[i]}" "$st" "$pad" '' "$dim" "${S_src[i]}" "$off"
}

# The static checklist (--list --all): [x] done, [ ] needed, [!] broken; what
# a needed or broken one is about below it, under its name.
checklist() {
  local i mark
  printf '%sSetup steps on %s%s: %s needed, %s check(s) failed, %s done\n' \
    "$bold" "$(uname -n)" "$off" "$needed" "$broken" "$(count ok)"
  for ((i = 1; i <= total; i++)); do
    case ${S_state[i]} in
      ok) mark="${green}[x]${off} " ;;
      needed) mark="${yellow}[ ]${off} " ;;
      broken) mark="${red}[!]${off} " ;;
    esac
    printf '  %s\n' "$(row "$i" "$mark")"
    if [ "${S_state[i]}" != ok ]; then
      printf '%s\n' "${S_desc[i]}" | indent 0 '      '
      [ "${S_state[i]}" != broken ] || printf '%s\n' "${S_out[i]}" | indent 3 "      $red" | sed "s/\$/$off/"
    fi
  done
}

# --json: every step, for programs.
if [ "$mode" = json ]; then
  for ((i = 1; i <= total; i++)); do
    jq -n --arg name "${S_name[i]}" --arg user "${S_user[i]}" --arg state "${S_state[i]}" \
      --arg description "${S_desc[i]}" --arg details "${S_details[i]}" \
      --arg source "${S_src[i]}" --arg output "${S_out[i]}" --arg after "${S_after[i]}" \
      --arg actions "${S_actions[i]}" \
      '{$name, $user, $state, $description, $details, $source, $output, after: ($after | split(" ") | map(select(. != ""))),
        actions: ($actions | split("\n") | map(split("\t") | {kind: .[0], title: .[1]}))}'
  done | jq -s --arg host "$(uname -n)" '{$host, steps: .}'
  [ "$needed" -gt 0 ] && exit 1
  [ "$broken" -gt 0 ] && exit 3
  exit 0
fi

# --list: what host-ops and the activation print.
if [ "$mode" = list ]; then
  if [ "$all" = 1 ]; then
    checklist
  else
    if [ "$needed" -gt 0 ]; then
      printf '%sSetup steps still needed%s (run `%sfinish-setup`):\n' "$bold" "$off" "$([ "$me" = root ] && echo 'sudo ')"
      for ((i = 1; i <= total; i++)); do
        [ "${S_state[i]}" = needed ] || continue
        printf '  %s: %s%s\n' "${S_label[i]}" "${S_desc[i]}" "${S_src[i]:+ $dim(${S_src[i]})$off}"
        [ -z "${S_out[i]}" ] || printf '%s%s%s\n' "$dim" "$(printf '%s\n' "${S_out[i]}" | indent 4)" "$off"
      done
    fi
    if [ "$broken" -gt 0 ]; then
      printf '%sSetup checks that failed%s (the check needs fixing; the step is not offered):\n' "$bold$red" "$off"
      for ((i = 1; i <= total; i++)); do
        [ "${S_state[i]}" = broken ] || continue
        printf '  %s: %s%s\n' "${S_label[i]}" "${S_desc[i]}" "${S_src[i]:+ (${S_src[i]})}"
        printf '%s\n' "${S_out[i]}" | indent 4
      done
    fi
  fi
  [ "$others" = 0 ] || echo "($others system step(s) not checked: \`sudo finish-setup\` for those.)"
  [ "$needed" -gt 0 ] && exit 1
  [ "$broken" -gt 0 ] && exit 3
  exit 0
fi

# 3. Which to do: the named ones, or the owner's marks in a picker (fzf):
# the needed ones marked to start with, done ones only with --all.
picked=()
if [ ${#named[@]} -gt 0 ]; then
  for n in "${named[@]}"; do
    for ((i = 1; i <= total; i++)); do [ "${S_name[i]}" != "$n" ] || picked+=("$i"); done
  done
else
  # All done: say nothing (a darwin switch prints nothing then).
  if [ "$needed" = 0 ] && [ "$broken" = 0 ] && [ "$all" = 0 ]; then
    [ "$others" = 0 ] || echo "($others system step(s) not checked: \`sudo finish-setup\` for those.)"
    exit 0
  fi
  # Broken checks above the picker: never offered.
  if [ "$broken" -gt 0 ]; then
    printf '%sChecks that failed%s (the check needs fixing; not offered):\n' "$bold$red" "$off"
    for ((i = 1; i <= total; i++)); do
      [ "${S_state[i]}" = broken ] || continue
      printf '  %s  %s%s%s\n' "${S_label[i]}" "$dim" "${S_src[i]}" "$off"
      printf '%s\n' "${S_out[i]}" | indent 3 "      "
    done
  fi
  offered=$needed
  [ "$all" = 0 ] || offered=$((needed + $(count ok)))
  if [ "$offered" = 0 ]; then
    [ "$others" = 0 ] || echo "($others system step(s) not checked: \`sudo finish-setup\` for those.)"
    exit 3
  fi

  # Each step's preview: what it does, more about it, why it is needed, where.
  previews=$(mktemp -d)
  trap 'rm -rf "$previews"' EXIT
  lines='' start='' pos=0
  for ((i = 1; i <= total; i++)); do
    case ${S_state[i]} in
      needed) ;;
      ok) [ "$all" = 1 ] || continue ;;
      *) continue ;;
    esac
    pos=$((pos + 1))
    [ "${S_state[i]}" != needed ] || start+="pos($pos)+toggle+"
    lines+="$i"$'\t'"$(row "$i" ' ')"$'\n'
    {
      printf '%s%s%s\n' "$bold" "${S_desc[i]}" "$off"
      if [ "${S_state[i]}" = ok ]; then
        printf '\n%sDone: its check passes; marked, it runs again.%s\n' "$green" "$off"
      elif [ -n "${S_out[i]}" ]; then
        printf '\n%sWhy it is needed:%s\n%s\n' "$yellow" "$off" "${S_out[i]}"
      fi
      [ -z "${S_details[i]}" ] || printf '\n%s\n' "${S_details[i]}"
      if [ -n "${S_actions[i]}" ]; then
        printf '\n%sWhat it takes:%s\n' "$bold" "$off"
        printf '%s\n' "${S_actions[i]}" | awk -F '\t' '
          { how = $1 == "ask" ? " (asks you)" : $1 == "instructions" ? " (by hand)" : ""
            printf "%d. %s%s\n", NR, $2, how }'
      fi
      w=$(waits_for "$i")
      [ -z "$w" ] || printf '\n%sWaits for%s %s: it runs once that is done.\n' "$yellow" "$off" "$w"
      [ -z "${S_src[i]}" ] || printf '\n%sDefined in%s %s\n' "$dim" "$off" "${S_src[i]}"
    } > "$previews/$i"
  done
  hidden=''
  [ "$all" = 1 ] || [ "$(count ok)" = 0 ] || hidden=" · $(count ok) done, hidden (--all shows them)"
  header="Setup steps on $(uname -n): ${needed} needed${hidden}
Space marks · ↑/↓ moves · Enter does the marked ones · Esc or q: none"
  color=()
  [ -n "$bold" ] || color=(--no-color)
  chosen=$(printf '%s' "$lines" | fzf --multi --ansi "${color[@]}" \
    --delimiter=$'\t' --with-nth=2.. --layout=reverse --height='~100%' \
    --no-sort --disabled --info=hidden --prompt='' --pointer='▶' --marker='✓' \
    --header="$header" --header-first \
    --bind="space:toggle+down,q:abort,start:${start}first" \
    --preview="cat -- $previews/{1}" --preview-window='down,14,wrap') || {
    echo "Nothing done: \`finish-setup\` again when you are ready."
    exit 1
  }
  mapfile -t picked < <(printf '%s\n' "$chosen" | cut -f1)
fi

# 4. The walk, in checklist order.
mapfile -t picked < <(printf '%s\n' "${picked[@]}" | sort -n)
is_picked() { printf '%s\n' "${picked[@]}" | grep -qx "$1"; }

# A picked step may come after needed ones that were not: offer those too,
# and those they come after in turn.
for ((q = 0; q < ${#picked[@]}; q++)); do
  i=${picked[q]}
  [ "${S_state[i]}" != broken ] || continue
  for n in ${S_after[i]}; do
    for ((j = 1; j <= total; j++)); do
      [ "${S_name[j]}" = "$n" ] && [ "${S_user[j]}" = "${S_user[i]}" ] && [ "${S_state[j]}" = needed ] || continue
      is_picked "$j" && continue
      answer=''
      read -r -p "${S_label[i]} comes after ${S_label[j]}, still needed: ${S_desc[j]}
${bold}Do that first?${off} [Y/n] " answer || { echo; answer=n; }
      [ "$interrupted" = 0 ] || { echo; echo "Nothing done."; exit 1; }
      case $answer in n* | N*) ;; *) picked+=("$j") ;; esac
    done
  done
done
mapfile -t picked < <(printf '%s\n' "${picked[@]}" | sort -n)

# Where the walk is, among the picked steps: done, left, this one, to come.
walk_line() {
  local here=$1 j line=''
  [ ${#picked[@]} -gt 1 ] || return 0
  for j in "${picked[@]}"; do
    line+="${line:+$dim · $off}"
    if [ "$j" = "$here" ]; then
      line+="$bold$cyan▶ ${S_label[j]}$off"
    elif [ "$j" -gt "$here" ]; then
      line+="$dim○ ${S_label[j]}$off"
    elif [ "${S_state[j]}" = ok ]; then
      line+="$green✓$off ${S_label[j]}"
    else
      line+="$yellow-$off ${S_label[j]}"
    fi
  done
  printf '\n%s' "$line"
}

done_steps=() later_steps=() broken_steps=()
k=0
for i in "${picked[@]}"; do
  k=$((k + 1))
  if [ "$quit" = 1 ]; then
    [ "${S_state[i]}" = ok ] || later_steps+=("${S_label[i]}")
    continue
  fi
  l=${S_label[i]} u=${S_user[i]} stopped_at=''
  # An earlier step may have changed what this one sees: one that was
  # needed when picked and is done now is left alone.
  if [ "$ran" = 1 ]; then
    was=${S_state[i]}
    progress "${dim}Checking $l again…${off}"
    probe "$u" "${S_check[i]}"
    progress ''
    S_state[i]=$state S_out[i]=$out
    if [ "$was" = needed ] && [ "$state" = ok ]; then
      printf '\n%s━━ (%d/%d) %s%s  %sdone meanwhile (an earlier step saw to it)%s\n' "$bold$cyan" "$k" "${#picked[@]}" "$l" "$off" "$green" "$off"
      continue
    fi
  fi
  walk_line "$i"
  printf '\n%s━━ (%d/%d) %s%s  %s%s%s\n' "$bold$cyan" "$k" "${#picked[@]}" "$l" "$off" "$dim" "${S_src[i]}" "$off"
  w=$(waits_for "$i")
  if [ -n "$w" ] && [ "${S_state[i]}" != broken ]; then
    later_steps+=("$l")
    printf '%s-- waits for %s: not run now%s\n' "$yellow" "$w" "$off"
    continue
  fi
  printf '%s%s%s\n' "$bold" "${S_desc[i]}" "$off"
  case ${S_state[i]} in
    broken)
      broken_steps+=("$l")
      printf '%s\n' "${S_out[i]}" | indent
      printf '%s-- not run: its check failed and needs fixing%s\n' "$red" "$off"
      continue
      ;;
    ok)
      printf '%sDone already (its check passes): running it again.%s\n' "$green" "$off"
      ;;
  esac
  if [ "${S_state[i]}" = needed ] && [ -n "${S_out[i]}" ]; then
    printf '%sWhy it is needed:%s\n' "$yellow" "$off"
    printf '%s\n' "${S_out[i]}" | indent
  fi
  [ -z "${S_details[i]}" ] || printf '%s\n' "${S_details[i]}" | indent
  echo

  ran=1
  while :; do
    if [ -n "${S_actions[i]}" ]; then
      # A step in several parts (finish-setup-actions.sh) says where it was
      # left by its exit status, and has asked about failures itself.
      as "$u" "${S_run[i]}" "${bold:+1}"
      code=$?
      if [ "$code" -gt 100 ] && [ "$code" -lt 200 ]; then
        n=$((code - 100))
        stopped_at=" (stopped at $n/$(printf '%s\n' "${S_actions[i]}" | wc -l | tr -d ' '): $(printf '%s\n' "${S_actions[i]}" | sed -n "${n}p" | cut -f2-))"
        code=0
      fi
    else
      as "$u" "${S_run[i]}"
      code=$?
    fi
    stopped=$interrupted
    if [ "$interrupted" = 1 ]; then
      interrupted=0
      printf '\n%s-- interrupted%s\n' "$yellow" "$off"
    elif [ "$code" != 0 ]; then
      printf '%s-- it failed (exit %d)%s\n' "$red" "$code" "$off"
    fi
    progress "${dim}Checking $l again…${off}"
    probe "$u" "${S_check[i]}"
    progress ''
    S_state[i]=$state S_out[i]=$out
    [ "$interrupted" = 0 ] || quit=1
    # A run that failed (and it shows): once more, perhaps.
    if [ "$code" != 0 ] && [ "$state" = needed ] && [ "$stopped" = 0 ] && [ "$quit" = 0 ]; then
      answer=''
      read -r -p "${bold}Try it again?${off} [y/N] " answer || { echo; answer=n; }
      [ "$interrupted" = 0 ] || { quit=1 answer=n; }
      case $answer in y* | Y*) continue ;; esac
    fi
    break
  done
  case $state in
    ok)
      done_steps+=("$l")
      printf '%s-- done%s\n' "$green" "$off"
      ;;
    needed)
      later_steps+=("$l$stopped_at")
      printf '%s-- still needed%s%s\n' "$yellow" "$off" "$stopped_at"
      [ -z "$out" ] || printf '%s\n' "$out" | indent 8
      ;;
    broken)
      broken_steps+=("$l")
      printf '%s-- its check failed afterwards:%s\n' "$red" "$off"
      printf '%s\n' "$out" | indent 8
      ;;
  esac
  # Interrupted with more to come: go on, or leave the rest for later.
  if [ "$stopped" = 1 ] && [ "$quit" = 0 ] && [ "$k" -lt ${#picked[@]} ]; then
    answer=''
    read -r -p "${bold}Go on with the rest?${off} [Y/n] " answer || answer=n
    [ "$interrupted" = 0 ] || answer=n
    case $answer in n* | N*) quit=1 ;; esac
  fi
done

# 5. The summary, and what was not picked.
needed=$(count needed)
broken=$(count broken)
echo
printf '%sSummary%s\n' "$bold" "$off"
[ ${#done_steps[@]} = 0 ] || printf '  %sdone%s            %s\n' "$green" "$off" "$(join "${done_steps[@]}")"
[ ${#later_steps[@]} = 0 ] || printf '  %sleft for later%s  %s\n' "$yellow" "$off" "$(join "${later_steps[@]}")"
broken_steps=()
for ((i = 1; i <= total; i++)); do [ "${S_state[i]}" != broken ] || broken_steps+=("${S_label[i]}"); done
[ ${#broken_steps[@]} = 0 ] || printf '  %scheck failed%s    %s\n' "$red" "$off" "$(join "${broken_steps[@]}")"
unpicked=()
for ((i = 1; i <= total; i++)); do
  [ "${S_state[i]}" = needed ] || continue
  is_picked "$i" || unpicked+=("${S_label[i]}")
done
[ ${#unpicked[@]} = 0 ] || printf '  %snot picked%s      %s\n' "$dim" "$off" "$(join "${unpicked[@]}")"
[ "$needed" = 0 ] || echo "$needed step(s) still needed: \`finish-setup\` again when you are ready."
[ "$others" = 0 ] || echo "($others system step(s) not checked: \`sudo finish-setup\` for those.)"
[ "$needed" -gt 0 ] && exit 1
[ "$broken" -gt 0 ] && exit 3
exit 0
