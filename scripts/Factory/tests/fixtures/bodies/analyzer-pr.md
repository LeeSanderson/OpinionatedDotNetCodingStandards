Closes #140

Analyzer bump opened by the Factory. Merging it releases v1.0.4.

## Problem Statement

The analyzer packages included in `Opinionated.DotNet.CodingStandards` have been updated to
newer versions. The updated packages expose new diagnostic rules that are not yet covered by
the test suite.

## Solution

Update the outdated analyzer package versions in `Directory.Packages.props` and `.nuspec`,
regenerate all analyzer editorconfigs, and add test coverage for each newly-discovered rule.

## Updated packages

| Package | From | To |
| --- | --- | --- |
| Meziantou.Analyzer | 3.0.357 | 3.0.360 |

Other packages bumped on this branch to satisfy CI's `--fail-on-updates` gate (not shipped, no
changelog entry): Shouldly 4.3.0 → 4.4.0.

## Changelog

## [v1.0.4]

### Changed

- Bumped Meziantou.Analyzer from 3.0.357 to 3.0.360.

Opened by [this Factory run](https://github.com/o/r/actions/runs/1).
