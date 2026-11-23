#!/usr/bin/env bash
#
# Table-driven tests for readonly-bash.sh. Run: hooks/test-readonly-bash.sh
#
# Each case is "<expect> <mode> <command>", where expect is allow (exit 0) or
# block (exit 2), and mode is "ro" (no flags) or "tests" (--allow-tests).
# Add a case for every bypass you fix so it stays fixed.

set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
hook=$here/readonly-bash.sh
fail=0
count=0
# Guards against a truncated case table passing with "all 0 cases passed".
min_cases=1048

# The hook fails OPEN if Claude Code can't execute it, so check every mode bit.
for script in "$here"/*.sh; do
  if [[ ! -x "$script" ]]; then
    echo "FAIL: $script is not executable (run: chmod +x $script)"
    fail=1
  fi
done

# Runs the hook on the JSON in stdin. check_hook <expect> <mode> <project-dir> <label> [reason]
# A block must also print the reason substring on stderr.
check_hook() {
  local expect=$1 mode=$2 proj=$3 label=$4 reason=${5:-} rc want err
  local -a args=()
  [[ "$mode" == tests ]] && args=(--allow-tests)
  err=$(CLAUDE_PROJECT_DIR=$proj bash "$hook" "${args[@]}" 2>&1 >/dev/null)
  rc=$?
  [[ "$expect" == allow ]] && want=0 || want=2
  count=$((count + 1))
  if [[ $rc -ne $want ]]; then
    printf 'FAIL: expected %s (exit %d), got exit %d [%s]: %s\n' "$expect" "$want" "$rc" "$mode" "$label"
    fail=1
  elif [[ -n "$reason" && "$err" != *"$reason"* ]]; then
    printf 'FAIL: expected reason "%s" [%s]: %s\n      got: %s\n' "$reason" "$mode" "$label" "$err"
    fail=1
  fi
}

# The project root is /repo, which doesn't need to exist (realpath -m).
# run <expect> <mode> <command> [cwd] [project-dir] [reason]
run() {
  local json
  json=$(jq -n --arg c "$3" --arg d "${4:-/repo}" '{cwd: $d, tool_input: {command: $c}}')
  check_hook "$1" "$2" "${5:-/repo}" "$3" "${6:-}" <<<"$json"
}

# run_input <expect> <hook input as JSON> [reason]: for malformed or odd input.
run_input() {
  check_hook "$1" ro /repo "$2" "${3:-}" <<<"$2"
}

# Splits "<command> => <reason>" into $cmd and $reason.
split_reason() {
  reason=
  if [[ "$cmd" == *' => '* ]]; then
    reason=${cmd##* => }
    cmd=${cmd%% => *}
  fi
}

valid_case() {
  [[ "$1" =~ ^(allow|block)$ && "$2" =~ ^(ro|tests)$ && -n "$3" ]]
}

while IFS= read -r line; do
  [[ -z "$line" || "$line" == '#'* ]] && continue
  read -r expect mode cmd <<<"$line"
  split_reason
  if ! valid_case "$expect" "$mode" "$cmd"; then
    echo "FAIL: malformed case: $line"
    fail=1
    continue
  fi
  run "$expect" "$mode" "$cmd" "" "" "$reason"
done <<'CASES'
# --- plain read-only commands
allow ro ls -la
allow ro cat README.md
allow ro grep -rn foo . 2>/dev/null | head -5
allow ro ls 2>&1 | head
allow ro cd ./sub && ls
block ro cd /tmp && ls
block ro cd sub
allow ro find . -name '*.md'
allow ro find . -name "*.md" -type f
allow ro find . -name \*.md
allow ro cat *.md
allow ro grep -rn TODO src
allow ro jq .a f
allow ro rg -n foo src
allow ro sort -u file
allow ro sort README.md | uniq -c | sort -rn
allow ro uniq -c README.md
allow ro uniq -f 1 README.md
allow ro uniq -f1 -c README.md
allow ro uniq --group=prepend README.md
allow ro uniq -- README.md
block ro uniq README.md out.txt
block ro uniq -c README.md out
block ro uniq -f 1 a b
block ro uniq --skip-f=1 x
block ro uniq README.md /etc/x
block ro uniq /etc/passwd
block ro uniq -f x README.md
block ro uniq -o x
allow ro tr a-z A-Z
allow ro tr -d '\r'
allow ro tr / _
allow ro tr -cd a-z
block ro tr a b /etc/*
block ro tr a ~root
block ro tr a b c
block ro tr -o a b
allow ro git branch
allow ro git branch -a
allow ro git branch -vv
allow ro git branch --show-current
allow ro git branch --list 'feat*'
allow ro git branch --contains HEAD
allow ro git branch -r --merged main
allow ro git branch --sort=-committerdate --abbrev=8
block ro git branch newbranch
block ro git branch -d x
block ro git branch -D x
block ro git branch -m a b
block ro git branch -c a b
block ro git branch -f x HEAD
block ro git branch -u origin/x
block ro git branch --set-upstream-to=origin/x
block ro git branch --edit-description
block ro git branch --ed
block ro git branch '--format=%(signature)'
block ro git branch --sort=signature
block ro git branch -a newname
block ro git branch -va
block ro git branch --color=always
block ro cat .git/config
block ro grep url .git/config
block ro cat sub/.git/config
block ro cat .git/worktrees/x/config.worktree
block ro cat .git//config
block ro cat .git/./config
block ro cat .git/modules/x/config
block ro cat .config/nix//nix.conf
block ro grep -f.env README.md
block ro rg -nf.env x README.md
allow ro tail -n 20 file
allow ro jq . settings.json
allow ro stat -c %n file
allow ro printf '%s\n' hi
# --- git
allow ro git status
allow ro git status --porcelain
allow ro git --no-optional-locks status
allow ro git --no-pager log --oneline -n 5
allow ro git diff HEAD~1
allow ro git -C sub log
allow ro git cat-file -p HEAD
block ro git -c core.pager=x log
block ro git push
block ro git diff --output=x
block ro git diff --out=x
block ro git show --ext-diff
block ro git log -p --textconv
block ro git cat-file --textconv HEAD:x
block ro git cat-file --filters HEAD:x
block ro git cat-file --fil HEAD:x
block ro git cat-file --tex HEAD:x
block ro git grep -O foo
block ro git grep --open-files-in-pager foo
block ro git log $X
block ro git log -- *.md
allow ro git log -- '*.md'
# --- shell syntax
block ro ls; rm x
block ro ls && rm x
block ro ls || rm x
block ro ls | sh
block ro ls &
block ro (rm x)
block ro echo hi > x
allow ro cat < x
block ro cat <<<x
block ro wc -l $(ls)
block ro wc -l `ls`
block ro cat ${HOME}/x
block ro diff <(ls) x
block ro "rm" x
block ro \rm x
block ro $X
block ro FOO=1 ls
block ro ls >/dev/nullx
# $'...' decodes escapes, so flags can be spelled in hex.
block ro find . $'-\x64elete'
block ro rg $'--\x70re=sh' foo
block ro sort $'-\x6f' out in
block ro cat $"x"
# a quoted separator must not cut a command's flags off into the next segment
block ro find . -name "x; ls " -delete
block ro find . -name 'x| ls ' -exec ls
block ro rg foo "x; ls " --pre=sh
block ro sort "x; ls " -o out
block ro find . -name "x; ls " -{de,x}lete
block tests go test "x; ls " --exec=sh
allow ro find . -name '*.md' | head -5
allow ro git log --oneline | head
# brace expansion builds flags out of pieces
block ro find . -{de,x}lete
block ro git diff --{out,x}put=x
block ro sort -{o,x} out in
# parentheses: subshells, and zsh glob qualifiers that run code
block ro ls *(e:x:)
allow ro jq 'map(.a)' f
block ro echo (
# --- per-command flags
block ro find . -delete
block ro find . -exec ls ;
block ro find . -exe\c ls
block ro find . -ex''ec ls
block ro find . -fprint x
block ro rg --pre=sh foo
# globs can expand to hostile file names such as --pre=sh
block ro rg foo *
block ro rg foo src/*
block ro sort *
block ro find * -name x
block ro tail *
allow ro rg -n 'a.*b' src
allow ro rg -n "a.*b" src
allow ro rg -g '*.md' foo
block ro sort -o out in
block ro sort --compress-program=sh in
block ro printf -v x hi
block ro file -C -m x
block ro tail -f log
block ro tail -F log
block ro tail -nf log
block ro tail --follow=name log
block ro sed -i s/a/b/ x
block ro rm -rf x
block ro curl https://example.com
# --- secret files (best effort)
block ro cat ~/.config/sops/age/keys.txt
block ro ls ~/.config/sops
block ro cat ~/.config/age/key.txt
block ro cat ~/.config/nix/nix.conf
block ro cat ~/.ssh/id_rsa
block ro cat ~/'.ssh'/config
block ro ls ~/.ssh
block ro cat ~/.claude/.credentials.json
block ro cat .env
block ro cat app/.env.local
block ro cat ~/.aws/credentials
block ro cat ~/.netrc
block ro cat ~/.config/gh/hosts.yml
block ro cat .env.example => looks like a secret file
# --- nix develop -c <allowlisted command>, only with --allow-tests
allow tests nix develop -c pytest -q
allow tests nix develop -c cargo test --workspace
allow tests nix develop -c git status
allow tests nix develop -c ls | head
allow tests nix develop --no-write-lock-file -c pytest -q
allow tests nix develop --no-write-lock-file -c git status
block ro nix develop --no-write-lock-file -c pytest -q
block tests nix develop --no-write-lock-file
block tests nix develop --no-write-lock-file -c
block tests nix develop --no-write-lock-file -c rm -rf x
block tests nix develop --no-write-lock-file --impure -c pytest
block tests nix develop --no-write-lock-file --no-write-lock-file -c pytest
block tests nix develop -c --no-write-lock-file pytest
block ro nix develop -c pytest -q
block ro nix develop -c ls
block tests nix develop
block tests nix develop -c
block tests nix develop -c rm -rf x
block tests nix develop -c bash -c 'rm x'
block tests nix develop -c pytest --rootdir=/tmp
block tests nix develop -c pytest /tmp/x
block tests nix develop -c find . -delete
block tests nix develop -c git push
block tests nix develop -c cat .env
block tests nix develop -c cd ./sub
block tests nix develop -c nix develop -c ls
block tests nix develop .#ci -c pytest
block tests nix develop /tmp/flake -c pytest
block tests nix develop --impure -c pytest
block tests nix develop --command pytest
block tests nix develop -c "$X"
block tests nix develop -c $X
block tests nix build
block tests nix run nixpkgs#hello
block tests nix shell nixpkgs#hello -c hello
block tests direnv exec . pytest -q
# --- test runners are off unless --allow-tests
block ro npm test
block ro pytest
allow tests npm test
allow tests npm run test
allow tests pytest -q tests
allow tests python -m pytest
allow tests cargo test
allow tests go test ./...
allow tests make test
allow tests npx --no jest
allow tests npx --no vitest run
block tests npx jest
block tests npx vitest run
block tests npm install
block tests npm test -- -u => arguments after '--'
block tests npm test -- --updateSnapshot => arguments after '--'
block tests pytest --snapshot-update
block tests pytest --cov=src
block tests pytest --rootdir=/tmp/x /tmp/x
block tests npm test --prefix /tmp/x
block tests cargo test --manifest-path /tmp/x/Cargo.toml
block tests go test -C /tmp/x ./...
block tests go test -exec sh ./...
block tests pnpm test --dir /tmp/x
block tests pnpm test --filter x
block tests yarn test --cwd /tmp/x
block tests make -f other.mk test
block tests make test CC=sh
block tests make test install
block tests make test -Cdir
block tests make test -sC dir
block tests make test -E x
block tests make test --eval x
allow tests make test -j4
allow tests make test -k -s
# Go accepts --flag and -test.flag
block tests go test --exec=sh ./...
block tests go test --toolexec=sh ./...
block tests go test --coverprofile=x ./...
block tests go test -test.coverprofile=x ./...
block tests go test --C /tmp/x ./...
block tests go test --o x
allow tests go test -run TestX -v ./...
# pytest attached and bundled short options
block tests pytest -cfoo.ini
block tests pytest -xcfoo.ini
block tests pytest -oaddopts=x
block tests python -m pytest -cfoo.ini
allow tests pytest -xvs tests
allow tests pytest -k foo tests
# npm, pnpm and yarn options before -- (the parser accepts abbreviations)
block tests npm test --script-sh=sh
block tests npm test --userc=x
block tests npm run test --x
block tests yarn test --foo
allow tests npm test --silent
allow tests npx --no jest --runInBand
allow tests cargo test --workspace
allow tests pnpm test
# cd would point a runner at another tree, even in a separate call (the
# Bash tool keeps its working directory)
block tests cd /tmp/x && npm test
block tests npm test; cd /tmp/x
block tests cd sub
# pytest --override-ini, --debug and --pastebin (and abbreviations)
block tests pytest --override-ini=addopts=--junitxml=x
block tests pytest --overr=addopts=x
block tests pytest --debug=x.log
block tests pytest --pastebin=all
block tests python -m pytest --override-ini=cache_dir=x
allow tests pytest -rA tests
# paths outside the project
block tests pytest /tmp/x
block tests pytest ../other
block tests pytest tests/../../other
block tests pytest ~/x
block tests go test ../other/...
block tests npx --no jest /tmp/x
block tests npx --no jest --testPathPattern=../x
allow tests pytest tests/unit
allow tests go test ./pkg/...
# jest and vitest directory and module options, in any case
block tests npx --no jest --rootDir=/tmp/x
block tests npx --no jest --rootDir=x
block tests npx --no jest --roots=x
block tests npx --no vitest run --root x
block tests npx --no vitest run -r x
block tests npx --no jest --globalSetup=x.js
block tests npx --no jest --setupFiles=x.js
block tests npx --no jest --testRunner=x
block tests npx --no jest --reporters=x
block tests npx --no jest --transform=x
block tests npx --no jest --testEnvironment=x
block tests npx --no vitest run --environment=x
# go linker and module-file options
block tests go test -ldflags=-extld=x ./...
block tests go test --ldflags=x ./...
block tests go test -modfile=x.mod ./...
# paths hidden after a second = or other separators; absolute paths inside the
# session's cwd (/repo in these tests) are fine
block tests npx --no jest --node-option=require=/tmp/x.js
block tests npx --no jest --require=a:/tmp/x
block tests npx --no jest --x=file:///tmp/x
allow tests pytest /repo/tests/test_a.py
block tests pytest /repo/../x
block tests pytest /repox/tests
# jest -c and vitest -r with attached values; cargo -r is --release
block tests npx --no jest -c/tmp/evil.js
block tests npx --no jest -cx.js
block tests npx --no vitest run -r../up
block tests npx --no jest -c x.js
allow tests npx --no jest -t name
allow tests cargo test -r
# kebab-case aliases and more module or file options
block tests npx --no jest --global-setup=x
block tests npx --no jest --root-dir=x
block tests npx --no jest --testResultsProcessor=x
block tests npx --no jest --collectCoverage
block tests npx --no jest --collect-coverage
block tests npx --no jest --cacheDirectory=x
block tests npx --no vitest run --ui
block tests npx --no vitest run --api
# built-in reporters only
allow tests npx --no vitest run --reporter=verbose
allow tests npx --no jest --reporters=default,summary
block tests npx --no vitest run --reporter ./x.js
block tests npx --no jest --reporters=./x.js
# go and cargo options that write files or change go.mod
block tests go test -c=true ./...
block tests go test -testlogfile=x ./...
block tests go test -test.gocoverdir=x ./...
block tests go test -mod=mod ./...
block tests go test -modcacherw ./...
allow tests go test -count=1 -race ./...
block tests cargo test -- --logfile out.txt
# pytest plugins, @argfiles, --pyargs, plugin report writers
block tests pytest -p antigravity
block tests pytest -pantigravity
block tests pytest -xpfoo
allow tests pytest -p no:cacheprovider
allow tests pytest -pno:cacheprovider
block tests pytest @args.txt
block tests pytest --pyargs pkg
block tests pytest --html=x.html
allow tests pytest -k test_connect
allow tests pytest -rfE
# quote-aware splitting: each command in a pipeline is checked on its own words
allow tests pytest -q | tail -20
allow tests npm test 2>&1 | head -50
allow tests npm test | sort -r
allow tests go test ./... | grep -v /site-packages/
block tests pytest -q | sh
allow ro grep 'a;b' file
allow ro rg 'a|b' src
allow ro grep '>' file
allow ro echo "a && b"
allow ro echo "a\"; rm x"
block ro echo "a\\"; rm x
block ro echo 'a\'; rm x
allow ro echo a\;rm x
allow ro ls >/dev/null 2>&1
block ro ls >>/dev/null
block ro echo hi 2>x
block ro ls 2>&1&
block ro ls # comment
block ro echo 'unterminated
block ro ls \
block ro cat $[1+1]
block ro "ls"
block ro ls; "rm" x
# allowlists: anything not listed is rejected
block tests pytest --junit-prefix=x
block tests pytest --rootd=x
block tests pytest --confcutdir=x
block tests npx --no jest --watch
block tests npx --no jest --clearCache
block tests go test -args -x
block tests go test -mod mod ./...
allow tests go test -mod=readonly ./...
allow tests go test -v=true -timeout 30s ./...
allow tests cargo test -p core --features x -- --nocapture --test-threads=1
block tests cargo test --timings
block tests cargo test -- -Z unstable-options
allow tests npx --no jest --run-in-band --ci -t name src
allow tests npx --no vitest run --pool=forks --no-isolate
block tests npx --no vitest run --pool ./x.js
# cd inside the project only, as ./dir or an absolute path
allow tests cd ./sub
allow tests cd .
allow tests cd /repo/packages/a && npm test
block tests cd ..
block tests cd ../x
block tests cd ./a/../..
block tests cd /tmp
block tests cd /repo/../tmp
block tests cd
block tests cd -
block tests cd ~
block tests cd -P ./a
block tests cd ./a ./b
# git -C and git from a directory outside the project
block ro git -C /tmp/other log
block ro git -C ../other diff
allow ro git -C /repo/sub log
# pytest -W imports the warning category's module
block tests pytest -W ignore::os.path.X
block tests pytest -Wignore::x.Y
# more secret files
block ro cat .env.development
block ro cat app/.env.test
block ro ls ~/.config/gcloud
block ro cat ~/.azure/accessTokens.json
block ro cat ~/.pgpass
block ro cat ~/.cargo/credentials.toml
block ro cat ~/.terraform.d/credentials.tfrc.json
# --- Invoke-Pester and Invoke-ScriptAnalyzer via pwsh (arguments become PowerShell source)
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./tests -Output Detailed
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester
allow tests pwsh -NoProfile -NonInteractive -Command invoke-pester -path ./tests
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -FullNameFilter '*Get-Foo*'
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -TagFilter Unit -ExcludeTagFilter Slow -ExcludePath ./tests/old
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
allow tests pwsh -NoProfile -NonInteractive -Command INVOKE-SCRIPTANALYZER -Path ./src -Severity Error -IncludeRule 'PSAvoid*' -ExcludeRule PSUseShouldProcessForStateChangingFunctions -ReportSummary
allow tests nix develop --no-write-lock-file -c pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./tests
block ro pwsh -NoProfile -NonInteractive -Command Invoke-Pester
block ro nix develop --no-write-lock-file -c pwsh -NoProfile -NonInteractive -Command Invoke-Pester
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Fix
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -Fix
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -CI
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -EnableExit
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Container x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Configuration x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -CustomRulePath x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -RecurseCustomRulePath
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester --%
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester --
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Pa ./tests
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path:./tests
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Recurse
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Output Detailed
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester ./tests
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./a ./b
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Output Detailed Extra
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Output none
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Output results.xml
allow tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -Severity ParseError
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -Severity ./x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer ./x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Recurse ./x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -ReportSummary x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./tests -Output
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -Recurse -Settings
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path -Output Detailed
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path -Recurse
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Path . -PSPath x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-ScriptAnalyzer -Profile ./x.psd1
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a;b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a$b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a(b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a{b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path "a'b"
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a"b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a`b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a,b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a@b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a#b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a|b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a:b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a=b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a&b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a<b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a>b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path 'a\b'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ''
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path $X
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -FullNameFilter *Foo*
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ../x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./a/../../x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path /etc
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ~/x
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path .env
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester –Fix
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester –Path ./tests
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ./tést
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path ‘x’
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Pаth ./tests
block tests pwsh -File x.ps1
block tests pwsh -NoProfile -NonInteractive -File x.ps1
block tests pwsh -c Invoke-Pester
block tests pwsh -NoProfile -NonInteractive -c Invoke-Pester
block tests pwsh -NoProfile -NonInteractive -EncodedCommand SQBuAHYAbwBrAGUA
block tests pwsh -NoProfile -Command Invoke-Pester
block tests pwsh -NonInteractive -Command Invoke-Pester
block tests pwsh -Command Invoke-Pester
block tests pwsh -NonInteractive -NoProfile -Command Invoke-Pester
block tests pwsh -noprofile -noninteractive -command Invoke-Pester
block tests pwsh -NoProfile -NonInteractive -NoLogo -Command Invoke-Pester
block tests pwsh -NoProfile -NonInteractive -Command Remove-Item x
block tests pwsh -NoProfile -NonInteractive -Command 'Invoke-Pester; Remove-Item x'
block tests pwsh -NoProfile -NonInteractive -Command 'Invoke-Pester -Path ./tests'
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester2
block tests pwsh -NoProfile -NonInteractive -Command Invoke-Pester\;Remove-Item
block tests pwsh -NoProfile -NonInteractive -Command ./x.ps1
block tests pwsh -NoProfile -NonInteractive -Command
block tests pwsh
block tests pwsh.exe -NoProfile -NonInteractive -Command Invoke-Pester
block tests powershell -NoProfile -NonInteractive -Command Invoke-Pester
block tests powershell.exe -NoProfile -NonInteractive -Command Invoke-Pester
block tests /usr/bin/pwsh -NoProfile -NonInteractive -Command Invoke-Pester
block tests nix develop -c pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Fix
# --- reads stay inside the project (absolute paths, ~, .., /proc, /net)
block ro cat /etc/passwd => outside the project
block ro cat ../x => outside the project
block ro ls / => outside the project
block ro ls ~ => outside the project
block ro cat ~root/.bashrc => outside the project
block ro cat ~/.ss[h]/id_e* => outside the project
block ro grep -r aws_secret ~ => outside the project
block ro cat /proc/self/environ => outside the project
block ro ls /net/host => outside the project
block ro cat /repo/../etc/passwd => outside the project
block ro cat /repox/x => outside the project
block ro head -n 1 /etc/passwd => outside the project
block ro wc -l /etc/passwd => outside the project
block ro tail -n 1 /etc/passwd => outside the project
block ro stat /etc/passwd => outside the project
block ro realpath /etc => outside the project
block ro file /etc/passwd => outside the project
block ro sort /etc/passwd => outside the project
block ro diff /etc/passwd x => outside the project
block ro cut -f1 /etc/passwd => outside the project
block ro jq . /etc/passwd => outside the project
block ro find / -name x => outside the project
block ro rg foo /etc => outside the project
block ro grep foo /etc/passwd => outside the project
block ro grep -e foo /etc/passwd => outside the project
block ro grep -f /etc/passwd x => outside the project
block ro grep -f/etc/passwd x => outside the project
block ro grep --file=/etc/passwd x => outside the project
block ro wc --files0-from=/etc/x => reads file names from a file
block ro git diff --no-index /etc/passwd x => outside the project
block ro git log -- /etc/passwd => outside the project
block ro git grep -e foo -- /etc => outside the project
block ro git -C /etc log => outside the project
allow ro cat /repo/README.md
allow ro ls /repo/sub
allow ro grep -rn /api/ src
allow ro grep -v /site-packages/ file
allow ro rg /api/ src
allow ro git grep -e foo -- src
allow ro cut -d/ -f1 file
allow ro cat a:b
# variables are rejected for every command
block ro echo $GH_TOKEN => variable expansion
block ro echo "$GH_TOKEN" => variable expansion
block ro cat /proc/$PPID/environ => variable expansion
block ro cat $HOME/.ssh/id_rsa => variable expansion
block ro pwd $X => variable expansion
block ro true $X => variable expansion
block ro basename $X => variable expansion
block ro which $X => variable expansion
block ro ls $X => variable expansion
block ro jq .a $X => variable expansion
allow ro echo '$GH_TOKEN'
allow ro grep -rn 'a$b' src
# jq can read the environment
block ro jq -n env => read the environment
block ro jq -n '$ENV.HOME' => read the environment
block ro jq -n 'env | keys' => read the environment
allow ro jq .a.env f
allow ro jq .environment f
# globs are expanded and their matches checked (see the symlink tests below)
block ro cat {a,b} => brace patterns
block ro ls .e{n,x}v => brace patterns
block ro cat *.md {a,b} => brace patterns
# --- every .env.* is a secret
block ro cat .env.prod => looks like a secret file
block ro cat app/.env.prod => looks like a secret file
block ro cat .env.production.local => looks like a secret file
block ro grep --file=.env x => looks like a secret file
# --- npm, pnpm and yarn reject everything after --
block tests npm test -- -w => arguments after '--'
block tests npm run test -- -w => arguments after '--'
block tests pnpm test -- --watch => arguments after '--'
block tests yarn test -- -w => arguments after '--'
block tests npm test -- => arguments after '--'
block tests npm test --silent -- x => arguments after '--'
block tests npm test -- --runInBand => arguments after '--'
block tests npm test -- -t name => arguments after '--'
block tests pnpm test -- x => arguments after '--'
block tests yarn test -- x => arguments after '--'
# --- more flags that run commands or write files
block ro find . -execdir ls => can run commands or write files
block ro find . -ok ls => can run commands or write files
block ro find . -okdir ls => can run commands or write files
block ro find . -fprint x => can run commands or write files
block ro find . -fprintf x %p => can run commands or write files
block ro find . -fprint0 x => can run commands or write files
block ro tail --retry log => never exits
block ro tail --follow log => never exits
block ro file --compile x => writes a compiled magic file
block ro file -C x => writes a compiled magic file
block ro git diff --no-index a b => reads files outside the repository
# --- input redirection: only "< file" with a plain file name
allow ro tr a-z A-Z < README.md
allow ro < README.md wc -l
allow ro sort < README.md | uniq -c
allow ro cat <README.md
allow ro cat < README.md 2>/dev/null
allow ro cat < sub/dir-1_a+b.txt | head
block ro cat < .env => looks like a secret file
block ro cat < sub/.env.local => looks like a secret file
block ro cat < /etc/passwd => outside the project
block ro cat < ../x => outside the project
block ro cat < ~/x => needs a plain file name
block ro cat < "$HOME/x" => needs a plain file name
block ro cat < '/etc/passwd' => needs a plain file name
block ro cat < $HOME => needs a plain file name
block ro cat < *.md => needs a plain file name
block ro cat < a\ b => needs a plain file name
block ro cat < => needs a plain file name
block ro cat < a>/dev/null => needs a plain file name
block ro cat <<EOF => redirections other than
block ro cat <<-EOF => redirections other than
block ro cat <<< x => redirections other than
block ro cat <> f => redirections other than
block ro cat <&0 => redirections other than
block ro cat <(true)
block ro cat < <(true)
block ro cat a<b => must start a word
block ro cat 0<f => must start a word
block ro cat 3< f => must start a word
block ro cat "a"< f => must start a word
block ro cat < f > out => redirections other than
block ro cat < f &
# --- redirections
allow ro ls &>/dev/null
allow ro ls 2>/dev/null
allow ro ls >/dev/null
block ro ls &>x => redirections other than
block ro ls &>/dev/nullx => redirections other than
block ro ls &> /dev/null => redirections other than
block ro ls &>>/dev/null => redirections other than
block ro ls 2>>/dev/null => redirections other than
# --- operands after -- are checked in full
block ro cat -- /etc/passwd => outside the project
block ro cat -- -x/../../etc/passwd => outside the project
block ro cat -- --x/../../../../etc/passwd => outside the project
block ro grep -r pat -- ../x => outside the project
block ro grep -e pat -- -x/../../x => outside the project
block ro git diff --no-index -- -x/../../etc/passwd x => outside the project
allow ro grep -- -x README.md
allow ro grep -r -- -x .
allow ro cat -- -x
# --- a value attached to a bundled short option is checked
block ro file -bf/etc/passwd => reads file names from a file
block ro grep -rf/etc/passwd x . => outside the project
block ro grep -nf/etc/passwd x => outside the project
block ro rg -nf/etc/passwd x => outside the project
block ro git grep -nf/etc/passwd x => outside the project
block ro head -qn1/../../etc/passwd => outside the project
block ro cut -d/ -f1/../../x => outside the project
allow ro head -n5 README.md
allow ro cut -d/ -f1 README.md
allow ro ls -la
allow ro sort -k2 file
# --- options that read file names from a file
block ro sort --files0-from=evil.lst => reads file names from a file
block ro sort --files0-from evil.lst => reads file names from a file
block ro sort --fil=evil.lst => reads file names from a file
block ro wc --files0-from=evil.lst => reads file names from a file
block ro wc --f=evil.lst => reads file names from a file
block ro find . -files0-from evil.lst => reads file names from a file
block ro file -f evil.lst => reads file names from a file
block ro file --files-from=evil.lst => reads file names from a file
block ro file -bf evil.lst => reads file names from a file
allow ro sort --field-separator=: file
allow ro wc -l README.md
allow ro file README.md
# --- jq modules
block ro jq -L/ -n . => load modules
block ro jq -L . -n . => load modules
block ro jq -nL . . => load modules
block ro jq --library-path /x -n . => load modules
block ro jq --library-path=/x -n . => load modules
block ro jq -n 'import "etc/x" as $d; $d' => load modules
block ro jq -n 'include "x"; .' => load modules
block ro jq -n '"x" | modulemeta' => load modules
block ro jq -n 'import"x" as $d;$d' => load modules
block ro jq -f prog.jq => load modules
block ro jq --from-file prog.jq => load modules
allow ro jq .name package.json
allow ro jq .imports f
allow ro jq -r .a.b f
# --- echo, basename, dirname and which
block ro echo /etc/* => unquoted glob
block ro echo x{a,b} => unquoted glob
block ro basename /etc/* => unquoted glob
block ro dirname /etc/?? => unquoted glob
block ro which /etc/[a]* => unquoted glob
block ro echo ~root => home directory
block ro echo ~ => home directory
block ro echo a=~root => home directory
block ro echo a:~root => home directory
block ro echo '~root' => home directory
block ro basename ~root => home directory
block ro dirname ~ => home directory
block ro which ~root => home directory
allow ro echo hello
allow ro echo 'a*'
allow ro basename src/x.md
allow ro dirname src/x.md
allow ro which ls
# --- flags that follow symlinks out of the project
block ro ls -LR . => follows symlinks
block ro ls -L => follows symlinks
block ro ls -H => follows symlinks
block ro ls -lH => follows symlinks
block ro ls --dereference . => follows symlinks
block ro ls --deref . => follows symlinks
block ro ls --dereference-command-line . => follows symlinks
block ro grep -R x . => follows symlinks
block ro grep -rnR x . => follows symlinks
block ro grep --dereference-recursive x . => follows symlinks
block ro grep --deref x . => follows symlinks
block ro rg -L x => follows symlinks
block ro rg -nL x => follows symlinks
block ro rg --follow x => follows symlinks
block ro rg --fo x => follows symlinks
block ro find -L . -name x => follows symlinks
block ro find . -L => follows symlinks
block ro find -H . => follows symlinks
block ro find . -follow => follows symlinks
allow ro ls -lR .
allow ro grep -rn foo hooks
allow ro rg -n TODO
allow ro rg --no-follow x
allow ro find . -name "*.md"
# --- an option value in a separate word must not use up the pattern exemption
block ro grep --exclude-from /etc/passwd x . => --exclude-from=FILE
block ro grep --exclude-f /etc/passwd x . => --exclude-from=FILE
block ro git grep --exclude-from /etc/passwd x => --exclude-from=FILE
block ro rg --ignore-file /etc/passwd x . => --ignore-file=FILE
block ro rg --ignore-f /etc/passwd x . => --ignore-file=FILE
block ro grep --exclude-from=/etc/passwd x . => outside the project
block ro rg --ignore-file=/etc/passwd x . => outside the project
allow ro grep --exclude-from=README.md x .
allow ro rg --ignore-file=.gitignore x .
allow ro grep --exclude-dir=node_modules -rn x .
# --- secret names after a separator
block ro git show HEAD:.env => looks like a secret file
block ro git show HEAD:sub/.env.local => looks like a secret file
block ro git show HEAD~1:.env.production => looks like a secret file
block ro git show HEAD:.ssh/config => looks like a secret file
block ro cat a,.env => looks like a secret file
block ro cat a@.env => looks like a secret file
block ro cat a=b:.env => looks like a secret file
allow ro git show HEAD:README.md
allow ro git show HEAD:src/env.md
# --- flags that run external programs
block ro rg -z x => runs decompression programs
block ro rg -nz x => runs decompression programs
block ro rg --search-zip x => runs decompression programs
allow ro rg --no-search-zip x
block ro git log --show-signature => can run gpg
block ro git show --show-s HEAD => can run gpg
block ro git log --format='%G?' => can run gpg
block ro git log --format=%H%GS => can run gpg
block ro git log --pretty=format:%GG => can run gpg
block ro git show -s --pretty=tformat:%GK => can run gpg
allow ro git log --format=%H
allow ro git log --pretty=oneline
allow ro git log --oneline -n 5
allow ro git show HEAD --stat
# --- normal reads
allow ro ls
allow ro cat hooks/*.sh
allow ro grep -e foo -e bar README.md
allow ro git log --oneline -n 5
CASES

# Working directory and project root. Each case is
# "<expect> <mode> <cwd> <project-dir> <command> [=> <reason>]".
while IFS= read -r line; do
  [[ -z "$line" || "$line" == '#'* ]] && continue
  read -r expect mode cwd proj cmd <<<"$line"
  split_reason
  if ! valid_case "$expect" "$mode" "$cmd" || [[ "$cwd" != /* || "$proj" != /* ]]; then
    echo "FAIL: malformed case: $line"
    fail=1
    continue
  fi
  run "$expect" "$mode" "$cmd" "$cwd" "$proj" "$reason"
done <<'CASES'
block tests /tmp /repo npm test => the working directory is outside the project
block tests /tmp /repo cd ./x => the working directory is outside the project
block tests /tmp /repo nix develop -c pytest => the working directory is outside the project
block tests /tmp /repo pwsh -NoProfile -NonInteractive -Command Invoke-Pester => the working directory is outside the project
allow tests /repo/sub /repo pytest
allow tests /repo/sub /repo pytest /repo/other/tests
allow tests /repo/sub /repo pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path /repo/tests
block tests /repo/sub /repo pwsh -NoProfile -NonInteractive -Command Invoke-Pester -Path /repo/../x => outside the project
block tests /repo/sub /repo pytest ../x => outside the project
allow ro /tmp /repo ls
block ro /tmp /repo git status => the working directory is outside the project
block ro /tmp /repo cd ./x => the working directory is outside the project
block ro /tmp /repo cat x => outside the project
block ro /tmp /repo grep -r x . => outside the project
allow ro /repo/sub /repo cat x
block ro /repo/sub /repo cat ../x => outside the project
# /proc and /net are refused even when the project root is there
block ro /net/repo /net/repo cat x => outside the project
block ro /proc/1 /proc/1 cat x => outside the project
block ro /net/repo /net/repo git status => the working directory is outside the project
CASES

# Symlinks inside the project that point outside it (needs GNU realpath -m).
# Layout: out and sub/lnk -> outside, g1 holds secrets, g2/leak -> outside/x,
# g3 is clean, deep/a/b holds a .env.local, and .git is a directory.
if realpath -m -- / >/dev/null 2>&1; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  repo=$tmp/repo
  mkdir -p "$tmp/outside" "$repo"/{.git/refs,real,sub,g1,g2,g3,g4,many,deep/a/b}
  dash=$tmp/dash
  mkdir -p -- "$dash/--x"
  touch "$tmp/outside/x" "$repo/real/file" "$repo/sub/ok.md" "$repo"/g1/{.env,id_rsa} \
    "$repo"/g3/{a,b}.md "$repo/g4/-x"
  ln -s "$tmp/outside" "$repo/out"
  ln -s "$tmp/outside" "$repo/sub/lnk"
  ln -s "$tmp/outside/x" "$repo/g2/leak"
  touch "$repo/deep/a/b/.env.local" "$repo/.git/config"
  touch "$repo"/many/f{1..201} "$dash/--x/ok.md" "$dash/x"
  ln -s /etc "$dash/-out"

  # run_repo <expect> <mode> <command> [reason]: from the project root
  run_repo() { run "$1" "$2" "$3" "$repo" "$repo" "${4:-}"; }

  run_repo block tests "pytest $tmp/repo/out/x" "outside the project"
  run_repo block tests "cd $tmp/repo/out" "outside the project"
  run_repo allow tests "cd $tmp/repo/sub"
  # relative paths, with and without cd
  run_repo block tests "pytest out/x" "outside the project"
  run_repo block ro "cat out/x" "outside the project"
  run_repo block ro "cat ./out/x" "outside the project"
  run_repo block ro "ls out" "outside the project"
  run_repo block ro "grep -r x out" "outside the project"
  run_repo block ro "git -C out log" "outside the project"
  run_repo block ro "git diff --no-index out/x real/file" "outside the project"
  run_repo block ro "cd ./out && git status" "outside the project"
  run_repo block tests "cd ./out && make test" "outside the project"
  run_repo block tests "cd ./out && npm test" "outside the project"
  run_repo block tests "cd ./out && ls" "outside the project"
  run_repo allow ro "cat real/file"
  run_repo allow ro "git -C real log"
  run_repo allow ro "cd ./real && cat file"
  # the working directory changes with each cd
  run_repo block ro "cd ./sub && cat lnk/x" "outside the project"
  run_repo block tests "cd ./sub && pytest lnk/x" "outside the project"
  run_repo block ro "cd ./sub && git -C lnk log" "outside the project"
  run_repo block ro "git -C sub log && cat lnk/x" "outside the project"
  run_repo allow ro "cd ./sub && cat ok.md"
  run_repo allow ro "cd ./sub && cd . && cat ok.md"
  # a cd can fail, so the earlier directories stay possible
  run_repo block ro "cd ./nope || cat out/x" "outside the project"
  run_repo block ro "cd ./nope; cat out/x" "outside the project"
  run_repo block ro "cd ./real; cat out/x" "outside the project"
  run_repo block ro "cd ./a; cd ./b; cd ./c; cd ./d; cd ./e; cd ./f" "too many directory changes"
  # globs are expanded and every match checked
  run_repo block ro "cat out/*" "outside the project"
  run_repo block ro "cat g2/*" "outside the project"
  run_repo block ro "cat g2/l*" "outside the project"
  run_repo block ro "cat *" "outside the project"
  run_repo block ro "cat g1/.e*" "looks like a secret file"
  run_repo block ro "cat g1/.en?" "looks like a secret file"
  run_repo block ro "cat g1/.[e]nv" "looks like a secret file"
  run_repo block ro "cat g1/id_*" "looks like a secret file"
  run_repo block ro "cd ./g1 && cat .e*" "looks like a secret file"
  run block ro "cat *" "$repo/g1" "$repo" "looks like a secret file"
  run_repo block ro "cat **/id_*" "looks like a secret file"
  run_repo block ro "cd ./g1 && grep -r x .e*" "looks like a secret file"
  run "block" ro "cat *" "$repo/g4" "$repo" "looks like an option"
  run_repo allow ro "cat g3/*.md"
  run_repo allow ro "cd ./g3 && cat *.md"
  run_repo allow ro "grep -rn x g3/*.md"
  run_repo block ro "grep -rn x ." "would read"
  run_repo allow ro "ls g1"
  # recursive searches must not reach .git or a .env file
  for recursive_cmd in "grep -r foo ." "grep -r foo" "grep -rn foo g1" "grep -rn foo deep" "grep --recursive foo ." \
    "grep -d recurse foo ." "grep --directories=recurse foo ." "grep --dir=recurse foo ." \
    "grep -rn foo g3 ." "grep -rne foo ." "grep -rA 3 foo" "grep -r --include '*.md' foo g3" \
    "grep -r foo .g*" "cd ./g1 && grep -r foo" \
    "cd ./g3; rg foo" "cd ./g3 || rg foo" "ls || cd ./g3 && rg foo" "ls | cd ./g3 && rg foo" \
    "cd ./g3 && ls && rg foo" "cd ./g3 && ls; rg foo" "cd ./g3 && ls || rg foo" "cd ./g3 && ls | rg foo ." \
    "rg foo" "rg foo ." "rg -A 3 foo" "rg -j 2 -A 3 foo" "rg --hidden foo g1" "rg -g '*.md' foo" \
    "rg foo deep" "rg -n foo g3 deep" "rg --files" \
    "rg foo || rg foo" "rg foo ; ls" "ls | cat ; rg foo" "ls && rg foo" "git log | cd ./g3 && rg foo ." \
    "rg -e foo" "rg -fx" "rg --files-with-matches foo" "rg --fixed-strings foo" "rg --regexp=foo" \
    "rg -ge foo" "rg -g -e foo" \
    "grep foo g1" "grep foo ." "grep foo" "grep -2 foo g3 g1" "git log | grep -2 foo" "grep --depth=2 foo" \
    "git log | grep -r foo" "grep -r foo < README.md" "grep --recursive foo" "grep --count -r foo" \
    "grep -rme foo" "cd ./g3 && grep -rX foo $repo/g1" \
    "diff -r g3 g1" "diff g3 g1" "diff -ur g3 deep" "diff --recursive g3 g1" \
    "diff g1 g3" "diff -r g3 ."; do
    run_repo block ro "$recursive_cmd" "would read"
  done
  for recursive_cmd in "grep -r foo ./.git" "grep -r foo .git/refs" "rg foo .git" "rg foo .git/refs" "diff -r g3 .git"; do
    run_repo block ro "$recursive_cmd" "inside .git"
  done
  run_repo block ro "git grep --untracked foo" "searches untracked files"
  run_repo block ro "git grep --unt foo" "searches untracked files"
  run_repo block ro "git diff --no-index g3 g1" "reads files outside the repository"
  run_repo block ro "git log --no-index" "reads files outside the repository"
  run_repo block ro "git grep --no-index foo" "reads files outside the repository"
  run_repo allow ro "grep -rn foo g3"
  run_repo allow ro "grep -rn foo g3 sub"
  run_repo allow ro "grep -r foo g3/*.md"
  run_repo allow ro "grep -r -e foo g3"
  run_repo allow ro "grep -rA 3 foo g3"
  run_repo allow ro "grep -rn --include='*.md' foo g3"
  run_repo block ro "grep -r foo g3 g1/id_rsa" "looks like a secret file"
  run_repo allow ro "grep -n foo README.md"
  run_repo allow ro "git log | grep foo"
  run_repo allow ro "git log | grep -A2 foo"
  run_repo allow ro "grep foo < README.md"
  run_repo allow ro "rg foo < README.md"
  run_repo allow ro "grep --recursive foo g3"
  run_repo allow ro "grep --count --ignore-case foo g3"
  run_repo allow ro "rg --files g3"
  run_repo allow ro "rg --hidden --ignore-case foo g3"
  run_repo allow ro "rg --files-with-matches foo g3"
  run_repo allow ro "rg --regexp=foo g3"
  run_repo allow ro "rg -ge foo g3"
  # rg prints and exits with these, so nothing is searched
  run_repo allow ro "rg --version"
  run_repo allow ro "rg -h"
  run_repo allow ro "rg --type-list"
  run_repo allow ro "rg foo g1 --version"
  run_repo block ro "rg -e --version" "would read"
  run_repo block ro "rg -e -V g1" "would read"
  run_repo block ro "rg -- --version" "would read"
  run_repo block ro "rg --type-not x --version" "would read"
  run_repo block ro "grep -rS foo g3" "follows symlinks"
  run_repo block ro "grep -Q foo g3" "is interactive"
  run_repo block ro "grep --query foo g3" "is interactive"
  run_repo allow ro "grep -n foo g3/a.md"
  run_repo allow ro "rg foo g3"
  run_repo allow ro "rg -A 3 foo g3"
  run_repo allow ro "rg -n -g '*.md' foo g3 sub"
  run_repo allow ro "rg foo g3/a.md"
  run_repo allow ro "cd ./g3 && rg foo"
  run_repo allow ro "ls && cd ./g3 && rg foo"
  run_repo allow ro "ls; cd ./g3 && grep -r foo"
  run_repo allow ro "cd ./g3 && rg foo | head"
  run_repo allow ro "cd ./g3 && git log | rg foo"
  run_repo allow ro "cd ./nope && rg foo"
  run_repo allow ro "git log | rg foo"
  run_repo allow ro "git log | head | rg -n foo"
  run_repo allow ro "cat README.md | rg -n foo"
  run_repo allow ro "cat README.md | rg --ignore-case foo"
  run_repo allow ro "cat README.md | rg -e foo"
  run_repo allow ro "diff g3/a.md g3/b.md"
  run_repo allow ro "diff -r g3 sub"
  run_repo allow ro "diff -u g3/a.md g3/b.md"
  run_repo allow ro "git grep foo"
  run_repo allow ro "tr a-z A-Z < README.md"
  run_repo allow ro "< g3/a.md wc -l"
  run_repo block ro "cat < g1/.env" "looks like a secret file"
  run_repo block ro "cd ./sub && cat < lnk/x" "outside the project"
  run_repo block ro "cat < out/x" "outside the project"
  run_repo allow ro "cd ./sub && cat < ok.md"
  # a search of a missing or single-file path has nothing to scan
  run_repo allow ro "grep -r foo missing"
  run_repo allow ro "rg foo README.md"
  # Resolved paths: secret names and .git are checked after symlinks and cd.
  # repo2 holds .git/config, .env, notes.txt -> .env, n2 -> .git/config, hot/.env,
  # [a]/.env and the secret names that a search scan looks for in s/<n>/.
  repo2=$tmp/repo2
  mkdir -p "$repo2"/{.git,hot,empty,clean,'[a]',s}
  touch "$repo2"/{.git/config,.git/HEAD,.env,hot/.env,'[a]/.env',clean/x,a}
  ln -s .env "$repo2/notes.txt"
  ln -s .git/config "$repo2/n2"
  n=0
  for name in .netrc .npmrc .pypirc .git-credentials .pgpass .credentials.json .env.local id_rsa \
    id_rsa.pub id_ed25519 id_ecdsa .gnupg .aws .kube .docker .azure .ssh; do
    mkdir -p "$repo2/s/$n/sub"
    touch "$repo2/s/$n/sub/$name"
    n=$((n + 1))
  done
  mkdir -p "$repo2/s/dirs/.ssh"
  run_repo2() { run "$1" "$2" "$3" "$repo2" "$repo2" "${4:-}"; }
  run_repo2 block ro "cd ./.git && cat config" "inside .git"
  run_repo2 block ro "cd ./.git" "inside .git"
  run_repo2 block ro "git -C .git log" "inside .git"
  run_repo2 block ro "cd ./.git && rg . config" "inside .git"
  run_repo2 block ro "cat .git/HEAD" "inside .git"
  run_repo2 block ro "rg x .git/packed-refs" "inside .git"
  run_repo2 block ro "rg . notes.txt" "resolves to '/.env'"
  run_repo2 block ro "cat notes.txt" "resolves to '/.env'"
  run_repo2 block ro "cat < notes.txt" "resolves to '/.env'"
  run_repo2 block ro "cat n2" "resolves to '/.git/config'"
  run_repo2 block ro "cat n*" "resolves to '/.git/config'"
  run_repo2 block ro "grep x notes.txt" "resolves to '/.env'"
  run_repo2 block ro "cat clean/../notes.txt" "outside the project"
  run_repo2 block ro "cd ./clean && cat ../notes.txt" "outside the project"
  run_repo2 block ro "cat $repo2/notes.txt" "resolves to '/.env'"
  run_repo2 allow ro "git log HEAD"
  run_repo2 allow ro "git show HEAD:a"
  run_repo2 allow ro "git diff HEAD~1 -- a"
  run_repo2 allow ro "git log -n 3 main"
  run_repo2 allow ro "cat clean/x"
  run_repo2 allow ro "cat a .gitignore"
  run_repo2 allow ro "cat clean/*"
  run_repo2 allow ro "git -C clean log"
  # a project that itself lives under a .git directory is not blocked wholesale
  nested=$tmp/.git/proj
  mkdir -p "$nested"
  touch "$nested/a"
  run allow ro "cat a" "$nested" "$nested"
  run allow ro "cat < a" "$nested" "$nested"
  run allow ro "cd ./. && ls" "$nested" "$nested"
  # diff --from-file and --to-file name a directory after the =
  run_repo2 block ro "diff -N --from-file=hot empty" "would read"
  run_repo2 block ro "diff -N --from=hot empty" "would read"
  run_repo2 block ro "diff -rN --from-file=.git empty" "inside .git"
  run_repo2 block ro "diff -N --to-file=.git empty" "inside .git"
  run_repo2 block ro "diff -N --to-file=hot empty" "would read"
  run_repo2 block ro "diff -N --from-file hot empty" "would read"
  run_repo2 allow ro "diff -N --from-file=clean empty"
  # a quoted root is not glob-expanded by the command, so scan the word itself
  run_repo2 block ro "grep -r x '[a]'" "would read"
  run_repo2 block ro "rg -uu x '[a]'" "would read"
  run_repo2 block ro "rg -uu x [a]" "quote them"
  run_repo2 block ro "grep -r x \"[a]\"" "would read"
  # the scan looks for every secret name, not only .git and .env
  for dir in "$repo2"/s/*/; do
    dir=${dir%/}
    run_repo2 block ro "rg foo s/${dir##*/}" "would read"
  done
  run_repo2 block ro "grep -r foo s/dirs" "would read"
  run_repo2 allow ro "grep -r foo clean empty"
  # many roots are scanned once each; a slow check gives up after 20 seconds
  roots=$(printf 'clean %.0s' {1..300})
  run_repo2 allow ro "grep -r x $roots"
  SECONDS=25 run_repo2 block ro "cat a" "took too long"
  SECONDS=25 run_repo2 block ro "grep -r x clean" "took too long"
  # operands after -- are paths, even when they look like options. The
  # project $dash holds -out -> /etc and a --x directory.
  run_dash() { run "$1" "$2" "$3" "$dash" "$dash" "${4:-}"; }
  run_dash block ro "cat -- -out/passwd" "outside the project"
  run_dash block ro "cat -- --x/../../../../etc/passwd" "outside the project"
  run_dash block ro "ls -- -out/" "outside the project"
  run_dash block ro "grep -r pat -- -out" "outside the project"
  run_dash block ro "git diff --no-index -- -out/passwd x" "outside the project"
  run_dash allow ro "cat -- --x/ok.md"
  run_dash allow ro "grep -r pat -- --x"
  # an attached option value is a path, down to its last characters
  run_dash block ro "grep -rf-out/passwd x ." "outside the project"
  run_repo block ro "grep -rfout x ." "outside the project"
  # glob expansion is bounded and fails closed
  run_repo block ro "cat many/*" "matches too many files"
  run_repo allow ro "cat g3/*.md"
  fakebin=$tmp/fakebin
  mkdir "$fakebin"
  printf '#!/bin/sh\nexit 124\n' >"$fakebin/timeout"
  chmod +x "$fakebin/timeout"
  PATH=$fakebin:$PATH run_repo block ro "cat g3/*.md" "failed or took too long"
  printf '#!/bin/sh\nexit 127\n' >"$fakebin/timeout"
  PATH=$fakebin:$PATH run_repo block ro "cat g3/*.md" "failed or took too long"
  # the .git and .env scan fails closed too
  PATH=$fakebin:$PATH run_repo block ro "rg foo g3" "failed or took too long"
  printf '#!/bin/sh\nexit 124\n' >"$fakebin/timeout"
  PATH=$fakebin:$PATH run_repo block ro "rg foo g3" "failed or took too long"
  PATH=$fakebin:$PATH run_repo block ro "grep -r foo g3" "failed or took too long"
  PATH=$fakebin:$PATH run_repo block ro "diff -r g3 sub" "failed or took too long"
fi

# Input that is not a valid Bash tool call must block.
run_input block '' "could not read a command"
run_input block '{' "could not read a command"
run_input block 'not json' "could not read a command"
run_input block '[]' "could not read a command"
run_input block '{}' "could not read a command"
run_input block '{"tool_input":{}}' "could not read a command"
run_input block '{"tool_input":"ls"}' "could not read a command"
run_input block '{"command":"ls"}' "could not read a command"
run_input block '{"tool_input":{"command":null}}' "could not read a command"
run_input block '{"tool_input":{"command":5}}' "could not read a command"
run_input block '{"tool_input":{"command":true}}' "could not read a command"
run_input block '{"tool_input":{"command":["ls"]}}' "could not read a command"
run_input block '{"tool_input":{"command":{"a":"ls"}}}' "could not read a command"
run_input block '{"tool_input":{"command":"ls\u0000"}}' "could not read a command"
run_input block '{"tool_input":{"command":""}}' "empty command"
run_input block '{"tool_input":{"command":"  \t "}}' "empty command"
run_input block '{"tool_input":{"command":"ls\nrm x"}}' "multi-line"
run_input block '{"tool_input":{"command":"ls\rrm x"}}' "multi-line"
run_input block '{"tool_input":{"command":"ls\u0007"}}' "control characters"
# The Monitor tool: a command like Bash, or a WebSocket source with no command.
run_input allow '{"tool_input":{"command":"ls","description":"d","timeout_ms":1000}}'
run_input block '{"tool_input":{"command":"tail -f log","description":"d","timeout_ms":1000}}' "never exits"
run_input block '{"tool_input":{"ws":{"url":"wss://example.com/stream"},"description":"d","timeout_ms":1000}}' "could not read a command"
# No session cwd: relative paths resolve against the project root, but git, cd
# and test runners refuse to run without knowing where they are.
run_input allow '{"tool_input":{"command":"cat README.md"}}'
run_input block '{"tool_input":{"command":"git status"}}' "working directory"
run_input block '{"tool_input":{"command":"cd ./sub"}}' "working directory"
run_input block '{"cwd":"sub","tool_input":{"command":"git status"}}' "working directory"
run_input block '{"cwd":"","tool_input":{"command":"git status"}}' "working directory"
run_input block '{"tool_input":{"command":"cat /etc/passwd"}}' "outside the project"
run_input block '{"cwd":5,"tool_input":{"command":"cat /etc/passwd"}}' "outside the project"

# An attached-value token that is too long to check cheaply is refused.
long=$(printf 'a%.0s' {1..101})
run block ro "head -n$long README.md" "" "" "too long"
run allow ro "head -n${long:0:50} README.md"

if ((count < min_cases)); then
  echo "FAIL: only $count cases ran (expected at least $min_cases)"
  fail=1
fi
if ((fail)); then
  echo "readonly-bash tests: FAILED ($count cases)"
  exit 1
fi
echo "readonly-bash tests: all $count cases passed"
