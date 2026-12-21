#Requires -Version 7
# Git helpers for build repair (Invoke-ClaudeBuildRepair.ps1 and Confirm-BuildRepair.ps1). Dot-source
# after Actions.ps1. They call git, so they are not unit tested; the allow-list itself is
# Get-RepairDiffViolation in Factory.psm1.

Set-StrictMode -Version Latest

# A hash of the git metadata that can run code or redirect a push: .git/config, hooks and info.
# Claude must not change any of it; a changed hash fails the repair.
function Get-GitMetadataHash {
    $gitDirectory = (Invoke-Native git rev-parse --absolute-git-dir).Trim()
    $files = @(
        Join-Path $gitDirectory 'config'
        foreach ($folder in 'hooks', 'info') {
            $path = Join-Path $gitDirectory $folder
            if (Test-Path -LiteralPath $path) {
                Get-ChildItem -LiteralPath $path -Recurse -File -Force | ForEach-Object FullName
            }
        }
    ) | Sort-Object

    $lines = foreach ($file in $files) {
        $relative = [System.IO.Path]::GetRelativePath($gitDirectory, $file) -replace '\\', '/'
        "$relative $((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash)"
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
    [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes))
}

# Stages the whole working tree into a throwaway index and returns its tree, so the real index
# (which holds the staged bump) is never touched.
function Get-WorkingTree {
    $index = (Invoke-Native git rev-parse --git-path index).Trim()
    $temporary = [System.IO.Path]::GetTempFileName()
    $saved = $env:GIT_INDEX_FILE
    try {
        Copy-Item -LiteralPath $index -Destination $temporary -Force
        $env:GIT_INDEX_FILE = $temporary
        Invoke-Native git add --all | Out-Null
        (Invoke-Native git write-tree).Trim()
    }
    finally {
        $env:GIT_INDEX_FILE = $saved
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
    }
}

# The diff the allow-list checks: plain text, no renames, no external diff or textconv, and
# quoted paths left quoted (Get-RepairDiffViolation rejects them).
function Get-RepairDiff {
    param([string] $From, [string] $To)

    # Invoke-Native would bind git's -c to its own -Command, so git runs directly here.
    $diff = git -c core.quotePath=true diff --no-renames --no-color --no-ext-diff --no-textconv `
        --unified=0 --src-prefix=a/ --dst-prefix=b/ $From $To
    if ($LASTEXITCODE -ne 0) { throw "git diff $From $To failed with exit code $LASTEXITCODE." }
    @($diff) -join "`n"
}

# The files the repair changed, one repo-relative path each.
function Get-RepairPath {
    param([string] $From, [string] $To)

    $paths = git -c core.quotePath=true diff --no-renames --name-only $From $To
    if ($LASTEXITCODE -ne 0) { throw "git diff --name-only $From $To failed with exit code $LASTEXITCODE." }
    @($paths)
}
