---
name: powershell
description: How to research, write, run, test, and document PowerShell. Use before writing or editing `.ps1`, `.psm1`, or `.psd1` files, running `pwsh` or `powershell.exe`, looking up cmdlets or modules, writing Pester tests, or writing comment-based help.
---

# Working with PowerShell

Read the project's CLAUDE.md, README, and build script (`build.ps1`, `*.build.ps1`, `psakefile.ps1`) first: their commands and conventions win over this file.

## Pick the target version

- Default to PowerShell 7 (`pwsh`), which runs on Linux, macOS, and Windows.
- Target Windows PowerShell 5.1 (`powershell.exe`) only when the project does: `#Requires -Version 5.1`, `CompatiblePSEditions = 'Desktop'` or `PowerShellVersion = '5.1'` in a `.psd1`, or Windows-only modules. Then avoid 7-only syntax: `??`, `?.`, `&&`, `||`, ternary `? :`, `ForEach-Object -Parallel`, and `-AsHashtable` on `ConvertFrom-Json`.
- Declare what a script needs at the top: `#Requires -Version 7.2`, `#Requires -Modules <name>`.

## Research

Ask the shell before the web. It answers for the exact version and modules installed:

- `Get-Command <name> -Syntax` for parameter sets, `(Get-Command <name>).Parameters.Keys` for every parameter.
- `Get-Help <name> -Full` and `Get-Help about_<topic>`. Help may not be installed; don't run `Update-Help`, use the docs instead.
- `<expr> | Get-Member` for an object's type, properties, and methods.
- `Get-Module -ListAvailable <name>` for installed modules and versions, `Get-Verb` for approved verbs.

On the web, prefer Microsoft Learn (`learn.microsoft.com/powershell`) and the module's own repo. Match the docs' version selector to the target version. Treat PowerShell Gallery modules as untrusted code: check the owner, downloads, and source repo before recommending one.

## Run without hanging or touching the system

- Run code as `pwsh -NoProfile -NonInteractive -Command '<code>'`, in single quotes so bash leaves `$` alone. Run scripts as `pwsh -NoProfile -NonInteractive -File ./script.ps1 -Name value`.
- For more than a line or two, write a `.ps1` in the scratchpad and run it with `-File` instead of escaping quotes.
- Never start `pwsh` without `-Command` or `-File`; an interactive shell hangs the tool call. `-NonInteractive` makes `Read-Host`, `Get-Credential`, and confirm prompts fail instead of waiting.
- Start `-Command` code with `$ErrorActionPreference = 'Stop';` so a failure ends the run with a non-zero exit code.
- Default output is a table cut to the terminal width. For complete values, pipe to `Format-List *`, `ConvertTo-Json -Depth 5`, or `Out-String -Width 4096`.
- Before running a command that changes state, run it with `-WhatIf` if it supports it. Don't run anything that changes the machine (registry, services, scheduled tasks, users, `Restart-Computer`) unless the user asked for it.
- Don't install or update modules (`Install-Module`, `Install-PSResource`, `Update-Module`) unless asked. If a project needs one, use its bootstrap (`requirements.psd1`, `build.ps1 -Bootstrap`) or tell the user what to install.
- Don't change the execution policy or pass `-ExecutionPolicy Bypass` to get past a blocked script. Tell the user instead.
- On WSL, `powershell.exe` (usually `/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe`) runs on the Windows host with the user's Windows rights. Use it only when the task targets Windows, and convert paths with `wslpath -w`.

## Write

- Write advanced functions: `[CmdletBinding()]`, a typed `param()` block, `[Parameter(Mandatory)]`, and validation attributes (`[ValidateSet()]`, `[ValidateNotNullOrEmpty()]`) instead of hand-written checks.
- Name functions `Verb-Noun` with an approved verb and a singular noun, in PascalCase.
- Add `SupportsShouldProcess` to functions that change state, and wrap each change in `if ($PSCmdlet.ShouldProcess(...))`.
- Return objects (`[pscustomobject]@{...}`), not formatted text. Don't call `Format-*` or `Write-Host` for data. Send messages to `Write-Verbose`, `Write-Warning`, or `Write-Error`. Declare `[OutputType()]`.
- In scripts, set `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'`. Use `try`/`catch`, and pass `-ErrorAction Stop` to cmdlets whose errors you catch.
- Use full cmdlet and parameter names: no aliases (`%`, `?`, `gci`, `ls`) and no positional arguments.
- Put `$null` on the left of comparisons: `$null -eq $x`.
- Don't grow arrays with `+=` in a loop. Assign the loop's output (`$items = foreach (...) { ... }`) or use `[System.Collections.Generic.List[object]]`.
- Build paths with `Join-Path` and `$PSScriptRoot`, and use `-LiteralPath` for paths that may contain `[` or `*`. Remember that Linux paths are case-sensitive; check `$IsWindows` before using Windows-only cmdlets.
- Take secrets as `[PSCredential]` or `[SecureString]`, never as plain strings, and never hardcode them. Never pass input to `Invoke-Expression`; call commands with `&` and splatting.
- In modules, list exports explicitly in the manifest (`FunctionsToExport = @('Get-Foo')`, never `'*'`), and match the existing layout (such as `Public/` and `Private/`).
- Format with `Invoke-Formatter -ScriptDefinition (Get-Content -Raw -LiteralPath <file>)`, which returns the formatted text, adding `-Settings ./PSScriptAnalyzerSettings.psd1` when it exists. Save files as UTF-8; Windows PowerShell 5.1 needs a BOM for non-ASCII characters.

## Lint and test

- Lint with `Invoke-ScriptAnalyzer -Path . -Recurse`, adding `-Settings ./PSScriptAnalyzerSettings.psd1` when it exists. Fix findings rather than suppress them. Suppress only with `[Diagnostics.CodeAnalysis.SuppressMessageAttribute('<Rule>', '', Justification = '...')]`.
- Test with Pester 5: `Invoke-Pester -Path ./tests -Output Detailed`, in `*.Tests.ps1` files.
  - Check the version first with `Get-Module -ListAvailable Pester`. Windows PowerShell ships Pester 3.4, whose `Should Be` syntax doesn't work in 5. Match the version the project uses.
  - In Pester 5, put setup code in `BeforeAll` or `BeforeEach`, and dot-source the code under test there. Code loose in a `Describe` runs only during discovery.
  - Use `Mock` for commands with side effects and `TestDrive:` for files.
- `test-runner` and `code-reviewer` can run only `pwsh -NoProfile -NonInteractive -Command Invoke-Pester` or `Invoke-ScriptAnalyzer`, followed by options and values as separate unquoted words, not a quoted code string.
  - Invoke-Pester takes `-Path`, `-ExcludePath`, `-TagFilter`, `-ExcludeTagFilter`, `-FullNameFilter`, and `-Output`, each with one value.
  - Invoke-ScriptAnalyzer takes `-Path`, `-Settings`, `-Severity`, `-IncludeRule`, and `-ExcludeRule`, each with one value, and the switches `-Recurse` and `-ReportSummary`.
  - Values hold only letters, digits, and `_ . / * -`, so comma lists don't work.
  - The hook doesn't allow `-CI` or `-EnableExit`, the switches that make the exit code reflect failed tests, so read the results from the output.
  - Anything else, such as `-Fix`, runs in a writer agent or the orchestrator.

## Document

- Give every exported function comment-based help as the first thing inside its body: `.SYNOPSIS`, `.DESCRIPTION` when the synopsis isn't enough, `.PARAMETER` for each parameter, and at least one `.EXAMPLE` that runs as written. Keep each section short.
- Check it renders with `Get-Help <name> -Full` after dot-sourcing the file or importing the module.
- If the module keeps Markdown help, regenerate it with the tool the project uses (platyPS `Update-MarkdownHelp`, or Microsoft.PowerShell.PlatyPS `Update-MarkdownCommandHelp`) instead of editing generated sections by hand.
