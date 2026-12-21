BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..' 'Factory.psm1') -Force
}

Describe 'Get-NextVersionTag' {
    It 'bumps the patch of the highest tag by default' {
        $result = Get-NextVersionTag -Tag 'v1.0.2', 'v1.0.3', 'v1.0.1'

        $result.Previous | Should -Be 'v1.0.3'
        $result.Next | Should -Be 'v1.0.4'
    }

    It 'sorts numerically, not as text' {
        $result = Get-NextVersionTag -Tag 'v1.0.9', 'v1.0.10', 'v1.2.0', 'v1.10.0', 'v2.0.0', 'v10.0.0'

        $result.Previous | Should -Be 'v10.0.0'
        $result.Next | Should -Be 'v10.0.1'
    }

    It 'ignores tags that are not vX.Y.Z' {
        $result = Get-NextVersionTag -Tag 'v1.0.3', 'v9.0.0-beta', 'v9.0', 'release-9.9.9', '9.9.9', 'v9.0.0.1', 'xv9.0.0'

        $result.Previous | Should -Be 'v1.0.3'
        $result.Next | Should -Be 'v1.0.4'
    }

    It 'defaults to v0.0.0 when no tags exist' {
        $result = Get-NextVersionTag -Tag @()

        $result.Previous | Should -Be 'v0.0.0'
        $result.Next | Should -Be 'v0.0.1'
    }

    It 'defaults to v0.0.0 when no tag is vX.Y.Z' {
        $result = Get-NextVersionTag -Tag 'v1.0', 'latest'

        $result.Previous | Should -Be 'v0.0.0'
        $result.Next | Should -Be 'v0.0.1'
    }

    It 'resets minor and patch on a major bump' {
        (Get-NextVersionTag -Tag 'v1.4.7' -Bump Major).Next | Should -Be 'v2.0.0'
    }

    It 'resets patch on a minor bump' {
        (Get-NextVersionTag -Tag 'v1.4.7' -Bump Minor).Next | Should -Be 'v1.5.0'
    }
}
