# One top-level BeforeAll only: Pester 5 (the CI Windows image) keeps just the last one.
BeforeAll {
    . (Join-Path $PSScriptRoot '..' 'Actions.ps1')
    . (Join-Path $PSScriptRoot '..' 'Sandbox.ps1')

    # Records each native call instead of running sudo, so the arguments setfacl would get can be checked.
    function Invoke-Native {
        $script:NativeCalls.Add(@($args))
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
