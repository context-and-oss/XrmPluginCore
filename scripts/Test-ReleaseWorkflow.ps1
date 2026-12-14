# Requires PowerShell 7, Git, and Bash (Git Bash on Windows). Does not publish anything.
$ErrorActionPreference = 'Stop'
$workflow = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../.github/workflows/release.yml')).Replace("`r`n", "`n")
$bash = $null
if ($IsWindows) {
    # Avoid the Windows Subsystem for Linux shim on Windows runners.
    $gitDir = Split-Path (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $gitBash = Join-Path $gitDir '../bin/bash.exe'
    if (Test-Path $gitBash) { $bash = (Resolve-Path $gitBash).Path }
}
if (-not $bash) { $bash = (Get-Command bash -CommandType Application | Select-Object -First 1).Source }

function Get-RunBlock([string]$Step) {
    $pattern = '(?m)^      - name: ' + [regex]::Escape($Step) + '\n(?:^        .*\n)*?^        run: \|\n((?:^          .*\n|^\n)+)'
    $match = [regex]::Match($workflow, $pattern)
    if (-not $match.Success) { throw "Cannot find the run block for '$Step'." }
    $match.Groups[1].Value -replace '(?m)^ {10}', ''
}

function Invoke-TestGit {
    $output = & git -C $repo @args
    if ($LASTEXITCODE -ne 0) { throw "Fixture Git command failed: git $args" }
    $output
}

function New-TestTag([string]$Tag, [string]$Message) {
    # Write a raw tag object so Git does not clean up whitespace-only fixtures.
    $rawTag = "object $commit`ntype commit`ntag $Tag`ntagger Release Test <release@example.test> 0 +0000`n`n$Message"
    [IO.File]::WriteAllText($tagFile, $rawTag)
    $objectId = Invoke-TestGit hash-object -t tag -w -- $tagFile
    Invoke-TestGit update-ref "refs/tags/$Tag" $objectId
    $objectId
}

function Invoke-BashBlock([string]$Code, [hashtable]$Environment) {
    $info = [Diagnostics.ProcessStartInfo]::new($bash)
    $info.WorkingDirectory = $repo
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($argument in @('-e', '-o', 'pipefail', '-c', $Code)) { $info.ArgumentList.Add($argument) }
    foreach ($key in $Environment.Keys) { $info.Environment[$key] = $Environment[$key] }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout.Result + $stderr.Result }
    }
    finally { $process.Dispose() }
}

function Invoke-TagValidation([string]$Tag, [string]$Sha = $commit) {
    foreach ($path in @($envFile, $notesFile)) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    }
    Invoke-BashBlock $validateTag @{
        GITHUB_REF = "refs/tags/$Tag"; GITHUB_REF_NAME = $Tag; GITHUB_SHA = $Sha
        RUNNER_TEMP = $temp; GITHUB_ENV = $envFile
    }
}

function Assert-Rejected([string]$Tag, [string]$Reason, [string]$Sha = $commit) {
    $result = Invoke-TagValidation $Tag $Sha
    if ($result.ExitCode -eq 0 -or $result.Output -notlike "*$Reason*" -or (Test-Path $envFile)) {
        throw "Expected '$Tag' to be rejected with '$Reason'. Output: $($result.Output)"
    }
}

$validateTag = Get-RunBlock 'Validate release tag and extract notes'
$checkExisting = Get-RunBlock 'Reject an existing GitHub release'
$pack = Get-RunBlock '📦 Pack selected package'
$temp = [IO.Directory]::CreateTempSubdirectory('flightcontrol-test-').FullName
try {
    $repo = (New-Item -ItemType Directory -Path (Join-Path $temp 'repo')).FullName
    $tagFile = Join-Path $temp 'raw-tag'
    $envFile = Join-Path $temp 'github-env'
    $notesFile = Join-Path $temp 'flightcontrol-release-notes.md'
    Invoke-TestGit init -q
    Invoke-TestGit config user.name 'Release Test'
    Invoke-TestGit config user.email 'release@example.test'
    Invoke-TestGit config commit.gpgsign false
    Invoke-TestGit commit -qm 'Must not become release notes' --allow-empty
    $commit = Invoke-TestGit rev-parse HEAD

    $notes = "# Release`n`n  Indented text  `n`n" + '`$(touch should-not-exist)`' + "`n"
    $streams = @(
        @{ Prefix = 'core-v'; Package = 'XrmPluginCore'; Property = 'ReleaseCoreVersion'; Version = '2.3.4' }
        @{ Prefix = 'abstractions-v'; Package = 'XrmPluginCore.Abstractions'; Property = 'ReleaseAbstractionsVersion'; Version = '5.6.7' }
    )
    foreach ($stream in $streams) {
        $version = $stream.Version
        $package = $stream.Package
        $tag = $stream.Prefix + $version
        $objectId = New-TestTag $tag $notes
        foreach ($sha in @($commit, $objectId)) {
            $result = Invoke-TagValidation $tag $sha
            if ($result.ExitCode -ne 0) { throw "Valid tag '$tag' rejected: $($result.Output)" }
            if ([IO.File]::ReadAllText($notesFile) -cne $notes -or (Test-Path (Join-Path $repo 'should-not-exist'))) {
                throw "Notes for '$tag' were changed or evaluated."
            }
            $expected = @(
                "$($stream.Property)=$version"
                "RELEASE_PACKAGE=$package"
                "RELEASE_VERSION=$version"
                "NUGET_PACKAGE=./nupkg/$package.$version.nupkg"
                "SYMBOL_PACKAGE=./nupkg/$package.$version.snupkg"
            )
            if (([IO.File]::ReadAllLines($envFile) -join "`n") -cne ($expected -join "`n")) {
                throw "Unexpected routing metadata for '$tag'."
            }
        }
    }

    Invoke-TestGit update-ref refs/tags/core-v2.0.0 $commit
    $null = New-TestTag 'abstractions-v2.0.0' ''
    $null = New-TestTag 'core-v2.0.1' "`n `t`n"
    Assert-Rejected 'core-v2.0.0' 'Expected an annotated release tag'
    Assert-Rejected 'abstractions-v2.0.0' 'has no release notes'
    Assert-Rejected 'core-v2.0.1' 'has no release notes'

    $signature = "-----BEGIN PGP SIGNATURE-----`n`nfixture`n-----END PGP SIGNATURE-----`n"
    $null = New-TestTag 'core-v2.0.2' $signature
    $null = New-TestTag 'core-v2.0.3' ("Notes`n`n" + $signature)
    Assert-Rejected 'core-v2.0.2' 'has no release notes'
    $result = Invoke-TagValidation 'core-v2.0.3'
    if ($result.ExitCode -ne 0 -or [IO.File]::ReadAllText($notesFile) -cne "Notes`n`n") {
        throw "Expected signed tag notes without the signature. Output: $($result.Output)"
    }

    $null = New-TestTag 'v2.0.0' "Notes`n"
    Assert-Rejected 'v2.0.0' 'Unknown release stream'
    foreach ($tag in @('core-v02.0.0', 'abstractions-v2.0.0-rc.1', 'core-v2.0.0+build')) {
        $null = New-TestTag $tag "Notes`n"
        Assert-Rejected $tag 'Expected a release tag of the form'
    }

    $originalTag = New-TestTag 'core-v3.0.0' "Original notes`n"
    $null = New-TestTag 'core-v3.0.0' "Different notes on the same commit`n"
    Assert-Rejected 'core-v3.0.0' 'does not match the tag push event' $originalTag
    Invoke-TestGit commit -qm 'Different commit' --allow-empty
    foreach ($sha in @($commit, (Invoke-TestGit rev-parse HEAD))) {
        Assert-Rejected 'core-v3.0.0' 'does not match the tag push event' $sha
    }

    foreach ($case in @(
        @{ Command = 'echo core-v2.0.0'; Fails = $true }
        @{ Command = 'echo core-v2.0.1'; Fails = $false }
        @{ Command = 'return 1'; Fails = $true }
    )) {
        # A Bash stub stands in for gh; this test never calls GitHub.
        $result = Invoke-BashBlock ("gh() { $($case.Command); }`n" + $checkExisting) @{
            GITHUB_REF_NAME = 'core-v2.0.0'; GITHUB_REPOSITORY = 'example/project'
        }
        if (($result.ExitCode -ne 0) -ne $case.Fails) {
            throw "Unexpected existing-release check result. Output: $($result.Output)"
        }
    }

    $packEnvironment = @{
        RUNNER_TEMP = $temp; RELEASE_PACKAGE = 'XrmPluginCore'
        NUGET_PACKAGE = './test.nupkg'; SYMBOL_PACKAGE = './test.snupkg'
    }
    $stub = @'
dotnet() {
  [[ "$ReleaseNotesFile" == "$RUNNER_TEMP/flightcontrol-release-notes.md" ]] || return 1
  touch "$NUGET_PACKAGE" "$SYMBOL_PACKAGE"
}
'@
    $packCommand = $stub.Replace("`r`n", "`n") + "`n" + $pack
    if (Test-Path $notesFile) { Remove-Item -LiteralPath $notesFile }
    $result = Invoke-BashBlock $packCommand $packEnvironment
    if ($result.ExitCode -eq 0 -or $result.Output -notlike '*Missing validated release notes*') {
        throw "Packing should fail without tag annotations. Output: $($result.Output)"
    }
    [IO.File]::WriteAllText($notesFile, $notes)
    $result = Invoke-BashBlock $packCommand $packEnvironment
    if ($result.ExitCode -ne 0) { throw "The pack step did not supply the notes file: $($result.Output)" }

    Write-Host 'FlightControl release workflow checks passed.'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force }
