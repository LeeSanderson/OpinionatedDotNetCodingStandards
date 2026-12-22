# One top-level BeforeAll only: Pester 5 (the CI Windows image) keeps just the last one.
BeforeAll {
    . (Join-Path $PSScriptRoot '..' 'Actions.ps1')
    . (Join-Path $PSScriptRoot '..' 'Sandbox.ps1')

    # Records each native call instead of running sudo, so the arguments setfacl would get can be checked.
    function Invoke-Native {
        $script:NativeCalls.Add(@($args))
    }
}

Describe 'Invoke-FactorySandbox' {
    BeforeAll {
        # Shadows the real sudo, which & sudo resolves to, and records what it would run.
        function sudo { $script:SudoArgs = @($args) }
    }

    BeforeEach {
        $script:SudoArgs = @()
        $script:SavedEnv = @{}
        foreach ($name in 'FACTORY_SANDBOX_USER', 'XDG_RUNTIME_DIR', 'DOTNET_ROOT', 'FACTORY_TOKEN') {
            $script:SavedEnv[$name] = [Environment]::GetEnvironmentVariable($name)
        }
        $env:FACTORY_SANDBOX_USER = 'factory-sandbox'
        $env:XDG_RUNTIME_DIR = '/run/user/1001'
        $env:DOTNET_ROOT = '/usr/share/dotnet'
        $env:FACTORY_TOKEN = 'secret'
    }

    AfterEach {
        foreach ($name in $script:SavedEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $script:SavedEnv[$name]) }
    }

    It 'drops the runner user''s variables, such as XDG_RUNTIME_DIR, even if sudo keeps them' {
        Invoke-FactorySandbox -FilePath dotnet -ArgumentList build

        $envStart = [array]::IndexOf($script:SudoArgs, '/usr/bin/env')
        $removed = for ($i = $envStart + 1; $i -lt $script:SudoArgs.Count - 1; $i++) {
            if ($script:SudoArgs[$i] -eq '-u') { $script:SudoArgs[$i + 1] }
        }
        $removed | Should -Contain 'XDG_RUNTIME_DIR'
        $removed | Should -Contain 'FACTORY_TOKEN'
        $removed | Should -Not -Contain 'DOTNET_ROOT'
        $removed | Should -Not -Contain 'HOME'
        $removed | Should -Not -Contain 'PATH'
        $script:SudoArgs[-2..-1] | Should -Be @('dotnet', 'build')
    }

    It 'keeps a variable the caller passes with -Environment' {
        Invoke-FactorySandbox -FilePath claude -Environment @{ XDG_RUNTIME_DIR = '/tmp/x' }

        $envStart = [array]::IndexOf($script:SudoArgs, '/usr/bin/env')
        $removed = for ($i = $envStart + 1; $i -lt $script:SudoArgs.Count - 1; $i++) {
            if ($script:SudoArgs[$i] -eq '-u') { $script:SudoArgs[$i + 1] }
        }
        $removed | Should -Not -Contain 'XDG_RUNTIME_DIR'
    }
}

Describe 'Grant-FactorySandboxAccess' {
    BeforeEach {
        $script:NativeCalls = [System.Collections.Generic.List[object]]::new()
    }

    It 'passes --recursive to setfacl as one argument' {
        Grant-FactorySandboxAccess -User 'factory-sandbox' -Path '/work/repo' -Recurse -Acl 'u:factory-sandbox:rwX'

        $script:NativeCalls[-1] | Should -Be @('sudo', 'setfacl', '--recursive', '--modify', 'u:factory-sandbox:rwX', '/work/repo')
    }

    It 'passes no recursion flag without -Recurse' {
        Grant-FactorySandboxAccess -User 'factory-sandbox' -Path '/work/repo' -Acl 'u:factory-sandbox:rwX'

        $script:NativeCalls[-1] | Should -Be @('sudo', 'setfacl', '--modify', 'u:factory-sandbox:rwX', '/work/repo')
    }
}
