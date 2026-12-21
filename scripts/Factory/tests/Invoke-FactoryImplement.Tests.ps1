BeforeAll {
    $script = Join-Path $PSScriptRoot '..' 'Invoke-FactoryImplement.ps1'
    $workflow = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..' '..' '..' '.github' 'workflows' 'update-nuget-packages.yml') -Raw

    # The default of one of the script's parameters, read from its source.
    function Get-ParameterDefault([string] $Name) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$null)
        $parameter = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $Name }
        [int]$parameter.DefaultValue.Value
    }
}

Describe 'Invoke-FactoryImplement.ps1' {
    It 'refuses -Local without a PRD or with -DryRun' {
        { & $script -Local -TicketDirectory $TestDrive -DryRun } | Should -Throw '*-Local*'
        { & $script -Local -Prd 140 -DryRun } | Should -Throw '*-Local*'
    }

    # US26: the loop must stop early enough that the last Ticket still fits in the job.
    It 'fits its last Ticket inside the implement job''s time limit' {
        $jobLimit = [int]([regex]::Match($workflow, '(?ms)^  implement:.*?timeout-minutes: (\d+)').Groups[1].Value)
        $stopAfter = [int]([regex]::Match($workflow, 'StopAfterMinutes\s+=\s+(\d+)').Groups[1].Value)
        $ticket = (Get-ParameterDefault 'TicketTimeoutMinutes') + (Get-ParameterDefault 'BuildTimeoutMinutes') + (Get-ParameterDefault 'TestTimeoutMinutes')
        $setupAndUpload = 15

        $stopAfter | Should -BeLessOrEqual (Get-ParameterDefault 'StopAfterMinutes')
        ($stopAfter + $ticket + $setupAndUpload) | Should -BeLessOrEqual $jobLimit
    }
}
