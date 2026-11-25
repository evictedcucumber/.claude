#!/usr/bin/env bash
#
# PreToolUse hook for the Bash tool that keeps "read-only" subagents read-only.
#
# Subagents inherit the parent's permission mode and ignore their own, so a
# prompt asking an agent to "only run read-only commands" is not enforced. This
# hook is: it exits 0 only for commands on a small read-only allowlist and
# exits 2 (block, reason on stderr) for everything else. It fails closed: any
# error, malformed input, or empty command blocks.
#
# Usage in an agent's frontmatter:
#   command: '"$HOME/.claude/hooks/readonly-bash.sh"'                 # no test runners
#   command: '"$HOME/.claude/hooks/readonly-bash.sh" --allow-tests'   # plus test runners
#
# It is deliberately CONSERVATIVE. False rejects are fine, false accepts are
# not. It rejects what it cannot reason about (newlines, control characters,
# command and process substitution, ${...}, $'...', comments, redirections
# other than < file, 2>&1, >/dev/null, 2>/dev/null and &>/dev/null, background
# jobs, unquoted parentheses, variables), then tokenizes the rest the way bash does
# (single and double quotes, backslash escapes) and splits it into commands at
# unquoted ; && || and |. Each command's first word must be an unquoted,
# allowlisted command, and its flags are checked on the dequoted words, so
# obfuscated flags such as -ex''ec are seen as -exec. A word that contains an
# unquoted glob or brace character is recorded, and commands whose flags
# matter reject it, because bash would expand it into words the checks never
# saw.
#
# Reads stay inside the project ($CLAUDE_PROJECT_DIR): every argument and
# option value of a file-reading command must resolve (symlinks included, with
# GNU realpath) to a path under the project root, against the working
# directory the command will really have, which the hook tracks through cd.
# That rules out ~, .. components, paths under /proc and /net, and absolute
# paths elsewhere. Globs are expanded here as bash would (blocking if that takes
# over 5 seconds) and every match is checked too. cd is allowed only to ./dir or an absolute path inside the
# project, because the Bash tool keeps its working directory between calls
# (this applies to every agent, since git honors the .git/config of the repo it
# runs in, and git -C is checked the same way). Use the Read, Grep and Glob
# tools to read anywhere else.
#
# Test runners (npm test, pytest, cargo test, go test, Invoke-Pester and
# Invoke-ScriptAnalyzer via pwsh, ...) are opt-in via --allow-tests, and so is
# "nix develop [--no-write-lock-file] -c <allowlisted command>", which runs the
# command in the flake's default dev shell. They EXECUTE PROJECT CODE
# (package.json scripts, Makefiles, conftest.py, build.rs, shellHook) with the
# user's privileges, so only enable them for agents that review trusted code.
# Each runner has an allowlist of options; anything else is rejected, and so
# are all arguments after -- for npm, pnpm and yarn. Test runners can still
# write files (snapshots, __pycache__, .pytest_cache, build dirs), so
# "read-only" is only best effort for them.
#
# It assumes bash syntax. Unquoted parentheses are rejected, which covers zsh's
# glob qualifiers, but zsh's EXTENDED_GLOB operators (^x, x#) are not; leave
# that option off if the Bash tool runs zsh.
#
# It also refuses arguments that name well-known secret files (~/.ssh,
# credentials, every .env.*, ...). That check is best effort; the real controls
# are the project-only reads above and that read-only agents have no network
# tools.

set -euo pipefail

# Exit status 1 from a hook is a non-blocking error (the call would proceed),
# so make every exit path other than the explicit "allow" below exit 2.
ALLOWED=0
trap 'if [[ $ALLOWED -ne 1 ]]; then exit 2; fi' EXIT

ALLOW_TESTS=0
if [[ "${1:-}" == "--allow-tests" ]]; then
  ALLOW_TESTS=1
fi

block() {
  {
    echo "Blocked by the read-only Bash hook: $1."
    echo "This subagent is read-only and may only run allowlisted read-only commands (ls, cat, grep, rg, find, git log/diff/show/status, etc.). Do not retry this command in another form; use a read-only alternative or report what you could not check."
  } >&2
  exit 2
}

# ---------------------------------------------------------------- read input
command -v jq >/dev/null 2>&1 || block "jq is not installed, so the hook cannot read the command (install jq)"
input=$(cat) || block "could not read hook input"
cmd=$(printf '%s' "$input" | jq -er '
  .tool_input.command
  | select(type == "string")
  | select(contains("\u0000") | not)
') || block "could not read a command from the hook input"
[[ -n "${cmd//[[:space:]]/}" ]] || block "empty command"
# The session's working directory. Empty if missing.
hook_cwd=$(printf '%s' "$input" | jq -r '.cwd // empty | select(type == "string")' 2>/dev/null) || hook_cwd=

# ----------------------------------------------------------- project paths
# GNU realpath -m resolves symlinks in the parts of a path that exist. Without
# it (macOS), fall back to lexical normalisation.
have_realpath=0
if realpath -m -- / >/dev/null 2>&1; then
  have_realpath=1
fi

lexical_norm() {
  local part IFS=/
  local -a parts out=()
  read -ra parts <<<"$1" || true
  for part in "${parts[@]}"; do
    case "$part" in
      '' | .) ;;
      ..) if ((${#out[@]} > 0)); then unset "out[$((${#out[@]} - 1))]"; fi ;;
      *) out+=("$part") ;;
    esac
  done
  printf '/%s' "${out[@]}"
}

norm_path() {
  if ((have_realpath == 1)); then
    realpath -m -- "$1"
  else
    lexical_norm "$1"
  fi
}

# The project root: $CLAUDE_PROJECT_DIR, else the session's cwd. Empty if
# neither is a usable absolute path, in which case absolute paths are refused.
root=${CLAUDE_PROJECT_DIR:-}
[[ "$root" == /?* ]] || root=$hook_cwd
root_n=
if [[ "$root" == /?* ]]; then
  root_n=$(norm_path "$root") || root_n=
  [[ "$root_n" == /?* ]] || root_n=
fi

# True if absolute path $1 is under /proc or /net (/net/<host> is automounted,
# which looks the host up in DNS).
is_proc_or_net() {
  case "$1" in /proc | /proc/* | /net | /net/*) return 0 ;; esac
  return 1
}

# True if absolute path $1 is inside the project root.
in_root() {
  local r
  [[ -n "$root_n" ]] || return 1
  ! is_proc_or_net "$1" || return 1
  r=$(norm_path "$1") || return 1
  ! is_proc_or_net "$r" || return 1
  [[ "$r" == "$root_n" || "$r" == "$root_n"/* ]]
}

# The possible working directories while the command line runs: the session's
# cwd, then each cd target. A cd can fail or run in a subshell, so the earlier
# ones stay possible.
cwds=()
cwd_start=$hook_cwd
[[ "$cwd_start" == /?* ]] || cwd_start=$root_n
if [[ -n "$cwd_start" ]]; then
  cwds=("$(norm_path "$cwd_start")")
fi

# True if $1 points outside the project: ~, any .. component, or a path that
# does not resolve under the root from every possible working directory.
outside_path() {
  local p=$1 c
  case "$p" in
    '~'* | .. | ../* | */../* | */..) return 0 ;;
    /*) in_root "$p" || return 0; return 1 ;;
  esac
  ((${#cwds[@]} > 0)) || return 0
  for c in "${cwds[@]}"; do
    in_root "$c/$p" || return 0
  done
  return 1
}

cwd_ok() {
  local c
  [[ "$hook_cwd" == /?* && -n "$root_n" ]] || return 1
  for c in "${cwds[@]}"; do
    in_root "$c" || return 1
  done
}

# ------------------------------------------- whole-command syntax rejections
if [[ "$cmd" == *$'\n'* || "$cmd" == *$'\r'* ]]; then
  block "multi-line commands are not allowed"
fi
if [[ "${cmd//$'\t'/ }" == *[[:cntrl:]]* ]]; then
  block "control characters are not allowed"
fi
# shellcheck disable=SC2016 # the $( and ${ patterns are meant literally
case "$cmd" in
  *'`'* | *'$('* | *'<('* | *'>('* | *'${'* | *'$['*)
    block "command or process substitution, \${...} and \$[...] are not allowed" ;;
  # $'...' decodes escapes such as \x2d, which would hide flags from the checks below.
  *"\$'"* | *'$"'*)
    block "\$'...' and \$\"...\" quoting are not allowed" ;;
esac

# ----------------------------------------------------------------- tokenize
# Splits $cmd into commands (segs, words joined by $US) the way bash would,
# recording for each command whether any word had an unquoted $ (seg_var) or
# glob or brace character (seg_glob), whether its first word was a plain
# literal (seg_lit), the operator before it (seg_sep: ; && || | or empty), and
# the files of its "< file" redirections (seg_in, joined by $US).
US=$'\x1f'
segs=()
seg_var=()
seg_glob=()
seg_lit=()
seg_sep=()
seg_in=()
cur=
cin=
csep=
cvar=0
cglob=0
clit=1
nwords=0
word=
inword=0
wquoted=0
wvar=0
wglob=0

end_word() {
  if ((inword == 0)); then return 0; fi
  cur+=$word$US
  if ((nwords == 0)) && ((wquoted == 1 || wvar == 1 || wglob == 1)); then clit=0; fi
  nwords=$((nwords + 1))
  if ((wvar == 1)); then cvar=1; fi
  if ((wglob == 1)); then cglob=1; fi
  word=
  inword=0
  wquoted=0
  wvar=0
  wglob=0
}

end_seg() {
  end_word
  segs+=("$cur")
  seg_var+=("$cvar")
  seg_glob+=("$cglob")
  seg_lit+=("$clit")
  seg_sep+=("$csep")
  seg_in+=("$cin")
  cur=
  cin=
  csep=
  cvar=0
  cglob=0
  clit=1
  nwords=0
}

# True if position $1 ends a word (end of input, blank, or an operator).
is_boundary() {
  local c=${cmd:$1:1}
  [[ -z "$c" || "$c" == ' ' || "$c" == $'\t' || "$c" == ';' || "$c" == '|' || "$c" == '&' ]]
}

# Accepts the exact redirection $2 starting at position $1 and skips it, or blocks.
redirect() {
  local start=$1 form=$2
  if [[ "${cmd:start:${#form}}" == "$form" ]] && is_boundary $((start + ${#form})); then
    i=$((start + ${#form} - 1))
    word=
    inword=0
    wquoted=0
    wvar=0
    wglob=0
    return 0
  fi
  block "redirections other than 2>&1, >/dev/null, 2>/dev/null and &>/dev/null are not allowed"
}

# Accepts "< file" at position i and records the file for the command, or
# blocks. The file must be a plain path word ([A-Za-z0-9._/+-]), so heredocs,
# here-strings, <>, <&, and quoted, expanded or glob targets are not allowed.
input_redirect() {
  local LC_ALL=C j=$((i + 1)) target=
  case "${cmd:j:1}" in
    '<' | '>' | '&' | '(') block "redirections other than < file, 2>&1, >/dev/null, 2>/dev/null and &>/dev/null are not allowed" ;;
  esac
  while [[ "${cmd:j:1}" == ' ' || "${cmd:j:1}" == $'\t' ]]; do j=$((j + 1)); done
  while [[ "${cmd:j:1}" == [A-Za-z0-9._/+-] ]]; do
    target+=${cmd:j:1}
    j=$((j + 1))
  done
  if [[ -z "$target" ]] || ! is_boundary "$j"; then
    block "< needs a plain file name (letters, digits and . _ / + -) after it"
  fi
  cin+=$target$US
  i=$((j - 1))
}

# True if the character after position $1 starts a parameter expansion.
dollar_expands() {
  local nx=${cmd:$(($1 + 1)):1}
  [[ -n "$nx" && "$nx" != ' ' && "$nx" != $'\t' ]]
}

n=${#cmd}
q=
for ((i = 0; i < n; i++)); do
  c=${cmd:i:1}
  if [[ "$q" == "'" ]]; then
    if [[ "$c" == "'" ]]; then q=; else word+=$c; fi
    continue
  fi
  if [[ "$q" == '"' ]]; then
    case "$c" in
      '"') q= ;;
      "\\")
        # Inside double quotes a backslash escapes only $ " \ (` is rejected above).
        nx=${cmd:i+1:1}
        case "$nx" in
          '$' | '"' | "\\") word+=$nx; i=$((i + 1)) ;;
          *) word+="\\" ;;
        esac ;;
      '$') if dollar_expands "$i"; then wvar=1; fi; word+=$c ;;
      *) word+=$c ;;
    esac
    continue
  fi
  case "$c" in
    ' ' | $'\t') end_word ;;
    ';')
      end_seg
      csep=';' ;;
    '|')
      nx=${cmd:i+1:1}
      if [[ "$nx" == '|' ]]; then
        i=$((i + 1))
        end_seg
        csep='||'
      elif [[ "$nx" == '&' ]]; then
        block "|& is not allowed"
      else
        end_seg
        csep='|'
      fi ;;
    '&')
      nx=${cmd:i+1:1}
      if [[ "$nx" == '&' ]]; then
        i=$((i + 1))
        end_seg
        csep='&&'
      elif [[ "$nx" == '>' ]] && ((inword == 0)); then
        redirect "$i" '&>/dev/null'
      else
        block "background jobs (&) are not allowed"
      fi ;;
    '>')
      if ((inword == 0)); then
        redirect "$i" '>/dev/null'
      elif [[ "$word" == 2 ]] && ((wquoted == 0)); then
        if [[ "${cmd:i:3}" == '>&1' ]]; then
          redirect $((i - 1)) '2>&1'
        else
          redirect $((i - 1)) '2>/dev/null'
        fi
      else
        block "redirections other than 2>&1 and >/dev/null are not allowed"
      fi ;;
    '<')
      if ((inword == 1)); then block "< must start a word (as in 'cat < file')"; fi
      input_redirect ;;
    # Subshells, and in zsh glob qualifiers like *(e:...:) that run code.
    '(' | ')') block "unquoted parentheses are not allowed" ;;
    '#')
      if ((inword == 0)); then block "comments are not allowed"; fi
      word+=$c ;;
    "\\")
      ((i + 1 < n)) || block "a trailing backslash is not allowed"
      word+=${cmd:i+1:1}
      i=$((i + 1))
      inword=1
      wquoted=1 ;;
    "'" | '"')
      q=$c
      inword=1
      wquoted=1 ;;
    '$')
      if dollar_expands "$i"; then wvar=1; fi
      word+=$c
      inword=1 ;;
    '*' | '?' | '[' | '{')
      wglob=1
      word+=$c
      inword=1 ;;
    *)
      word+=$c
      inword=1 ;;
  esac
done
[[ -z "$q" ]] || block "unterminated quote"
end_seg

# ------------------------------------------------------------ command checks
# Set per command by check_segment: toks (dequoted words), cmdword, seg_has_var,
# seg_has_glob.

# For commands whose flags matter: reject anything bash would expand into words
# the flag checks don't see (unquoted globs, brace expansion). Variables are
# rejected for every command in check_segment.
no_globs() {
  if ((seg_has_glob == 1)); then
    block "unquoted glob or brace patterns are not allowed in '$cmdword' commands; quote them"
  fi
}

is_test_cmd() {
  local LC_ALL=C a=${toks[0]} b=${toks[1]:-} c=${toks[2]:-} d=${toks[3]:-} e
  case "$a" in
    pytest) return 0 ;;
    npm) [[ "$b" == test || ( "$b" == run && "$c" == test ) ]] ;;
    pnpm | yarn | cargo | go | make) [[ "$b" == test ]] ;;
    python | python3) [[ "$b" == -m && "$c" == pytest ]] ;;
    # --no stops npx from downloading a missing package from the registry.
    npx) [[ "$b" == --no && ( "$c" == jest || ( "$c" == vitest && "$d" == run ) ) ]] ;;
    pwsh) e=${toks[4]:-}
      e=${e,,}
      [[ "$b" == -NoProfile && "$c" == -NonInteractive && "$d" == -Command \
        && ( "$e" == invoke-pester || "$e" == invoke-scriptanalyzer ) ]] ;;
    *) return 1 ;;
  esac
}

# A hook that runs past the harness timeout lets the command through, so give
# up well before that.
time_check() {
  ((SECONDS < 20)) || block "the command took too long to check"
}

# Blocks word $2, resolved against directory $1 (symlinks included), if it is a
# secret file or lies under .git. Only the path below the project root counts.
# $3 is "/" for a word, and "" for a glob match, where a bare .git is let
# through because dotglob adds it to every *.
check_resolved_secret() {
  local r rel
  [[ "$root_n" == /?* ]] || return 0
  if [[ "$2" == /* ]]; then r=$2; else r=$1/$2; fi
  r=$(norm_path "$r") || block "could not resolve '$2'"
  [[ "$r" == "$root_n"/* ]] || return 0
  rel=${r#"$root_n"}
  if is_secret_name "$rel" || [[ "$rel$3" == */.git/* ]]; then
    block "'$2' resolves to '$rel', a secret file or inside .git"
  fi
}

# check_resolved_secret for word $1 in every possible working directory.
check_resolved_path() {
  local c
  if [[ "$1" == /* ]]; then
    check_resolved_secret / "$1" /
    return 0
  fi
  for c in "${cwds[@]}"; do
    check_resolved_secret "$c" "$1" /
  done
}

# An argument or option value: block if it, or any piece after = : , @
# (--x=require=/y, file:///y), points outside the project, names a secret file
# once resolved, or lies under .git.
check_path_word() {
  local t=$1 p
  local -a pieces=() words=("$1")
  time_check
  IFS='=:,@' read -ra pieces <<<"$t" || true
  if [[ "${pieces[*]}" != "$t" ]]; then words+=("${pieces[@]}"); fi
  for p in "${words[@]}"; do
    if outside_path "$p"; then
      block "'$t' is outside the project"
    fi
    check_resolved_path "$p"
  done
}

# npm, pnpm and yarn: only a few package-manager flags (their parsers accept
# abbreviations and config overrides). Arguments after -- go to whatever runner
# the test script uses, so they are rejected.
check_pm_args() {
  local i t
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    case "$t" in
      --) block "arguments after '--' are not allowed for ${toks[0]}" ;;
      --silent | -s | --if-present) ;;
      -*) block "'$t' is not allowed for ${toks[0]}" ;;
      *) check_path_word "$t" ;;
    esac
  done
}

# jest and vitest. Long names are compared lowercase without - or _, because
# both accept --runInBand, --run-in-band and --runinband alike.
check_node_args() {
  local i t n name val rest done_opts=0 r
  local -a rs
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 1)) || [[ "$t" != -* ]]; then
      check_path_word "$t"
      continue
    fi
    if [[ "$t" == -- ]]; then
      done_opts=1
      continue
    fi
    if [[ "$t" == --* ]]; then
      n=${t#--}
      n=${n,,}
      name=${n%%=*}
      name=${name//[-_]/}
      val=
      [[ "$t" == *=* ]] && val=${t#*=}
      case "$name" in
        runinband | ci | verbose | silent | bail | testnamepattern | testpathpattern \
          | testpathpatterns | testpathignorepatterns | onlychanged | changedsince | lastcommit \
          | findrelatedtests | listtests | maxworkers | minworkers | passwithnotests \
          | detectopenhandles | forceexit | nostacktrace | colors | expand | errorondeprecated \
          | logheapusage | usestderr | json | randomize | seed | showseed | shard | testtimeout \
          | hooktimeout | selectprojects | onlyfailures | run | hideskippedtests | isolate \
          | fileparallelism | allowonly | retry | project | changed | sequence.shuffle \
          | sequence.seed) ;;
        pool)
          case "${val,,}" in
            threads | forks | vmthreads | vmforks) ;;
            *) block "'$t' needs a built-in pool, attached (--pool=forks)" ;;
          esac ;;
        reporter | reporters)
          # Built-in reporters only, attached; anything else can be a module path.
          [[ -n "$val" ]] || block "'$t' needs its value attached (--reporter=NAME)"
          IFS=',' read -ra rs <<<"${val,,}" || true
          ((${#rs[@]} > 0)) || block "'$t' has no reporter"
          for r in "${rs[@]}"; do
            case "$r" in
              default | verbose | dot | basic | tap | tap-flat | json | junit | summary \
                | github-actions | hanging-process | spec | list | min | progress | tree) ;;
              *) block "'$t' loads a reporter module" ;;
            esac
          done ;;
        no*)
          case "${name#no}" in
            cache | colors | coverage | watch | watchman | isolate | fileparallelism) ;;
            *) block "'$t' is not an allowlisted test-runner option" ;;
          esac ;;
        *) block "'$t' is not an allowlisted test-runner option" ;;
      esac
      [[ -z "$val" ]] || check_path_word "$val"
      continue
    fi
    # Short options: -i -b -e -f take no value; -t and -w take one, attached
    # or in the next word. Bundles are rejected.
    rest=${t:2}
    case "${t:1:1}" in
      i | b | e | f) [[ -z "$rest" ]] || block "bundled short options such as '$t' are not allowed" ;;
      t | w) [[ -z "$rest" ]] || check_path_word "$rest" ;;
      *) block "'$t' is not an allowlisted test-runner option" ;;
    esac
  done
}

# pytest (argparse). Long options must be spelled out in full; abbreviations
# are rejected rather than resolved.
check_pytest_args() {
  local i t name val s j ch rest done_opts=0
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 1)) || [[ "$t" != -* ]]; then
      # @file reads more arguments from a file the hook never sees.
      [[ "$t" != @* ]] || block "'$t' reads pytest arguments from a file"
      check_path_word "$t"
      continue
    fi
    if [[ "$t" == -- ]]; then
      done_opts=1
      continue
    fi
    if [[ "$t" == --* ]]; then
      name=${t#--}
      name=${name%%=*}
      val=
      [[ "$t" == *=* ]] && val=${t#*=}
      case "$name" in
        verbose | quiet | exitfirst | lf | last-failed | ff | failed-first | nf | new-first \
          | sw | stepwise | sw-skip | stepwise-skip | lfnf | last-failed-no-failures | co \
          | collect-only | collectonly | fixtures | fixtures-per-test | markers | strict-markers \
          | strict-config | strict | showlocals | no-showlocals | no-header | no-summary \
          | disable-warnings | disable-pytest-warnings | runxfail | full-trace | setup-show \
          | setup-only | setup-plan | doctest-modules | doctest-continue-on-failure | cache-show \
          | cache-clear | continue-on-collection-errors | no-cov | benchmark-skip \
          | benchmark-disable | benchmark-only | version | help | maxfail | tb | capture \
          | durations | durations-min | deselect | ignore | ignore-glob | color | code-highlight \
          | doctest-glob | show-capture | log-level | log-cli-level | timeout | count \
          | numprocesses | maxprocesses | reruns | reruns-delay | only-rerun | verbosity) ;;
        import-mode)
          case "$val" in '' | prepend | append | importlib) ;; *) block "'$t' has an unknown import mode" ;; esac ;;
        *) block "'$t' is not an allowlisted pytest option" ;;
      esac
      [[ -z "$val" ]] || check_path_word "$val"
      continue
    fi
    # Short options may be bundled, and the first one that takes a value takes
    # the rest of the word (or the next word): -xvs, -kfoo, -rA, -p no:NAME.
    s=${t:1}
    for ((j = 0; j < ${#s}; j++)); do
      ch=${s:j:1}
      rest=${s:j+1}
      case "$ch" in
        v | q | x | s | l) ;;
        # -W is left out: a warning filter's category (-W ignore::pkg.Warning) is imported.
        k | m | r | n)
          [[ -z "$rest" ]] || check_path_word "$rest"
          break ;;
        p)
          # -p loads any importable module as a plugin; only -p no:NAME
          # (disable a plugin) is allowed.
          [[ -n "$rest" ]] || rest=${toks[i + 1]:-}
          [[ "$rest" == no:* ]] || block "'$t' loads a pytest plugin"
          break ;;
        *) block "'$t' is not an allowlisted pytest option" ;;
      esac
    done
  done
}

# go test. Go's flag package accepts -flag, --flag and -test.flag.
check_go_args() {
  local i t f name val
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if [[ "$t" != -* ]]; then
      check_path_word "$t"
      continue
    fi
    [[ "$t" != -- ]] || block "'--' is not allowed for go test"
    f=${t#-}
    f=${f#-}
    f=${f#test.}
    name=${f%%=*}
    val=
    [[ "$f" == *=* ]] && val=${f#*=}
    case "$name" in
      v | race | short | failfast | json | cover | benchmem | x | n | a | msan | asan \
        | trimpath | fullpath)
        case "$val" in '' | true | false) ;; *) block "'$t' takes true or false" ;; esac ;;
      run | skip | count | timeout | parallel | p | cpu | tags | bench | benchtime | coverpkg \
        | list | vet) ;;
      covermode)
        case "$val" in '' | set | count | atomic) ;; *) block "'$t' has an unknown cover mode" ;; esac ;;
      shuffle)
        case "$val" in '' | on | off | [0-9]*) ;; *) block "'$t' has an unknown shuffle value" ;; esac ;;
      mod)
        # -mod=mod rewrites go.mod and downloads modules; a separate value
        # word would skip this check, so it must be attached.
        case "$val" in readonly | vendor) ;; *) block "'$t' must be -mod=readonly or -mod=vendor" ;; esac ;;
      *) block "'$t' is not an allowlisted go test option" ;;
    esac
    [[ -z "$val" ]] || check_path_word "$val"
  done
}

# Invoke-Pester and Invoke-ScriptAnalyzer. pwsh -Command parses its arguments
# as PowerShell source, so each must be an allowlisted option name or a plain
# word. The C locale keeps Unicode dashes, quotes and letters from matching.
# Values are never positional: each follows an option that takes exactly one.
check_pwsh_args() {
  local LC_ALL=C i t lt allowed opt=
  local cmdlet=${toks[4]}
  case "${cmdlet,,}" in
    invoke-pester) allowed=" -path -excludepath -tagfilter -excludetagfilter -fullnamefilter -output " ;;
    *) allowed=" -path -recurse -settings -severity -includerule -excluderule -reportsummary " ;;
  esac
  for ((i = 5; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    lt=${t,,}
    if [[ "$t" =~ ^-[A-Za-z]+$ ]]; then
      [[ -z "$opt" ]] || block "'$opt' needs a value, not '$t'"
      [[ "$allowed" == *" $lt "* ]] || block "'$t' is not an allowlisted ${toks[4]} option"
      case "$lt" in -recurse | -reportsummary) ;; *) opt=$t ;; esac
    elif [[ "$t" =~ ^[A-Za-z0-9_./*-]+$ && "$t" != -* ]]; then
      [[ -n "$opt" ]] || block "'$t' is a value with no option before it"
      # Old Pester reads -Output as -OutputXml, a file to write.
      case "${opt,,}=$lt" in
        -output=diagnostic | -output=detailed | -output=normal | -output=minimal | -output=none \
          | -severity=error | -severity=warning | -severity=information | -severity=parseerror) ;;
        -output=* | -severity=*) block "'$t' is not an allowed $opt value" ;;
        *) check_path_word "$t" ;;
      esac
      opt=
    else
      block "'$t' is not a plain option or value for pwsh"
    fi
  done
  [[ -z "$opt" ]] || block "'$opt' needs a value"
}

# cargo test: cargo options, then libtest options after --.
check_cargo_args() {
  local i t name val s j ch rest libtest=0
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if [[ "$t" == -- ]]; then
      ((libtest == 0)) || block "a second '--' is not allowed for cargo test"
      libtest=1
      continue
    fi
    if [[ "$t" != -* ]]; then
      check_path_word "$t"
      continue
    fi
    if [[ "$t" == --* ]]; then
      name=${t#--}
      name=${name%%=*}
      val=
      [[ "$t" == *=* ]] && val=${t#*=}
      if ((libtest == 0)); then
        case "$name" in
          workspace | all | lib | bins | bin | tests | test | benches | bench | examples | example \
            | doc | all-targets | no-fail-fast | package | exclude | features | all-features \
            | no-default-features | release | profile | locked | frozen | offline | quiet | verbose \
            | jobs | no-run | color | message-format | keep-going | ignore-rust-version | target) ;;
          *) block "'$t' is not an allowlisted cargo test option" ;;
        esac
      else
        case "$name" in
          nocapture | no-capture | test-threads | exact | ignored | include-ignored | skip | list \
            | show-output | quiet | color | test | bench) ;;
          format)
            case "$val" in '' | pretty | terse) ;; *) block "'$t' has an unknown format" ;; esac ;;
          *) block "'$t' is not an allowlisted test-binary option" ;;
        esac
      fi
      [[ -z "$val" ]] || check_path_word "$val"
      continue
    fi
    s=${t:1}
    for ((j = 0; j < ${#s}; j++)); do
      ch=${s:j:1}
      rest=${s:j+1}
      if ((libtest == 1)); then
        [[ "$ch" == q ]] || block "'$t' is not an allowlisted test-binary option"
        continue
      fi
      case "$ch" in
        q | v | r) ;;
        p | F | j)
          [[ -z "$rest" ]] || check_path_word "$rest"
          break ;;
        *) block "'$t' is not an allowlisted cargo test option" ;;
      esac
    done
  done
}

check_test_flags() {
  local t i
  cwd_ok || block "the working directory is outside the project"
  case "${toks[0]}" in
    pytest) check_pytest_args 1 ;;
    python | python3) check_pytest_args 3 ;;
    npm) if [[ "${toks[1]}" == run ]]; then check_pm_args 3; else check_pm_args 2; fi ;;
    pnpm | yarn) check_pm_args 2 ;;
    npx) if [[ "${toks[2]}" == jest ]]; then check_node_args 3; else check_node_args 4; fi ;;
    cargo) check_cargo_args 2 ;;
    go) check_go_args 2 ;;
    pwsh) check_pwsh_args ;;
    make)
      # make runs whatever the Makefile says, so allow only plain "make test" with a
      # few scheduling flags (no other targets, variables, -C, -f, -E, ...).
      for ((i = 2; i < ${#toks[@]}; i++)); do
        t=${toks[i]}
        [[ "$t" =~ ^(-j[0-9]*|--jobs(=[0-9]+)?|-k|--keep-going|-s|--silent|--quiet)$ ]] \
          || block "'$t' is not allowed for make test"
      done ;;
  esac
}

# Adds directory $1, resolved against every possible working directory, to the
# possible working directories.
push_cwd() {
  local c known target dup
  pushed_cwds=()
  for c in "${cwds[@]}"; do
    if [[ "$1" == /* ]]; then target=$1; else target=$c/$1; fi
    target=$(norm_path "$target")
    pushed_cwds+=("$target")
    dup=0
    for known in "${cwds[@]}"; do
      if [[ "$known" == "$target" ]]; then dup=1; fi
    done
    if ((dup == 0)); then cwds+=("$target"); fi
  done
  ((${#cwds[@]} <= 16)) || block "too many directory changes in one command line"
}

# cd only inside the project. The Bash tool keeps its working directory between
# calls, so a cd elsewhere would point later test runs, or git with another
# repo's .git/config (pagers, diff drivers), at a tree outside the project.
check_cd() {
  local d
  ((${#toks[@]} == 2)) || block "cd needs exactly one directory"
  d=${toks[1]}
  ((seg_has_var == 0 && seg_has_glob == 0)) || block "cd with variables or globs is not allowed"
  case "$d" in
    # A bare name is looked up in CDPATH first.
    /* | . | ./*) ;;
    *) block "cd needs ./dir or an absolute path inside the project" ;;
  esac
  cwd_ok || block "the working directory is outside the project"
  if outside_path "$d"; then
    block "'$d' is outside the project; cd only inside it"
  fi
  check_resolved_path "$d"
  push_cwd "$d"
  # If the next command follows this cd with &&, it runs only where the cd
  # succeeded. That holds only if nothing before the cd can skip it (|| or |).
  case "${seg_sep[seg_idx]}" in
    '' | ';' | '&&') cd_cwds=("${pushed_cwds[@]}") ;;
  esac
}

# True if path $1 names a well-known secret file. Keep secret_names (used by the
# recursive search scan) in sync with this list.
is_secret_name() {
  case "$1" in
    *.ssh | *.ssh/* | *.gnupg* | *.aws/* | *.aws | *.kube/* | *.docker/config.json \
      | *.netrc | *.npmrc | *.pypirc | *.git-credentials | *.credentials.json | *id_rsa* \
      | *id_ed25519* | *id_ecdsa* | *gh/hosts.yml | .env | */.env | .env.* | */.env.* \
      | *.config/gcloud | *.config/gcloud/* | *.azure | *.azure/* \
      | *.pgpass | *.cargo/credentials* | *credentials.tfrc.json | *.config/sops \
      | *.config/sops/* | *.config/age | *.config/age/* | *.config/nix/nix.conf \
      | .git/config | */.git/config | *.git/config.worktree | *.git/worktrees/*/config* \
      | *.git/modules/*/config*)
      return 0 ;;
  esac
  return 1
}

# Blocks a word, or any piece of it after = : , @ (HEAD:.env), that names a
# well-known secret file.
check_secret_word() {
  local t=$1 w
  local -a pieces=()
  # .git//config and .git/./config name the same file as .git/config.
  while [[ "$t" == *//* ]]; do t=${t//\/\//\/}; done
  while [[ "$t" == */./* ]]; do t=${t//\/.\//\/}; done
  IFS='=:,@' read -ra pieces <<<"$t" || true
  for w in "$t" "${pieces[@]}"; do
    if is_secret_name "$w"; then block "'$t' looks like a secret file"; fi
  done
}

# Prints, NUL-separated, what glob word $2 expands to in directory $1, then an
# empty entry if it finished within 5 seconds (patterns like **/**/**/x can run
# for a long time, and a hook that times out lets the command through). Dotfiles
# and ** are included even if the Bash tool's shell would skip them.
expand_glob() {
  # shellcheck disable=SC2016 # $1 and $2 belong to the inner bash
  timeout 5 "$BASH" -c '
    cd -- "$1" 2>/dev/null || exit 0
    shopt -s nullglob dotglob globstar
    IFS=
    for m in $2; do
      printf "%s\0" "$m"
    done
  ' _ "$1" "$2" && printf '\0'
}

# A glob can reach secret names and symlinks that the word itself never shows,
# so expand it as bash would in each possible cwd and check every match.
check_glob_word() {
  local t=$1 c m matches=0 complete
  case "$t" in
    *'{'*) block "brace patterns are not allowed in '$cmdword' commands" ;;
  esac
  for c in "${cwds[@]}"; do
    complete=0
    while IFS= read -r -d '' m; do
      if [[ -z "$m" ]]; then complete=1; continue; fi
      ((++matches <= 200)) || block "'$t' matches too many files"
      [[ "$m" != -* ]] || block "'$t' matches '$m', which looks like an option"
      time_check
      check_secret_word "$m"
      in_root "$c/$m" || block "'$t' matches '$m', which is outside the project"
      check_resolved_secret "$c" "$m" ""
    done < <(expand_glob "$c" "$t")
    ((complete == 1)) || block "expanding '$t' failed or took too long"
  done
}

# The value of a short option may be attached to it, even in a bundle
# (-nfFILE), so check every suffix from the third character on, as a path and
# as a secret name (-f.env). A lone "/" is skipped as a path (cut -d/). The
# cost grows with the length, so long tokens are refused.
check_short_option() {
  local t=$1 k
  ((${#t} <= 100)) || block "option '${t:0:20}...' is too long to check"
  for ((k = 2; k < ${#t}; k++)); do
    check_secret_word "${t:k}"
    [[ "${t:k}" == / ]] || check_path_word "${t:k}"
  done
}

# Blocks options that start with $1 and have no =value (--exclude-f FILE would
# use up the pattern exemption in check_read_args); $2 is the full option name.
check_attached_value() {
  local t i
  for ((i = 1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    case "$t" in
      "$1"*=*) ;;
      "$1"*) block "'$t' needs its value attached (use $2=FILE)" ;;
    esac
  done
}

# uniq writes to a second operand, so allow one operand and only exact
# options. -f -s -w take a number, attached or as the next word.
check_uniq() {
  local i t operands=0 done_opts=0
  for ((i = 1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 1)) || [[ "$t" != -?* ]]; then
      operands=$((operands + 1))
      check_path_word "$t"
      continue
    fi
    case "$t" in
      --) done_opts=1 ;;
      --count | --repeated | --unique | --ignore-case | --zero-terminated) ;;
      --all-repeated | --group) ;;
      --all-repeated=* | --group=*)
        [[ "${t#*=}" =~ ^[a-z]+$ ]] || block "uniq '$t' is not an allowlisted option" ;;
      --skip-fields=* | --skip-chars=* | --check-chars=*)
        [[ "${t#*=}" =~ ^[0-9]+$ ]] || block "uniq '$t' is not an allowlisted option" ;;
      -[cdDiuz]*)
        [[ "$t" =~ ^-[cdDiuz]+$ ]] || block "uniq '$t' is not an allowlisted option" ;;
      -[fsw])
        [[ "${toks[i + 1]:-}" =~ ^[0-9]+$ ]] || block "uniq '$t' needs a numeric value"
        i=$((i + 1)) ;;
      -[fsw][0-9]*)
        [[ "${t:2}" =~ ^[0-9]+$ ]] || block "uniq '$t' is not an allowlisted option" ;;
      *) block "uniq '$t' is not an allowlisted option" ;;
    esac
  done
  ((operands <= 1)) || block "uniq with an output operand would write a file"
}

# tr reads stdin; its operands are character sets, not paths.
check_tr() {
  local i t operands=0 done_opts=0
  for ((i = 1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 1)) || [[ "$t" != -?* ]]; then
      operands=$((operands + 1))
      continue
    fi
    case "$t" in
      --) done_opts=1 ;;
      --complement | --delete | --squeeze-repeats | --truncate-set1) ;;
      -[cCdst]*)
        [[ "$t" =~ ^-[cCdst]+$ ]] || block "tr '$t' is not an allowlisted option" ;;
      *) block "tr '$t' is not an allowlisted option" ;;
    esac
  done
  ((operands <= 2)) || block "tr takes at most two operands"
}

# True if a grep-like command in toks[$1..] takes its pattern from an option:
# -e or -f, or a long option that may be --regexp or --file. Words after -- don't count.
pattern_option_given() {
  local i
  for ((i = $1; i < ${#toks[@]}; i++)); do
    case "${toks[i]}" in
      --) return 1 ;;
      --r* | --f* | -[ef]* | -[!-]*[ef]*) return 0 ;;
    esac
  done
  return 1
}

# File-reading commands: every argument, and the value of every option, must
# stay inside the project. $1 is the index of the first argument to check. $2
# is 1 for grep-like commands, whose first non-option word is a pattern, not a
# path, unless -e or -f (or a long option that may be --regexp or --file) is given.
# Every word after -- is an argument, and is checked in full.
check_read_args() {
  local i t val skip=${2:-0} done_opts=0
  if pattern_option_given "$1"; then skip=0; fi
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((seg_has_glob == 1)); then
      case "$t" in
        *['*?[{']*) check_glob_word "$t" ;;
      esac
    fi
    if ((done_opts == 0)) && [[ "$t" == -?* ]]; then
      if [[ "$t" == -- ]]; then
        done_opts=1
      elif [[ "$t" == --* ]]; then
        val=
        [[ "$t" != *=* ]] || val=${t#*=}
        [[ -z "$val" ]] || check_path_word "$val"
      else
        check_short_option "$t"
      fi
    else
      val=$t
      if ((skip == 1)); then val=; skip=0; fi
      [[ -z "$val" ]] || check_path_word "$val"
    fi
  done
}

# git branch, listing only: any other option or a plain operand would create,
# delete, rename or configure a branch, or open an editor. $1 is the index of
# the first argument.
check_git_branch() {
  local i t list_mode=0 operands=0 done_opts=0
  for ((i = $1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 1)) || [[ "$t" != -?* ]]; then
      operands=$((operands + 1))
      continue
    fi
    case "$t" in
      --) done_opts=1 ;;
      -a | --all | -r | --remotes | -i | --ignore-case | --show-current \
        | --no-color | --no-column) ;;
      -l | --list | -v | -vv | --verbose) list_mode=1 ;;
      --contains | --no-contains | --merged | --no-merged | --points-at) list_mode=1 ;;
      --contains=?* | --no-contains=?* | --merged=?* | --no-merged=?* | --points-at=?*)
        list_mode=1 ;;
      # --sort=signature would run gpg.
      --sort=*sign*) block "git branch '$t' can run gpg" ;;
      --sort=?*)
        [[ "${t#--sort=}" =~ ^-?[a-z]+(:[a-z]+)?$ ]] || block "git branch '$t' is not an allowlisted option" ;;
      --abbrev=*)
        [[ "${t#--abbrev=}" =~ ^[0-9]+$ ]] || block "git branch '$t' is not an allowlisted option" ;;
      *) block "git branch '$t' is not an allowlisted option" ;;
    esac
  done
  if ((operands > 0 && list_mode == 0)); then
    block "git branch with an operand but no list option would create a branch"
  fi
}

# Names a recursive search must not reach: .git and the secret files that can
# sit in a project (keep in sync with is_secret_name).
secret_names=(.git .env '.env.*' .netrc .npmrc .pypirc .git-credentials .pgpass .credentials.json
  '*id_rsa*' '*id_ed25519*' '*id_ecdsa*' .ssh '.gnupg*' .aws .kube .docker .azure)

# Prints, NUL-separated, the first entry named in secret_names under directory
# $1, then an empty entry if the scan finished within 5 seconds. find exits 1
# for unreadable directories, which is fine; a timeout (124) or a missing find
# is not.
find_secret_entry() {
  local rc=0 name
  local -a expr=()
  for name in "${secret_names[@]}"; do expr+=(-o -name "$name"); done
  timeout 5 find -H "$1" \( "${expr[@]:1}" \) -print0 -quit 2>/dev/null || rc=$?
  if ((rc <= 1)); then printf '\0'; fi
}

# Blocks a recursive search of path word $2, resolved against directory $1, if
# it would reach a .git entry or a .env file. A path that does not exist or is
# not a directory is skipped: single files are checked as arguments.
scan_search_dir() {
  local dir real m found='' complete=0
  time_check
  if [[ "$2" == /* ]]; then dir=$2; else dir=$1/$2; fi
  real=$(norm_path "$dir") || block "could not resolve '$2'"
  [[ -d "$real" ]] || return 0
  case "/$real/" in
    */.git/*) block "$cmdword would read '$real' (use the Grep tool or a narrower directory)" ;;
  esac
  # BSD find has no -quit and would fail with exit 1.
  find /dev/null -quit >/dev/null 2>&1 || block "recursive searches need GNU find"
  while IFS= read -r -d '' m; do
    if [[ -z "$m" ]]; then complete=1; else found=$m; fi
  done < <(find_secret_entry "$real")
  [[ -z "$found" ]] || block "$cmdword would read '$found' (use the Grep tool or a narrower directory)"
  ((complete == 1)) || block "scanning '$real' for .git and secret files failed or took too long"
}

# Runs scan_search_dir on path word $1 in every possible working directory of
# the command (search_cwds); a glob is expanded first, as in check_glob_word.
check_search_root() {
  local c m
  for c in "${search_cwds[@]}"; do
    # Quoted words are not expanded by the command, so scan the word itself too.
    scan_search_dir "$c" "$1"
    case "$1" in
      *['*?[']*)
        while IFS= read -r -d '' m; do
          if [[ -n "$m" ]]; then scan_search_dir "$c" "$m"; fi
        done < <(expand_glob "$c" "$1") ;;
    esac
  done
}

# Splits the options of a recursive search command (toks[1..]) into
# search_roots, the path words it may search, and search_from_cwd, 1 if it may
# also search the working directory (no path operand). $1 lists the short
# options that take a value; $2 is 1 if the command reads stdin instead when it
# has no path operand and a pipe or "< file" feeds it; $3 lists the long options
# that take no value. Any other long option without = may take the next word,
# so the operands are unknown: then every word is a possible root. -e, -f,
# --regexp, --file and rg's --files mean no operand is a pattern. $4 lists the
# options that make the command print something and not search.
split_search_args() {
  local value_opts=$1 stdin_pipe=$2 flag_opts=" $3 " no_search_opts=" ${4:-} " i j t n ch
  local unknown=0 done_opts=0 pattern=1 no_search=0
  local -a operands=()
  for ((i = 1; i < ${#toks[@]}; i++)); do
    t=${toks[i]}
    if ((done_opts == 0)) && [[ "$no_search_opts" == *" $t "* ]]; then
      no_search=1
    elif ((done_opts == 0)) && [[ "$t" == -- ]]; then
      done_opts=1
    elif ((done_opts == 0)) && [[ "$t" == --?* ]]; then
      [[ "$t" == *=* || "$flag_opts" == *" $t "* ]] || unknown=1
      # Long options may be abbreviated.
      n=${t%%=*}
      if [[ --regexp == "$n"* || --files == "$n"* ]]; then pattern=0; fi
    elif ((done_opts == 0)) && [[ "$t" == -?* ]]; then
      # The first short option that takes a value uses the rest of the word, or the next word.
      for ((j = 1; j < ${#t}; j++)); do
        ch=${t:j:1}
        if [[ "$value_opts" == *"$ch"* ]]; then
          if [[ "$ch" == [ef] ]]; then pattern=0; fi
          if [[ -z "${t:j+1}" ]]; then i=$((i + 1)); fi
          break
        fi
      done
    else
      operands+=("$t")
    fi
  done
  search_roots=("${operands[@]:pattern}")
  search_from_cwd=0
  if ((${#search_roots[@]} == 0 || unknown == 1)); then search_from_cwd=1; fi
  if ((unknown == 1)); then search_roots=("${toks[@]:1}"); fi
  if ((stdin_pipe == 1)) && [[ "${seg_sep[seg_idx]}" == '|' || -n "${seg_in[seg_idx]}" ]]; then
    search_from_cwd=0
  fi
  if ((no_search == 1 && unknown == 0)); then
    search_roots=()
    search_from_cwd=0
  fi
}

# Long options that take no value, by exact name.
grep_flag_opts='--extended-regexp --fixed-strings --basic-regexp --perl-regexp --ignore-case
  --word-regexp --line-regexp --invert-match --count --files-with-matches --files-without-match
  --line-number --only-matching --quiet --silent --no-messages --with-filename --no-filename --text
  --byte-offset --initial-tab --line-buffered --no-group-separator --recursive --color --colour'
rg_flag_opts='--case-sensitive --crlf --fixed-strings --ignore-case --invert-match --line-regexp
  --mmap --multiline --multiline-dotall --no-unicode --null-data --pcre2 --smart-case
  --stop-on-nonmatch --text --word-regexp --auto-hybrid-regex --no-pcre2-unicode --binary
  --glob-case-insensitive --hidden --ignore-file-case-insensitive --no-ignore --no-ignore-global
  --no-ignore-dot --no-ignore-exclude --no-ignore-files --no-ignore-parent --no-ignore-vcs
  --no-require-git --one-file-system --unrestricted --block-buffered --byte-offset --vimgrep
  --column --no-context-separator --heading --help --include-zero --line-buffered --line-number
  --no-line-number --max-columns-preview --null --files --only-matching --passthru --pretty
  --quiet --trim --with-filename --no-filename --sort-files --count --count-matches
  --files-with-matches --files-without-match --json --debug --no-ignore-messages --no-messages
  --stats --trace --no-config --pcre2-version --type-list --version'
grep_flag_opts=${grep_flag_opts//$'\n'/ }
rg_flag_opts=${rg_flag_opts//$'\n'/ }

# Short options that take a value: GNU grep, and the ugrep that Claude Code's
# grep shell function runs.
gnu_grep_value_opts=ABCDXdefm
ugrep_value_opts=ABCDJKMNOdefgmt

# True if short-option word $1 sets one of the options in $3, reading the
# options in $2 as taking a value.
short_option_set() {
  local j ch
  for ((j = 1; j < ${#1}; j++)); do
    ch=${1:j:1}
    [[ "$3" != *"$ch"* ]] || return 0
    [[ "$2" != *"$ch"* ]] || return 1
  done
  return 1
}

# Blocks a recursive search whose roots (search_roots, search_from_cwd) would
# reach .git or a .env file.
check_search_roots() {
  local c r
  local -A seen=()
  if ((search_from_cwd == 1)); then
    cwd_ok || block "a $cmdword search from the working directory needs a working directory inside the project"
    for c in "${search_cwds[@]}"; do scan_search_dir "$c" .; done
  fi
  for r in "${search_roots[@]}"; do
    [[ -z "${seen["k$r"]:-}" ]] || continue
    seen["k$r"]=1
    check_search_root "$r"
  done
}

check_git() {
  local i=1 n=${#toks[@]} t sub
  while ((i < n)); do
    case "${toks[i]}" in
      --no-pager | --no-optional-locks) i=$((i + 1)) ;;
      -C)
        # Another repo's .git/config can run programs (pager, diff drivers).
        ((i + 1 < n)) || block "git -C needs a directory"
        if outside_path "${toks[i + 1]}"; then
          block "git -C '${toks[i + 1]}' is outside the project"
        fi
        check_resolved_path "${toks[i + 1]}"
        push_cwd "${toks[i + 1]}"
        i=$((i + 2)) ;;
      *) break ;;
    esac
  done
  ((i < n)) || block "git needs an allowlisted subcommand"
  sub=${toks[i]}
  case "$sub" in
    diff | log | show | status | grep | blame | ls-files | rev-parse | shortlog \
      | merge-base | cat-file | ls-tree | branch) ;;
    *) block "git subcommand '$sub' is not on the read-only allowlist" ;;
  esac
  if [[ "$sub" == branch ]]; then check_git_branch $((i + 1)); fi
  if [[ "$sub" == grep ]]; then check_read_args $((i + 1)) 1; else check_read_args $((i + 1)); fi
  for ((i = i + 1; i < n; i++)); do
    t=${toks[i]}
    case "$t" in
      # --output writes a file. Long options may be abbreviated (--out=x).
      --ou | --out | --outp | --outpu | --ou=* | --out=* | --outp=* | --outpu=* | --output*)
        block "git '$t' writes a file" ;;
      --ext* | --exec* | --textc*)
        block "git '$t' can run external programs" ;;
      # gpg verifies signatures: --show-signature, and %G in a pretty format.
      --show-s* | *%G*) block "git '$t' can run gpg" ;;
      # --no-index reads arbitrary directories.
      --no-i*) block "git '$t' reads files outside the repository" ;;
    esac
    if [[ "$sub" == cat-file ]]; then
      # --textconv and --filters run configured programs; both may be abbreviated.
      case "$t" in
        --te* | --fi*) block "git cat-file '$t' can run external programs" ;;
      esac
    fi
    if [[ "$sub" == grep ]]; then
      check_attached_value --exclude-f --exclude-from
      # Short options may be bundled (-nO), so check any single-dash token.
      case "$t" in
        --op*) block "git grep '$t' can run a pager program" ;;
        --u*) block "git grep '$t' searches untracked files, .env included" ;;
        --*) ;;
        -*O*) block "git grep '$t' can run a pager program" ;;
      esac
    fi
  done
}

cd_cwds=()

# $1 is the index of the command in segs.
check_segment() {
  local idx=$1 t i
  local -a inputs=()
  # cd_cwds, if set, is where a cd just before this command left it (see check_cd).
  search_cwds=("${cwds[@]}")
  if [[ "${seg_sep[idx]}" == '&&' && ${#cd_cwds[@]} -gt 0 ]]; then search_cwds=("${cd_cwds[@]}"); fi
  cd_cwds=()
  toks=()
  IFS=$US read -ra toks <<<"${segs[idx]}" || true
  IFS=$US read -ra inputs <<<"${seg_in[idx]}" || true
  # Files of "< file" are read before the command runs, so before any cd.
  for t in "${inputs[@]}"; do
    check_secret_word "$t"
    check_path_word "$t"
  done
  ((${#toks[@]} > 0)) || return 0 # empty command
  cmdword=${toks[0]}
  seg_has_var=${seg_var[idx]}
  seg_has_glob=${seg_glob[idx]}
  seg_idx=$idx
  # Plain first word only: "rm", \rm, $X and the like fail.
  [[ "${seg_lit[idx]}" == 1 ]] || block "'$cmdword' must be a plain, unquoted command name"
  if ((seg_has_var == 1)); then
    block "variable expansion is not allowed in '$cmdword' commands"
  fi

  for t in "${toks[@]}"; do
    case "$t" in
      *--output*) block "'--output' could write a file" ;;
    esac
  done
  for ((i = 1; i < ${#toks[@]}; i++)); do
    time_check
    check_secret_word "${toks[i]}"
  done
  check_command 0
}

# Checks toks as one command. $1 is 1 when it runs under "nix develop -c".
check_command() {
  local nested=$1 i t recursive=0 grep_from_cwd
  local -a pieces grep_roots
  cmdword=${toks[0]}
  case "$cmdword" in
    pwd | true) ;;
    echo | basename | dirname | which)
      # A glob would list files, and ~ (also after =) expands to a home directory.
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          *'~'*) block "'${toks[i]}' could expand to a home directory" ;;
        esac
      done ;;
    uniq)
      no_globs
      check_uniq ;;
    tr)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          *'~'*) block "'${toks[i]}' could expand to a home directory" ;;
        esac
      done
      check_tr ;;
    cat | head | cut | stat | realpath) check_read_args 1 ;;
    diff)
      check_read_args 1
      # diff compares same-named files in two directories, with or without -r.
      # --from-file=DIR and --to-file=DIR name a directory after the =.
      search_roots=()
      for ((i = 1; i < ${#toks[@]}; i++)); do
        IFS='=:,@' read -ra pieces <<<"${toks[i]}" || true
        search_roots+=("${toks[i]}" "${pieces[@]}")
      done
      search_from_cwd=0
      check_search_roots ;;
    ls)
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          --de*) block "ls '${toks[i]}' follows symlinks" ;;
          --*) ;;
          -*[LH]*) block "ls '${toks[i]}' follows symlinks" ;;
        esac
      done
      check_read_args 1 ;;
    wc)
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          --f*) block "wc '${toks[i]}' reads file names from a file" ;;
        esac
      done
      check_read_args 1 ;;
    grep)
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          --der*) block "grep '${toks[i]}' follows symlinks" ;;
          --qu*) block "grep '${toks[i]}' is interactive" ;;
          --*) ;;
          -*[RS]*) block "grep '${toks[i]}' follows symlinks" ;;
          -*Q*) block "grep '${toks[i]}' is interactive" ;;
        esac
      done
      check_attached_value --exclude-f --exclude-from
      check_read_args 1 1
      # Claude Code's grep (ugrep) searches a directory operand recursively
      # without -r, and -NUM or --depth make it search the working directory.
      for ((i = 1; i < ${#toks[@]}; i++)); do
        t=${toks[i]}
        case "$t" in
          --rec* | --di* | --dep*) recursive=1 ;;
          --*) ;;
          -?*)
            if short_option_set "$t" "$gnu_grep_value_opts" rd \
              || short_option_set "$t" "$ugrep_value_opts" rd0123456789; then
              recursive=1
            fi ;;
        esac
      done
      # The two greps read short options differently (-X takes a value only in
      # GNU grep), so search the roots of both readings.
      split_search_args "$gnu_grep_value_opts" $((1 - recursive)) "$grep_flag_opts"
      grep_roots=("${search_roots[@]}")
      grep_from_cwd=$search_from_cwd
      split_search_args "$ugrep_value_opts" $((1 - recursive)) "$grep_flag_opts"
      search_roots+=("${grep_roots[@]}")
      ((grep_from_cwd == 0)) || search_from_cwd=1
      check_search_roots ;;
    jq)
      for ((i = 1; i < ${#toks[@]}; i++)); do
        # env and $ENV expose the environment, secrets included.
        if [[ "${toks[i]}" =~ (^|[^A-Za-z0-9_.])(env|\$ENV)($|[^A-Za-z0-9_]) ]]; then
          block "jq '${toks[i]}' can read the environment"
        fi
        # Modules are loaded from any path, and -f can read a program that imports them.
        if [[ "${toks[i]}" =~ (^|[^A-Za-z0-9_])(import|include|modulemeta)($|[^A-Za-z0-9_]) ]]; then
          block "jq '${toks[i]}' can load modules from outside the project"
        fi
        case "${toks[i]}" in
          --library-path* | --from-file*) block "jq '${toks[i]}' can load modules from outside the project" ;;
          --*) ;;
          -*[Lf]*) block "jq '${toks[i]}' can load modules from outside the project" ;;
        esac
      done
      check_read_args 1 ;;
    cd)
      ((nested == 0)) || block "cd under nix develop has no effect"
      check_cd ;;
    nix)
      # The dev shell evaluates the flake and runs its shellHook, which is
      # project code, so it needs --allow-tests. No flake reference, and no nix
      # option but --no-write-lock-file: only the default shell of the current
      # directory.
      ((ALLOW_TESTS == 1 && nested == 0)) || block "'nix' is not an allowlisted read-only command"
      no_globs
      i=2
      [[ "${toks[2]:-}" != --no-write-lock-file ]] || i=3
      if [[ "${toks[1]:-}" != develop || "${toks[i]:-}" != -c ]] || ((${#toks[@]} < i + 2)); then
        block "only 'nix develop [--no-write-lock-file] -c <allowlisted command>' is allowed"
      fi
      cwd_ok || block "the working directory is outside the project"
      toks=("${toks[@]:i+1}")
      check_command 1 ;;
    tail)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          # Following a file never exits, so the call hangs until it times out.
          --f* | --retry*) block "tail '${toks[i]}' follows the file and never exits" ;;
          --*) ;;
          -*[fF]*) block "tail '${toks[i]}' follows the file and never exits" ;;
        esac
      done
      check_read_args 1 ;;
    printf)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          -v*) block "printf -v assigns variables" ;;
        esac
      done ;;
    file)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          --co*) block "file '${toks[i]}' writes a compiled magic file" ;;
          --f*) block "file '${toks[i]}' reads file names from a file" ;;
          --*) ;;
          -*C*) block "file '${toks[i]}' writes a compiled magic file" ;;
          -*f*) block "file '${toks[i]}' reads file names from a file" ;;
        esac
      done
      check_read_args 1 ;;
    find)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          -exec | -execdir | -ok | -okdir | -delete | -fprint | -fprint0 | -fprintf | -fls)
            block "find '${toks[i]}' can run commands or write files" ;;
          -files0-from) block "find '${toks[i]}' reads file names from a file" ;;
          -L | -H | -follow) block "find '${toks[i]}' follows symlinks" ;;
        esac
      done
      check_read_args 1 ;;
    rg)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          --pre* | --hostname-bin*) block "rg '${toks[i]}' runs an external program" ;;
          --search-z*) block "rg '${toks[i]}' runs decompression programs" ;;
          --fo*) block "rg '${toks[i]}' follows symlinks" ;;
          --*) ;;
          -*z*) block "rg '${toks[i]}' runs decompression programs" ;;
          -*L*) block "rg '${toks[i]}' follows symlinks" ;;
        esac
      done
      check_attached_value --ignore-f --ignore-file
      check_read_args 1 1
      split_search_args ABCEMTdefgjmrt 1 "$rg_flag_opts" '-h -V --help --version --type-list --pcre2-version'
      check_search_roots ;;
    sort)
      no_globs
      for ((i = 1; i < ${#toks[@]}; i++)); do
        case "${toks[i]}" in
          # -o/--output write a file; --compress-program runs a program.
          # Long options may be abbreviated; short ones bundled (-ro).
          --o* | --co*) block "sort '${toks[i]}' writes a file or runs a program" ;;
          --fil*) block "sort '${toks[i]}' reads file names from a file" ;;
          --*) ;;
          -*o*) block "sort '${toks[i]}' writes a file or runs a program" ;;
        esac
      done
      check_read_args 1 ;;
    git)
      no_globs
      cwd_ok || block "the working directory is outside the project"
      check_git ;;
    *)
      if ((ALLOW_TESTS == 1)) && is_test_cmd; then
        no_globs
        check_test_flags
      else
        block "'$cmdword' is not an allowlisted read-only command"
      fi ;;
  esac
}

for ((k = 0; k < ${#segs[@]}; k++)); do
  check_segment "$k"
done

ALLOWED=1
exit 0
